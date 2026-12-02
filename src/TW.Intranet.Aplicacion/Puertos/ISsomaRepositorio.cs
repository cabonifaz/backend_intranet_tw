using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>M10 SSOMA (refactor 01/12/2026). Un error de regla llega como IdTipoMensaje 1; si el mensaje empieza con "[409] " la API responde 409.</summary>
public interface ISsomaRepositorio
{
    // HU-46 Catálogo de requisitos
    Task<RespuestaDto<IReadOnlyList<RequisitoSsomaDto>>> ListarRequisitosAsync(FiltrosRequisitosSsomaDto filtros, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RequisitoSsomaDto>> GuardarRequisitoAsync(long idRequisito, string? nombre, string? tipo, string? area, bool? tieneVigencia,
                                                                int? vigenciaMeses, string? descripcion, string? estado, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RequisitoSsomaEliminadoDto>> EliminarRequisitoAsync(long idRequisito, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<HistorialRequisitoSsomaDto>>> ObtenerHistorialRequisitoAsync(long idRequisito, long idUsuario, CancellationToken ct);

    // HU-47 Matriz Cliente × Servicio
    Task<RespuestaDto<MatrizSsomaDto>> ObtenerMatrizAsync(string? busqueda, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<CeldaMatrizDto>> ObtenerCeldaAsync(long idCliente, long idTipoServicio, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<CeldaMatrizGuardadaDto>> GuardarCeldaAsync(long idCliente, long idTipoServicio, IReadOnlyList<long> requisitos, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<MatrizCopiadaDto>> CopiarMatrizAsync(long idClienteOrigen, long idClienteDestino, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<ClienteSinMatrizDto>>> ListarClientesSinMatrizAsync(long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<HistorialCeldaMatrizDto>>> ObtenerHistorialCeldaAsync(long idCelda, long idUsuario, CancellationToken ct);
}
