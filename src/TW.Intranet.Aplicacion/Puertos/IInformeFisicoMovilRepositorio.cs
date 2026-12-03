using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Lectura con IA del informe a mano (App Mobile). Todo sale de procedimientos almacenados con el acceso del técnico a la OS.</summary>
public interface IInformeFisicoMovilRepositorio
{
    /// <summary>Hojas válidas del informe a mano (hasta 4) y el límite de uso; mensaje 1 si no hay foto, no es su OS o leyó demasiadas veces.</summary>
    Task<RespuestaDto<HojasInformeFisicoDto>> ObtenerHojasAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct);

    Task<RespuestaDto<LecturaGuardadaInformeFisicoDto>> GuardarAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, int hojas, string datosJson, string? motor, CancellationToken ct);

    /// <summary>La última lectura del equipo; Datos = null si aún no se leyó.</summary>
    Task<RespuestaDto<LecturaGuardadaInformeFisicoDto?>> ObtenerUltimaAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct);
}

/// <summary>Lee con IA (Gemini) las hojas del informe a mano: variables ambientales y ensayos. Sin API key responde Error y nada se bloquea.</summary>
public interface ILectorInformeFisicoIa
{
    Task<ResultadoLecturaInformeIa> LeerAsync(IReadOnlyList<byte[]> hojasJpeg, CancellationToken ct);
}
