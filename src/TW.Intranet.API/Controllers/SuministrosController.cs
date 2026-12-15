using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>HU-86 — Mantenimiento de Suministros.</summary>
[ApiController]
[Route("api/maestros")]
[Authorize]
public class SuministrosController(
    ObtenerSuministrosCasoDeUso      obtenerSuministros,
    ObtenerSuministroPorIdCasoDeUso  obtenerSuministroPorId,
    GuardarSuministroCasoDeUso       guardarSuministro,
    CambiarEstadoSuministroCasoDeUso cambiarEstadoSuministro,
    ListarTiposServicioBaseCasoDeUso listarTiposServicioBase,
    ListarTiposSuministroCasoDeUso   listarTiposSuministro,
    GuardarTipoSuministroCasoDeUso   guardarTipoSuministro,
    EliminarTipoSuministroCasoDeUso  eliminarTipoSuministro) : ControllerBase
{
    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id)
            ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r, bool noEncontradoComo404 = false) =>
        r.IdTipoMensaje switch
        {
            2 => Ok(r),
            1 => noEncontradoComo404 ? NotFound(r) : BadRequest(r),
            _ => StatusCode(500, r),
        };

    /// <summary>Listado paginado con filtros por clase, tipo, estado y búsqueda.</summary>
    [HttpGet("suministros")]
    public async Task<IActionResult> ObtenerSuministros(
        [FromQuery] string? busqueda,
        [FromQuery] string? clase,
        [FromQuery] string? tipo,
        [FromQuery] string? estado,
        [FromQuery] bool soloEnPropuestas = false,
        [FromQuery] bool excluirServicios = false,
        [FromQuery] int pagina = 1,
        [FromQuery] int porPagina = 10,
        [FromQuery] int? idArea = null,
        [FromQuery] long? idRq = null,
        CancellationToken ct = default)
        => Responder(await obtenerSuministros.EjecutarAsync(
            busqueda, clase, tipo, estado, soloEnPropuestas, excluirServicios, pagina, porPagina, ct, idArea, idRq));

    /// <summary>#4482 Los tipos de servicio base (catálogo TIPO_SERVICIO vigente) para el selector múltiple de la ficha (clase servicio).</summary>
    [HttpGet("suministros/tipos-servicio-base")]
    public async Task<IActionResult> ListarTiposServicioBase(CancellationToken ct = default)
        => Responder(await listarTiposServicioBase.EjecutarAsync(ct));

    // ── #4482 (14/12) Tipos de Suministro con sus tipos de servicio base (la vinculación vive en el tipo) ──

    /// <summary>Tipos de suministro con tiposServicio resueltos. ?clase=servicio|equipo|instrumento|pesa (opcional).</summary>
    [HttpGet("tipos-suministro")]
    public async Task<IActionResult> ListarTiposSuministro([FromQuery] string? clase, CancellationToken ct = default)
        => Responder(await listarTiposSuministro.EjecutarAsync(clase, ct));

    /// <summary>Tipos de servicio base de un tipo de suministro (id = Num1 del tipo).</summary>
    [HttpGet("tipo-suministro/{id:int}/tipos-servicio")]
    public async Task<IActionResult> TiposServicioDeTipoSuministro(int id, CancellationToken ct = default)
        => Responder(await listarTiposSuministro.TiposServicioAsync(id, ct), noEncontradoComo404: true);

    /// <summary>Crea un tipo: { label, codigo?, clase, idsTiposServicio: int[] } (clase servicio: al menos uno).</summary>
    [RequierePermiso("catalogo_suministro")]
    [HttpPost("tipo-suministro")]
    public async Task<IActionResult> CrearTipoSuministro([FromBody] CrearTipoSuministroDto dto, CancellationToken ct = default)
        => Responder(await guardarTipoSuministro.CrearAsync(dto, IdUsuarioActual, ct));

    /// <summary>Edita un tipo: { label?, idsTiposServicio?: int[] } (null u omitido = no tocar).</summary>
    [RequierePermiso("catalogo_suministro")]
    [HttpPatch("tipo-suministro/{id:int}")]
    public async Task<IActionResult> EditarTipoSuministro(int id, [FromBody] EditarTipoSuministroDto dto, CancellationToken ct = default)
        => Responder(await guardarTipoSuministro.EditarAsync(id, dto, IdUsuarioActual, ct));

    /// <summary>Elimina (borrado lógico) un tipo que ningún suministro vigente usa.</summary>
    [RequierePermiso("catalogo_suministro")]
    [HttpDelete("tipo-suministro/{id:int}")]
    public async Task<IActionResult> EliminarTipoSuministro(int id, CancellationToken ct = default)
        => Responder(await eliminarTipoSuministro.EjecutarAsync(id, IdUsuarioActual, ct));

    /// <summary>Ficha completa del suministro (con tiposServicio: los que hereda de su tipo de suministro, #4482).</summary>
    [HttpGet("suministros/{id:long}")]
    public async Task<IActionResult> ObtenerSuministroPorId(long id, CancellationToken ct = default)
        => Responder(await obtenerSuministroPorId.EjecutarAsync(id, ct), noEncontradoComo404: true);

    /// <summary>Crea (IdSuministro = 0) o edita un suministro. #4482: los tipos de servicio se heredan del tipo (idsTiposServicio se ignora).</summary>
    [RequierePermiso("suministro_guardar")]
    [HttpPost("suministros")]
    public async Task<IActionResult> GuardarSuministro([FromBody] GuardarSuministroDto dto, CancellationToken ct = default)
        => Responder(await guardarSuministro.EjecutarAsync(dto, IdUsuarioActual, ct));

    /// <summary>Activa o desactiva (no elimina) un suministro.</summary>
    [RequierePermiso("suministro_cambiar_estado")]
    [HttpPatch("suministros/{id:long}/estado")]
    public async Task<IActionResult> CambiarEstadoSuministro(
        long id, [FromBody] CambiarEstadoSuministroDto dto, CancellationToken ct = default)
    {
        if (id != dto.IdSuministro)
            return BadRequest(new RespuestaDto<object>(1, "El identificador de la ruta no coincide con el cuerpo."));

        return Responder(await cambiarEstadoSuministro.EjecutarAsync(dto, IdUsuarioActual, ct));
    }
}
