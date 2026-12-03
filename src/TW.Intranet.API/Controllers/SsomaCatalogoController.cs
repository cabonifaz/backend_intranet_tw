using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// M10 SSOMA (refactor 01/12/2026) — HU-46 Catálogo de requisitos (dueño Comercial).
/// Ver: ssoma_catalogo_ver. Crear, editar, eliminar: ssoma_catalogo_gestionar. Cada SP vuelve a validar el permiso.
/// Respuestas: 200 éxito · 400 regla de negocio · 409 conflicto (requisito en uso) · 500 error.
/// </summary>
[ApiController]
[Route("api/ssoma/catalogo")]
[Authorize]
public class SsomaCatalogoController(CatalogoRequisitosSsomaCasoDeUso catalogo) : ControllerBase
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

    /// <summary>Lista del catálogo. Filtros opcionales: tipo (personal | proyecto | empresa), area (ssoma | contabilidad), estado (activo | inactivo), q (nombre o descripción).</summary>
    [RequierePermiso("ssoma_catalogo_ver")]
    [HttpGet("requisitos")]
    public async Task<IActionResult> Listar([FromQuery] string? tipo, [FromQuery] string? area, [FromQuery] string? estado, [FromQuery] string? q,
                                            CancellationToken ct = default)
        => Responder(await catalogo.ListarAsync(new FiltrosRequisitosSsomaDto(tipo, area, estado, q), IdUsuarioActual, ct));

    /// <summary>
    /// Crea un requisito (nace activo). Body: { nombre, tipo, areaResponsable, tieneVigencia, vigenciaMeses?, descripcion? }.
    /// Proyecto y empresa solo con área ssoma. Con vigencia: vigenciaMeses de 1 a 120.
    /// </summary>
    [RequierePermiso("ssoma_catalogo_gestionar")]
    [HttpPost("requisitos")]
    public async Task<IActionResult> Crear([FromBody] CrearRequisitoSsomaDto? d, CancellationToken ct = default)
        => Responder(await catalogo.CrearAsync(d, IdUsuarioActual, ct));

    /// <summary>
    /// Edita solo los campos enviados: nombre, tipo, areaResponsable, tieneVigencia, vigenciaMeses, descripcion ("" la borra), estado (activo | inactivo).
    /// Cambiar tipo o área de un requisito en uso → 409.
    /// </summary>
    [RequierePermiso("ssoma_catalogo_gestionar")]
    [HttpPatch("requisitos/{id:long}")]
    public async Task<IActionResult> Editar(long id, [FromBody] EditarRequisitoSsomaDto? d, CancellationToken ct = default)
        => Responder(await catalogo.EditarAsync(id, d, IdUsuarioActual, ct));

    /// <summary>Elimina (borrado lógico) un requisito que no está en uso. Si está en uso → 409 «El requisito está en uso. Solo puede inactivarse.».</summary>
    [RequierePermiso("ssoma_catalogo_gestionar")]
    [HttpDelete("requisitos/{id:long}")]
    public async Task<IActionResult> Eliminar(long id, CancellationToken ct = default)
        => Responder(await catalogo.EliminarAsync(id, IdUsuarioActual, ct));

    /// <summary>Historial de cambios del requisito (un registro por campo cambiado), del más reciente al más antiguo.</summary>
    [RequierePermiso("ssoma_catalogo_ver")]
    [HttpGet("requisitos/{id:long}/historial")]
    public async Task<IActionResult> Historial(long id, CancellationToken ct = default)
        => Responder(await catalogo.HistorialAsync(id, IdUsuarioActual, ct));
}
