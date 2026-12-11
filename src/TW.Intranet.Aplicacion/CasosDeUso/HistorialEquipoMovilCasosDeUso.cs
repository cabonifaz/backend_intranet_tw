using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>Historial de informes del equipo (de esta orden y de las anteriores). El acceso lo decide el SP con el usuario del token.</summary>
public class ObtenerHistorialEquipoMovilCasoDeUso(IHistorialEquipoMovilRepositorio repositorio)
{
    public Task<RespuestaDto<HistorialEquipoMovilDto>> EjecutarAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct = default) =>
        idUsuario <= 0 || idOs <= 0 || idOsEquipo <= 0
            ? Task.FromResult(new RespuestaDto<HistorialEquipoMovilDto>(1, "Servicio o equipo no encontrado."))
            : repositorio.ObtenerAsync(idUsuario, idOs, idOsEquipo, ct);
}
