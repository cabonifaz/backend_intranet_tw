using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// #4483 (reunión con el cliente 14/12/2026) Órdenes que genera una propuesta aceptada. RQ de Metrología → 1 OM con todos los
/// suministros y, si hay suministros con los dos flags (servicio y metrología), también 1 OS en paralelo solo con esos.
/// Otra área → 1 OS. Con equipos de varios locales, una orden por local.
/// </summary>
[ApiController]
[Route("api/crm/propuestas/{idPropuesta:long}")]
[Authorize]
public class OrdenesPropuestaController(ObtenerOrdenesAGenerarPropuestaCasoDeUso ordenesAGenerar, EmitirOrdenesPropuestaCasoDeUso emitir) : ControllerBase
{
    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r) => r.IdTipoMensaje switch
    {
        2 => Ok(r),
        1 => BadRequest(r),
        _ => StatusCode(500, r),
    };

    /// <summary>"Esta propuesta genera 1 OM + 1 OS": ordenesAGenerar y resumenPorOrden (suministros, equipos, pendientes, ya emitidas).</summary>
    [RequierePermiso("os_guardar", "os_bandeja", "os_bandeja_operaciones")]
    [HttpGet("ordenes-a-generar")]
    public async Task<IActionResult> OrdenesAGenerar(long idPropuesta, CancellationToken ct = default)
        => Responder(await ordenesAGenerar.EjecutarAsync(idPropuesta, IdUsuarioActual, ct));

    /// <summary>
    /// Emite en UNA transacción todas las órdenes que le faltan a la propuesta (si una falla, no se emite ninguna).
    /// Body: { idContacto?, idTipoServicio?, fechaProgramadaDesde, fechaProgramadaHasta (obligatorias si hay OS), observaciones?,
    /// certRazonSocial?, certRuc?, certDireccion?, certContacto? }. Responde { osCreadas:[{idOs, numero}], omCreadas:[…] }.
    /// </summary>
    [RequierePermiso("os_guardar")]
    [RequestSizeLimit(32 * 1024)]
    [HttpPost("emitir-ordenes")]
    public async Task<IActionResult> EmitirOrdenes(long idPropuesta, [FromBody] EmitirOrdenesPropuestaDto? datos, CancellationToken ct = default)
        => Responder(await emitir.EjecutarAsync(idPropuesta, datos, IdUsuarioActual, ct));
}
