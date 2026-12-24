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
    DateTime? ModificadoEn)
{
    /// <summary>#4487: true = requisito SCTR. Es especial: no se elimina, sigue siendo personal con vigencia y no admite subida manual.</summary>
    public bool EsSctr { get; init; }
}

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
                                    int? NClientes, string? ActualizadoPor, DateTime? ActualizadoEn)
{
    /// <summary>#4487: true = documento SCTR, proyectado desde la póliza vigente. El front no ofrece "Subir": ofrece "Vincular a póliza SCTR".</summary>
    public bool EsSctr { get; init; }
}

/// <summary>Celda de la matriz (cliente × servicio) para la que el técnico cumple todos los requisitos personales.</summary>
public record ClienteHabilitadoTecnicoDto(long IdCliente, string RazonSocial, long IdTipoServicio, string? TipoServicio, int NRequisitosPersonal);

public record ExpedienteTecnicoSsomaDto(PerfilTecnicoSsomaDto Perfil, IReadOnlyList<DocExpedienteSsomaDto> Documentos,
                                        IReadOnlyList<ClienteHabilitadoTecnicoDto> HabilitadoPara);

/// <summary>
/// Evento del historial del expediente del técnico. Tipo: doc_subido · doc_reemplazado · solicitud_contabilidad · doc_vencido.
/// IdEvento es correlativo dentro de la respuesta. Usuario null en doc_vencido.
/// </summary>
public record EventoExpedienteTecnicoDto(long IdEvento, string Tipo, DateTime Fecha, string? Usuario, string Descripcion,
                                         long? IdRequisito, long? IdDoc);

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

/// <summary>HabilitadasHoy: OS que hoy pasaron a habilitada_ssoma o habilitada_con_excepcion.</summary>
public record KpisBandejaSsomaDto(int Total, int PendienteSsoma, int HabilitadaSsoma, int HabilitadaConExcepcion, int EnviadaCliente,
                                  int AceptadaCliente, int SinMatriz, int SinTipoServicio, int SinAsignar, int Mias, int HabilitadasHoy);

/// <summary>RequisitosFaltantes: requisitos individuales de la celda sin cumplir (personal + proyecto + empresa); 0 sin matriz.</summary>
public record FilaBandejaSsomaDto(long IdOs, string? Numero, string? Tipo, string? EstadoOs, DateTime? FechaEmision,
                                  string? FechaProgramadaDesde, string? FechaProgramadaHasta, long IdCliente, string? RazonSocial,
                                  long? IdTipoServicio, string? TipoServicio, string EstadoSsoma, bool SinMatriz, bool PersonalOk,
                                  bool ProyectoOk, bool EmpresaOk, int TecnicosHabilitados, bool ConHomologacion,
                                  long? IdUsuarioAsignado, string? UsuarioAsignado, DateTime? EstadoDesde, int DiasEnEstado,
                                  int RequisitosFaltantes,
                                  // Flujo 14/12/2026: pre-asignación de Operaciones (técnicos tentativos que SSOMA habilita)
                                  string? FechaTentativa = null, string? TecnicosTentativos = null);

public record BandejaSsomaDto(KpisBandejaSsomaDto Kpis, int Total, int Pagina, int Tamano, IReadOnlyList<FilaBandejaSsomaDto> Filas);

public record CabeceraFichaSsomaDto(long IdOs, string? Numero, string? Tipo, string? EstadoOs, DateTime? FechaEmision,
                                    string? FechaProgramadaDesde, string? FechaProgramadaHasta, long IdCliente, string? RazonSocial, string? Ruc,
                                    long? IdSede, string? Sede, long? IdTipoServicio, string? TipoServicio, bool TieneValidacion,
                                    string? EstadoSsoma, bool SinMatriz, bool PersonalOk, bool ProyectoOk, bool EmpresaOk, int TecnicosHabilitados,
                                    long? IdHomologacion, string? HomologacionVence, string? HomologacionArchivo,
                                    long? IdUsuarioAsignado, string? UsuarioAsignado, DateTime? ValidadoEn, DateTime? EstadoDesde,
                                    // Flujo 14/12/2026: pre-asignación vigente de Operaciones (null = sin pre-asignación)
                                    long? IdPreasignacion = null, string? FechaTentativa = null, string? HoraInicioTentativa = null,
                                    string? HoraFinTentativa = null, string? ObservacionesPreasignacion = null, string? PreasignadoPor = null);

