namespace TW.Intranet.Aplicacion.Dtos;

// ══════════════════════ M18 Evaluaciones de Servicio Técnico (HU-102 a HU-104) ══════════════════════

public record TecnicoEvaluacionDto(long IdUsuario, string Nombre, string? Cargo, string? CodigoCargo);

public record EquipoClienteEvaluacionDto(
    long IdEquipo, string? Numero, string? Nombre, string? Tipo, string? Clasificacion, string? Marca, string? Modelo, string? Serie,
    string? CodigoCliente, long? IdSede, string? Sede, string? EstadoOperativo, bool EnOtraEvaluacion);

public record SedeRqEvaluacionDto(long IdSede, string Nombre, string? Direccion, string? Ciudad);

public record RqElegibleEvaluacionDto(
    long IdRq, string? NumeroRq, DateTime? FechaRq, long IdCliente, string? Cliente, string? Ruc, string? DescripcionCliente,
    DateTime? FechaSolicitada, long? IdComercial, string? Comercial, long? IdSedeRq, IReadOnlyList<SedeRqEvaluacionDto> Sedes);

public record MotivoAnulacionEvaluacionDto(int IdMotivo, string Nombre, string? Codigo);

/// <summary>Cuerpo de POST /api/evaluaciones y PUT /api/evaluaciones/{id}.</summary>
public class GuardarEvaluacionDto
{
    public long        IdRq                  { get; set; }
    public long        IdSede                { get; set; }
    public bool        RecojoEquipos         { get; set; }
    public List<long>? IdsEquipos            { get; set; }
    /// <summary>yyyy-MM-dd. Obligatoria al emitir (desde hoy).</summary>
    public DateOnly?   FechaEvaluacion       { get; set; }
    /// <summary>[responsable, apoyo?]: el primero es el responsable.</summary>
    public List<long>? IdsTecnicos           { get; set; }
    public string?     ObservacionesInternas { get; set; }
    /// <summary>true = programada (la ficha ya programa); false = borrador.</summary>
    public bool        Emitir                { get; set; }
}

/// <summary>Evaluación ya validada que recibe el repositorio. IdEvaluacion = 0 crea.</summary>
public record NuevaEvaluacion(
    long IdEvaluacion, long IdRq, long IdSede, bool RecojoEquipos, IReadOnlyList<long> IdsEquipos, DateOnly? FechaEvaluacion,
    long? IdTecnicoResponsable, long? IdTecnicoApoyo, string? ObservacionesInternas, bool Emitir);

/// <summary>Respuesta de registrar, editar, reprogramar y anular.</summary>
public record EvaluacionGuardadaDto(long IdEvaluacion, string NumeroEvaluacion, string Estado)
{
    /// <summary>true si en esta operación pasó de borrador (o nueva) a programada.</summary>
    public bool   Emitida              { get; init; }
    public long?  IdTecnicoResponsable { get; init; }
    public long?  IdTecnicoApoyo       { get; init; }
    public string? FechaEvaluacion     { get; init; }
}

/// <summary>Cuerpo de POST /api/evaluaciones/{id}/reprogramar.</summary>
public class ReprogramarEvaluacionDto
{
    public DateOnly?   FechaEvaluacion { get; set; }
    public List<long>? IdsTecnicos     { get; set; }
    public string?     Motivo          { get; set; }
}

public record NuevaReprogramacionEvaluacion(long IdEvaluacion, DateOnly FechaEvaluacion, long IdTecnicoResponsable, long? IdTecnicoApoyo, string? Motivo);

/// <summary>Cuerpo de POST /api/evaluaciones/{id}/anular.</summary>
public class AnularEvaluacionDto
{
    public int     IdMotivoAnulacion { get; set; }
    public string? Comentario        { get; set; }
}

// ── Bandeja (HU-103) ──

public record FiltrosBandejaEvaluacionesDto(
    string? Estado, long? IdTecnico, bool? Recojo, string? Q, DateOnly? Desde, DateOnly? Hasta, int Pagina, int PorPagina);

public record KpisEvaluacionesDto(int Programadas, int EnEjecucion, int Finalizadas, int EsteMesTotales);

