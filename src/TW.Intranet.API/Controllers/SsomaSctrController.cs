using System.Globalization;
using System.Security.Claims;
using System.Text.Json;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Net.Http.Headers;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// #4487 M10 SSOMA · Pólizas SCTR (modelo charla): proveedor + vigencia + documento + técnicos vinculados.
/// Ver: ssoma_expediente_ver. Registrar, editar y anular: ssoma_expediente_gestionar. Cada SP vuelve a validar el permiso.
/// La póliza vigente de cada técnico cuenta como su documento SCTR en el expediente y en la validación SSOMA de la programación.
/// </summary>
[ApiController]
[Route("api/ssoma/sctr")]
[Authorize]
public class SsomaSctrController(PolizasSctrCasoDeUso polizas) : ControllerBase
{
    private const long LimiteSubida = ExpedientesSsomaCasoDeUso.TamanoMaximoBytes + 1024 * 1024;

    /// <summary>
    /// Formulario multipart. Fechas yyyy-MM-dd. IdsTecnicos: lista COMPLETA de técnicos como JSON ("[12,15]") o separada por comas
    /// ("12,15"). Archivo obligatorio al registrar; al editar es opcional (si no viene se mantiene el actual).
    /// </summary>
    public class PolizaSctrForm
    {
        public string?    Proveedor     { get; set; }
        public string?    NumeroPoliza  { get; set; }
        public string?    FechaInicio   { get; set; }
        public string?    FechaFin      { get; set; }
        public string?    IdsTecnicos   { get; set; }
        public string?    Observaciones { get; set; }
        public IFormFile? Archivo       { get; set; }
    }

    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id) ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r) => r.IdTipoMensaje switch
    {
        2 => Ok(r),
        1 when ReglasSsoma.EsConflicto(r.Mensaje) => Conflict(new RespuestaDto<T>(1, ReglasSsoma.QuitarPrefijo(r.Mensaje))),
        1 => BadRequest(r),
        _ => StatusCode(500, r),
    };

    /// <summary>Listado. ?estado=vigente|por_vencer|vencida|anulada&amp;proveedor=&amp;idTecnico=&amp;q=&amp;pagina=1&amp;tamano=20 (tamano 0 = todo).</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet]
    public async Task<IActionResult> Listar([FromQuery] string? estado, [FromQuery] string? proveedor, [FromQuery] long? idTecnico,
                                            [FromQuery] string? q, [FromQuery] int pagina = 1, [FromQuery] int tamano = 20,
                                            CancellationToken ct = default)
        => Responder(await polizas.ListarAsync(new FiltrosSctrSsomaDto(estado, proveedor, idTecnico, q, pagina, tamano), IdUsuarioActual, ct));

    /// <summary>Ficha con los técnicos (vigente = false: desvinculados, quedan como histórico).</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("{id:long}")]
    public async Task<IActionResult> Obtener(long id, CancellationToken ct = default)
        => Responder(await polizas.ObtenerAsync(id, IdUsuarioActual, ct));

    /// <summary>Registra una póliza (multipart: proveedor, numeroPoliza?, fechaInicio, fechaFin, idsTecnicos, observaciones?, archivo).</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPost]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public Task<IActionResult> Registrar([FromForm] PolizaSctrForm f, CancellationToken ct = default) => GuardarAsync(0, f, ct);

    /// <summary>Edita la póliza: mismos campos; idsTecnicos completo (el back calcula a quién vincula y desvincula); archivo opcional.</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPut("{id:long}")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(LimiteSubida)]
    [RequestFormLimits(MultipartBodyLengthLimit = LimiteSubida)]
    public Task<IActionResult> Editar(long id, [FromForm] PolizaSctrForm f, CancellationToken ct = default)
        => id <= 0 ? Task.FromResult<IActionResult>(BadRequest(new RespuestaDto<object>(1, "Póliza SCTR no encontrada.")))
                   : GuardarAsync(id, f, ct);

    /// <summary>Anula la póliza (body: { motivo }). Sus técnicos quedan sin SCTR salvo que tengan otra póliza vigente.</summary>
    [RequierePermiso("ssoma_expediente_gestionar")]
    [HttpPost("{id:long}/anular")]
    public async Task<IActionResult> Anular(long id, [FromBody] AnularSctrSsomaDto? dto, CancellationToken ct = default)
        => Responder(await polizas.AnularAsync(id, dto, IdUsuarioActual, ct));

    /// <summary>Eventos: alta · edicion · documento · tecnico_vinculado · tecnico_desvinculado · anulacion.</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("{id:long}/historial")]
    public async Task<IActionResult> Historial(long id, CancellationToken ct = default)
        => Responder(await polizas.HistorialAsync(id, IdUsuarioActual, ct));

    /// <summary>Ver o descargar el documento de sustento vigente.</summary>
    [RequierePermiso("ssoma_expediente_ver")]
    [HttpGet("{id:long}/archivo")]
    public async Task<IActionResult> Archivo(long id, CancellationToken ct = default)
    {
        var r = await polizas.AbrirArchivoAsync(id, IdUsuarioActual, ct);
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
        return File(r.Datos.Contenido, r.Datos.TipoContenido, enableRangeProcessing: true);
    }

    private async Task<IActionResult> GuardarAsync(long id, PolizaSctrForm f, CancellationToken ct)
    {
        if (!TryFecha(f.FechaInicio, out var inicio) || !TryFecha(f.FechaFin, out var fin))
            return BadRequest(new RespuestaDto<object>(1, "Fecha no válida: usa el formato yyyy-MM-dd."));
        if (!TryIds(f.IdsTecnicos, out var tecnicos))
            return BadRequest(new RespuestaDto<object>(1, "Los técnicos deben enviarse como lista de identificadores."));

        if (f.Archivo is null || f.Archivo.Length == 0)
            return Responder(await polizas.GuardarAsync(id, f.Proveedor, f.NumeroPoliza, inicio, fin, tecnicos, f.Observaciones, null, IdUsuarioActual, ct));

        await using var s = f.Archivo.OpenReadStream();
        return Responder(await polizas.GuardarAsync(id, f.Proveedor, f.NumeroPoliza, inicio, fin, tecnicos, f.Observaciones,
            new ExpedientesSsomaCasoDeUso.ArchivoEntrada(s, f.Archivo.FileName, f.Archivo.Length), IdUsuarioActual, ct));
    }

    private static bool TryFecha(string? v, out DateOnly? fecha)
    {
        fecha = null;
        if (string.IsNullOrWhiteSpace(v)) return true;
        var t = v.Trim();
        if (!DateOnly.TryParseExact(t[..Math.Min(t.Length, 10)], "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d))
            return false;
        fecha = d;
        return true;
    }

    /// <summary>"[1,2]" (JSON) o "1,2". Vacío = lista vacía (el caso de uso responde que falta al menos un técnico).</summary>
    private static bool TryIds(string? v, out List<long> ids)
    {
        ids = [];
        if (string.IsNullOrWhiteSpace(v)) return true;
        var t = v.Trim();
        try
        {
            if (t.StartsWith('['))
            {
                ids = JsonSerializer.Deserialize<List<long>>(t) ?? [];
                return true;
            }
        }
        catch (JsonException) { return false; }

        foreach (var parte in t.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            if (!long.TryParse(parte, NumberStyles.Integer, CultureInfo.InvariantCulture, out var id)) return false;
            ids.Add(id);
        }
        return true;
    }
}
