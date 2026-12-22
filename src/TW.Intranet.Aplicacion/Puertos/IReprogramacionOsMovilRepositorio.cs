using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

public interface IReprogramacionOsMovilRepositorio
{
    Task<RespuestaDto<ReprogramacionOsMovilDto>> ObtenerAsync(long idUsuario, long idOs, CancellationToken ct);
    Task<RespuestaDto<bool>> SolicitarAsync(long idUsuario, long idOs, DateOnly fecha, TimeOnly horaInicio, TimeOnly horaFin, string motivo, CancellationToken ct);
}
