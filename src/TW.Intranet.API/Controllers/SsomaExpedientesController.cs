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
/// M10 SSOMA (refactor 01/12/2026) — HU-50 Expediente del Técnico y HU-66 Expediente TW (dueño SSOMA).
/// Ver: ssoma_expediente_ver. Subir y renovar: ssoma_expediente_gestionar. Cada SP vuelve a validar el permiso.
/// Estados calculados al leer: vigente · por_vencer · vencido · faltante (técnico) / no_cargado (TW).
/// </summary>
[ApiController]
[Route("api/ssoma")]
[Authorize]
public class SsomaExpedientesController(ExpedientesSsomaCasoDeUso expedientes) : ControllerBase
{
    private const long LimiteSubida = ExpedientesSsomaCasoDeUso.TamanoMaximoBytes + 1024 * 1024;

    /// <summary>Formulario multipart para subir un documento. Fechas en formato yyyy-MM-dd.</summary>
    public class SubirDocSsomaForm
    {
        public long       IdRequisito      { get; set; }
        public IFormFile? Archivo          { get; set; }
        public string?    FechaEmision     { get; set; }
        public string?    FechaVencimiento { get; set; }
        /// <summary>Motivo de la renovación (opcional).</summary>
        public string?    Motivo           { get; set; }
    }

    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r) => r.IdTipoMensaje switch
    {
        2 => Ok(r),
        1 when ReglasSsoma.EsConflicto(r.Mensaje) => Conflict(new RespuestaDto<T>(1, ReglasSsoma.QuitarPrefijo(r.Mensaje))),
        1 => BadRequest(r),
        _ => StatusCode(500, r),
    };

    // ══════════════════════ HU-50 Expediente del Técnico ══════════════════════

    /// <summary>Técnicos con el conteo de documentos (requeridos, vigentes, por vencer, vencidos, faltantes) y estadoGlobal (completo · por_vencer · incompleto).</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tecnicos")]
    public async Task<IActionResult> ListarTecnicos([FromQuery] string? estado, [FromQuery] string? q, CancellationToken ct = default)
        => Responder(await expedientes.ListarTecnicosAsync(estado, q, IdUsuarioActual, ct));

    /// <summary>Perfil + documentos (las 2 pestañas salen de areaResponsable: ssoma · contabilidad) + habilitadoPara (cliente × servicio).</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tecnicos/{idTecnico:long}")]
    public async Task<IActionResult> ObtenerTecnico(long idTecnico, CancellationToken ct = default)
        => Responder(await expedientes.ObtenerTecnicoAsync(idTecnico, IdUsuarioActual, ct));

    /// <summary>Historial unificado del expediente (doc_subido · doc_reemplazado · solicitud_contabilidad · doc_vencido), del más reciente al más antiguo.</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tecnicos/{idTecnico:long}/historial")]
    public async Task<IActionResult> HistorialTecnico(long idTecnico, CancellationToken ct = default)
        => Responder(await expedientes.HistorialTecnicoAsync(idTecnico, IdUsuarioActual, ct));

    /// <summary>Sube o renueva un documento del técnico (multipart: idRequisito, archivo, fechaEmision?, fechaVencimiento?, motivo?). PDF, imagen u Office, hasta 20 MB.</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPost("tecnicos/{idTecnico:long}/docs")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public Task<IActionResult> SubirDocTecnico(long idTecnico, [FromForm] SubirDocSsomaForm f, CancellationToken ct = default)
        => SubirAsync("tecnico", idTecnico, f, ct);

    /// <summary>Versiones del documento, de la más reciente a la más antigua.</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tecnicos/{idTecnico:long}/docs/{idDoc:long}/historial")]
    public async Task<IActionResult> HistorialDocTecnico(long idTecnico, long idDoc, CancellationToken ct = default)
        => Responder(await expedientes.HistorialDocAsync("tecnico", idTecnico, idDoc, IdUsuarioActual, ct));

    /// <summary>Ver o descargar el archivo (versión vigente o la indicada en idVersion).</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tecnicos/{idTecnico:long}/docs/{idDoc:long}/archivo")]
    public async Task<IActionResult> ArchivoDocTecnico(long idTecnico, long idDoc, [FromQuery] long? idVersion, CancellationToken ct = default)
        => Archivo(await expedientes.AbrirArchivoAsync("tecnico", idTecnico, idDoc, idVersion, IdUsuarioActual, ct));

    /// <summary>Celdas de la matriz (cliente × servicio) para las que el técnico cumple todos los requisitos personales.</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tecnicos/{idTecnico:long}/clientes-habilitados")]
    public async Task<IActionResult> ClientesHabilitados(long idTecnico, CancellationToken ct = default)
        => Responder(await expedientes.ClientesHabilitadosAsync(idTecnico, IdUsuarioActual, ct));

    // ══════════════════════ HU-66 Expediente TW ══════════════════════

    /// <summary>Un registro por requisito de tipo empresa, con el documento vigente (idDoc null = no_cargado) y nClientes que lo exigen.</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tw/docs")]
    public async Task<IActionResult> ListarDocsTw(CancellationToken ct = default)
        => Responder(await expedientes.ListarDocsTwAsync(IdUsuarioActual, ct));

    /// <summary>Sube o renueva un documento TW (multipart: idRequisito, archivo, fechaEmision?, fechaVencimiento?, motivo?).</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPost("tw/docs")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public Task<IActionResult> SubirDocTw([FromForm] SubirDocSsomaForm f, CancellationToken ct = default)
        => SubirAsync("tw", null, f, ct);

    /// <summary>Clientes y servicios que exigen el documento y cuántas OS activas se bloquearían si vence.</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tw/docs/{idDoc:long}/impacto")]
    public async Task<IActionResult> ImpactoDocTw(long idDoc, CancellationToken ct = default)
        => Responder(await expedientes.ImpactoDocTwAsync(idDoc, IdUsuarioActual, ct));

    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tw/docs/{idDoc:long}/historial")]
    public async Task<IActionResult> HistorialDocTw(long idDoc, CancellationToken ct = default)
        => Responder(await expedientes.HistorialDocAsync("tw", null, idDoc, IdUsuarioActual, ct));

    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("tw/docs/{idDoc:long}/archivo")]
    public async Task<IActionResult> ArchivoDocTw(long idDoc, [FromQuery] long? idVersion, CancellationToken ct = default)
        => Archivo(await expedientes.AbrirArchivoAsync("tw", null, idDoc, idVersion, IdUsuarioActual, ct));

    // ══════════════════════ HU-67 Homologaciones ══════════════════════

    /// <summary>Formulario multipart de homologación. Al registrar: idCliente + idTipoServicio. Fechas yyyy-MM-dd, ambas obligatorias.</summary>
    public class HomologacionSsomaForm
    {
        public long       IdCliente        { get; set; }
        public long       IdTipoServicio   { get; set; }
        public IFormFile? Archivo          { get; set; }
        public string?    FechaEmision     { get; set; }
        public string?    FechaVencimiento { get; set; }
        public string?    Nota             { get; set; }
    }

    /// <summary>Homologaciones. Filtros: estado (vigente · por_vencer · vencida), idCliente.</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("homologaciones")]
    public async Task<IActionResult> ListarHomologaciones([FromQuery] string? estado, [FromQuery] long? idCliente, CancellationToken ct = default)
        => Responder(await expedientes.ListarHomologacionesAsync(estado, idCliente, IdUsuarioActual, ct));

    /// <summary>Registra una homologación (multipart: idCliente, idTipoServicio, archivo, fechaEmision, fechaVencimiento, nota?). 409 si ya existe para ese cliente + servicio.</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPost("homologaciones")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public Task<IActionResult> RegistrarHomologacion([FromForm] HomologacionSsomaForm f, CancellationToken ct = default)
        => GuardarHomologacionAsync(0, f, ct);

    /// <summary>Renueva la homologación: versión nueva, documento obligatorio (multipart: archivo, fechaEmision, fechaVencimiento, nota?).</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPost("homologaciones/{id:long}/renovar")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public Task<IActionResult> RenovarHomologacion(long id, [FromForm] HomologacionSsomaForm f, CancellationToken ct = default)
        => id <= 0 ? Task.FromResult<IActionResult>(BadRequest(new RespuestaDto<object>(1, "Homologación no encontrada.")))
                   : GuardarHomologacionAsync(id, f, ct);

    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("homologaciones/{id:long}/historial")]
    public async Task<IActionResult> HistorialHomologacion(long id, CancellationToken ct = default)
        => Responder(await expedientes.HistorialHomologacionAsync(id, IdUsuarioActual, ct));

    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("homologaciones/{id:long}/archivo")]
    public async Task<IActionResult> ArchivoHomologacion(long id, [FromQuery] long? idVersion, CancellationToken ct = default)
        => Archivo(await expedientes.AbrirArchivoHomologacionAsync(id, idVersion, IdUsuarioActual, ct));

    private async Task<IActionResult> GuardarHomologacionAsync(long idHomologacion, HomologacionSsomaForm f, CancellationToken ct)
    {
        if (!TryFecha(f.FechaEmision, out var emision) || !TryFecha(f.FechaVencimiento, out var vencimiento))
            return BadRequest(new RespuestaDto<object>(1, "Fecha no válida: usa el formato yyyy-MM-dd."));
        if (f.Archivo is null || f.Archivo.Length == 0)
            return BadRequest(new RespuestaDto<object>(1, "Adjunta el documento."));

        await using var s = f.Archivo.OpenReadStream();
        return Responder(await expedientes.GuardarHomologacionAsync(idHomologacion, f.IdCliente, f.IdTipoServicio,
            new ExpedientesSsomaCasoDeUso.ArchivoEntrada(s, f.Archivo.FileName, f.Archivo.Length), emision, vencimiento, f.Nota, IdUsuarioActual, ct));
    }

    // ══════════════════════ Auxiliares ══════════════════════

    private async Task<IActionResult> SubirAsync(string origen, long? idTecnico, SubirDocSsomaForm f, CancellationToken ct)
    {
        if (!TryFecha(f.FechaEmision, out var emision) || !TryFecha(f.FechaVencimiento, out var vencimiento))
            return BadRequest(new RespuestaDto<object>(1, "Fecha no válida: usa el formato yyyy-MM-dd."));
        if (f.Archivo is null || f.Archivo.Length == 0)
            return BadRequest(new RespuestaDto<object>(1, "Adjunta el documento."));

        await using var s = f.Archivo.OpenReadStream();
        var r = await expedientes.SubirDocAsync(origen, idTecnico, f.IdRequisito,
                                                new ExpedientesSsomaCasoDeUso.ArchivoEntrada(s, f.Archivo.FileName, f.Archivo.Length),
                                                emision, vencimiento, f.Motivo, IdUsuarioActual, ct);
        return Responder(r);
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

    private IActionResult Archivo(RespuestaDto<ArchivoDescargaDto> r)
    {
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
}