public record FilaBandejaEvaluacionDto(
    long IdEvaluacion, string NumeroEvaluacion, long IdRq, string? NumeroRq,
    long IdCliente, string? Cliente, string? Ruc,
    long IdSede, string? NombreSede,
    int CantidadEquipos, bool RecojoEquipos,
    long? IdTecnico, string? Tecnico,
    long? IdTecnicoApoyo, string? TecnicoApoyo,
    string? FechaEvaluacion, string Estado, DateTime? FechaEmision);

public record BandejaEvaluacionesDto(KpisEvaluacionesDto Kpis, IReadOnlyList<FilaBandejaEvaluacionDto> Filas, int Total, int Pagina, int PorPagina);

// ── Detalle (HU-104) ──

public record ResumenEvaluacionDto(
    long IdEvaluacion, string NumeroEvaluacion, string Estado, bool RecojoEquipos, string? ObservacionesInternas,
    long IdCliente, string? Cliente, string? Ruc, long IdSede, string? NombreSede, string? DireccionSede, string? CiudadSede,
    int CantidadEquipos, DateTime? CreadoEn, string? CreadoPor, DateTime? FechaEmision, string? EmitidoPor, long? IdServicio,
    int? IdMotivoAnulacion, string? MotivoAnulacion, string? ComentarioAnulacion, DateTime? AnuladoEn, string? AnuladoPor);

public record RqOrigenEvaluacionDto(
    long IdRq, string? NumeroRq, DateTime? FechaRq, string? DescripcionCliente, DateTime? FechaSolicitada, long? IdComercial, string? Comercial);

public record TecnicoAsignadoEvaluacionDto(long IdUsuario, string? Nombre, string? Cargo, string Rol);

public record ProgramacionEvaluacionDto(string? FechaEvaluacion, bool RecojoEquipos, IReadOnlyList<TecnicoAsignadoEvaluacionDto> Tecnicos);

public record EquipoEvaluacionDto(
    long IdEquipo, string? Numero, string? Nombre, string? Tipo, string? Marca, string? Modelo, string? Serie, string? CodigoCliente,
    long? IdSede, string? Sede, string? EstadoOperativo);

/// <summary>Informe de Evaluación de un equipo de la evaluación. NumeroInforme null = aún sin generar (EtapasConformes = avance de 0 a 4). ResultadoGlobal: dentro | fuera.</summary>
public record InformeEquipoEvaluacionDto(
    long IdEquipo, string? CodigoTw, string? CodigoCliente, string? Nombre, string? NumeroInforme, DateTime? GeneradoEn, string? ResultadoGlobal,
    int EtapasConformes, string? Tecnico, string? TipoEquipo, bool EspecificacionesAjustadas);

/// <summary>Disponible = al menos un informe de equipo ya generado. Generados / Total = informes generados de los equipos de la evaluación. Equipos = uno por equipo (generado o no).</summary>
public record InformeEvaluacionDto(bool Disponible, string Mensaje, int Generados = 0, int Total = 0, IReadOnlyList<InformeEquipoEvaluacionDto>? Equipos = null);

public record DocumentoEvaluacionDto(string Clave, string Nombre, string? Tipo, DateTime? Fecha);

public record EventoHistorialEvaluacionDto(
    long IdHistorial, string Tipo, string Titulo, string? Descripcion, string? EstadoAnterior, string? EstadoNuevo, DateTime? Fecha, string? Usuario);

public record AccionesEvaluacionDto(bool PuedeEditar, bool PuedeEmitir, bool PuedeReprogramar, bool PuedeAnular);

public record DetalleEvaluacionDto(
    ResumenEvaluacionDto Resumen,
    RqOrigenEvaluacionDto RqOrigen,
    IReadOnlyList<EquipoEvaluacionDto> Equipos,
    ProgramacionEvaluacionDto Programacion,
    InformeEvaluacionDto Informe,
    IReadOnlyList<DocumentoEvaluacionDto> Documentos,
    IReadOnlyList<EventoHistorialEvaluacionDto> Historial,
    AccionesEvaluacionDto Acciones);

/// <summary>evaluacion.creada / evaluacion.reprogramada / evaluacion.anulada → permiso_evaluacion_bandeja (+ evaluacion_{id}).</summary>
public record EvaluacionEventoDto(long IdEvaluacion, string NumeroEvaluacion, string Estado, long? IdTecnico, string? FechaEvaluacion);
