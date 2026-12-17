using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

public interface ICierreOsMovilRepositorio
{
    Task<RespuestaDto<CierreOsMovilDto>> ObtenerAsync(long idUsuario, long idOs, CancellationToken ct);
    Task<RespuestaDto<bool>> SolicitarAsync(long idUsuario, long idOs, string motivo, CancellationToken ct);
}
