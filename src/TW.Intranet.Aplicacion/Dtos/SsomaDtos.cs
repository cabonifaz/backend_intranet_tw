namespace TW.Intranet.Aplicacion.Dtos;

// ══════════════════════ M10 SSOMA (refactor 01/12/2026) ══════════════════════
// Fase 1 — HU-46 Catálogo de requisitos.

/// <summary>Requisito del catálogo SSOMA. Tipo: personal · proyecto · empresa. Área: ssoma · contabilidad.</summary>
public record RequisitoSsomaDto(
    long IdRequisito,
    string Nombre,
    string Tipo,
    string AreaResponsable,
    bool TieneVigencia,
    int? VigenciaMeses,
    string? Descripcion,
    string Estado,
    /// <summary>Celdas de la matriz Cliente × Servicio que lo exigen.</summary>
    int NCeldas,
    /// <summary>true = está en uso: no se puede eliminar ni cambiar el tipo o el área (solo inactivar).</summary>
    bool EnUso,
    string? CreadoPor,
    DateTime? CreadoEn,
    string? ModificadoPor,
    DateTime? ModificadoEn);

/// <summary>Cuerpo de POST (crear): nombre, tipo y área obligatorios.</summary>
public class CrearRequisitoSsomaDto
{
    public string? Nombre          { get; set; }
    public string? Tipo            { get; set; }
    public string? AreaResponsable { get; set; }
    public bool    TieneVigencia   { get; set; }
    public int?    VigenciaMeses   { get; set; }
    public string? Descripcion     { get; set; }
}

/// <summary>Cuerpo de PATCH (editar): solo se cambian los campos enviados (null = no cambia). Descripcion "" la borra.</summary>
public class EditarRequisitoSsomaDto
{
    public string? Nombre          { get; set; }
    public string? Tipo            { get; set; }
    public string? AreaResponsable { get; set; }
    public bool?   TieneVigencia   { get; set; }
    public int?    VigenciaMeses   { get; set; }
    public string? Descripcion     { get; set; }
    public string? Estado          { get; set; }
}

public record FiltrosRequisitosSsomaDto(string? Tipo, string? Area, string? Estado, string? Busqueda);

public record HistorialRequisitoSsomaDto(long IdHistorial, string Campo, string? ValorAnterior, string? ValorNuevo, long IdUsuario, string? Usuario, DateTime Fecha);

public record RequisitoSsomaEliminadoDto(long IdRequisito);

// Fase 2 — HU-47 Matriz Cliente × Servicio.

public record TipoServicioMatrizDto(long IdTipoServicio, string Nombre);

/// <summary>Celda de la grilla con su conteo. Las celdas que no vienen en la lista están sin configurar.</summary>
public record CeldaMatrizResumenDto(long IdCelda, long IdTipoServicio, bool Configurada, int NRequisitos, int NPersonal, int NProyecto, int NEmpresa, DateTime? ModificadoEn);

public record ClienteMatrizDto(long IdCliente, string RazonSocial, string? NombreComercial, string? Ruc, int NCeldasConfiguradas, IReadOnlyList<CeldaMatrizResumenDto> Celdas);

/// <summary>Grilla completa: columnas = tipos de servicio; filas = clientes activos.</summary>
public record MatrizSsomaDto(IReadOnlyList<TipoServicioMatrizDto> TiposServicio, IReadOnlyList<ClienteMatrizDto> Clientes);

/// <summary>Requisito del catálogo con la marca de si la celda lo exige.</summary>
public record RequisitoCeldaDto(long IdRequisito, string Nombre, string Tipo, string AreaResponsable, bool TieneVigencia, int? VigenciaMeses, string Estado, bool Marcado);

/// <summary>Detalle de una celda. IdCelda null = la celda aún no existe (sin configurar).</summary>
public record CeldaMatrizDto(long? IdCelda, long IdCliente, string RazonSocial, long IdTipoServicio, string TipoServicio, bool Configurada,
                             string? ModificadoPor, DateTime? ModificadoEn, IReadOnlyList<RequisitoCeldaDto> Requisitos);

/// <summary>Cuerpo de PUT celda: reemplaza los requisitos de la celda. Lista vacía = configurada sin requisitos.</summary>
public class GuardarCeldaMatrizDto
{
    public long        IdCliente      { get; set; }
    public long        IdTipoServicio { get; set; }
    public List<long>? Requisitos     { get; set; }
}

/// <summary>Resultado de guardar una celda. NOsActivas = OS emitidas o en curso del cliente + servicio (a re-validar).</summary>
public record CeldaMatrizGuardadaDto(long IdCelda, int Agregados, int Quitados, int NOsActivas, CeldaMatrizDto? Celda);

public class CopiarMatrizSsomaDto
{
    public long IdClienteOrigen  { get; set; }
    public long IdClienteDestino { get; set; }
}

public record MatrizCopiadaDto(int CeldasCopiadas, int CeldasVaciadas);

public record ClienteSinMatrizDto(long IdCliente, string RazonSocial, string? NombreComercial, string? Ruc, int NOsActivas);

