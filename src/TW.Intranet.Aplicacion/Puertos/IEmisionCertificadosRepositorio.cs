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

    /// <summary>soloValidar = true: solo valida el N° (ruta y nombre pueden ir vacíos). reemplazar = true: actualiza el certificado ya subido.</summary>
    Task<RespuestaDto<CertificadoSubidoDto>> GuardarCertificadoAsync(long idOm, long idOsEquipo, int? idTipoCertificado, string numeroCandidato,
                                                                     string? ruta, string? nombreArchivo, string? tipoContenido, long tamanoBytes,
                                                                     bool soloValidar, bool reemplazar, long idUsuario, CancellationToken ct);

    /// <summary>Uso interno (eventos en tiempo real): avance de la orden y, si se indica, si el equipo quedó listo para subir.</summary>
    Task<RespuestaDto<AvanceOmCertificadosDto>> ObtenerAvanceAsync(long idOs, long? idOsEquipo, CancellationToken ct);

    /// <summary>idOsEquipo null: todos los subidos pendientes de envío.</summary>
    Task<RespuestaDto<PreparacionEnvioCertificadosDto>> PrepararEnvioAsync(long idOm, long? idOsEquipo, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<CertificadoEnviadoDto>>> RegistrarEnvioAsync(long idOm, string idsJson, string enviadoA, string? idMensaje,
                                                                                 long idUsuario, CancellationToken ct);

    /// <summary>#4512 fase B: plantilla del correo de envío (Datos null si no hay texto base predeterminado activo).</summary>
    Task<RespuestaDto<PlantillaCorreoCertificadoDto>> ObtenerPlantillaCorreoAsync(CancellationToken ct);

    /// <summary>origen: certificado · recepcion · calibracion.</summary>
    Task<RespuestaDto<RutaArchivoCertificadoDto>> ObtenerArchivoAsync(long idOm, long idOsEquipo, string origen, long? id, long idUsuario, CancellationToken ct);
}
