using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>M17 Emisión de Certificados (HU-98 a HU-101). Cada SP valida el permiso con FN_PermisoAccion.</summary>
public interface IEmisionCertificadosRepositorio
{
    Task<RespuestaDto<BandejaCertificadosDto>> ListarBandejaAsync(FiltrosBandejaCertificadosDto f, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ResumenOmCertificadosDto>> ObtenerResumenAsync(long idOm, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<EquipoOmCertificadoDto>>> ListarEquiposAsync(long idOm, string? estado, string? q, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ProcesoCalibracionDto>> ObtenerProcesoAsync(long idOm, long idOsEquipo, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<CertificadosOmDto>> ListarCertificadosAsync(long idOm, string? situacion, int? idTipoCertificado, long idUsuario, CancellationToken ct);

    /// <summary>soloValidar = true: solo valida el N° (ruta y nombre pueden ir vacíos).</summary>
    Task<RespuestaDto<CertificadoSubidoDto>> GuardarCertificadoAsync(long idOm, long idOsEquipo, int? idTipoCertificado, string numeroCandidato,
                                                                     string? ruta, string? nombreArchivo, string? tipoContenido, long tamanoBytes,
                                                                     bool soloValidar, long idUsuario, CancellationToken ct);

    /// <summary>idOsEquipo null: todos los subidos pendientes de envío.</summary>
    Task<RespuestaDto<PreparacionEnvioCertificadosDto>> PrepararEnvioAsync(long idOm, long? idOsEquipo, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<CertificadoEnviadoDto>>> RegistrarEnvioAsync(long idOm, string idsJson, string enviadoA, string? idMensaje,
                                                                                 long idUsuario, CancellationToken ct);

    /// <summary>origen: certificado · recepcion · calibracion.</summary>
    Task<RespuestaDto<RutaArchivoCertificadoDto>> ObtenerArchivoAsync(long idOm, long idOsEquipo, string origen, long? id, long idUsuario, CancellationToken ct);
}
