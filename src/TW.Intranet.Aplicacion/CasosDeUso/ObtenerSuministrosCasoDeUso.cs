using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

public class ObtenerSuministrosCasoDeUso(ISuministrosRepositorio repositorio)
{
    /// <summary>idArea / idRequerimiento (opcionales, #4 reunión 14/12): filtran los suministros de clase servicio por el área
    /// a derivar de la RQ (Comercial → aplicaServicio, Metrología → aplicaMetrologia). Las demás clases no se filtran.</summary>
    public Task<RespuestaDto<SuministrosPaginadoDto>> EjecutarAsync(
        string? busqueda, string? clase, string? tipo, string? estado, bool soloEnPropuestas, bool excluirServicios,
        int pagina, int porPagina, CancellationToken ct = default, int? idArea = null, long? idRequerimiento = null)
        => repositorio.ObtenerSuministrosAsync(
            busqueda, clase, tipo, estado, soloEnPropuestas, excluirServicios,
            Math.Max(pagina, 1), Math.Clamp(porPagina, 1, 1000), ct,
            idArea is > 0 ? idArea : null, idRequerimiento is > 0 ? idRequerimiento : null);
}
