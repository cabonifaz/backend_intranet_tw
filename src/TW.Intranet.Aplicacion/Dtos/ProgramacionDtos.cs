namespace TW.Intranet.Aplicacion.Dtos;

// ── HU-36 Programación de OS y asignación de recursos (Sprint 5) ─────────────

/// <summary>
/// Ficha "Programar Servicio": datos heredados de la OS/OM, equipos a intervenir, requisitos SSOMA del cliente/zona y
/// conceptos del servicio.
/// </summary>
public record FichaProgramacionDto(
    OrdenParaProgramarDto                 Orden,
    IReadOnlyList<EquipoProgramacionDto>  Equipos,
    IReadOnlyList<RequisitoSsomaProgramacionDto> RequisitosSsoma,
    IReadOnlyList<ConceptoProgramacionDto> Conceptos);

/// <summary>Concepto del servicio heredado de la OS.</summary>
public record ConceptoProgramacionDto(long IdOsConcepto, string? Codigo, string Descripcion, string? Alcance, int Orden);

/// <summary>Datos de la OS/OM que hereda la programación (no editables).</summary>
public class OrdenParaProgramarDto
{
    public long      IdOs                      { get; init; }
    public string    Tipo                      { get; init; } = "OS";
    public string    Numero                    { get; init; } = "";
    public string    Estado                    { get; init; } = "";
    public long?     IdExpediente              { get; init; }
    public string?   NumeroExpediente          { get; init; }
    public long?     IdCliente                 { get; init; }
    public string?   RazonSocial               { get; init; }
    public string?   Ruc                       { get; init; }
    public long?     IdSede                    { get; init; }
    public string?   Sede                      { get; init; }
    public string?   Ubicacion                 { get; init; }
    public long?     IdPropuesta               { get; init; }
    public string?   NumeroPropuesta           { get; init; }
    public int?      VersionPropuesta          { get; init; }
    public int?      IdTipoServicio            { get; init; }
    /// <summary>Ej.: Mantenimiento Preventivo (catálogo 3).</summary>
    public string?   TipoServicio              { get; init; }
    public string?   NumeroRequerimiento       { get; init; }
    /// <summary>#4519: N° de la OC del cliente vigente de la propuesta (varias separadas por coma); null si no tiene.</summary>
    public string?   NumeroOc                  { get; init; }
    /// <summary>Área del requerimiento (catálogo 64).</summary>
    public int?      IdArea                    { get; init; }
    public string?   Area                      { get; init; }
    /// <summary>Rango tentativo que fijó Comercial al emitir la orden.</summary>
    public string?   FechaProgramadaDesde      { get; init; }
    public string?   FechaProgramadaHasta      { get; init; }
    public int       NumeroEquipos             { get; init; }
    public int       NumeroConceptos           { get; init; }
    public long?     IdProgramacionActiva      { get; init; }
    public string?   CodigoProgramacionActiva  { get; init; }
    /// <summary>Solo una orden EMITIDA sin programación activa se puede programar.</summary>
    public bool      PuedeProgramar            { get; init; }
    public string?   MotivoNoProgramable       { get; init; }
    /// <summary>M10 SSOMA: estado SSOMA de la orden (null = sin registro, orden anterior al nuevo M10).</summary>
    public string?   EstadoSsoma               { get; init; }
    // Programación parcial (reunión 14/12/2026, parámetro PROGRAMACION_PARCIAL): con true, una OS programada con equipos
    // pendientes se puede volver a programar (solo con esos equipos).
    public bool      ProgramacionParcialHabilitada { get; init; }
    public int       EquiposPendientesProgramar    { get; init; }
    /// <summary>Programaciones activas de la OS.</summary>
    public int       NumeroProgramaciones          { get; init; }
    /// <summary>
    /// #4519: la OS incluye venta de suministros (clase Equipo, Instrumento o Pesa). Antes de programar, el asistente debe
    /// confirmar con Servicio Técnico la disponibilidad de los suministros (CrearProgramacionDto.CoordinacionServicioTecnicoConfirmada).
    /// </summary>
    public bool      IncluyeVenta                  { get; init; }
    /// <summary>#4520: equipos de la OS (sin los eliminados).</summary>
    public int       CantidadTotalEquipos          { get; init; }
    /// <summary>#4520: equipos que todavía se pueden programar (no ejecutados ni tomados por otra visita). Tope de la cantidad mínima.</summary>
    public int       EquiposDisponibles            { get; init; }
    /// <summary>#4520: cantidad mínima de la programación activa más reciente de la OS, si es por cantidad mínima (null si no).</summary>
    public int?      EquiposMinimosGuardado        { get; init; }
}

