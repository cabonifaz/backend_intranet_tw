using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

public interface ISuministrosRepositorio
{
    Task<RespuestaDto<SuministrosPaginadoDto>> ObtenerSuministrosAsync(
        string? busqueda, string? clase, string? tipo, string? estado, bool soloEnPropuestas, bool excluirServicios,
        int pagina, int porPagina, CancellationToken ct, int? idArea = null, long? idRequerimiento = null);

    Task<RespuestaDto<SuministroDetalleDto>> ObtenerSuministroPorIdAsync(
        long idSuministro, CancellationToken ct);

    Task<RespuestaDto<long>> GuardarSuministroAsync(
        GuardarSuministroDto dto, long idUsuario, CancellationToken ct);

    Task<RespuestaDto<object>> CambiarEstadoSuministroAsync(
        long idSuministro, string estado, long idUsuario, CancellationToken ct);

    // #4482 Tipos de servicio base
    Task<RespuestaDto<List<TipoServicioBaseDto>>> ListarTiposServicioBaseAsync(CancellationToken ct);

    // #4482 Tipos de Suministro con sus tipos de servicio base (migración 147)
    Task<RespuestaDto<List<TipoSuministroDto>>> ListarTiposSuministroAsync(string? clase, int? idTipo, CancellationToken ct);

    Task<RespuestaDto<TipoSuministroDto>> GuardarTipoSuministroAsync(
        int idTipo, string? nombre, string? codigo, string? clase, IReadOnlyList<int>? idsTipos, long idUsuario, CancellationToken ct);

    Task<RespuestaDto<object>> EliminarTipoSuministroAsync(int idTipo, long idUsuario, CancellationToken ct);
}
