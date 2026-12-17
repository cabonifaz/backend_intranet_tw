using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Conformidades del cliente por visita (programación) de una OS. Solo lectura.</summary>
public interface IConformidadesOsRepositorio
{
    Task<RespuestaDto<IReadOnlyList<ConformidadVisitaDto>>> ListarAsync(long idOs, long idUsuario, CancellationToken ct);

    /// <summary>Ruta interna del PDF de la constancia (tipo pdf) o de la foto del formato físico (tipo foto).</summary>
    Task<RespuestaDto<string>> ObtenerRutaArchivoAsync(long idOs, long idConstancia, string tipo, long idUsuario, CancellationToken ct);
}
