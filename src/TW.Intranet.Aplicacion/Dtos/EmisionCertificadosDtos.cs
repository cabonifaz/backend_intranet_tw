namespace TW.Intranet.Aplicacion.Dtos;

// ── M17 Emisión de Certificados (HU-98 a HU-101, Sprint 6) · Jefe de Metrología ─────────────────────────────────────
// Estado del equipo en M17: creado (sin metrólogo) · asignado (con metrólogo) · finalizado (certificado subido).
// Fechas en hora de Lima.

// HU-98 Bandeja

public record FiltrosBandejaCertificadosDto(string? Q, string? Estado, long? IdMetrologo, string? Lugar, DateOnly? Desde, DateOnly? Hasta,
                                            int Pagina = 1, int Limite = 20);

public record KpisBandejaCertificadosDto(int OmEmitidas, int Instrumentos, int EnCalibracion, int SinCertificado);

/// <summary>Lugar: laboratorio (la OM tiene recepción de equipos) o in_situ. PsmRq: N° de RQ.</summary>
public record FilaBandejaCertificadosDto(long IdOm, string NumeroOm, string? EstadoOm, DateTime? FechaEmision, long IdCliente, string? Cliente,
                                         string? Ruc, string? PsmRq, string Lugar, long? IdMetrologo, string? Metrologo, int NEquipos,
                                         int NEquiposCalibrados, int NEnCalibracion, int NCertificadosSubidos, int NCertificadosEnviados);

public record BandejaCertificadosDto(KpisBandejaCertificadosDto Kpis, IReadOnlyList<FilaBandejaCertificadosDto> Filas, int Total, int Pagina, int Limite);

// HU-99 Resumen y equipos

public record CabeceraOmCertificadosDto(long IdOm, string NumeroOm, string? EstadoOm, DateTime? FechaEmision, long IdCliente, string? Cliente,
                                        string? Ruc, string? PsmRq, string Lugar, long? IdMetrologo, string? Metrologo, long? IdContacto,
                                        string? Contacto, string? ContactoCorreo, string? ContactoTelefono, long? IdSede, string? Sede);

/// <summary>Asignados incluye los finalizados. Avance por estado: Creados / EnEstadoAsignado / Finalizados.</summary>
public record KpisOmCertificadosDto(int Instrumentos, int Asignados, int Finalizados, int Creados, int EnEstadoAsignado, int Calibrados,
                                    int EnCalibracion, int Enviados);

public record CertificadosPorTipoDto(int? IdTipoCertificado, string? TipoCertificado, int Cantidad);

/// <summary>Tipo: recepcion · correlativo_asignado · inicio_calibracion · ensayos_cerrados · certificado_subido · certificado_enviado.</summary>
public record ActividadOmCertificadosDto(DateTime? Fecha, string Tipo, string? Descripcion, long? IdOsEquipo, string? Usuario);

public record ResumenOmCertificadosDto(CabeceraOmCertificadosDto Cabecera, KpisOmCertificadosDto Kpis, IReadOnlyList<CertificadosPorTipoDto> CertificadosPorTipo,
                                       IReadOnlyList<ActividadOmCertificadosDto> ActividadReciente);

/// <summary>
/// Equipo de la OM. Estado: creado · asignado · finalizado. PuedeSubirCertificado + MotivoBloqueo. NumeroCertificadoApp: el que el técnico
/// guardó en la app (el nombre del archivo debe coincidir). Resultado: conforme · no_conforme (null si no cerró ensayos).
/// Todas las fechas son automáticas (vienen de la app o de la intranet).
/// </summary>
public record EquipoOmCertificadoDto(long IdOsEquipo, long IdEquipo, string? Numero, string? Nombre, string? Tipo, string? Marca, string? Modelo,
                                     string? Serie, string? Alcance, string? Escala, string? PuntosCalibracion, long? IdMetrologo, string? Metrologo,
                                     string Estado, bool Calibrado, bool EnCalibracion, bool PuedeSubirCertificado, string? MotivoBloqueo,
                                     string? NumeroCertificadoApp, int? IdTipoCertificado, string? TipoCertificado, long? IdCertificadoOm,
                                     string? NumeroCertificado, string? Resultado, DateTime? FechaRecepcion, DateTime? FechaInicioCalibracion,
                                     DateTime? FechaFinCalibracion, DateTime? FechaEmisionCertificado, DateTime? FechaEnvioCliente);

// HU-100 Proceso de calibración

