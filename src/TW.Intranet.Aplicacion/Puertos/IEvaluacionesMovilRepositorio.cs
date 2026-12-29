using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Evaluaciones de Servicio Técnico en la app móvil (M18): lista del técnico e iniciar / finalizar.</summary>
public interface IEvaluacionesMovilRepositorio
{
    Task<RespuestaDto<List<EvaluacionMovilDto>>> ObtenerAsync(long idUsuario, CancellationToken ct);

    Task<RespuestaDto<ResultadoEstadoEvaluacionMovilDto>> CambiarEstadoAsync(
        long idUsuario, long idEvaluacion, string accion, string? observacion, DateTime? capturadoUtc, CancellationToken ct);
}
