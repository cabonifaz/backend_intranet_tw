using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Registro de llegada con validación GPS de la app móvil (App Mobile HU-06).</summary>
public interface ILlegadaMovilRepositorio
{
    /// <summary>idProgramacion: la visita (programación parcial); null = la del técnico de hoy o la OS completa.</summary>
    Task<RespuestaDto<LlegadaMovilDto>> ObtenerAsync(long idUsuario, long idOs, CancellationToken ct, long? idProgramacion = null);

    Task<RespuestaDto<ValidacionLlegadaMovilDto>> ValidarAsync(
        long idUsuario, long idOs, decimal latitud, decimal longitud, decimal precisionMetros, CancellationToken ct);

    /// <summary>capturadoUtc: hora (UTC, sin zona) en que el técnico confirmó en el teléfono; null = la hora del servidor.</summary>
    Task<RespuestaDto<ResultadoLlegadaMovilDto>> RegistrarAsync(
        long idUsuario, long idOs, decimal latitud, decimal longitud, decimal precisionMetros, DateTime? capturadoUtc, CancellationToken ct,
        long? idProgramacion = null);
}
