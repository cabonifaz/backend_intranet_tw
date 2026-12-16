using System.Security.Cryptography;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// Página pública donde el cliente revisa los informes y firma la conformidad. Sin sesión: el acceso lo da el enlace, que deja de servir al firmar.
/// Los errores internos nunca llegan al navegador.
/// </summary>
[ApiController]
[AllowAnonymous]
[EnableRateLimiting(SeguridadAppMovil.PoliticaFirmaPublica)]
[Route("firma/{token}")]
public class FirmaClienteController(
    ObtenerFirmaPublicaCasoDeUso    datos,
    InformePublicoPdfCasoDeUso      informe,
    FirmarEnlaceClienteCasoDeUso    firmar,
    ILogger<FirmaClienteController> logger) : ControllerBase
{
    private static readonly Lazy<string> Plantilla = new(() =>
    {
        using var s = typeof(FirmaClienteController).Assembly.GetManifestResourceStream("firma.html")
            ?? throw new InvalidOperationException("Falta la página de firma.");
        using var lector = new StreamReader(s);
        return lector.ReadToEnd();
    });

    private void Proteger(string politica)
    {
        var h = Response.Headers;
        h["X-Content-Type-Options"]  = "nosniff";
        h["X-Frame-Options"]         = "DENY";
        h["Referrer-Policy"]         = "no-referrer";
        h["Content-Security-Policy"] = politica;
        h["Cache-Control"]           = "no-store";
        h["X-Robots-Tag"]            = "noindex, nofollow";
    }

    private IActionResult Responder<T>(RespuestaDto<T> r, object? cuerpo = null)
    {
        if (r.IdTipoMensaje == 2) return Ok(cuerpo ?? r);
        if (r.IdTipoMensaje == 1) return BadRequest(new RespuestaDto<object>(1, r.Mensaje));
        logger.LogError("Firma por enlace: {Detalle}", SeguridadAppMovil.ParaLog(r.Mensaje));
        return StatusCode(StatusCodes.Status500InternalServerError, new RespuestaDto<object>(3, SeguridadAppMovil.MensajeErrorGenerico));
    }

    [HttpGet("")]
    public IActionResult Pagina(string token)
    {
        var nonce = Convert.ToBase64String(RandomNumberGenerator.GetBytes(16));
        Proteger($"default-src 'none'; style-src 'unsafe-inline'; script-src 'nonce-{nonce}'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
        return Content(Plantilla.Value.Replace("{{nonce}}", nonce), "text/html; charset=utf-8");
    }

    [HttpGet("datos")]
    public async Task<IActionResult> Datos(string token, CancellationToken ct)
    {
        Proteger("default-src 'none'");
        var r = await datos.EjecutarAsync(token, ct);
        return Responder(r, new RespuestaDto<FirmaPublicaDto>(2, r.Mensaje, r.Datos?.Datos));
    }

    [HttpGet("informes/{idOsEquipo:long}")]
    public async Task<IActionResult> Informe(string token, long idOsEquipo, CancellationToken ct)
    {
        Proteger("default-src 'none'");
        var r = await informe.EjecutarAsync(token, idOsEquipo, ct);
        return r.IdTipoMensaje == 2 && r.Datos is not null ? File(r.Datos, "application/pdf", $"informe-{idOsEquipo}.pdf") : Responder(r);
    }

    [HttpPost("")]
    [RequestSizeLimit(40 * 1024)]
    public async Task<IActionResult> Firmar(string token, [FromBody] PeticionFirmaEnlaceDto? d, CancellationToken ct)
    {
        Proteger("default-src 'none'");
        return Responder(await firmar.EjecutarAsync(token, d, SeguridadAppMovil.IpCliente(HttpContext), ct));
    }
}

/// <summary>
/// El técnico pide el enlace y el QR: para la conformidad del cliente o para que un responsable firme sus informes.
/// ?idProgramacion= (programación parcial): obligatorio si la OS va por visitas; el enlace queda ligado a esa visita.
/// </summary>
[ApiController]
[Authorize]
[Route("api/movil/servicios/{idOs:long}")]
public class EnlaceFirmaMovilController(
    CrearEnlaceFirmaMovilCasoDeUso      crear,
    IConfiguration                      configuracion,
    ILogger<EnlaceFirmaMovilController> logger) : ControladorAppMovil(logger)
{
    // Detrás del proxy la petición llega como http: la URL pública se arma en https salvo en la máquina de desarrollo
    private string UrlPublica =>
        configuracion["FirmaCliente:UrlBase"] is { Length: > 0 } fija
            ? fija
            : $"{(Request.Host.Host is "localhost" or "127.0.0.1" ? Request.Scheme : "https")}://{Request.Host}";

    [HttpPost("constancia/enlace")]
    public async Task<IActionResult> Conformidad(long idOs, [FromQuery] long? idProgramacion, CancellationToken ct) =>
        Responder(await crear.EjecutarAsync(IdUsuarioActual, idOs, UrlPublica, null, ct, idProgramacion));

    [HttpPost("firma-informes/{clave}/enlace")]
    public async Task<IActionResult> Responsable(long idOs, string clave, [FromQuery] long? idProgramacion, CancellationToken ct) =>
        Responder(await crear.EjecutarAsync(IdUsuarioActual, idOs, UrlPublica, clave, ct, idProgramacion));
}
