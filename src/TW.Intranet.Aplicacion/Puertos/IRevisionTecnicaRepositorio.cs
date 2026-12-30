using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Revisión Técnica (HU-56 a HU-59) y Precotizaciones Técnicas del CRM (HU-60).</summary>
public interface IRevisionTecnicaRepositorio
{
    // Servicio Técnico › Revisión de Informes
    Task<RespuestaDto<BandejaInformesDto>> ObtenerBandejaAsync(FiltrosBandejaInformesDto filtros, bool exportar, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<DetalleInformeTecnicoDto>> ObtenerDetalleAsync(long idInforme, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<InformeGuardadoDto>> GuardarInformeAsync(long idInforme, GuardarInformeTecnicoDto datos, long idUsuario, CancellationToken ct);
    /// <summary>#4522 Previsualiza ensayos al cambiar L o I sin persistir: devuelve Error, EMP y Conformidad recalculados + resumen (resultadoGlobal, errorMaximo).</summary>
    Task<RespuestaDto<PrevisualizacionEnsayosInformeDto>> PrevisualizarEnsayosAsync(long idInforme, PrevisualizarEnsayosInformeDto datos, long idUsuario, CancellationToken ct);
    /// <summary>#4522 Resumen de versiones del informe original y, con version 1 o 2, la foto JSON de esa versión.</summary>
    Task<RespuestaDto<VersionesInformeConFotoDto>> ObtenerVersionesAsync(long idInforme, int? version, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<PrecotizacionGuardadaDto>> GuardarPrecotizacionAsync(long idInforme, GuardarPrecotizacionInformeDto datos, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<PreparacionRevisionInformeDto>> PrepararRevisionAsync(long idInforme, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<InformeRevisadoDto>> RegistrarRevisionAsync(long idInforme, string? nota, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<HistorialInformeDto>> ObtenerHistorialAsync(long idInforme, string? categoria, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<ObservacionSeguimientoInformeDto>>> ObtenerObservacionesSeguimientoAsync(long idInforme, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ArchivoEvidenciaMovilDto>> ObtenerArchivoFotoAsync(long idInforme, long idEvidencia, long idUsuario, CancellationToken ct);

    // Servicio Técnico › Informe Complementario (23/11/2026)
    Task<RespuestaDto<InformeComplementarioCreadoDto>> CrearComplementarioAsync(long idInforme, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<DetalleInformeComplementarioDto>> ObtenerComplementarioAsync(long idComplementario, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<InformeComplementarioGuardadoDto>> GuardarComplementarioAsync(long idComplementario, GuardarInformeComplementarioDto datos, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<FotoComplementarioSubidaDto>> RegistrarFotoComplementarioAsync(long idComplementario, string ruta, bool esVideo, string? momento,
                                                                                    string? descripcion, long? idObservacion, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ArchivoBorrableDto?>> QuitarFotoComplementarioAsync(long idComplementario, long idEvidencia, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<DescripcionFotoComplementarioDto>> ActualizarDescripcionFotoComplementarioAsync(long idComplementario, long idEvidencia, string? descripcion,
                                                                                                      long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ArchivoEvidenciaMovilDto>> ObtenerArchivoFotoComplementarioAsync(long idComplementario, long idEvidencia, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ComplementarioDescartadoDto>> DescartarComplementarioAsync(long idComplementario, long idUsuario, CancellationToken ct);

    // CRM › Precotizaciones Técnicas
    Task<RespuestaDto<BandejaPrecotizacionesDto>> ObtenerBandejaPrecotizacionesAsync(FiltrosPrecotizacionesDto filtros, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<DetallePrecotizacionDto>> ObtenerDetallePrecotizacionAsync(long idPrecotizacion, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<PrecargaPrecotizacionDto>> ObtenerPrecargaPrecotizacionAsync(long idPrecotizacion, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<PrecotizacionConvertidaDto>> ConvertirPrecotizacionAsync(long idPrecotizacion, long idPropuesta, long idUsuario, CancellationToken ct);
}