/// <summary>Equipo de la OS. PendienteProgramar = true: no está en ninguna programación activa (seleccionable); si no,
/// IdProgramacionEquipo / CodigoProgramacionEquipo dicen cuál lo cubre.</summary>
public record EquipoProgramacionDto(
    long    IdOsEquipo,
    long    IdEquipo,
    string? CodigoTw,
    string? Marca,
    string? Modelo,
    string? NumeroSerie,
    string? Ubicacion,
    string? AlcanceMaximo,
    int     Orden,
    bool    PendienteProgramar = true,
    long?   IdProgramacionEquipo = null,
    string? CodigoProgramacionEquipo = null);

/// <summary>
/// Requisito SSOMA del cliente / sede / tipo de servicio. AplicaA: ambos, tecnico u otro valor del catálogo 48.
/// DocumentoEquivalente: tipo de documento del técnico que lo acredita (null = no se puede verificar automáticamente).
/// Se verifica contra cada técnico en el buscador y al crear la programación.
/// </summary>
public record RequisitoSsomaProgramacionDto(
    long Id, int IdRequisito, string Requisito, bool EsObligatorio, bool BloqueaServicio, string? Sede,
    string AplicaA, string? DocumentoEquivalente);

/// <summary>Filtros del buscador de técnicos (query string). La hora va como HH:mm.</summary>
public class FiltrosTecnicosProgramacionDto
{
    public DateTime? Fecha                { get; set; }
    public string?   HoraInicio           { get; set; }
    public string?   HoraFin              { get; set; }
    /// <summary>Solo técnicos sin otro servicio que se cruce con el horario (requiere fecha y horas).</summary>
    public bool      SoloDisponibles      { get; set; }
    /// <summary>Solo técnicos con SSOMA conforme.</summary>
    public bool      SoloSsomaConforme    { get; set; }
    /// <summary>Nombre o cargo.</summary>
    public string?   Busqueda             { get; set; }
    /// <summary>Código de SEDE_OPERATIVA_TW (lima_central, arequipa).</summary>
    public string?   SedeOperativa        { get; set; }
    /// <summary>Pestaña del modal "Asignar Recurso": tecnico, metrologo o externo (vacío = todos).</summary>
    public string?   TipoRecurso          { get; set; }
}

/// <summary>Filtros ya validados que recibe el repositorio.</summary>
public record FiltroTecnicosProgramacion(
    DateTime? Fecha, TimeSpan? HoraInicio, TimeSpan? HoraFin,
    bool SoloDisponibles, bool SoloSsomaConforme, string? Busqueda, string? SedeOperativa, string? TipoRecurso = null);

/// <summary>
/// Requisito SSOMA de un técnico: los que pide el cliente/zona (Requerido) y sus demás documentos (último de cada tipo).
/// Estado: estado del documento (null si no tiene). Situación: conforme, por_vencer, bloqueado, sin_documento o sin_verificar.
/// Bloquea: si su situación bloqueada impide programar.
/// </summary>
public record DocumentoSsomaTecnicoDto(
    string Requisito, string? Estado, string? FechaVencimiento, string Situacion, bool Requerido, bool Bloquea)
{
    /// <summary>#4487: true = requisito SCTR; si falta, se resuelve vinculando al técnico a una póliza SCTR (no subiendo un documento).</summary>
    public bool EsSctr { get; init; }
}