// Fase 3 — HU-50 Expediente del Técnico · HU-66 Expediente TW.

/// <summary>Técnico en la lista del expediente. EstadoGlobal: completo · por_vencer · incompleto.</summary>
public record TecnicoSsomaDto(long IdTecnico, string Nombre, string? NumeroDocumento, string? Correo, string? Area, string? Cargo,
                              int NRequeridos, int NVigentes, int NPorVencer, int NVencidos, int NFaltantes,
                              string? ProximoVencimiento, string EstadoGlobal);

public record PerfilTecnicoSsomaDto(long IdTecnico, string Nombre, string? NumeroDocumento, string? Correo, string? Area, string? Cargo, string? Estado);

/// <summary>
/// Documento de un expediente (uno por requisito). IdDoc null = aún no cargado.
/// Estado técnico: vigente · por_vencer · vencido · faltante. Estado TW: vigente · por_vencer · vencido · no_cargado.
/// AreaResponsable (solo técnico) separa las 2 pestañas: ssoma · contabilidad. NClientes (solo TW): clientes que lo exigen.
/// </summary>
public record DocExpedienteSsomaDto(long IdRequisito, string Requisito, string? AreaResponsable, bool TieneVigencia, int? VigenciaMeses,
                                    string EstadoRequisito, long? IdDoc, int? Version, string? NombreArchivo, string? TipoContenido,
                                    long? TamanoBytes, string? FechaEmision, string? FechaVencimiento, string Estado, int? DiasParaVencer,
                                    int? NClientes, string? ActualizadoPor, DateTime? ActualizadoEn);

/// <summary>Celda de la matriz (cliente × servicio) para la que el técnico cumple todos los requisitos personales.</summary>
public record ClienteHabilitadoTecnicoDto(long IdCliente, string RazonSocial, long IdTipoServicio, string? TipoServicio, int NRequisitosPersonal);

public record ExpedienteTecnicoSsomaDto(PerfilTecnicoSsomaDto Perfil, IReadOnlyList<DocExpedienteSsomaDto> Documentos,
                                        IReadOnlyList<ClienteHabilitadoTecnicoDto> HabilitadoPara);

public record DocSsomaGuardadoDto(long IdDoc, int Version, long IdVersion, string? FechaVencimiento, string Estado);

public record VersionDocSsomaDto(long IdVersion, int Version, string NombreArchivo, string? TipoContenido, long TamanoBytes,
                                 string? FechaEmision, string? FechaVencimiento, string? Motivo, long IdUsuario, string? Usuario, DateTime SubidoEn);

public record ImpactoCeldaDocTwDto(long IdCliente, string RazonSocial, long IdTipoServicio, string? TipoServicio, int NOsActivas);

/// <summary>Cuántos clientes / celdas exigen el documento TW y cuántas OS activas se bloquearían si vence.</summary>
public record ImpactoDocTwDto(int NClientes, int NCeldas, int NOsActivas, IReadOnlyList<ImpactoCeldaDocTwDto> Detalle);

// Fase 4 — HU-67 Homologaciones.

/// <summary>Homologación por cliente × servicio. Estado: vigente · por_vencer · vencida. NOsActivas = OS emitidas o en curso que cubre.</summary>
public record HomologacionSsomaDto(long IdHomologacion, long IdCliente, string RazonSocial, long IdTipoServicio, string? TipoServicio, int Version,
                                   string NombreArchivo, string? TipoContenido, long TamanoBytes, string? FechaEmision, string? FechaVencimiento,
                                   string? Nota, string Estado, int DiasParaVencer, int NOsActivas, string? ActualizadoPor, DateTime? ActualizadoEn);

public record HomologacionGuardadaDto(long IdHomologacion, int Version, long IdVersion, long IdCliente, long IdTipoServicio, string Estado);

// Fase 5 — Motor de validación automática.

/// <summary>OS/OM cuyo estado SSOMA cambió (o quedó con alerta: enviada al cliente y dejó de cumplir) tras una re-validación.</summary>
public record CambioEstadoSsomaDto(long IdOs, string? Numero, string? Tipo, string? EstadoAnterior, string? EstadoNuevo, bool Alerta);

public record RevalidacionSsomaDto(int NEvaluadas, int NCambios, int NAlertas, IReadOnlyList<CambioEstadoSsomaDto> Cambios);

/// <summary>
/// Resumen SSOMA de una OS/OM (chip y tab SSOMA). TieneValidacion false = orden anterior al nuevo M10 (programada o en curso).
/// EstadoSsoma: pendiente_ssoma · habilitada_ssoma · habilitada_con_excepcion · enviada_cliente · aceptada_cliente.
/// </summary>
public record ValidacionSsomaOsDto(long IdOs, string? Numero, string? Tipo, long IdCliente, long? IdTipoServicio, bool TieneValidacion,
                                   string? EstadoSsoma, bool SinMatriz, bool PersonalOk, bool ProyectoOk, bool EmpresaOk, int TecnicosHabilitados,
                                   long? IdHomologacion, string? HomologacionVence, long? IdUsuarioAsignado, string? UsuarioAsignado,
                                   DateTime? ValidadoEn, DateTime? EstadoDesde);

