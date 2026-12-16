using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Net.Http.Headers;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// Conformidad del cliente POR VISITA (programación parcial, fase 3): lista de conformidades de la OS (una por programación con firma)
/// y sus archivos. Solo lectura. Acceso: os_bandeja, os_bandeja_operaciones, os_guardar o seg_bandeja (lo valida cada SP).
/// </summary>
[ApiController]
[Route("api/operaciones/servicios/{idOs:long}/conformidades")]
[Authorize]
public class ConformidadesOsController(ConformidadesOsCasoDeUso conformidades) : ControllerBase
{
    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    /// <summary>Conformidades de la OS, de la visita más antigua a la más reciente.</summary>
    [HttpGet]
    public async Task<IActionResult> Listar(long idOs, CancellationToken ct = default)
    {
        var r = await conformidades.ListarAsync(idOs, IdUsuarioActual, ct);
        return r.IdTipoMensaje switch { 2 => Ok(r), 1 => BadRequest(r), _ => StatusCode(500, r) };
    }

    /// <summary>PDF de la constancia de esa visita (?tipo=pdf, por defecto) o foto del formato físico firmado (?tipo=foto). Se muestra en línea.</summary>
    [HttpGet("{idConstancia:long}/archivo")]
    public async Task<IActionResult> Archivo(long idOs, long idConstancia, [FromQuery] string? tipo, CancellationToken ct = default)
    {
        var r = await conformidades.ArchivoAsync(idOs, idConstancia, tipo, IdUsuarioActual, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null)
        {
            var error = new RespuestaDto<object>(r.IdTipoMensaje, r.Mensaje);
            return r.IdTipoMensaje == 1 ? NotFound(error) : StatusCode(500, error);
        }
        var disposicion = new ContentDispositionHeaderValue("inline");
        disposicion.SetHttpFileName(r.Datos.NombreArchivo);
        Response.Headers[HeaderNames.ContentDisposition] = disposicion.ToString();
        Response.Headers.CacheControl = "private, no-store";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        return File(r.Datos.Contenido, r.Datos.TipoContenido);
    }
}
