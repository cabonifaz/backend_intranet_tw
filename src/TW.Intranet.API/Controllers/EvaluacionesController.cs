using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// M18 Evaluaciones de Servicio Técnico (HU-102 a HU-104). La ficha ya programa (fecha + técnicos): no pasa por Mód 8.
/// Ver: evaluacion_bandeja. Registrar, editar, emitir, reprogramar y anular: evaluacion_gestionar.
/// La parte de la app móvil (mostrarla al técnico y pasarla a en ejecución / finalizada) es de la app.
/// </summary>
[ApiController]
[Route("api/evaluaciones")]
[Authorize]
public class EvaluacionesController(
    ObtenerTecnicosEvaluacionCasoDeUso tecnicos,
    ObtenerEquiposClienteEvaluacionCasoDeUso equiposCliente,
    ObtenerRqsElegiblesEvaluacionCasoDeUso rqsElegibles,
    ObtenerMotivosAnulacionEvaluacionCasoDeUso motivosAnulacion,
    GuardarEvaluacionCasoDeUso guardar,
    ObtenerBandejaEvaluacionesCasoDeUso bandeja,
    ObtenerDetalleEvaluacionCasoDeUso detalle,
    ReprogramarEvaluacionCasoDeUso reprogramar,
    AnularEvaluacionCasoDeUso anular,
    ObtenerInformeEvaluacionPdfMovilCasoDeUso informePdf) : ControllerBase
{
    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r) => r.IdTipoMensaje switch
    {
        2 => Ok(r),
        1 => BadRequest(r),
        _ => StatusCode(500, r),
    };

    // ══════════════════════ Catálogos de la ficha ══════════════════════

    /// <summary>Técnicos activos de Servicio Técnico (responsable y apoyo; también filtro de la bandeja).</summary>
    [RequierePermiso("evaluacion_gestionar", "evaluacion_bandeja")]
    [HttpGet("tecnicos-disponibles")]
    public async Task<IActionResult> Tecnicos(CancellationToken ct = default)
        => Responder(await tecnicos.EjecutarAsync(IdUsuarioActual, ct));

    /// <summary>Equipos activos del cliente. ?idSede=&amp;q=&amp;idEvaluacion= (al editar, para no marcar como ocupados los propios).</summary>
    [RequierePermiso("evaluacion_gestionar")]
    [HttpGet("clientes/{idCliente:long}/equipos")]
    public async Task<IActionResult> EquiposCliente(long idCliente, [FromQuery] long? idSede, [FromQuery] string? q, [FromQuery] long? idEvaluacion,
                                                    CancellationToken ct = default)
        => Responder(await equiposCliente.EjecutarAsync(idCliente, idSede, q, idEvaluacion, IdUsuarioActual, ct));

    /// <summary>RQ derivados a Servicio Técnico, activos y sin evaluación activa, con las sedes del cliente. ?q=</summary>
    [RequierePermiso("evaluacion_gestionar")]
    [HttpGet("rqs-elegibles")]
    public async Task<IActionResult> RqsElegibles([FromQuery] string? q, CancellationToken ct = default)
        => Responder(await rqsElegibles.EjecutarAsync(q, IdUsuarioActual, ct));

    /// <summary>Motivos tipificados de anulación.</summary>
    [RequierePermiso("evaluacion_gestionar")]
    [HttpGet("motivos-anulacion")]
    public async Task<IActionResult> MotivosAnulacion(CancellationToken ct = default)
        => Responder(await motivosAnulacion.EjecutarAsync(IdUsuarioActual, ct));

    // ══════════════════════ HU-102 Registrar / emitir ══════════════════════

    /// <summary>Registra la evaluación. emitir = true la deja programada (equipos, responsable y fecha obligatorios); false = borrador.</summary>
    [RequierePermiso("evaluacion_gestionar")]
    [RequestSizeLimit(64 * 1024)]
    [HttpPost]
    public async Task<IActionResult> Registrar([FromBody] GuardarEvaluacionDto? d, CancellationToken ct = default)
        => Responder(await guardar.EjecutarAsync(0, d, IdUsuarioActual, ct));

    /// <summary>Edita un borrador o una evaluación programada (mientras el técnico no la inicie). Mismo body que el POST.</summary>
    [RequierePermiso("evaluacion_gestionar")]
    [RequestSizeLimit(64 * 1024)]
    [HttpPut("{idEvaluacion:long}")]
    public async Task<IActionResult> Editar(long idEvaluacion, [FromBody] GuardarEvaluacionDto? d, CancellationToken ct = default)
        => idEvaluacion <= 0
            ? BadRequest(new RespuestaDto<object>(1, "La evaluación no es válida."))
            : Responder(await guardar.EjecutarAsync(idEvaluacion, d, IdUsuarioActual, ct));

    // ══════════════════════ HU-103 Bandeja ══════════════════════

    /// <summary>
    /// KPIs + filas. ?estado=todos|borrador|programada|en_ejecucion|finalizada|anulada&amp;idTecnico= (responsable o apoyo)
    /// &amp;recojo=true|false&amp;q=&amp;desde=yyyy-MM-dd&amp;hasta=yyyy-MM-dd&amp;pagina=1&amp;porPagina=20
    /// </summary>
    [RequierePermiso("evaluacion_bandeja", "evaluacion_gestionar")]
    [HttpGet("bandeja")]
    public async Task<IActionResult> Bandeja([FromQuery] string? estado, [FromQuery] long? idTecnico, [FromQuery] bool? recojo, [FromQuery] string? q,
                                             [FromQuery] DateOnly? desde, [FromQuery] DateOnly? hasta, [FromQuery] int pagina = 1,
                                             [FromQuery] int porPagina = 20, CancellationToken ct = default)
        => Responder(await bandeja.EjecutarAsync(new FiltrosBandejaEvaluacionesDto(estado, idTecnico, recojo, q, desde, hasta, pagina, porPagina),
                                                 IdUsuarioActual, ct));

    // ══════════════════════ HU-104 Detalle y acciones ══════════════════════

    /// <summary>Resumen, RQ origen, equipos, programación, informe, documentos, historial y acciones permitidas.</summary>
    [RequierePermiso("evaluacion_bandeja", "evaluacion_gestionar")]
    [HttpGet("{idEvaluacion:long}")]
    public async Task<IActionResult> Detalle(long idEvaluacion, CancellationToken ct = default)
        => Responder(await detalle.EjecutarAsync(idEvaluacion, IdUsuarioActual, ct));

    /// <summary>PDF del Informe de Evaluación de un equipo (solo si el técnico ya lo generó en la app; si no, 400 con el motivo). Se regenera siempre desde lo guardado.</summary>
    [RequierePermiso("evaluacion_bandeja", "evaluacion_gestionar")]
    [HttpGet("{idEvaluacion:long}/equipos/{idEquipo:long}/informe-pdf")]
    public async Task<IActionResult> InformePdf(long idEvaluacion, long idEquipo, CancellationToken ct = default)
    {
        var r = await informePdf.EjecutarIntranetAsync(IdUsuarioActual, idEvaluacion, idEquipo, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return Responder(new RespuestaDto<object>(r.IdTipoMensaje, r.Mensaje));
        return File(r.Datos.Contenido, "application/pdf", $"informe-evaluacion-{r.Datos.Numero}.pdf");
    }

    /// <summary>Cambia fecha y/o técnicos de una evaluación programada. Body: { fechaEvaluacion, idsTecnicos, motivo? }.</summary>
    [RequierePermiso("evaluacion_gestionar")]
    [RequestSizeLimit(16 * 1024)]
    [HttpPost("{idEvaluacion:long}/reprogramar")]
    public async Task<IActionResult> Reprogramar(long idEvaluacion, [FromBody] ReprogramarEvaluacionDto? d, CancellationToken ct = default)
        => Responder(await reprogramar.EjecutarAsync(idEvaluacion, d, IdUsuarioActual, ct));

    /// <summary>Anula una evaluación en borrador o programada. Body: { idMotivoAnulacion, comentario (20 a 500) }.</summary>
    [RequierePermiso("evaluacion_gestionar")]
    [RequestSizeLimit(16 * 1024)]
    [HttpPost("{idEvaluacion:long}/anular")]
    public async Task<IActionResult> Anular(long idEvaluacion, [FromBody] AnularEvaluacionDto? d, CancellationToken ct = default)
        => Responder(await anular.EjecutarAsync(idEvaluacion, d, IdUsuarioActual, ct));
}