/// <summary>
/// Requisito de la celda con su cumplimiento. Estado: personal → cumple · sin_tecnicos; proyecto → cubierto_homologacion · cargado · observado · faltante;
/// empresa → vigente · por_vencer · vencido · no_cargado. IdDoc: documento de proyecto (proyecto) o documento TW (empresa).
/// </summary>
public record RequisitoFichaSsomaDto(long IdRequisito, string Nombre, string Tipo, string? AreaResponsable, bool TieneVigencia, bool Cumple,
                                     string Estado, int? NTecnicos, long? IdDoc, string? NombreArchivo, string? FechaVencimiento,
                                     DateTime? SubidoEn, string? ComentarioObservacion, string? FechaObservacion);

/// <summary>Técnico de la ficha. Con pre-asignación (14/12/2026): Tentativo = true, Rol principal/apoyo y Cumple indica si tiene
/// todos los requisitos personales de la celda (si no, SSOMA puede devolver la OS a Operaciones).</summary>
public record TecnicoHabilitadoSsomaDto(long IdTecnico, string Nombre, string? Cargo, string? Area,
                                        string? Rol = null, bool Tentativo = false, bool Cumple = true, string? Motivo = null);

/// <summary>Técnico tentativo de Operaciones en la ficha SSOMA (14/12/2026). Motivo: requisitos personales que le faltan (null si cumple).</summary>
public record TecnicoTentativoSsomaDto(long IdTecnico, string Nombre, string? Cargo, string? Rol, bool Cumple, string? Motivo);

/// <summary>Evento de la línea de tiempo. Payload: JSON con el contexto del evento.</summary>
public record EventoSsomaDto(long IdEvento, string Tipo, long? IdUsuario, string? Usuario, DateTime RegistradoEn, string? Payload);

/// <summary>
/// Ficha SSOMA de la OS (también el Modal Detalle de la bandeja: Resumen = Cabecera, Requisitos detallados, Historial).
/// Excepcion: la última autorizada (null si no hubo). EnvioActivo: el envío al cliente esperando respuesta (null si no hay).
/// </summary>
public record FichaSsomaOsDto(CabeceraFichaSsomaDto Cabecera, IReadOnlyList<RequisitoFichaSsomaDto> Requisitos,
                              IReadOnlyList<TecnicoHabilitadoSsomaDto> TecnicosHabilitados, IReadOnlyList<EventoSsomaDto> Historial,
                              ExcepcionSsomaDto? Excepcion = null, EnvioActivoSsomaDto? EnvioActivo = null,
                              IReadOnlyList<TecnicoTentativoSsomaDto>? TecnicosTentativos = null);

// Fase 7 — HU-68 Excepción · HU-69 Solicitud a Contabilidad · HU-73 Envío al cliente.

/// <summary>RequisitosIncumplidos: JSON [{idRequisito, tipo, nombre}].</summary>
public record ExcepcionSsomaDto(long IdExcepcion, string Motivo, string Sustento, string? RequisitosIncumplidos, DateTime RegistradoEn, string? AutorizadoPor);

/// <summary>Destinatarios: arreglo [{idContacto, email, nombre}] · DocsAdjuntos: arreglo [idDocProyecto] (viajan como arreglo JSON, no como texto).</summary>
public record EnvioActivoSsomaDto(long IdEnvio, DateTime FechaEnvio, System.Text.Json.JsonElement? Destinatarios,
                                  System.Text.Json.JsonElement? DocsAdjuntos, string? EstadoPrevio, string? EnviadoPor);

public record MotivoExcepcionSsomaDto(string Codigo, string Nombre);

public class RequisitoIncumplidoDto
{
    public long    IdRequisito { get; set; }
    public string? Tipo        { get; set; }
    public string? Nombre      { get; set; }
}

public class AutorizarExcepcionSsomaDto
{
    /// <summary>Código o nombre del catálogo MOTIVO_EXCEPCION_SSOMA.</summary>
    public string?                       Motivo                { get; set; }
    public string?                       Sustento              { get; set; }
    public List<RequisitoIncumplidoDto>? RequisitosIncumplidos { get; set; }
}

public record ExcepcionAutorizadaDto(long IdExcepcion, string EstadoSsoma);

public class DestinatarioEnvioSsomaDto
{
    public long?   IdContacto { get; set; }
    public string? Email      { get; set; }
    public string? Nombre     { get; set; }
}