// Fase 6 — HU-48 Bandeja · HU-49 Ficha OS SSOMA.

public record FiltrosBandejaSsomaDto(string? Estado, long? IdCliente, long? IdTipoServicio, bool SoloMias, string? Alerta, string? Busqueda,
                                     int Pagina = 1, int Tamano = 20);

public record KpisBandejaSsomaDto(int Total, int PendienteSsoma, int HabilitadaSsoma, int HabilitadaConExcepcion, int EnviadaCliente,
                                  int AceptadaCliente, int SinMatriz, int SinTipoServicio, int SinAsignar, int Mias);

public record FilaBandejaSsomaDto(long IdOs, string? Numero, string? Tipo, string? EstadoOs, DateTime? FechaEmision,
                                  string? FechaProgramadaDesde, string? FechaProgramadaHasta, long IdCliente, string? RazonSocial,
                                  long? IdTipoServicio, string? TipoServicio, string EstadoSsoma, bool SinMatriz, bool PersonalOk,
                                  bool ProyectoOk, bool EmpresaOk, int TecnicosHabilitados, bool ConHomologacion,
                                  long? IdUsuarioAsignado, string? UsuarioAsignado, DateTime? EstadoDesde, int DiasEnEstado);

public record BandejaSsomaDto(KpisBandejaSsomaDto Kpis, int Total, int Pagina, int Tamano, IReadOnlyList<FilaBandejaSsomaDto> Filas);

public record CabeceraFichaSsomaDto(long IdOs, string? Numero, string? Tipo, string? EstadoOs, DateTime? FechaEmision,
                                    string? FechaProgramadaDesde, string? FechaProgramadaHasta, long IdCliente, string? RazonSocial, string? Ruc,
                                    long? IdSede, string? Sede, long? IdTipoServicio, string? TipoServicio, bool TieneValidacion,
                                    string? EstadoSsoma, bool SinMatriz, bool PersonalOk, bool ProyectoOk, bool EmpresaOk, int TecnicosHabilitados,
                                    long? IdHomologacion, string? HomologacionVence, string? HomologacionArchivo,
                                    long? IdUsuarioAsignado, string? UsuarioAsignado, DateTime? ValidadoEn, DateTime? EstadoDesde);

/// <summary>
/// Requisito de la celda con su cumplimiento. Estado: personal → cumple · sin_tecnicos; proyecto → cubierto_homologacion · cargado · observado · faltante;
/// empresa → vigente · por_vencer · vencido · no_cargado. IdDoc: documento de proyecto (proyecto) o documento TW (empresa).
/// </summary>
public record RequisitoFichaSsomaDto(long IdRequisito, string Nombre, string Tipo, string? AreaResponsable, bool TieneVigencia, bool Cumple,
                                     string Estado, int? NTecnicos, long? IdDoc, string? NombreArchivo, string? FechaVencimiento,
                                     DateTime? SubidoEn, string? ComentarioObservacion, string? FechaObservacion);

public record TecnicoHabilitadoSsomaDto(long IdTecnico, string Nombre, string? Cargo, string? Area);

/// <summary>Evento de la línea de tiempo. Payload: JSON con el contexto del evento.</summary>
public record EventoSsomaDto(long IdEvento, string Tipo, long? IdUsuario, string? Usuario, DateTime RegistradoEn, string? Payload);

/// <summary>Ficha SSOMA de la OS (también el Modal Detalle de la bandeja: Resumen = Cabecera, Requisitos detallados, Historial).</summary>
public record FichaSsomaOsDto(CabeceraFichaSsomaDto Cabecera, IReadOnlyList<RequisitoFichaSsomaDto> Requisitos,
                              IReadOnlyList<TecnicoHabilitadoSsomaDto> TecnicosHabilitados, IReadOnlyList<EventoSsomaDto> Historial);

public record DocProyectoGuardadoDto(long IdDocProyecto, bool Reemplazo);

public record UsuarioAsignadoSsomaDto(long? IdUsuarioAsignado, string? UsuarioAsignado);

public record TipoServicioAsignadoSsomaDto(long IdTipoServicio, string? TipoServicio);

public class AsignarUsuarioSsomaDto { public long? IdUsuario { get; set; } }

public class AsignarTipoServicioSsomaDto { public long IdTipoServicio { get; set; } }

/// <summary>Ruta interna del archivo (no se expone al front).</summary>
public record RutaDocSsomaDto(string Ruta, string NombreArchivo, string TipoContenido);

/// <summary>Accion: agrego · quito · copio.</summary>
public record HistorialCeldaMatrizDto(long IdHistorial, string Accion, long? IdRequisito, string? Requisito, string? TipoRequisito, string? Detalle,
                                      long IdUsuario, string? Usuario, DateTime Fecha);