public record EquipoProcesoCalibracionDto(long IdOsEquipo, long IdEquipo, string? Numero, string? Nombre, string? Tipo, string? Marca, string? Modelo,
                                          string? Serie, string? Alcance, string? Escala, string? PuntosCalibracion, long? IdMetrologo, string? Metrologo,
                                          string Estado, bool PuedeSubirCertificado, string? MotivoBloqueo, long? IdInforme, string? NumeroInforme,
                                          string? Patron, string? Metodo, decimal? Incertidumbre, decimal? FactorK, decimal? ErrorMaximo,
                                          string? ErrorMaximoDetalle, string? Resultado, string? ErrorCriticoMotivo, string? NumeroCertificadoApp,
                                          int? IdTipoCertificado, string? TipoCertificado, long? IdCertificadoOm, string? NumeroCertificado,
                                          string? ArchivoCertificado);

/// <summary>Codigo: recepcion · asignacion · inicio_calibracion · variables_ambientales · fin_calibracion · certificado_subido · envio · entrega.</summary>
public record EtapaCalibracionDto(int Orden, string Codigo, string Nombre, DateTime? Fecha, bool Completada);

public record CondicionesAmbientalesDto(decimal? TemperaturaC, decimal? HumedadPct, decimal? PresionHpa, string? Procedencia, DateTime? RegistradoEn);

/// <summary>Patron = carga aplicada · Indicacion = lectura · Emp = tolerancia. Resultado: conforme · no_conforme.</summary>
public record LecturaCalibracionDto(long IdEnsayo, string? Tipo, int? Orden, string? Punto, decimal? Patron, decimal? Indicacion, decimal? Error,
                                    decimal? Emp, string? Resultado, bool Critico);

/// <summary>Origen: recepcion · calibracion. Se descarga con GET .../equipo/{idOsEquipo}/fotos/{origen}/{id}.</summary>
public record FotoCalibracionDto(string Origen, long Id, string? Codigo, bool EsVideo);

/// <summary>UrlCertificado: ruta relativa de la API para descargar el Excel (null si no se subió).</summary>
public record ProcesoCalibracionDto(EquipoProcesoCalibracionDto Equipo, IReadOnlyList<EtapaCalibracionDto> Etapas, CondicionesAmbientalesDto? CondicionesAmbientales,
                                    IReadOnlyList<LecturaCalibracionDto> Lecturas, IReadOnlyList<FotoCalibracionDto> Fotos, string? UrlCertificado = null);

// HU-101 Certificados

public record KpisCertificadosOmDto(int Subidos, int ListosParaSubir, int EnCalibracion, int EnviadosAlCliente, int PendientesEnvio);

/// <summary>Situacion: enviado · subido · listo_para_subir · en_calibracion · pendiente.</summary>
public record CertificadoOmDto(long IdOsEquipo, int Item, string? Equipo, string? Nombre, string? Serie, string Estado, string Situacion,
                               int? IdTipoCertificado, string? TipoCertificado, string? NumeroCertificado, long? IdCertificadoOm, string? NombreArchivo,
                               string? SubidoPor, DateTime? SubidoEn, DateTime? InicioCalibracion, DateTime? FinCalibracion, DateTime? EnviadoAlClienteEn,
                               bool PuedeSubirCertificado, string? MotivoBloqueo, string? Metrologo);

public record CertificadosOmDto(KpisCertificadosOmDto Kpis, IReadOnlyList<CertificadoOmDto> Certificados);

public record CertificadoSubidoDto(long IdCertificadoOm, long IdOsEquipo, string NumeroCertificado, int? IdTipoCertificado, int NEquipos, int NSubidos);

/// <summary>Body opcional del envío: destinatarios (si no vienen, el contacto de la OM) y mensaje.</summary>
public class EnviarCertificadosOmDto
{
    public List<string>? Destinatarios { get; set; }
    public string?       Mensaje       { get; set; }
}

public record CertificadoEnviadoDto(long IdCertificadoOm, long IdOsEquipo, string NumeroCertificado, DateTime? EnviadoAlClienteEn);

public record EnvioCertificadosOmDto(IReadOnlyList<CertificadoEnviadoDto> Enviados, IReadOnlyList<string> Destinatarios);

// Uso interno del back

public record PreparacionEnvioCertificadosDto(string? NumeroOm, string? Cliente, string? Contacto, string? ContactoCorreo, string? Usuario,
                                              string? CorreoUsuario, IReadOnlyList<ArchivoCertificadoEnvioDto> Certificados);

public record ArchivoCertificadoEnvioDto(long IdCertificadoOm, long IdOsEquipo, string NumeroCertificado, string? CodigoTw, string Ruta,
                                         string NombreArchivo, string? TipoContenido, long TamanoBytes);

public record RutaArchivoCertificadoDto(string Ruta, string NombreArchivo, string? TipoContenido);

// SignalR (om_{idOm} y permiso_emision_certificados)

public record CertificadoOmEventoDto(long IdOm, long? IdOsEquipo, string? NumeroCertificado, int? NEquipos = null, int? NSubidos = null);
