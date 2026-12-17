using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Cierre de una OS / OM con objetivos sin terminar, desde la app móvil.</summary>
public class CierreOsMovilRepositorio(CadenaConexionBd conexion)
    : RepositorioSpBase(conexion), ICierreOsMovilRepositorio
{
    public Task<RespuestaDto<CierreOsMovilDto>> ObtenerAsync(long idUsuario, long idOs, CancellationToken ct) =>
        EjecutarAsync<CierreOsMovilDto>("SP_ObtenerCierreOsMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os", idOs);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<CierreOsMovilDto>(1, "Servicio no encontrado.");
                return new RespuestaDto<CierreOsMovilDto>(2, mensaje, new CierreOsMovilDto(
                    Texto(r, "numero_os") ?? string.Empty, Texto(r, "estado_os") ?? string.Empty,
                    Entero(r, "objetivos"), Entero(r, "sin_terminar"), Entero(r, "firmados"),
                    Texto(r, "estado"), Texto(r, "motivo"), Texto(r, "comentario")));
            }, ct);

    public Task<RespuestaDto<bool>> SolicitarAsync(long idUsuario, long idOs, string motivo, CancellationToken ct) =>
        EjecutarAsync("SP_SolicitarCierreOsMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os", idOs);
                p.AddWithValue("p_motivo", motivo);
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<bool>(2, mensaje, true)),
            ct);
}
