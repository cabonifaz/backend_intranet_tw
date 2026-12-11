using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>#4487 M10 SSOMA · Pólizas SCTR. Cada SP valida el permiso (ssoma_expediente_ver / ssoma_expediente_gestionar).</summary>
public interface ISctrSsomaRepositorio
{
    Task<RespuestaDto<ListadoSctrSsomaDto>> ListarAsync(FiltrosSctrSsomaDto filtros, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<FichaSctrSsomaDto>> ObtenerAsync(long idSctr, long idUsuario, CancellationToken ct);

    /// <summary>idSctr 0 = crear. ruta null al editar = se mantiene el documento. soloValidar = solo valida, no escribe.</summary>
    Task<RespuestaDto<SctrGuardadaDto>> GuardarAsync(long idSctr, string? proveedor, string? numeroPoliza, DateOnly? fechaInicio, DateOnly? fechaFin,
                                                     IReadOnlyList<long> idsTecnicos, string? observaciones, string? ruta, string? nombreArchivo,
                                                     string? tipoContenido, long tamanoBytes, bool soloValidar, long idUsuario, CancellationToken ct);

    Task<RespuestaDto<SctrAnuladaDto>> AnularAsync(long idSctr, string? motivo, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<HistorialSctrDto>>> HistorialAsync(long idSctr, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RutaDocSsomaDto>> ObtenerArchivoAsync(long idSctr, long idUsuario, CancellationToken ct);
}
