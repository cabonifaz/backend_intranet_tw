using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

public interface IFirmaEnlaceRepositorio
{
    /// <summary>idProgramacion: la visita (programación parcial); obligatoria si la OS va por visitas, NULL = por OS.</summary>
    Task<RespuestaDto<EnlaceFirmaDto>> CrearAsync(long idUsuario, long idOs, string token, CancellationToken ct, long? idProgramacion = null);
    Task<RespuestaDto<EnlaceFirmaDto>> CrearResponsableAsync(long idUsuario, long idOs, string clave, string token, CancellationToken ct, long? idProgramacion = null);
    Task<RespuestaDto<ContextoFirmaPublicaDto>> ObtenerAsync(string token, CancellationToken ct);
    Task<RespuestaDto<FirmanteEnlaceDto>> FirmarAsync(string token, string trazos, string hash, string nombre, string? ip, CancellationToken ct);
}

public interface IGeneradorQr
{
    byte[] Png(string texto);
}
