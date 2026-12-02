using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// M10 SSOMA (refactor 01/12/2026) — HU-47 Matriz Cliente × Servicio (dueño Comercial).
/// Ver: ssoma_catalogo_ver. Guardar celda y copiar: ssoma_catalogo_gestionar. Cada SP vuelve a validar el permiso.
/// </summary>
[ApiController]
[Route("api/ssoma/matriz")]
[Authorize]
public class SsomaMatrizController(MatrizSsomaCasoDeUso matriz) : ControllerBase
{
    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r) => r.IdTipoMensaje switch
    {
        2 => Ok(r),
        1 when ReglasSsoma.EsConflicto(r.Mensaje) => Conflict(new RespuestaDto<T>(1, ReglasSsoma.QuitarPrefijo(r.Mensaje))),
        1 => BadRequest(r),
        _ => StatusCode(500, r),
    };

    /// <summary>Grilla completa: tiposServicio (columnas) + clientes activos (filas) con sus celdas y conteo por tipo de requisito. q filtra clientes.</summary>
    [RequierePermiso("ssoma_catalogo_ver")]
    [HttpGet]
    public async Task<IActionResult> Obtener([FromQuery] string? q, CancellationToken ct = default)
        => Responder(await matriz.ObtenerAsync(q, IdUsuarioActual, ct));

    /// <summary>Detalle de una celda: requisitos del catálogo con la marca «marcado». Si la celda no existe, idCelda = null.</summary>
    [RequierePermiso("ssoma_catalogo_ver")]
    [HttpGet("celda")]
    public async Task<IActionResult> Celda([FromQuery] long idCliente, [FromQuery] long idTipoServicio, CancellationToken ct = default)
        => Responder(await matriz.ObtenerCeldaAsync(idCliente, idTipoServicio, IdUsuarioActual, ct));

    /// <summary>
    /// Reemplaza los requisitos de la celda. Body: { idCliente, idTipoServicio, requisitos: [idRequisito] } (lista vacía = configurada sin requisitos).
    /// Devuelve agregados, quitados, nOsActivas y la celda actualizada.
    /// </summary>
    [RequierePermiso("ssoma_catalogo_gestionar")]
    [HttpPut("celda")]
    public async Task<IActionResult> GuardarCelda([FromBody] GuardarCeldaMatrizDto? d, CancellationToken ct = default)
        => Responder(await matriz.GuardarCeldaAsync(d, IdUsuarioActual, ct));

    /// <summary>Copia la configuración de un cliente a otro (el destino queda igual que el origen). Body: { idClienteOrigen, idClienteDestino }.</summary>
    [RequierePermiso("ssoma_catalogo_gestionar")]
    [HttpPost("copiar")]
    public async Task<IActionResult> Copiar([FromBody] CopiarMatrizSsomaDto? d, CancellationToken ct = default)
        => Responder(await matriz.CopiarAsync(d, IdUsuarioActual, ct));

    /// <summary>Clientes activos sin ninguna celda configurada, con cuántas OS activas tienen (primero los que tienen OS).</summary>
    [RequierePermiso("ssoma_catalogo_ver")]
    [HttpGet("clientes-sin-configurar")]
    public async Task<IActionResult> ClientesSinConfigurar(CancellationToken ct = default)
        => Responder(await matriz.ClientesSinConfigurarAsync(IdUsuarioActual, ct));

    /// <summary>Historial de la celda (agrego · quito · copio), del más reciente al más antiguo.</summary>
    [RequierePermiso("ssoma_catalogo_ver")]
    [HttpGet("celda/{id:long}/historial")]
    public async Task<IActionResult> HistorialCelda(long id, CancellationToken ct = default)
        => Responder(await matriz.HistorialCeldaAsync(id, IdUsuarioActual, ct));
}
