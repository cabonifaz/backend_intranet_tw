using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// Servicio Técnico › Revisión de Informes (Sprint 5, HU-56 a HU-59). El Supervisor / Jefe de Servicio Técnico revisa los
/// informes que generan sus técnicos desde la app móvil y los marca como revisados.
/// Cambio del 23/11/2026: la precotización y las fotos nuevas van en el Informe Complementario (InformeComplementarioController).
/// #4522 (18/12/2026): el supervisor vuelve a poder editar el informe original (PUT {idInforme}), con versión 1 del técnico y versión 2 suya.
/// Permisos: rt_bandeja (ver), rt_editar (editar el original y el complementario), rt_revisar (cerrar).
/// Cada SP vuelve a validar el permiso, el alcance (informes de los técnicos de su área) y el estado.
/// </summary>
[ApiController]
[Route("api/servicio-tecnico/informes")]
[Authorize]
public class RevisionTecnicaController(
    ObtenerBandejaInformesCasoDeUso       bandeja,
    ExportarBandejaInformesCasoDeUso      exportar,
    ObtenerDetalleInformeCasoDeUso        detalle,
    GuardarInformeTecnicoCasoDeUso        guardar,
    PrevisualizarEnsayosInformeCasoDeUso  previsualizarEnsayos,
    ObtenerVersionesInformeCasoDeUso      versiones,
    PrepararRevisionInformeCasoDeUso      prepararRevision,
    RegistrarRevisionInformeCasoDeUso     registrarRevision,
    ObtenerHistorialInformeCasoDeUso      historial,
    ObtenerArchivoFotoInformeCasoDeUso    archivoFoto,
    ObtenerViaticosInformeCasoDeUso       viaticos,
    RevisarGastoInformeCasoDeUso          revisarGasto,
    ObtenerComprobanteGastoInformeCasoDeUso comprobanteGasto,
    ObtenerObservacionesSeguimientoInformeCasoDeUso observacionesSeguimiento,
    GenerarPdfInformeTecnicoCasoDeUso     pdfInforme,
    ILogger<RevisionTecnicaController>    logger) : ControllerBase
{
    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    /// <summary>2 → 200, 1 → 400. Un error del sistema (3) no expone el detalle de la base de datos: va al log.</summary>
    private IActionResult Responder<T>(RespuestaDto<T> r)
    {
        if (r.IdTipoMensaje == 3)
        {
            logger.LogError("Revisión técnica: error en {Ruta} (usuario {IdUsuario}): {Detalle}", Request.Path.Value, IdUsuarioActual, r.Mensaje);
            return StatusCode(500, new RespuestaDto<T>(3, "No se pudo completar la operación. Inténtalo de nuevo."));
        }
        return r.IdTipoMensaje == 2 ? Ok(r) : BadRequest(r);
    }

    /// <summary>HU-56 Bandeja: tarjetas, filas y opciones de filtro. Query: grupo, busqueda, idTecnico, idCliente, conObservaciones,
    /// slaVencido, fechaDesde, fechaHasta, pagina, porPagina.</summary>
    [RequierePermiso("rt_bandeja")]
    [HttpGet]
    public async Task<IActionResult> Bandeja([FromQuery] FiltrosBandejaInformesDto filtros, CancellationToken ct = default)
        => Responder(await bandeja.EjecutarAsync(filtros, IdUsuarioActual, ct));

    /// <summary>HU-56 "Exportar": CSV con los mismos filtros (sin paginar).</summary>
    [RequierePermiso("rt_bandeja")]
    [HttpGet("exportar")]
    public async Task<IActionResult> Exportar([FromQuery] FiltrosBandejaInformesDto filtros, CancellationToken ct = default)
    {
        var r = await exportar.EjecutarAsync(filtros, IdUsuarioActual, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return Responder(r);
        return File(r.Datos.Contenido, r.Datos.TipoContenido, r.Datos.NombreArchivo);
    }

    /// <summary>HU-57 Detalle: resumen, procedimiento, ensayos, observaciones, recomendaciones, fotos, precotización, historial
    /// reciente, acciones permitidas e informe complementario (idInformeComplementario, tieneComplementario).</summary>
    [RequierePermiso("rt_bandeja")]
    [HttpGet("{idInforme:long}")]
    public async Task<IActionResult> Detalle(long idInforme, CancellationToken ct = default)
        => Responder(await detalle.EjecutarAsync(idInforme, IdUsuarioActual, ct));

    /// <summary>PDF del informe técnico (lo que registró el técnico desde la app), generado en el momento. Lo descargan el supervisor y
    /// Comercial (precot_ver, si la precotización del informe o de su complementario está en su alcance). Requiere el token.</summary>
    [RequierePermiso("rt_bandeja", "precot_ver")]
    [HttpGet("{idInforme:long}/pdf")]
    public async Task<IActionResult> Pdf(long idInforme, CancellationToken ct = default)
    {
        var r = await pdfInforme.EjecutarAsync(idInforme, IdUsuarioActual, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return Responder(r);
        Response.Headers.CacheControl = "private, no-store";
        return File(r.Datos.Contenido, r.Datos.TipoContenido, r.Datos.NombreArchivo);
    }

    /// <summary>
    /// #4522 (observación del cliente 18/12/2026, revierte en parte la regla del 23/11): el Supervisor / Jefe de Servicio Técnico (rt_editar) edita
    /// el informe original. Body = GuardarInformeTecnicoDto (cada sección opcional: null no cambia; una lista enviada es la lista completa).
    /// La primera edición con cambios guarda la versión 1 (lo que dejó el técnico, inmutable) y todas crean o sobrescriben la versión 2.
    /// Solo en pendiente_revision, en_revision u observado. El informe complementario sigue igual y parte de la versión vigente.
    /// </summary>
    [RequierePermiso("rt_editar")]
    [RequestSizeLimit(512 * 1024)]
    [HttpPut("{idInforme:long}")]
    public async Task<IActionResult> Guardar(long idInforme, [FromBody] GuardarInformeTecnicoDto? datos, CancellationToken ct = default)
        => Responder(await guardar.EjecutarAsync(idInforme, datos, IdUsuarioActual, ct));

    /// <summary>
    /// #4522 Previsualiza ensayos del Supervisor al editar: recalcula Error (I − L), EMP y Conformidad fila por fila,
    /// más resultadoGlobal y errorMaximo del informe, sin persistir. El front lo llama con debounce al cambiar L o I.
    /// </summary>
    [RequierePermiso("rt_editar")]
    [RequestSizeLimit(64 * 1024)]
    [HttpPost("{idInforme:long}/ensayos/previsualizar")]
    public async Task<IActionResult> PrevisualizarEnsayos(long idInforme, [FromBody] PrevisualizarEnsayosInformeDto? datos, CancellationToken ct = default)
        => Responder(await previsualizarEnsayos.EjecutarAsync(idInforme, datos, IdUsuarioActual, ct));

    /// <summary>#4522 Versiones del informe original: resumen (versionActual, tieneV1, tieneV2, editadoPor…, puedeEditarOriginal) y, con
    /// ?version=1 (técnico) o ?version=2 (supervisor), la foto de esa versión en version.datos.</summary>
    [RequierePermiso("rt_bandeja", "precot_ver")]
    [HttpGet("{idInforme:long}/versiones")]
    public async Task<IActionResult> Versiones(long idInforme, [FromQuery] int? version, CancellationToken ct = default)
        => Responder(await versiones.EjecutarAsync(idInforme, version, IdUsuarioActual, ct));

    /// <summary>Bloqueado (23/11/2026): la precotización se registra en el Informe Complementario (PUT complementarios/{id}). Responde 403.</summary>
    [RequierePermiso("rt_editar")]
    [HttpPut("{idInforme:long}/precotizacion")]
    public IActionResult GuardarPrecotizacion(long idInforme)
        => StatusCode(StatusCodes.Status403Forbidden,
                      new RespuestaDto<object>(1, "La precotización se registra en el informe complementario."));

    /// <summary>HU-59 Modal "Registrar Revisión": checklist de cumplimiento e impacto tras el cierre.</summary>
    [RequierePermiso("rt_revisar")]
    [HttpGet("{idInforme:long}/revision")]
    public async Task<IActionResult> PrepararRevision(long idInforme, CancellationToken ct = default)
        => Responder(await prepararRevision.EjecutarAsync(idInforme, IdUsuarioActual, ct));

    /// <summary>HU-59 "Confirmar Revisión": el informe queda revisado e inmutable. Body: { nota }.</summary>
    [RequierePermiso("rt_revisar")]
    [HttpPost("{idInforme:long}/revision")]
    public async Task<IActionResult> RegistrarRevision(long idInforme, [FromBody] RegistrarRevisionInformeDto? datos, CancellationToken ct = default)
        => Responder(await registrarRevision.EjecutarAsync(idInforme, datos, IdUsuarioActual, ct));

    /// <summary>HU-57 Pestaña Fotos: el archivo de una foto del informe (JPEG, o MP4 / con ?cuadro=true su miniatura). Requiere el token en la cabecera Authorization:
    /// el front debe pedirlo con fetch y mostrarlo con URL.createObjectURL (un &lt;img src&gt; directo no envía el token).</summary>
    [RequierePermiso("rt_bandeja")]
    [HttpGet("{idInforme:long}/fotos/{idEvidencia:long}/archivo")]
    public async Task<IActionResult> ArchivoFoto(long idInforme, long idEvidencia, [FromQuery] bool cuadro, CancellationToken ct = default)
    {
        var (contenido, tipo, mensaje) = await archivoFoto.EjecutarAsync(idInforme, idEvidencia, cuadro, IdUsuarioActual, ct);
        return contenido is null ? NotFound(new RespuestaDto<object>(1, mensaje ?? "Foto no encontrada.")) : File(contenido, tipo!, enableRangeProcessing: true);
    }

    /// <summary>HU-57 Viáticos de la OS del informe: asignado, rendido, gastos y cierre de la rendición. Siempre solo lectura.</summary>
    [RequierePermiso("rt_bandeja")]
    [HttpGet("{idInforme:long}/viaticos")]
    public async Task<IActionResult> Viaticos(long idInforme, CancellationToken ct = default)
        => Responder(await viaticos.EjecutarAsync(IdUsuarioActual, idInforme, ct));

    /// <summary>
    /// Aprobar, observar o rechazar un gasto rendido de la OS del informe, desde la pestaña Viáticos y Gastos. Solo el Jefe de Operaciones; el SP vuelve a exigir
    /// rt_bandeja y que el gasto sea de esa OS.
    /// </summary>
    [RequierePermiso("prog_aprobar_reprogramacion")]
    [RequestSizeLimit(4 * 1024)]
    [HttpPost("{idInforme:long}/viaticos/gastos/{idGasto:long}/revision")]
    public async Task<IActionResult> RevisarGasto(long idInforme, long idGasto, [FromBody] RevisarGastoDto? dto, CancellationToken ct = default)
        => Responder(await revisarGasto.EjecutarAsync(IdUsuarioActual, idInforme, idGasto, dto, ct));

    /// <summary>Comprobante n (1 a 5) de un gasto de la OS del informe: imagen o PDF. El front lo pide con el token y lo muestra como blob.</summary>
    [RequierePermiso("rt_bandeja")]
    [HttpGet("{idInforme:long}/viaticos/gastos/{idGasto:long}/comprobante/{n:int}")]
    public async Task<IActionResult> ComprobanteGasto(long idInforme, long idGasto, int n, CancellationToken ct = default)
    {
        var r = await comprobanteGasto.EjecutarAsync(IdUsuarioActual, idInforme, idGasto, n, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null)
            return Responder(r);
        Response.Headers.CacheControl = "private, no-store";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        Response.Headers["Content-Security-Policy"] = "default-src 'none'";
        return File(r.Datos.Contenido, r.Datos.TipoContenido);
    }

    /// <summary>Observaciones que se registraron durante el servicio en el Seguimiento Operativo (notas del Asistente, observaciones del equipo). Solo lectura.</summary>
    [RequierePermiso("rt_bandeja")]
    [HttpGet("{idInforme:long}/observaciones-seguimiento")]
    public async Task<IActionResult> ObservacionesSeguimiento(long idInforme, CancellationToken ct = default)
        => Responder(await observacionesSeguimiento.EjecutarAsync(idInforme, IdUsuarioActual, ct));

    /// <summary>HU-59 Pestaña Historial. Query: categoria (todos · edicion · precotizacion · revision · sistema).</summary>
    [RequierePermiso("rt_bandeja", "precot_ver")]
    [HttpGet("{idInforme:long}/historial")]
    public async Task<IActionResult> Historial(long idInforme, [FromQuery] string? categoria, CancellationToken ct = default)
        => Responder(await historial.EjecutarAsync(idInforme, categoria, IdUsuarioActual, ct));
}
