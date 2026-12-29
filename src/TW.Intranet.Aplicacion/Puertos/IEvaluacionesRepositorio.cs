using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>M18 Evaluaciones de Servicio Técnico (HU-102 a HU-104). Cada SP valida el permiso con FN_PermisoAccion.</summary>
public interface IEvaluacionesRepositorio
{
    Task<RespuestaDto<IReadOnlyList<TecnicoEvaluacionDto>>> ListarTecnicosAsync(long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<EquipoClienteEvaluacionDto>>> ListarEquiposClienteAsync(long idCliente, long? idSede, string? q, long? idEvaluacion,
                                                                                            long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<RqElegibleEvaluacionDto>>> ListarRqsElegiblesAsync(string? q, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<MotivoAnulacionEvaluacionDto>>> ListarMotivosAnulacionAsync(long idUsuario, CancellationToken ct);

    Task<RespuestaDto<EvaluacionGuardadaDto>> GuardarAsync(NuevaEvaluacion n, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<EvaluacionGuardadaDto>> ReprogramarAsync(NuevaReprogramacionEvaluacion n, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<EvaluacionGuardadaDto>> AnularAsync(long idEvaluacion, int idMotivo, string comentario, long idUsuario, CancellationToken ct);

    Task<RespuestaDto<BandejaEvaluacionesDto>> ListarBandejaAsync(FiltrosBandejaEvaluacionesDto f, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<DetalleEvaluacionDto>> ObtenerDetalleAsync(long idEvaluacion, long idUsuario, CancellationToken ct);
}
