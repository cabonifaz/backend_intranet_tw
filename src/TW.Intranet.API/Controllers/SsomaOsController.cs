using System.Globalization;
using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Net.Http.Headers;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// M10 SSOMA (refactor 01/12/2026) — Estado SSOMA por OS/OM, Bandeja (HU-48) y Ficha (HU-49).
/// No existe «habilitar OS»: el estado lo decide el motor de validación tras cada cambio.
/// Ver: ssoma_os_ver. Gestionar (documentos de proyecto, asignación, tipo de servicio): ssoma_os_gestionar.
/// </summary>
[ApiController]
[Route("api/ssoma")]
[Authorize]
public class SsomaOsController(MotorValidacionSsoma motor, OperacionSsomaCasoDeUso operacion, FlujoClienteSsomaCasoDeUso flujo,
                               SeguimientoSsomaCasoDeUso seguimiento, DevolverPreasignacionSsomaCasoDeUso devolverOperaciones,
                               IConfiguration configuracion) : ControllerBase
{
    private const long LimiteSubida = ExpedientesSsomaCasoDeUso.TamanoMaximoBytes + 1024 * 1024;

    // Base pública del link de descarga del cliente (#4488): igual que el enlace de firma. Detrás del proxy la petición llega
    // como http: se arma en https salvo en la máquina de desarrollo.
    private string UrlPublica =>
        configuracion["FirmaCliente:UrlBase"] is { Length: > 0 } fija
            ? fija
            : $"{(Request.Host.Host is "localhost" or "127.0.0.1" ? Request.Scheme : "https")}://{Request.Host}";

    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r) => r.IdTipoMensaje switch
    {
        2 => Ok(r),
        1 when ReglasSsoma.EsConflicto(r.Mensaje) => Conflict(new RespuestaDto<T>(1, ReglasSsoma.QuitarPrefijo(r.Mensaje))),
        1 => BadRequest(r),
        _ => StatusCode(500, r),
    };

    /// <summary>Formulario multipart del documento de proyecto. Fechas yyyy-MM-dd (opcionales).</summary>
    public class DocProyectoSsomaForm
    {
        public long       IdRequisito      { get; set; }
        public IFormFile? Archivo          { get; set; }
        public string?    FechaEmision     { get; set; }
        public string?    FechaVencimiento { get; set; }
    }

    // ══════════════════════ HU-48 Bandeja ══════════════════════

    /// <summary>
    /// Bandeja SSOMA: kpis + filas paginadas. Filtros: estado (estado SSOMA), idCliente, idTipoServicio, soloMias,
    /// alerta (sin_matriz · sin_tipo_servicio · sin_asignar), q (número de OS/OM o cliente), pagina, tamano (máx. 500).
    /// </summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("bandeja")]
    public async Task<IActionResult> Bandeja([FromQuery] string? estado, [FromQuery] long? idCliente, [FromQuery] long? idTipoServicio,
                                             [FromQuery] bool soloMias = false, [FromQuery] string? alerta = null, [FromQuery] string? q = null,
                                             [FromQuery] int pagina = 1, [FromQuery] int tamano = 20, CancellationToken ct = default)
        => Responder(await operacion.BandejaAsync(new FiltrosBandejaSsomaDto(estado, idCliente, idTipoServicio, soloMias, alerta, q, pagina, tamano),
                                                  IdUsuarioActual, ct));

    /// <summary>Solo los KPIs de la bandeja (conteo por estado SSOMA y alertas).</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("bandeja/kpis")]
    public async Task<IActionResult> Kpis(CancellationToken ct = default)
    {
        var r = await operacion.BandejaAsync(new FiltrosBandejaSsomaDto(null, null, null, false, null, null, 1, 1), IdUsuarioActual, ct);
        return Responder(r.IdTipoMensaje == 2 && r.Datos is not null
            ? new RespuestaDto<KpisBandejaSsomaDto>(2, r.Mensaje, r.Datos.Kpis)
            : new RespuestaDto<KpisBandejaSsomaDto>(r.IdTipoMensaje, r.Mensaje));
    }

    /// <summary>Exporta la bandeja a CSV con los mismos filtros (sin paginar).</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("export-csv")]
    public async Task<IActionResult> ExportarCsv([FromQuery] string? estado, [FromQuery] long? idCliente, [FromQuery] long? idTipoServicio,
                                                 [FromQuery] bool soloMias = false, [FromQuery] string? alerta = null, [FromQuery] string? q = null,
                                                 CancellationToken ct = default)
    {
        var r = await operacion.ExportarCsvAsync(new FiltrosBandejaSsomaDto(estado, idCliente, idTipoServicio, soloMias, alerta, q), IdUsuarioActual, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return Responder(r);
        return File(r.Datos, "text/csv; charset=utf-8", $"bandeja-ssoma-{DateTime.Now:yyyyMMdd-HHmm}.csv");
    }

    // ══════════════════════ HU-49 Ficha OS ══════════════════════

    /// <summary>Ficha SSOMA: cabecera (estado + secciones + homologación + asignado), requisitos de la celda, técnicos habilitados e historial.</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("os/{idOs:long}")]
    public async Task<IActionResult> Ficha(long idOs, CancellationToken ct = default)
        => Responder(await operacion.FichaAsync(idOs, IdUsuarioActual, ct));

    /// <summary>Modal Detalle de la bandeja (mismo contenido que la ficha: Resumen = cabecera, Requisitos detallados, Historial).</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("os/{idOs:long}/resumen")]
    public async Task<IActionResult> Resumen(long idOs, CancellationToken ct = default)
        => Responder(await operacion.FichaAsync(idOs, IdUsuarioActual, ct));

    /// <summary>
    /// Resumen SSOMA de la OS/OM para el chip y el tab SSOMA de M9/M13 (resumenSsoma).
    /// tieneValidacion = false → orden anterior al nuevo M10 (ya programada o en curso).
    /// </summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("os/{idOs:long}/validacion")]
    public async Task<IActionResult> Validacion(long idOs, CancellationToken ct = default)
        => Responder(await motor.ObtenerAsync(idOs, IdUsuarioActual, ct));

    /// <summary>Sube o reemplaza el documento de proyecto (multipart: idRequisito, archivo, fechaEmision?, fechaVencimiento?). Re-valida la OS.</summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPost("os/{idOs:long}/doc-proyecto")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public async Task<IActionResult> SubirDocProyecto(long idOs, [FromForm] DocProyectoSsomaForm f, CancellationToken ct = default)
    {
        if (!TryFecha(f.FechaEmision, out var emision) || !TryFecha(f.FechaVencimiento, out var vencimiento))
            return BadRequest(new RespuestaDto<object>(1, "Fecha no válida: usa el formato yyyy-MM-dd."));
        if (f.Archivo is null || f.Archivo.Length == 0)
            return BadRequest(new RespuestaDto<object>(1, "Adjunta el documento."));

        await using var s = f.Archivo.OpenReadStream();
        return Responder(await operacion.SubirDocProyectoAsync(idOs, f.IdRequisito,
            new ExpedientesSsomaCasoDeUso.ArchivoEntrada(s, f.Archivo.FileName, f.Archivo.Length), emision, vencimiento, IdUsuarioActual, ct));
    }

    /// <summary>Ver o descargar un documento de proyecto de la OS (vigente o histórico).</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("os/{idOs:long}/doc-proyecto/{idDoc:long}/archivo")]
    public async Task<IActionResult> ArchivoDocProyecto(long idOs, long idDoc, CancellationToken ct = default)
    {
        var r = await operacion.AbrirDocProyectoAsync(idOs, idDoc, IdUsuarioActual, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null)
        {
            var error = new RespuestaDto<object>(r.IdTipoMensaje, r.Mensaje);
            return r.IdTipoMensaje == 1 ? NotFound(error) : StatusCode(500, error);
        }
        var disposicion = new ContentDispositionHeaderValue("inline");
        disposicion.SetHttpFileName(r.Datos.NombreArchivo);
        Response.Headers[HeaderNames.ContentDisposition] = disposicion.ToString();
        Response.Headers.CacheControl = "private, no-store";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        return File(r.Datos.Contenido, r.Datos.TipoContenido, enableRangeProcessing: true);
    }

    /// <summary>Asigna el usuario SSOMA que gestiona la OS. Body: { idUsuario } (null o 0 = quitar la asignación).</summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPost("os/{idOs:long}/asignar-usuario")]
    public async Task<IActionResult> AsignarUsuario(long idOs, [FromBody] AsignarUsuarioSsomaDto? d, CancellationToken ct = default)
        => Responder(await operacion.AsignarUsuarioAsync(idOs, d, IdUsuarioActual, ct));

    /// <summary>
    /// Flujo 14/12/2026: SSOMA devuelve la OS a Operaciones para reasignar técnicos (un técnico pre-asignado no puede habilitarse).
    /// La OS sale de SSOMA y vuelve al paso 1 de M8 (sub-estado pendiente_preasignacion, con el motivo). No aplica si el cliente
    /// ya aceptó. Body: { motivo } (10 a 500 caracteres).
    /// </summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [RequestSizeLimit(8 * 1024)]
    [HttpPost("os/{idOs:long}/devolver-operaciones")]
    public async Task<IActionResult> DevolverOperaciones(long idOs, [FromBody] DevolverOperacionesSsomaDto? d, CancellationToken ct = default)
        => Responder(await devolverOperaciones.EjecutarAsync(idOs, d, IdUsuarioActual, ct));

    /// <summary>Completa o corrige el tipo de servicio de la OS (órdenes emitidas sin él). Body: { idTipoServicio }. Re-valida la OS.</summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPut("os/{idOs:long}/tipo-servicio")]
    public async Task<IActionResult> AsignarTipoServicio(long idOs, [FromBody] AsignarTipoServicioSsomaDto? d, CancellationToken ct = default)
        => Responder(await operacion.AsignarTipoServicioAsync(idOs, d, IdUsuarioActual, ct));

    // ══════════════════════ HU-68 Excepción ══════════════════════

    /// <summary>Motivos de excepción (catálogo MOTIVO_EXCEPCION_SSOMA): codigo + nombre.</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("catalogo/motivos-excepcion")]
    public async Task<IActionResult> MotivosExcepcion(CancellationToken ct = default)
        => Responder(await flujo.MotivosExcepcionAsync(IdUsuarioActual, ct));

    /// <summary>
    /// Autoriza una excepción (solo desde pendiente_ssoma → habilitada_con_excepcion). Body: { motivo, sustento, requisitosIncumplidos:[{idRequisito,tipo,nombre}] }.
    /// Inmutable. La OS igual debe enviarse y ser aceptada por el cliente.
    /// </summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPost("os/{idOs:long}/excepcion")]
    public async Task<IActionResult> Excepcion(long idOs, [FromBody] AutorizarExcepcionSsomaDto? d, CancellationToken ct = default)
        => Responder(await flujo.AutorizarExcepcionAsync(idOs, d, IdUsuarioActual, ct));

    // ══════════════════════ HU-69 Solicitud a Contabilidad ══════════════════════

    /// <summary>Pide por correo a Contabilidad un documento personal. Body: { tecnicos:[idTecnico], idRequisito, nota?, idOs? }.</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPost("solicitud-contabilidad")]
    public async Task<IActionResult> SolicitarContabilidad([FromBody] SolicitudContabilidadSsomaDto? d, CancellationToken ct = default)
        => Responder(await flujo.SolicitarContabilidadAsync(0, d, IdUsuarioActual, ct));

    /// <summary>Reenvía (recordatorio) una solicitud a Contabilidad.</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPost("solicitud-contabilidad/{id:long}/reenviar")]
    public async Task<IActionResult> ReenviarSolicitudContabilidad(long id, CancellationToken ct = default)
        => id <= 0 ? BadRequest(new RespuestaDto<object>(1, "Solicitud no encontrada."))
                   : Responder(await flujo.SolicitarContabilidadAsync(id, null, IdUsuarioActual, ct));

    // ══════════════════════ HU-73 Envío al cliente ══════════════════════

    /// <summary>
    /// #4488: envía la documentación al cliente por correo (Brevo) con un link de descarga (ZIP, 30 días), sin adjuntos, y deja la OS en
    /// enviada_cliente. Viajan TODOS los documentos vigentes de proyecto y personal (docsAdjuntos se ignora).
    /// Body: { destinatarios:[{idContacto,email,nombre}], docsAdjuntos?, mensaje? }. Si el correo falla, la OS no cambia.
    /// </summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPost("os/{idOs:long}/enviar-cliente")]
    public async Task<IActionResult> EnviarCliente(long idOs, [FromBody] EnviarClienteSsomaDto? d, CancellationToken ct = default)
        => Responder(await flujo.EnviarClienteAsync(idOs, d, UrlPublica, IdUsuarioActual, ct));

    /// <summary>
    /// #4488: conteos reales desduplicados por bloque (empresa, proyecto, personal) para los contadores del modal
    /// "Enviar al cliente". Solo lectura.
    /// </summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpGet("os/{idOs:long}/enviar-cliente/preview")]
    public async Task<IActionResult> PreviewEnviarCliente(long idOs, CancellationToken ct = default)
        => Responder(await flujo.PreviewEnvioClienteAsync(idOs, IdUsuarioActual, ct));

    /// <summary>
    /// #4488: link nuevo (30 días más) para un envío por link; el anterior deja de servir y se reenvía el correo a los mismos destinatarios.
    /// No cuenta como reenvío (no cambia el estado SSOMA).
    /// </summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPost("os/{idOs:long}/envios/{idEnvio:long}/regenerar-enlace")]
    public async Task<IActionResult> RegenerarEnlace(long idOs, long idEnvio, CancellationToken ct = default)
        => Responder(await flujo.RegenerarEnlaceAsync(idOs, idEnvio, UrlPublica, IdUsuarioActual, ct));

    /// <summary>El cliente aceptó: la OS pasa a aceptada_cliente (lista para programar). Body: { fechaAceptacion?, nota? }.</summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPost("os/{idOs:long}/respuesta-cliente/aceptacion")]
    public async Task<IActionResult> Aceptacion(long idOs, [FromBody] AceptacionClienteSsomaDto? d, CancellationToken ct = default)
        => Responder(await flujo.AceptacionAsync(idOs, d, IdUsuarioActual, ct));

    /// <summary>
    /// El cliente observó: marca los documentos observados y la OS vuelve a pendiente_ssoma (se re-evalúa).
    /// Body: { docsObservados:[idDocProyecto], comentario?, fechaObservacion }.
    /// </summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPost("os/{idOs:long}/respuesta-cliente/observacion")]
    public async Task<IActionResult> Observacion(long idOs, [FromBody] ObservacionClienteSsomaDto? d, CancellationToken ct = default)
        => Responder(await flujo.ObservacionAsync(idOs, d, IdUsuarioActual, ct));

    /// <summary>Cancela el envío activo: la OS vuelve a habilitada_ssoma o habilitada_con_excepcion. Body: { motivo }.</summary>
    [RequierePermiso("ssoma_os_gestionar")]
    [HttpPost("os/{idOs:long}/cancelar-envio")]
    public async Task<IActionResult> CancelarEnvio(long idOs, [FromBody] CancelarEnvioSsomaDto? d, CancellationToken ct = default)
        => Responder(await flujo.CancelarEnvioAsync(idOs, d, IdUsuarioActual, ct));

    /// <summary>Historial de envíos al cliente de la OS (todas las rondas) con sus respuestas.</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("os/{idOs:long}/envios")]
    public async Task<IActionResult> Envios(long idOs, CancellationToken ct = default)
        => Responder(await flujo.EnviosAsync(idOs, UrlPublica, IdUsuarioActual, ct));

    // ══════════════════════ HU-70 Vencimientos ══════════════════════

    /// <summary>
    /// Documentos vencidos o por vencer (umbral PARAMETROS_SSOMA) con resumen por criticidad e impacto en OS.
    /// Filtros: origen (tecnico · tw · homologacion), criticidad (vencido · hoy · semana · mes), q.
    /// </summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("vencimientos")]
    public async Task<IActionResult> Vencimientos([FromQuery] string? origen, [FromQuery] string? criticidad, [FromQuery] string? q, CancellationToken ct = default)
        => Responder(await seguimiento.VencimientosAsync(origen, criticidad, q, IdUsuarioActual, ct));

    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("vencimientos/export-csv")]
    public async Task<IActionResult> VencimientosCsv([FromQuery] string? origen, [FromQuery] string? criticidad, [FromQuery] string? q, CancellationToken ct = default)
    {
        var r = await seguimiento.VencimientosCsvAsync(origen, criticidad, q, IdUsuarioActual, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return Responder(r);
        return File(r.Datos, "text/csv; charset=utf-8", $"vencimientos-ssoma-{DateTime.Now:yyyyMMdd}.csv");
    }

    // ══════════════════════ HU-71 Línea de tiempo ══════════════════════

    /// <summary>Línea de tiempo de la OS (más reciente primero). Filtros: tipo (tipo de evento), pagina, tamano (máx. 500).</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("os/{idOs:long}/timeline")]
    public async Task<IActionResult> Timeline(long idOs, [FromQuery] string? tipo, [FromQuery] int pagina = 1, [FromQuery] int tamano = 50,
                                              CancellationToken ct = default)
        => Responder(await seguimiento.TimelineAsync(idOs, tipo, pagina, tamano, IdUsuarioActual, ct));

    /// <summary>PDF de auditoría con toda la línea de tiempo de la OS.</summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("os/{idOs:long}/timeline/export-pdf")]
    public async Task<IActionResult> TimelinePdf(long idOs, CancellationToken ct = default)
    {
        var r = await seguimiento.TimelinePdfAsync(idOs, IdUsuarioActual, ct);
        if (r.IdTipoMensaje != 2) return Responder(r);
        return File(r.Datos.Pdf, "application/pdf", r.Datos.Nombre);
    }

    private static bool TryFecha(string? v, out DateOnly? fecha)
    {
        fecha = null;
        if (string.IsNullOrWhiteSpace(v)) return true;
        if (!DateOnly.TryParseExact(v.Trim()[..Math.Min(v.Trim().Length, 10)], "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d))
            return false;
        fecha = d;
        return true;
    }
}
