using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>App Mobile — Reprogramación de los objetivos pendientes de la visita, en la misma OS / OM: el técnico la propone y Jefatura la aprueba.</summary>
[ApiController]
[Authorize]
[Route("api/movil/servicios/{idOs:long}/reprogramacion")]
public class ReprogramacionOsMovilController(ReprogramacionOsMovilCasoDeUso reprogramacion, ILogger<ReprogramacionOsMovilController> logger) : ControladorAppMovil(logger)
{
    [HttpGet]
    public async Task<IActionResult> Obtener(long idOs, CancellationToken ct)
        => Responder(await reprogramacion.ObtenerAsync(IdUsuarioActual, idOs, ct));

    /// <summary>Envía la propuesta a Jefatura: { fecha, horaInicio, horaFin, motivo }. No mueve nada hasta que la aprueben.</summary>
    [HttpPost]
    [RequestSizeLimit(4 * 1024)]
    public async Task<IActionResult> Solicitar(long idOs, [FromBody] PeticionReprogramacionOsMovilDto? d, CancellationToken ct)
        => Responder(await reprogramacion.SolicitarAsync(IdUsuarioActual, idOs, d, ct));
}
