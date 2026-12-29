using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ── App Mobile M18 — Evaluaciones de Servicio Técnico ──────────────────────────────────────

/// <summary>Evaluaciones programadas o en ejecución del técnico del token (responsable o apoyo). No pasan por Programación: las programa la intranet.</summary>
public class ObtenerEvaluacionesMovilCasoDeUso(IEvaluacionesMovilRepositorio repositorio)
{
    public Task<RespuestaDto<List<EvaluacionMovilDto>>> EjecutarAsync(long idUsuario, CancellationToken ct = default) =>
        idUsuario <= 0
            ? Task.FromResult(new RespuestaDto<List<EvaluacionMovilDto>>(1, "Usuario no encontrado."))
            : repositorio.ObtenerAsync(idUsuario, ct);
}

/// <summary>
/// El técnico inicia (programada → en ejecución) o finaliza (en ejecución → finalizada) una evaluación. El SP valida que sea suya y el estado, registra el
/// historial y, al finalizar, libera los equipos. Es idempotente: la app puede reenviar una acción guardada sin señal.
/// </summary>
public class CambiarEstadoEvaluacionMovilCasoDeUso(IEvaluacionesMovilRepositorio repositorio)
{
    public const int MaxObservacion = 500;
    public static readonly IReadOnlySet<string> Acciones = new HashSet<string> { "iniciar", "finalizar" };

    public Task<RespuestaDto<ResultadoEstadoEvaluacionMovilDto>> EjecutarAsync(
        long idUsuario, long idEvaluacion, string? accion, PeticionEstadoEvaluacionMovilDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0)
            return Task.FromResult(new RespuestaDto<ResultadoEstadoEvaluacionMovilDto>(1, "Evaluación no encontrada."));

        var a = (accion ?? string.Empty).Trim().ToLowerInvariant();
        if (!Acciones.Contains(a))
            return Task.FromResult(new RespuestaDto<ResultadoEstadoEvaluacionMovilDto>(1, "La acción no es válida."));

        var observacion = string.IsNullOrWhiteSpace(d?.Observacion) ? null : d!.Observacion.Trim();
        if (observacion is { Length: > MaxObservacion })
            return Task.FromResult(new RespuestaDto<ResultadoEstadoEvaluacionMovilDto>(1, $"La observación puede tener hasta {MaxObservacion} caracteres."));
        if (a != "finalizar") observacion = null;

        return repositorio.CambiarEstadoAsync(idUsuario, idEvaluacion, a, observacion, RegistrarLlegadaMovilCasoDeUso.CapturaUtc(d?.CapturadoEn), ct);
    }
}
