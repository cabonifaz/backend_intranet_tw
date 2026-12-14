using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

public class ExpedientesEntidadRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), IExpedientesEntidadRepositorio
{
    public Task<RespuestaDto<List<ExpedienteEntidadDto>>> ObtenerAsync(string entidadTipo, long idEntidad, CancellationToken ct)
        => EjecutarAsync("SP_ObtenerExpedientesEntidad",
            p =>
            {
                p.AddWithValue("p_entidad_tipo", entidadTipo);
                p.AddWithValue("p_id_entidad",   idEntidad);
            },
            async (r, mensaje) =>
            {
                var lista = new List<ExpedienteEntidadDto>();
                if (await r.NextResultAsync(ct))
                    while (await r.ReadAsync(ct))
                        if (EnteroLargoNulo(r, "id_expediente") is long id)
                            lista.Add(new ExpedienteEntidadDto(id, EnteroLargoNulo(r, "id_requerimiento")));
                return new RespuestaDto<List<ExpedienteEntidadDto>>(2, mensaje, lista);
            },
            ct);
}
