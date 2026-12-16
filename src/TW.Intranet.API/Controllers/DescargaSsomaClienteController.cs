using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// #4488 (14/12/2026): link público del correo SSOMA. El cliente lo abre y baja un ZIP con los documentos del envío.
/// Sin sesión: el acceso lo da el token (30 días). Los errores internos nunca llegan al navegador.
/// </summary>
[ApiController]
[AllowAnonymous]
[EnableRateLimiting(SeguridadAppMovil.PoliticaFirmaPublica)]
[Route("descargas/ssoma/{token}")]
public class DescargaSsomaClienteController(DescargaEnvioSsomaCasoDeUso descarga, ILogger<DescargaSsomaClienteController> logger) : ControllerBase
{
    [HttpGet("")]
    public async Task<IActionResult> Descargar(string token, CancellationToken ct)
    {
        var h = Response.Headers;
        h["X-Content-Type-Options"]  = "nosniff";
        h["X-Frame-Options"]         = "DENY";
        h["Referrer-Policy"]         = "no-referrer";
        h["Content-Security-Policy"] = "default-src 'none'";
        h["Cache-Control"]           = "no-store";
        h["X-Robots-Tag"]            = "noindex, nofollow";

        RespuestaDto<ArchivoDescargaDto> r;
        try
        {
            r = await descarga.EjecutarAsync(token, ct);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogError(ex, "Descarga SSOMA por enlace");
            r = new(3, ex.Message);
        }

        if (r.IdTipoMensaje == 2 && r.Datos is not null)
            return File(r.Datos.Contenido, r.Datos.TipoContenido, r.Datos.NombreArchivo);
        if (r.IdTipoMensaje == 1)
            return Content(Pagina(r.Mensaje), "text/html; charset=utf-8");

        logger.LogError("Descarga SSOMA por enlace: {Detalle}", SeguridadAppMovil.ParaLog(r.Mensaje));
        Response.StatusCode = StatusCodes.Status500InternalServerError;
        return Content(Pagina(SeguridadAppMovil.MensajeErrorGenerico), "text/html; charset=utf-8");
    }

    /// <summary>Página mínima para el navegador del cliente cuando el link no sirve (sin scripts).</summary>
    private static string Pagina(string mensaje) =>
        "<!DOCTYPE html><html lang=\"es\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">" +
        "<title>Documentación SSOMA · Total Weight</title></head>" +
        "<body style=\"font-family:Arial,sans-serif;max-width:560px;margin:60px auto;padding:0 16px;color:#333\">" +
        "<h2>Documentación SSOMA · Total Weight</h2>" +
        $"<p>{System.Net.WebUtility.HtmlEncode(mensaje)}</p>" +
        "<p>Si necesita los documentos, solicite un nuevo link a su contacto de SSOMA en Total Weight.</p></body></html>";
}