public class EnviarClienteSsomaDto
{
    public List<DestinatarioEnvioSsomaDto>? Destinatarios { get; set; }
    /// <summary>Se recibe por compatibilidad y se ignora (#4488): el back envía siempre todos los documentos vigentes de proyecto y personal.</summary>
    public List<long>?                      DocsAdjuntos  { get; set; }
    public string?                          Mensaje       { get; set; }
}

/// <summary>UrlDescarga: link del correo (null si no hubo documentos) · EnlaceVenceEn: hora de Lima.</summary>
public record EnvioClienteRegistradoDto(long IdEnvio, string EstadoSsoma, string? UrlDescarga = null, DateTime? EnlaceVenceEn = null, int NDocumentos = 0);

/// <summary>#4488: conteos reales desduplicados por bloque, para los contadores del modal "Enviar al cliente".</summary>
public record PreviewEnvioClienteSsomaDto(int Empresa, int Proyecto, int Personal);

/// <summary>Datos que devuelve la preparación del envío (uso interno del back para armar el correo).</summary>
public record PreparacionEnvioSsomaDto(string? Numero, string? Tipo, string? RazonSocial, string? Usuario, string? CorreoUsuario,
                                       IReadOnlyList<DocAdjuntoEnvioSsomaDto> Docs);

/// <summary>Documento del envío. Tipo: proyecto | personal (Tecnico solo en personal).</summary>
public record DocAdjuntoEnvioSsomaDto(string Tipo, long IdDoc, string Ruta, string NombreArchivo, string? TipoContenido, long TamanoBytes,
                                      string? Requisito, string? Tecnico = null);

/// <summary>Documento que viajó en el link (historial). Sin la ruta interna.</summary>
public record DocEnviadoSsomaDto(string Tipo, long IdDoc, string? Requisito, string? Tecnico, string? NombreArchivo, long TamanoBytes);

/// <summary>Contenido del link público: lo que va dentro del ZIP (uso interno del back).</summary>
public record DescargaEnvioSsomaDto(string? Numero, string? RazonSocial, IReadOnlyList<ArchivoEnvioSsomaDto> Archivos);

public record ArchivoEnvioSsomaDto(string Tipo, string? Requisito, string? Tecnico, string Nombre, string Ruta);

/// <summary>Datos del envío al regenerar su link (uso interno del back para reenviar el correo).</summary>
public record RegeneracionEnlaceSsomaDto(long IdEnvio, string? DestinatariosJson, string? Numero, string? Tipo, string? RazonSocial,
                                         string? Usuario, string? CorreoUsuario, DateTime? EnlaceVenceEn, int NDocumentos);

/// <summary>Resultado de regenerar el link. CorreoEnviado = false: el link quedó regenerado pero el correo no salió (copiar el link a mano).</summary>
public record EnlaceRegeneradoSsomaDto(long IdEnvio, string UrlDescarga, DateTime? EnlaceVenceEn, bool CorreoEnviado, string? AvisoCorreo);

public class AceptacionClienteSsomaDto
{
    public DateTime? FechaAceptacion { get; set; }
    public string?   Nota            { get; set; }
}

public class ObservacionClienteSsomaDto
{
    public List<long>? DocsObservados   { get; set; }
    public string?     Comentario       { get; set; }
    public DateTime?   FechaObservacion { get; set; }
}

public class CancelarEnvioSsomaDto { public string? Motivo { get; set; } }

public record RespuestaClienteSsomaRegistradaDto(long IdEnvio, string EstadoAnterior, string EstadoSsoma);

/// <summary>Envío al cliente (una ronda) con su respuesta. Destinatarios y DocsAdjuntos viajan como arreglo JSON; DocsObservados como texto JSON.</summary>
public record EnvioClienteSsomaDto(long IdEnvio, DateTime FechaEnvio, System.Text.Json.JsonElement? Destinatarios,
                                   System.Text.Json.JsonElement? DocsAdjuntos, string? Mensaje,
                                   string? EstadoPrevio, string EstadoRespuesta, string? FechaRespuesta, string? NotaRespuesta,
                                   string? MotivoCancelacion, DateTime? RespondidoEn, string? EnviadoPor, string? RespondidoPor,
                                   string? DocsObservados, string? ComentarioObservacion,
                                   // #4488 link de descarga (14/12/2026). ModoEnvio: adjuntos (envíos anteriores) | enlace
                                   string ModoEnvio = "adjuntos", string? UrlDescarga = null, DateTime? EnlaceVenceEn = null, bool EnlaceVencido = false,
                                   DateTime? EnlaceRegeneradoEn = null, int Descargas = 0, DateTime? UltimaDescargaEn = null,
                                   IReadOnlyList<DocEnviadoSsomaDto>? DocsEnviados = null,
                                   [property: System.Text.Json.Serialization.JsonIgnore] string? TokenEnlace = null);

