using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// App Mobile — Lectura con IA de la foto del informe a mano (formato de campo): propone los valores de Variables ambientales y Ensayos y calibración.
/// Nada se guarda en esas etapas desde aquí: el técnico revisa y guarda con sus endpoints de siempre.
/// </summary>
[ApiController]
[Authorize]
[Route("api/movil/servicios/{idOs:long}/equipos/{idOsEquipo:long}/informe-fisico/lectura")]
public class InformeFisicoMovilController(
    LeerInformeFisicoMovilCasoDeUso           leer,
    ObtenerLecturaInformeFisicoMovilCasoDeUso obtener,
    ILogger<InformeFisicoMovilController>     logger) : ControladorAppMovil(logger)
{
    /// <summary>La última lectura del informe a mano del equipo (null si aún no se leyó). Solo lectura.</summary>
    [HttpGet]
    public async Task<IActionResult> Obtener(long idOs, long idOsEquipo, CancellationToken ct)
        => Responder(await obtener.EjecutarAsync(IdUsuarioActual, idOs, idOsEquipo, ct));

    /// <summary>Lee con IA las hojas vigentes del informe a mano (hasta 4) y devuelve los valores propuestos. Límite: 5 lecturas por equipo cada 10 minutos.</summary>
    [HttpPost]
    [RequestSizeLimit(1024)]
    public async Task<IActionResult> Leer(long idOs, long idOsEquipo, CancellationToken ct)
        => Responder(await leer.EjecutarAsync(IdUsuarioActual, idOs, idOsEquipo, ct));
}