/// <summary>
/// Técnico del buscador y del panel lateral "Detalle de recurso".
/// TipoRecurso: tecnico o metrologo. Disponibilidad: disponible, ocupado o sin_horario.
/// SSOMA: conforme, por_vencer, incompleto (le falta un documento que pide el cliente; no bloquea), pendiente (falta un
/// documento exigido; bloquea) o bloqueado. Experiencia con el cliente: alta, media o sin_experiencia.
/// </summary>
public record TecnicoProgramacionDto(
    long     IdUsuario,
    string   Nombre,
    string?  Cargo,
    string?  Area,
    string   TipoRecurso,
    string?  SedeOperativa,
    string?  SedeOperativaNombre,
    string   Disponibilidad,
    string?  ConflictoOs,
    string?  ConflictoDesde,
    string?  ConflictoHasta,
    int      ServiciosDia,
    decimal  HorasDia,
    int      ServiciosMaxDia,
    int      CupoLibre,
    decimal  HorasLibres,
    string   SsomaEstado,
    string?  SsomaMotivo,
    string?  SsomaFaltantes,
    int      SsomaRequeridos,
    int      SsomaCumplidos,
    int      ServiciosCliente,
    string   ExperienciaCliente,
    decimal? ScorecardPct,
    string?  ScorecardNivel,
    int?     ScorecardServicios,
    IReadOnlyList<DocumentoSsomaTecnicoDto> DocumentosSsoma)
{
    /// <summary>False si la orden no tiene tipo de servicio: SSOMA no se puede evaluar (SsomaEstado sale "pendiente").</summary>
    public bool SsomaEvaluable { get; init; } = true;
}

/// <summary>Contadores de las pestañas del modal "Asignar Recurso" (Proveedor externo aún no tiene registro: siempre 0).</summary>
public record ContadoresRecursoDto(int Tecnicos, int Metrologos, int Externos);

public record BusquedaTecnicosDto(IReadOnlyList<TecnicoProgramacionDto> Tecnicos, int Total, ContadoresRecursoDto? Contadores = null);

/// <summary>Cuerpo de POST /api/operaciones/programacion. Las horas van como HH:mm.</summary>
public class CrearProgramacionDto
{
    public long       IdOs                 { get; set; }
    public DateTime?  FechaEjecucion       { get; set; }
    public string?    HoraInicio           { get; set; }
    public string?    HoraFin              { get; set; }
    public long       IdTecnicoPrincipal   { get; set; }
    /// <summary>Técnicos de apoyo (hasta 9).</summary>
    public List<long>? IdsTecnicosApoyo    { get; set; }
    /// <summary>Equipos de la OS confirmados para esta programación.</summary>
    public List<long>? IdsEquipos          { get; set; }
    public string?    Observaciones        { get; set; }
    /// <summary>
    /// #4519: true = el asistente confirmó con Servicio Técnico la disponibilidad de los suministros. Obligatorio si la OS incluye
    /// venta (OrdenParaProgramarDto.IncluyeVenta); en las demás se ignora.
    /// </summary>
    public bool?      CoordinacionServicioTecnicoConfirmada { get; set; }
    /// <summary>
    /// #4520: cantidad mínima de equipos que el técnico debe atender (1 a OrdenParaProgramarDto.EquiposDisponibles). Con valor, la
    /// programación no elige equipos (IdsEquipos se ignora) y el técnico los elige en la app. Null o 0 = programación por equipos elegidos.
    /// </summary>
    public int?       EquiposMinimos       { get; set; }
}

/// <summary>Programación ya validada que recibe el repositorio.</summary>
public record NuevaProgramacion(
    long IdOs, DateTime Fecha, TimeSpan HoraInicio, TimeSpan HoraFin, long IdTecnicoPrincipal,
    IReadOnlyList<long> IdsApoyo, IReadOnlyList<long> IdsEquipos, string? Observaciones,
    bool CoordinacionServicioTecnicoConfirmada = false, int? EquiposMinimos = null);

public record ProgramacionCreadaDto(
    long    IdProgramacion,
    string  Codigo,
    long    IdOs,
    string  NumeroOs,
    string  Estado,
    string? FechaEjecucion,
    string? HoraInicio,
    string? HoraFin,
    IReadOnlyList<string> Advertencias)
{
    /// <summary>#4520: cantidad mínima guardada (null = programación por equipos elegidos).</summary>
    public int? EquiposMinimos { get; init; }
}

// ══════════════════════ #4489 Programación masiva ══════════════════════

