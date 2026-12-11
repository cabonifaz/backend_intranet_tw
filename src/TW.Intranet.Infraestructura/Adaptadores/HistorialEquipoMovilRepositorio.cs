using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

public class HistorialEquipoMovilRepositorio(CadenaConexionBd conexion)
    : RepositorioSpBase(conexion), IHistorialEquipoMovilRepositorio
{
    public Task<RespuestaDto<HistorialEquipoMovilDto>> ObtenerAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) =>
        EjecutarAsync<HistorialEquipoMovilDto>("SP_ObtenerHistorialEquipoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_os",        idOs);
                p.AddWithValue("p_id_os_equipo", idOsEquipo);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct))
                    return new RespuestaDto<HistorialEquipoMovilDto>(1, "Equipo no encontrado.");
                var equipo = new EquipoHistorialMovilDto(
                    Texto(r, "nombre") ?? "Equipo", Texto(r, "marca"), Texto(r, "modelo"), Texto(r, "num_serie"), Texto(r, "codigo_tw"), Texto(r, "codigo_cliente"));

                await r.NextResultAsync(ct);
                var informes = new List<InformeHistorialMovilDto>();
                while (await r.ReadAsync(ct))
                    informes.Add(new InformeHistorialMovilDto(
                        EnteroLargo(r, "id_informe"), Texto(r, "numero") ?? string.Empty, Entero(r, "version"), Texto(r, "estado") ?? "pendiente_revision",
                        Texto(r, "fecha"), Texto(r, "numero_os"), Texto(r, "tipo_servicio"), Texto(r, "tecnico"), Texto(r, "severidad_general"),
                        Texto(r, "estado_equipo_final"), Texto(r, "diagnostico"), Entero(r, "ensayos"), Entero(r, "ensayos_no_conformes"),
                        Booleano(r, "de_esta_orden"), [], []));

                var porId = informes.ToDictionary(i => i.IdInforme);
                await r.NextResultAsync(ct);
                while (await r.ReadAsync(ct))
                    if (porId.TryGetValue(EnteroLargo(r, "id_informe"), out var i))
                        i.Fallas.Add(new FallaHistorialMovilDto(Texto(r, "titulo") ?? string.Empty, Texto(r, "detalle")));
                await r.NextResultAsync(ct);
                while (await r.ReadAsync(ct))
                    if (porId.TryGetValue(EnteroLargo(r, "id_informe"), out var i))
                        i.Recomendaciones.Add(Texto(r, "titulo") ?? string.Empty);

                return new RespuestaDto<HistorialEquipoMovilDto>(2, mensaje, new HistorialEquipoMovilDto(equipo, informes));
            }, ct);
}
