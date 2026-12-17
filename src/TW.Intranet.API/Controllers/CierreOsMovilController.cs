using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>App Mobile — Cierre de una OS / OM con objetivos sin terminar: el técnico lo pide y Jefatura lo aprueba.</summary>
[ApiController]
[Authorize]
[Route("api/movil/servicios/{idOs:long}/cierre-anticipado")]
public class CierreOsMovilController(CierreOsMovilCasoDeUso cierre, ILogger<CierreOsMovilController> logger) : ControladorAppMovil(logger)
{
    [HttpGet]
    public async Task<IActionResult> Obtener(long idOs, CancellationToken ct)
        => Responder(await cierre.ObtenerAsync(IdUsuarioActual, idOs, ct));

    /// <summary>Envía la solicitud a Jefatura: { motivo }. No cierra la orden.</summary>
    [HttpPost]
    [RequestSizeLimit(4 * 1024)]
    public async Task<IActionResult> Solicitar(long idOs, [FromBody] PeticionCierreOsMovilDto? d, CancellationToken ct)
        => Responder(await cierre.SolicitarAsync(IdUsuarioActual, idOs, d, ct));
}
