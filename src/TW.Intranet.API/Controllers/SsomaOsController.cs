using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// M10 SSOMA (refactor 01/12/2026) — Estado SSOMA por OS/OM (motor de validación automática, fase 5).
/// No existe «habilitar OS»: el estado lo decide el motor tras cada cambio. Ver: ssoma_os_ver.
/// La ficha completa, la bandeja y las acciones (excepción, envío al cliente) llegan en las fases 6 y 7.
/// </summary>
[ApiController]
[Route("api/ssoma/os")]
[Authorize]
public class SsomaOsController(MotorValidacionSsoma motor) : ControllerBase
{
    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    /// <summary>
    /// Resumen SSOMA de la OS/OM (resumenSsoma): estadoSsoma, personalOk, proyectoOk, empresaOk, tecnicosHabilitados, sinMatriz, homologación.
    /// tieneValidacion = false → orden anterior al nuevo M10 (ya programada o en curso).
    /// </summary>
    [RequierePermiso("ssoma_os_ver")]
    [HttpGet("{idOs:long}/validacion")]
    public async Task<IActionResult> Validacion(long idOs, CancellationToken ct = default)
    {
        var r = await motor.ObtenerAsync(idOs, IdUsuarioActual, ct);
        return r.IdTipoMensaje switch
        {
            2 => Ok(r),
            1 => BadRequest(r),
            _ => StatusCode(500, r),
        };
    }
}
