using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Reprogramación de los objetivos pendientes de una visita (misma OS / OM), desde la app móvil.</summary>
public class ReprogramacionOsMovilRepositorio(CadenaConexionBd conexion)
    : RepositorioSpBase(conexion), IReprogramacionOsMovilRepositorio
{
    public Task<RespuestaDto<ReprogramacionOsMovilDto>> ObtenerAsync(long idUsuario, long idOs, CancellationToken ct) =>
        EjecutarAsync<ReprogramacionOsMovilDto>("SP_ObtenerReprogramacionMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os", idOs);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<ReprogramacionOsMovilDto>(1, "Servicio no encontrado.");
                return new RespuestaDto<ReprogramacionOsMovilDto>(2, mensaje, new ReprogramacionOsMovilDto(
                    Texto(r, "numero_os") ?? string.Empty, Texto(r, "estado_os") ?? string.Empty, Booleano(r, "disponible"), Texto(r, "motivo_no_disponible"),
                    Entero(r, "objetivos"), Entero(r, "pendientes"), Texto(r, "codigos"),
                    Texto(r, "estado"), Fecha(r, "fecha_propuesta"), Texto(r, "hora_inicio"), Texto(r, "hora_fin"), Texto(r, "motivo"), Texto(r, "comentario")));
            }, ct);

    public Task<RespuestaDto<bool>> SolicitarAsync(long idUsuario, long idOs, DateOnly fecha, TimeOnly horaInicio, TimeOnly horaFin, string motivo, CancellationToken ct) =>
        EjecutarAsync("SP_SolicitarReprogramacionMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os", idOs);
                p.AddWithValue("p_fecha", fecha.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_hora_inicio", horaInicio.ToTimeSpan());
                p.AddWithValue("p_hora_fin", horaFin.ToTimeSpan());
                p.AddWithValue("p_motivo", motivo);
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<bool>(2, mensaje, true)),
            ct);
}
