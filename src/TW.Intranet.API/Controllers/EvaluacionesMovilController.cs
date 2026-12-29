using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// App Mobile M18 — Evaluaciones de Servicio Técnico del técnico (responsable o apoyo). La intranet las programa con fecha y técnico: no pasan por
/// Programación ni crean OS. La app las muestra junto a los servicios y las mueve con iniciar / finalizar (también sin señal: la app las reenvía en orden).
/// </summary>
[ApiController]
[Authorize]
[Route("api/movil/evaluaciones")]
public class EvaluacionesMovilController(
    ObtenerEvaluacionesMovilCasoDeUso       obtener,
    CambiarEstadoEvaluacionMovilCasoDeUso   cambiarEstado,
    ILogger<EvaluacionesMovilController>    logger) : ControladorAppMovil(logger)
{
    /// <summary>Evaluaciones programadas o en ejecución del técnico del token.</summary>
    [HttpGet]
    public async Task<IActionResult> Obtener(CancellationToken ct)
        => Responder(await obtener.EjecutarAsync(IdUsuarioActual, ct));

    /// <summary>Inicia la evaluación (programada → en ejecución). Repetir la acción responde éxito sin duplicar nada.</summary>
    [HttpPost("{idEvaluacion:long}/iniciar")]
    [RequestSizeLimit(2 * 1024)]
    public async Task<IActionResult> Iniciar(long idEvaluacion, [FromBody] PeticionEstadoEvaluacionMovilDto? d, CancellationToken ct)
        => Responder(await cambiarEstado.EjecutarAsync(IdUsuarioActual, idEvaluacion, "iniciar", d, ct));

    /// <summary>Finaliza la evaluación (en ejecución → finalizada) con una observación opcional; libera los equipos.</summary>
    [HttpPost("{idEvaluacion:long}/finalizar")]
    [RequestSizeLimit(4 * 1024)]
    public async Task<IActionResult> Finalizar(long idEvaluacion, [FromBody] PeticionEstadoEvaluacionMovilDto? d, CancellationToken ct)
        => Responder(await cambiarEstado.EjecutarAsync(IdUsuarioActual, idEvaluacion, "finalizar", d, ct));
}
