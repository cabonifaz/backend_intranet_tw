using System.Globalization;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>
/// App Mobile M18 — Informe de Evaluación por equipo. El técnico (responsable o apoyo) evalúa cada equipo de la evaluación en 4 etapas: variables ambientales,
/// registro fotográfico (sin foto del informe), ensayos y calibración y cabecera del informe; al cerrar el equipo se genera su «Informe de Evaluación» (IE-####-AAAA).
/// Exige la evaluación EN EJECUCIÓN. Las escrituras devuelven el trabajo del equipo ya actualizado.
/// </summary>
[ApiController]
[Authorize]
[Route("api/movil/evaluaciones/{idEvaluacion:long}/equipos/{idEquipo:long}")]
public class EvaluacionEquipoMovilController(
    ObtenerTrabajoEvaluacionEquipoMovilCasoDeUso        obtener,
    GuardarVariablesEvaluacionEquipoMovilCasoDeUso      variables,
    GuardarEspecificacionesEvaluacionEquipoMovilCasoDeUso especificaciones,
    GuardarEnsayosEvaluacionEquipoMovilCasoDeUso        ensayos,
    GuardarCabeceraEvaluacionEquipoMovilCasoDeUso       cabecera,
    ObtenerEvidenciasEvaluacionEquipoMovilCasoDeUso     evidencias,
    RegistrarFotoEvaluacionEquipoMovilCasoDeUso         registrarFoto,
    QuitarFotoEvaluacionEquipoMovilCasoDeUso            quitarFoto,
    ObtenerArchivoFotoEvaluacionEquipoMovilCasoDeUso    archivoFoto,
    FinalizarEquipoEvaluacionMovilCasoDeUso             finalizar,
    ObtenerInformeEvaluacionPdfMovilCasoDeUso           informePdf,
    ILogger<EvaluacionEquipoMovilController>            logger) : ControladorAppMovil(logger)
{
    private const long TamanoMaximoPeticion = 8 * 1024 * 1024;

    /// <summary>Formulario multipart de una toma. Los números llegan como texto con punto decimal.</summary>
    public class CapturaFotoEvaluacionFormulario
    {
        public string?    Latitud         { get; set; }
        public string?    Longitud        { get; set; }
        public string?    PrecisionMetros { get; set; }
        /// <summary>Hora (ISO 8601, UTC) en que el teléfono tomó la foto.</summary>
        public string?    CapturadoEn     { get; set; }
        public string?    Comentario      { get; set; }
        /// <summary>Foto JPEG de la cámara.</summary>
        public IFormFile? Archivo         { get; set; }
    }

    /// <summary>Etapas del equipo, lo guardado de cada una y el estado del Informe de Evaluación.</summary>
    [HttpGet("trabajo")]
    public async Task<IActionResult> Obtener(long idEvaluacion, long idEquipo, CancellationToken ct)
        => Responder(await obtener.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, ct));

    /// <summary>Etapa 1: temperatura (-20 a 60 °C), humedad (0 a 100 %) y procedencia opcional. Habilita los ensayos.</summary>
    [HttpPut("variables-ambientales")]
    [RequestSizeLimit(4 * 1024)]
    public async Task<IActionResult> GuardarVariables(long idEvaluacion, long idEquipo, [FromBody] PeticionVariablesEvaluacionDto? d, CancellationToken ct)
        => Responder(await variables.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, d, ct));

    /// <summary>
    /// El técnico ajusta Cap. máx, d y e (kg) SOLO para esta evaluación; con motivo obligatorio si difieren de los del equipo. Reabre los ensayos ya guardados,
    /// deja historial y avisa a quien emitió la evaluación y a Jefatura de Servicio Técnico. Devuelve el trabajo actualizado.
    /// </summary>
    [HttpPut("especificaciones")]
    [RequestSizeLimit(4 * 1024)]
    public async Task<IActionResult> GuardarEspecificaciones(long idEvaluacion, long idEquipo, [FromBody] PeticionEspecificacionesEvaluacionDto? d, CancellationToken ct)
        => Responder(await especificaciones.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, d, ct));

    /// <summary>Etapa 3: pesaje (linealidad) y excentricidad, solo carga e indicación; el servidor calcula error, EMP y conformidad. Finalizar cierra la etapa.</summary>
    [HttpPut("ensayos")]
    [RequestSizeLimit(32 * 1024)]
    public async Task<IActionResult> GuardarEnsayos(long idEvaluacion, long idEquipo, [FromBody] GuardarEnsayosEvaluacionEquipoDto? d, CancellationToken ct)
        => Responder(await ensayos.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, d, ct));

    /// <summary>Etapa 4: condiciones iniciales, estado de componentes (B/R/M/NA), celdas, resultado (detalle y resumen obligatorios) y recomendaciones.</summary>
    [HttpPut("cabecera")]
    [RequestSizeLimit(32 * 1024)]
    public async Task<IActionResult> GuardarCabecera(long idEvaluacion, long idEquipo, [FromBody] GuardarCabeceraEvaluacionEquipoDto? d, CancellationToken ct)
        => Responder(await cabecera.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, d, ct));

    /// <summary>Etapa 2: panel del registro fotográfico (equipo, indicador, plataforma y placa + fallas encontradas). No incluye la foto del informe.</summary>
    [HttpGet("evidencias")]
    public async Task<IActionResult> ObtenerEvidencias(long idEvaluacion, long idEquipo, CancellationToken ct)
        => Responder(await evidencias.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, ct));

    /// <summary>Toma una foto (JPEG de la cámara) del código indicado: equipo | indicador | plataforma | placa | adicional (falla encontrada). Devuelve el panel actualizado.</summary>
    [HttpPost("evidencias/{codigo}")]
    [Consumes("multipart/form-data")]
    [RequestSizeLimit(TamanoMaximoPeticion)]
    [RequestFormLimits(MultipartBodyLengthLimit = TamanoMaximoPeticion)]
    public async Task<IActionResult> RegistrarFoto(long idEvaluacion, long idEquipo, string codigo, [FromForm] CapturaFotoEvaluacionFormulario f, CancellationToken ct)
    {
        var dto = new CapturaFotoEvaluacionDto(Decimal(f.Latitud), Decimal(f.Longitud), Decimal(f.PrecisionMetros), FechaUtc(f.CapturadoEn), f.Comentario);
        await using var a = f.Archivo?.OpenReadStream();
        return Responder(await registrarFoto.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, codigo, dto, a, f.Archivo?.Length ?? 0, ct));
    }

    /// <summary>Quita una foto ADICIONAL (falla encontrada). Las 4 tomas obligatorias se reemplazan tomando otra. Devuelve el panel actualizado.</summary>
    [HttpDelete("evidencias/adicionales/{idFoto:long}")]
    public async Task<IActionResult> QuitarFoto(long idEvaluacion, long idEquipo, long idFoto, CancellationToken ct)
        => Responder(await quitarFoto.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, idFoto, ct));

    /// <summary>El archivo (JPEG) de una foto. Solo de una evaluación del técnico.</summary>
    [HttpGet("evidencias/{idFoto:long}/archivo")]
    public async Task<IActionResult> Archivo(long idEvaluacion, long idEquipo, long idFoto, CancellationToken ct)
    {
        var (contenido, tipo, mensaje) = await archivoFoto.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, idFoto, ct);
        return contenido is null ? NotFound(new RespuestaDto<object>(1, mensaje ?? "Foto no encontrada.")) : File(contenido, tipo!);
    }

    /// <summary>
    /// «Finalizar trabajo en equipo»: Hard Stop de las 4 etapas (pendientes por etapa en el mensaje) y generación del Informe de Evaluación IE-####-AAAA.
    /// Idempotente. La evaluación solo se puede finalizar con todos sus equipos cerrados.
    /// </summary>
    [HttpPost("finalizar-equipo")]
    [RequestSizeLimit(2 * 1024)]
    public async Task<IActionResult> FinalizarEquipo(long idEvaluacion, long idEquipo, CancellationToken ct)
        => Responder(await finalizar.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, ct));

    /// <summary>
    /// PDF del «INFORME DE EVALUACIÓN» del equipo (se puede regenerar siempre a partir de lo guardado). Solo el responsable o el apoyo de la evaluación y solo con el informe
    /// del equipo ya generado; si no, 400 JSON con el motivo.
    /// </summary>
    [HttpGet("informe-pdf")]
    public async Task<IActionResult> InformePdf(long idEvaluacion, long idEquipo, CancellationToken ct)
    {
        var r = await informePdf.EjecutarAsync(IdUsuarioActual, idEvaluacion, idEquipo, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return Responder(new RespuestaDto<object>(r.IdTipoMensaje, r.Mensaje));
        return File(r.Datos.Contenido, "application/pdf", $"informe-evaluacion-{r.Datos.Numero}.pdf");
    }

    private static DateTime? FechaUtc(string? texto) =>
        texto is { Length: <= 40 }
        && DateTimeOffset.TryParse(texto, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var x)
            ? DateTime.SpecifyKind(x.UtcDateTime, DateTimeKind.Unspecified)
            : null;

    private static decimal? Decimal(string? texto) =>
        decimal.TryParse(texto, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : null;
}
