using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

public interface IAprobacionNotificacionRepositorio
{
    Task<RespuestaDto<AprobacionNotificacionDto>> ObtenerAsync(long idUsuario, long idNotificacion, CancellationToken ct);
    Task<RespuestaDto<bool>> ResolverAsync(long idUsuario, long idNotificacion, bool aprobar, string? comentario, CancellationToken ct);
}