public class SolicitudContabilidadSsomaDto
{
    public List<long>? Tecnicos    { get; set; }
    public long        IdRequisito { get; set; }
    public string?     Nota        { get; set; }
    public long?       IdOs        { get; set; }
}

/// <summary>Datos que devuelve la preparación de la solicitud (uso interno del back para armar el correo).</summary>
public record PreparacionSolicitudContabilidadDto(string CorreoDestino, string? Requisito, long IdRequisito, string? NumeroOs, long? IdOs,
                                                  string? Nota, string? Usuario, string? CorreoUsuario,
                                                  IReadOnlyList<(long Id, string Nombre, string? Documento)> Tecnicos);

public record SolicitudContabilidadRegistradaDto(long IdSolicitud, int NEnvios);

// Fase 8 — HU-70 Vencimientos · HU-71 Línea de tiempo.

public record ResumenVencimientosSsomaDto(int Total, int Vencidos, int VencenHoy, int EstaSemana, int ProximosDias, int UmbralDias);

/// <summary>
/// Documento por vencer o vencido. Origen: tecnico · tw · homologacion. Criticidad: vencido · hoy · semana · mes.
/// IdTitular: técnico (tecnico), cliente (homologacion) o null (tw). ImpactoOs: OS en validación que dependen del documento.
/// </summary>
public record VencimientoSsomaDto(string Origen, long IdDoc, long? IdRequisito, string Documento, long? IdTitular, string Titular,
                                  string? FechaVencimiento, int Dias, string Criticidad, int ImpactoOs);

public record VencimientosSsomaDto(ResumenVencimientosSsomaDto Resumen, IReadOnlyList<VencimientoSsomaDto> Filas);

public record CabeceraTimelineSsomaDto(string? Numero, string? Tipo, string? RazonSocial, string? EstadoSsoma);

// Fase 9 — Job diario de vencimientos.

/// <summary>Resultado del job diario. YaEjecutado: ya corrió hoy (o lo corre otra instancia). Vencidos: documentos que vencieron ayer.</summary>
public record JobVencimientosSsomaDto(bool YaEjecutado, int NPorVencer, int NVencidos, int NNotificaciones, IReadOnlyList<(string Origen, long IdDoc)> Vencidos,
                                      int NOsReevaluadas = 0, int NOsCambiaron = 0);

// #4512 fase C — Recordatorio al cliente de documentos SSOMA por vencer (job diario).

/// <summary>Un documento del último envío al cliente que vence pronto (Dias = días que faltan, desde hoy en Lima).</summary>
public record DocPorVencerClienteSsomaDto(long IdRecordatorio, long IdEnvio, string TipoDoc, string? Requisito, string? Tecnico,
                                          DateOnly FechaVencimiento, int Dias);

/// <summary>Envío al cliente con documentos por vencer: destinatarios (JSON del envío), enlace del ZIP (si sigue vigente) y quién lo envió.</summary>
public record EnvioPorVencerClienteSsomaDto(long IdEnvio, long IdOs, long IdUsuario, string? Numero, string? TipoOrden, string? RazonSocial, string? DestinatariosJson,
                                            string? TokenEnlace, bool EnlaceVigente, DateTime? EnlaceVenceEn, string? Usuario, string? CorreoUsuario,
                                            int DiasParametro, IReadOnlyList<DocPorVencerClienteSsomaDto> Documentos);

/// <summary>Resultado del job: Correos = envíos con recordatorio; Enviados / Fallidos por envío.</summary>
public record RecordatoriosVencimientoClienteSsomaDto(int Correos, int Enviados, int Fallidos);

public record TimelineSsomaDto(CabeceraTimelineSsomaDto Cabecera, int Total, int Pagina, int Tamano, IReadOnlyList<EventoSsomaDto> Eventos);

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
