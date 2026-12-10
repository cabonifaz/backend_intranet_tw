using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

public interface IFirmaEnlaceRepositorio
{
    Task<RespuestaDto<EnlaceFirmaDto>> CrearAsync(long idUsuario, long idOs, string token, CancellationToken ct);
    Task<RespuestaDto<EnlaceFirmaDto>> CrearResponsableAsync(long idUsuario, long idOs, string clave, string token, CancellationToken ct);
    Task<RespuestaDto<ContextoFirmaPublicaDto>> ObtenerAsync(string token, CancellationToken ct);
    Task<RespuestaDto<FirmanteEnlaceDto>> FirmarAsync(string token, string trazos, string hash, string nombre, string? ip, CancellationToken ct);
}

public interface IGeneradorQr
{
    byte[] Png(string texto);
}
