using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>Centro de Notificaciones: qué solicitud espera una decisión detrás de una notificación de aprobación pendiente.</summary>
public class ObtenerAprobacionNotificacionCasoDeUso(IAprobacionNotificacionRepositorio repositorio)
{
    public Task<RespuestaDto<AprobacionNotificacionDto>> EjecutarAsync(long idUsuario, long idNotificacion, CancellationToken ct = default) =>
        idUsuario <= 0 || idNotificacion <= 0
            ? Task.FromResult(new RespuestaDto<AprobacionNotificacionDto>(1, "No se encontró la aprobación de esta notificación."))
            : repositorio.ObtenerAsync(idUsuario, idNotificacion, ct);
}

/// <summary>
/// Centro de Notificaciones: aprueba o rechaza desde la notificación. Aquí solo se valida la entrada ({ aprobar, comentario }, comentario obligatorio al rechazar, hasta 500);
/// las reglas (alcance Área + Rol, una sola resolución, avisos y auditoría) son las de la app móvil porque el SP llama a los mismos procedimientos.
/// </summary>
public class ResolverAprobacionNotificacionCasoDeUso(IAprobacionNotificacionRepositorio repositorio)
{
    public Task<RespuestaDto<bool>> EjecutarAsync(long idUsuario, long idNotificacion, ResolverAutorizacionSalidaDto? dto, CancellationToken ct = default)
    {
        if (idUsuario <= 0) return Task.FromResult(new RespuestaDto<bool>(1, "No se pudo identificar al usuario."));
        if (EntradaAprobacionJefeMovil.ValidarDecision(idNotificacion, dto) is { } e) return Task.FromResult(new RespuestaDto<bool>(1, e));
        var comentario = string.IsNullOrWhiteSpace(dto!.Comentario) ? null : dto.Comentario.Trim();
        return repositorio.ResolverAsync(idUsuario, idNotificacion, dto.Aprobar, comentario, ct);
    }
}
