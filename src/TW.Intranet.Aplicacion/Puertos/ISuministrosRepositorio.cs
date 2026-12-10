using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

public interface ISuministrosRepositorio
{
    Task<RespuestaDto<SuministrosPaginadoDto>> ObtenerSuministrosAsync(
        string? busqueda, string? clase, string? tipo, string? estado, bool soloEnPropuestas, bool excluirServicios,
        int pagina, int porPagina, CancellationToken ct);

    Task<RespuestaDto<SuministroDetalleDto>> ObtenerSuministroPorIdAsync(
        long idSuministro, CancellationToken ct);

    Task<RespuestaDto<long>> GuardarSuministroAsync(
        GuardarSuministroDto dto, long idUsuario, CancellationToken ct);

    Task<RespuestaDto<object>> CambiarEstadoSuministroAsync(
        long idSuministro, string estado, long idUsuario, CancellationToken ct);

    // #4482 Tipos de servicio base
    Task<RespuestaDto<List<TipoServicioBaseDto>>> ListarTiposServicioBaseAsync(CancellationToken ct);

    Task<RespuestaDto<object>> GuardarTiposServicioSuministroAsync(
        long idSuministro, string clase, IReadOnlyList<int> idsTipos, bool soloValidar, long idUsuario, CancellationToken ct);
}
