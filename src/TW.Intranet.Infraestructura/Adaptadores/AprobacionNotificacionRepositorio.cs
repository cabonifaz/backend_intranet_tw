using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Aprobar o rechazar desde el Centro de Notificaciones de la intranet (reprogramación de pendientes y cierre de orden pedidos desde campo).</summary>
public class AprobacionNotificacionRepositorio(CadenaConexionBd conexion)
    : RepositorioSpBase(conexion), IAprobacionNotificacionRepositorio
{
    public Task<RespuestaDto<AprobacionNotificacionDto>> ObtenerAsync(long idUsuario, long idNotificacion, CancellationToken ct) =>
        EjecutarAsync<AprobacionNotificacionDto>("SP_ObtenerAprobacionNotificacion",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_notificacion", idNotificacion);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<AprobacionNotificacionDto>(1, "No se encontró la aprobación de esta notificación.");
                return new RespuestaDto<AprobacionNotificacionDto>(2, mensaje, new AprobacionNotificacionDto(
                    Texto(r, "tipo") ?? string.Empty, EnteroLargoNulo(r, "id_solicitud") ?? 0, Texto(r, "estado") ?? string.Empty, Booleano(r, "puede_resolver"),
                    EnteroLargoNulo(r, "id_os") ?? 0, Texto(r, "numero_os") ?? string.Empty, Texto(r, "tecnico"), Texto(r, "titulo") ?? string.Empty,
                    Texto(r, "detalle"), Texto(r, "motivo"), Texto(r, "comentario"), Texto(r, "resuelto_por")));
            }, ct);

    public Task<RespuestaDto<bool>> ResolverAsync(long idUsuario, long idNotificacion, bool aprobar, string? comentario, CancellationToken ct) =>
        EjecutarAsync("SP_ResolverAprobacionNotificacion",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_notificacion", idNotificacion);
                p.AddWithValue("p_aprobar", aprobar ? 1 : 0);
                p.AddWithValue("p_comentario", Valor(comentario));
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<bool>(2, mensaje, true)),
            ct);
}