/// <summary>Cuerpo de POST /api/operaciones/programacion/masiva. Mismo cliente + misma sede; de 2 a 20 órdenes.</summary>
public class ProgramarMasivoDto
{
    public DateTime?   FechaEjecucion     { get; set; }
    public long        IdTecnicoPrincipal { get; set; }
    /// <summary>Técnicos de apoyo (hasta 9), los mismos para todas las órdenes.</summary>
    public List<long>? IdsTecnicosApoyo   { get; set; }
    public string?     Observaciones      { get; set; }
    public List<ItemProgramarMasivoDto>? Items { get; set; }
    /// <summary>
    /// #4519: el asistente confirmó con Servicio Técnico la disponibilidad de los suministros para TODAS las órdenes del lote
    /// que incluyen venta. Se propaga a cada CrearProgramacionDto; en las órdenes sin venta se ignora.
    /// </summary>
    public bool?       CoordinacionServicioTecnicoConfirmada { get; set; }
}

/// <summary>Una orden del lote con su horario (HH:mm). IdsEquipos null o vacío = todos los equipos de la orden.</summary>
public class ItemProgramarMasivoDto
{
    public long        IdOs       { get; set; }
    public string?     HoraInicio { get; set; }
    public string?     HoraFin    { get; set; }
    public List<long>? IdsEquipos { get; set; }
    /// <summary>
    /// #4520: cantidad mínima de equipos de esta orden. Mayor que 0 = programación por cantidad mínima (IdsEquipos se ignora; el tope
    /// lo valida SP_CrearProgramacion y, si lo supera, solo falla esta orden). Null o 0 = por equipos elegidos (comportamiento anterior).
    /// </summary>
    public int?        EquiposMinimos { get; set; }
}

/// <summary>Orden del lote validado por SP_ValidarLoteProgramacionMasiva.</summary>
public record OrdenLoteProgramacionDto(long IdOs, string Numero, string? Tipo, string? Estado, long IdCliente, string? RazonSocial,
                                       long? IdSede, string? Sede, IReadOnlyList<long> IdsEquipos);

public record ProgramacionMasivaExitosaDto(long IdOs, string NumeroOs, long IdProgramacion, string Codigo, string? HoraInicio, string? HoraFin,
                                           IReadOnlyList<string> Advertencias);

public record ProgramacionMasivaFallidaDto(long IdOs, string? NumeroOs, string Motivo);

public record ResumenProgramacionMasivaDto(int Total, int Exitosas, int Fallidas);

public record ProgramacionMasivaDto(long IdCliente, string? RazonSocial, long? IdSede, string? Sede,
                                    IReadOnlyList<ProgramacionMasivaExitosaDto> Exitosas,
                                    IReadOnlyList<ProgramacionMasivaFallidaDto> Fallidas,
                                    ResumenProgramacionMasivaDto Resumen);

/// <summary>Cuerpo de POST /api/operaciones/programacion/ordenes/{idOs}/derivar-ssoma.</summary>
public class DerivarSsomaDto
{
    /// <summary>Fecha del servicio con la que se evalúan los vencimientos (vacío = la de la orden o hoy).</summary>
    public DateTime?   Fecha        { get; set; }
    /// <summary>Técnicos evaluados en la ficha (de 1 a 10).</summary>
    public List<long>? IdsTecnicos  { get; set; }
    /// <summary>Nota opcional para SSOMA (hasta 500 caracteres).</summary>
    public string?     Comentario   { get; set; }
}

/// <summary>Derivación ya validada que recibe el repositorio.</summary>
public record NuevaDerivacionSsoma(long IdOs, DateTime? Fecha, IReadOnlyList<long> IdsTecnicos, string? Comentario);

/// <summary>Pendiente SSOMA derivado. Situación: bloqueado, por_vencer, sin_documento o sin_verificar.</summary>
public record PendienteSsomaDerivadoDto(long IdUsuario, string Tecnico, string Requisito, string Situacion, string? FechaVencimiento);

public record DerivacionSsomaDto(int Notificados, int TecnicosConPendientes, IReadOnlyList<PendienteSsomaDerivadoDto> Pendientes);
