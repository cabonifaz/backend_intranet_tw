using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Net.Http.Headers;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// M17 Emisión de Certificados (HU-98 a HU-101, Sprint 6) · Jefe de Metrología. Las OM salen emitidas de M13; el técnico calibra en la app
/// y guarda el N° de certificado (CC-####-AAAA); aquí el Jefe sube el Excel de cada equipo (el nombre del archivo debe ser ese N°) y lo
/// envía al cliente. Ver: emision_certificados. Subir y enviar: emision_certificados_gestionar.
/// </summary>
[ApiController]
[Route("api/metrologia")]
[Authorize]
public class EmisionCertificadosController(ConsultarEmisionCertificadosCasoDeUso consultar, GestionarCertificadosOmCasoDeUso gestionar) : ControllerBase
{
    private const long LimiteSubida = GestionarCertificadosOmCasoDeUso.TamanoMaximoBytes + 1024 * 1024;

    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r) => r.IdTipoMensaje switch
    {
        2 => Ok(r),
        1 => BadRequest(r),
        _ => StatusCode(500, r),
    };

    private IActionResult Archivo(RespuestaDto<ArchivoDescargaDto> r, bool enLinea)
    {
        if (r.IdTipoMensaje != 2 || r.Datos is null)
        {
            var error = new RespuestaDto<object>(r.IdTipoMensaje, r.Mensaje);
            return r.IdTipoMensaje == 1 ? NotFound(error) : StatusCode(500, error);
        }
        var disposicion = new ContentDispositionHeaderValue(enLinea ? "inline" : "attachment");
        disposicion.SetHttpFileName(r.Datos.NombreArchivo);
        Response.Headers[HeaderNames.ContentDisposition] = disposicion.ToString();
        Response.Headers.CacheControl = "private, no-store";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        return File(r.Datos.Contenido, r.Datos.TipoContenido, enableRangeProcessing: true);
    }

    /// <summary>Formulario multipart de la subida: idTipoCertificado (TIPO_CERTIFICADO_MET; opcional, por defecto el del ticket) y archivo (.xlsx/.xls/.pdf ≤ 10 MB).</summary>
    public class CertificadoForm
    {
        public int?       IdTipoCertificado { get; set; }
        public IFormFile? Archivo           { get; set; }
    }

    // ══════════════════════ HU-98 Bandeja ══════════════════════

    /// <summary>
    /// KPIs + OM emitidas + conteoEstados (chips). ?q=&amp;estado=en_recepcion|en_calibracion|sin_certificado|emitidas&amp;idMetrologo=
    /// &amp;lugar=laboratorio|in_situ&amp;desde=&amp;hasta=&amp;pagina=1&amp;limite=20
    /// </summary>
    [RequierePermiso("emision_certificados")]
    [HttpGet("bandeja-certificados")]
    public async Task<IActionResult> Bandeja([FromQuery] string? q, [FromQuery] string? estado, [FromQuery] long? idMetrologo, [FromQuery] string? lugar,
                                             [FromQuery] DateOnly? desde, [FromQuery] DateOnly? hasta, [FromQuery] int pagina = 1, [FromQuery] int limite = 20,
                                             CancellationToken ct = default)
        => Responder(await consultar.BandejaAsync(new FiltrosBandejaCertificadosDto(q, estado, idMetrologo, lugar, desde, hasta, pagina, limite),
                                                  IdUsuarioActual, ct));

    // ══════════════════════ HU-99 Detalle de la OM ══════════════════════

    /// <summary>Cabecera, KPIs, avance por estado, certificados por tipo y actividad reciente.</summary>
    [RequierePermiso("emision_certificados")]
    [HttpGet("om/{idOm:long}/resumen")]
    public async Task<IActionResult> Resumen(long idOm, CancellationToken ct = default)
        => Responder(await consultar.ResumenAsync(idOm, IdUsuarioActual, ct));

    /// <summary>Equipos de la OM. ?estado=creado|asignado|finalizado&amp;q=</summary>
    [RequierePermiso("emision_certificados")]
    [HttpGet("om/{idOm:long}/equipos")]
    public async Task<IActionResult> Equipos(long idOm, [FromQuery] string? estado, [FromQuery] string? q, CancellationToken ct = default)
        => Responder(await consultar.EquiposAsync(idOm, estado, q, IdUsuarioActual, ct));

    // ══════════════════════ HU-100 Proceso de calibración ══════════════════════

    /// <summary>Etapas, condiciones ambientales, patrón y método, lecturas por punto, fotos y URL del certificado.</summary>
    [RequierePermiso("emision_certificados")]
    [HttpGet("om/{idOm:long}/equipo/{idOsEquipo:long}/proceso")]
    public async Task<IActionResult> Proceso(long idOm, long idOsEquipo, CancellationToken ct = default)
        => Responder(await consultar.ProcesoAsync(idOm, idOsEquipo, IdUsuarioActual, ct));

    /// <summary>Foto o video del equipo: origen recepcion (id de om_recepcion_foto) o calibracion (id de la evidencia de la app).</summary>
    [RequierePermiso("emision_certificados")]
    [HttpGet("om/{idOm:long}/equipo/{idOsEquipo:long}/fotos/{origen}/{id:long}")]
    public async Task<IActionResult> Foto(long idOm, long idOsEquipo, string origen, long id, CancellationToken ct = default)
        => origen is "recepcion" or "calibracion"
            ? Archivo(await gestionar.AbrirArchivoAsync(idOm, idOsEquipo, origen, id, IdUsuarioActual, ct), true)
            : NotFound(new RespuestaDto<object>(1, "Archivo no encontrado."));

    // ══════════════════════ HU-101 Certificados ══════════════════════

    /// <summary>KPIs + certificados por equipo. ?situacion=subidos|subido|enviado|listo_para_subir|en_calibracion|pendiente&amp;idTipoCertificado=</summary>
    [RequierePermiso("emision_certificados")]
    [HttpGet("om/{idOm:long}/certificados")]
    public async Task<IActionResult> Certificados(long idOm, [FromQuery] string? situacion, [FromQuery] int? idTipoCertificado, CancellationToken ct = default)
        => Responder(await consultar.CertificadosAsync(idOm, situacion, idTipoCertificado, IdUsuarioActual, ct));

    /// <summary>Validación en vivo antes de subir: ?numero=CC-0012-2026 (o el nombre del archivo)&amp;reemplazar=true (para el reemplazo). No guarda nada.</summary>
    [RequierePermiso("emision_certificados_gestionar")]
    [HttpGet("om/{idOm:long}/equipo/{idOsEquipo:long}/certificado/validar")]
    public async Task<IActionResult> Validar(long idOm, long idOsEquipo, [FromQuery] string? numero, [FromQuery] bool reemplazar = false,
                                             CancellationToken ct = default)
        => Responder(await gestionar.ValidarAsync(idOm, idOsEquipo, numero, IdUsuarioActual, ct, reemplazar));

    /// <summary>Sube el Excel del certificado (multipart: idTipoCertificado?, archivo). El nombre del archivo debe ser el N° que el técnico guardó en la app.</summary>
    [RequierePermiso("emision_certificados_gestionar")]
    [HttpPost("om/{idOm:long}/equipo/{idOsEquipo:long}/certificado")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public Task<IActionResult> Subir(long idOm, long idOsEquipo, [FromForm] CertificadoForm f, CancellationToken ct = default)
        => Guardar(idOm, idOsEquipo, f, false, ct);

    /// <summary>
    /// Reemplaza el certificado ya subido (mismo multipart que el POST y mismas validaciones). Sin versionado: se sobrescribe el archivo y el
    /// envío al cliente queda en blanco para reenviarlo. Emite certificado.reemplazado.
    /// </summary>
    [RequierePermiso("emision_certificados_gestionar")]
    [HttpPut("om/{idOm:long}/equipo/{idOsEquipo:long}/certificado")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public Task<IActionResult> Reemplazar(long idOm, long idOsEquipo, [FromForm] CertificadoForm f, CancellationToken ct = default)
        => Guardar(idOm, idOsEquipo, f, true, ct);

    private async Task<IActionResult> Guardar(long idOm, long idOsEquipo, CertificadoForm f, bool reemplazar, CancellationToken ct)
    {
        if (f.Archivo is null || f.Archivo.Length == 0) return BadRequest(new RespuestaDto<object>(1, "Adjunta el archivo del certificado (.xlsx o .pdf)."));
        await using var s = f.Archivo.OpenReadStream();
        return Responder(await gestionar.SubirAsync(idOm, idOsEquipo, f.IdTipoCertificado,
            new GestionarCertificadosOmCasoDeUso.ArchivoEntrada(s, f.Archivo.FileName, f.Archivo.Length), IdUsuarioActual, ct, reemplazar));
    }

    /// <summary>Envía al cliente el certificado de un equipo (se puede reenviar). Body opcional: { destinatarios?: [correo], mensaje? }.</summary>
    [RequierePermiso("emision_certificados_gestionar")]
    [RequestSizeLimit(16 * 1024)]
    [HttpPost("om/{idOm:long}/equipo/{idOsEquipo:long}/certificado/enviar")]
    public async Task<IActionResult> Enviar(long idOm, long idOsEquipo, [FromBody] EnviarCertificadosOmDto? d, CancellationToken ct = default)
        => Responder(await gestionar.EnviarAsync(idOm, idOsEquipo, d, IdUsuarioActual, ct));

    /// <summary>Envía al cliente todos los certificados subidos que aún no se enviaron. Body opcional: { destinatarios?: [correo], mensaje? }.</summary>
    [RequierePermiso("emision_certificados_gestionar")]
    [RequestSizeLimit(16 * 1024)]
    [HttpPost("om/{idOm:long}/certificados/enviar-todos")]
    public async Task<IActionResult> EnviarTodos(long idOm, [FromBody] EnviarCertificadosOmDto? d, CancellationToken ct = default)
        => Responder(await gestionar.EnviarAsync(idOm, null, d, IdUsuarioActual, ct));

    /// <summary>Descarga el certificado del equipo (Excel o PDF, con el Content-Type guardado al subirlo).</summary>
    [RequierePermiso("emision_certificados")]
    [HttpGet("om/{idOm:long}/equipo/{idOsEquipo:long}/certificado/descargar")]
    public async Task<IActionResult> Descargar(long idOm, long idOsEquipo, CancellationToken ct = default)
        => Archivo(await gestionar.AbrirArchivoAsync(idOm, idOsEquipo, "certificado", null, IdUsuarioActual, ct), false);
}
