namespace TW.Intranet.Aplicacion.Dtos;

// ── App Mobile M18 — Informe de Evaluación por equipo (variables · fotos · ensayos · cabecera) ──────────────────────────────

public record EvaluacionTrabajoEquipoCabeceraDto(long IdEvaluacion, string NumeroEvaluacion, string Estado);

/// <summary>Equipo evaluado. Capacidad, D y E en kg. Evaluable = tiene clase de exactitud y e (sin eso no hay EMP y los ensayos no se pueden evaluar).</summary>
public record EquipoTrabajoEvaluacionDto(
    long     IdEquipo,
    string?  CodigoTw,
    string?  CodigoCliente,
    string?  Nombre,
    string?  Marca,
    string?  Modelo,
    string?  NumSerie,
    string?  Clase,
    decimal? CapacidadMax,
    decimal? D,
    decimal? E,
    bool     Evaluable,
    EspecificacionesEvaluacionDto? EspecificacionesOriginales = null,
    AjusteEspecificacionesEvaluacionDto? Ajuste = null);

/// <summary>Capacidad máxima, d y e en kg. En el trabajo del equipo son los del equipo ANTES del ajuste del técnico.</summary>
public record EspecificacionesEvaluacionDto(decimal? CapacidadMax, decimal? D, decimal? E);

/// <summary>Ajuste de Cap. máx, d y e hecho por el técnico en esta evaluación (no modifica la ficha del equipo): motivo, quién lo hizo y cuándo (hora de Lima).</summary>
public record AjusteEspecificacionesEvaluacionDto(string? Motivo, string? Por, DateTime? En);

/// <summary>Etapa del trabajo. Codigo: variables | fotos | ensayos | cabecera. Estado: pendiente | conforme | bloqueado (Detalle dice por qué o qué falta).</summary>
public record EtapaEvaluacionEquipoDto(string Codigo, string Nombre, string Estado, string? Detalle);

public record VariablesEvaluacionEquipoDto(decimal Temperatura, decimal Humedad, string Procedencia, DateTime? RegistradoEn);

/// <summary>Lectura de pesaje (linealidad): Carga e Indicacion las digita el técnico; Error, Emp y Resultado (conforme | no_conforme) los calcula el servidor.</summary>
public record LecturaPesajeEvaluacionDto(int Orden, decimal Carga, decimal? Indicacion, decimal? Error, decimal? Emp, string? Resultado, bool Critico);

/// <summary>Cálculo del servidor de una posición de excentricidad (Posicion 1 = centro).</summary>
public record CalculoExcentricidadEvaluacionDto(int Posicion, decimal? Error, decimal? Emp, string? Resultado, bool Critico);

/// <summary>Carga de excentricidad: Lecturas = indicaciones por posición (la 1 es el centro; null = sin leer); Calculos = error, EMP y resultado de cada posición.</summary>
public record CargaExcentricidadEvaluacionDto(int Grupo, decimal Carga, List<decimal?> Lecturas, List<CalculoExcentricidadEvaluacionDto> Calculos);

public record EnsayosEvaluacionEquipoDto(
    List<LecturaPesajeEvaluacionDto>        Pesaje,
    List<CargaExcentricidadEvaluacionDto>   Excentricidad,
    string                                  FormaPlato,
    bool                                    Finalizado,
    DateTime?                               FinalizadoEn,
    bool                                    Critico,
    int                                     Criticos,
    string?                                 MotivoCritico,
    decimal?                                ErrorMaximo,
    bool                                    PorRecalcular = false,
    List<string>?                           Observaciones = null,
    string?                                 ResultadoGlobal = null);

public record CondicionesEvaluacionDto(string? Cie, string? FechaEvaluacion, bool? Fuente, bool? Enciende, bool? Pesa, string? DetalleCondicion);

/// <summary>Estado de los componentes: cada valor es B (bueno) | R (regular) | M (malo) | NA (no aplica).</summary>
public record EstadoComponentesEvaluacionDto(Dictionary<string, string> Indicador, Dictionary<string, string> Plataforma);

public record CeldaEvaluacionDto(string? Celda, string? SenalEnVacio, string? Balanceo, string? Aislamiento);

public record CabeceraEvaluacionEquipoDto(
    CondicionesEvaluacionDto       Condiciones,
    EstadoComponentesEvaluacionDto EstadoComponentes,
    List<CeldaEvaluacionDto>       Celdas,
    int?                           TiempoEjecucionMin,
    string?                        DetalleResultado,
    string?                        ResumenResultado,
    string?                        Recomendaciones,
    DateTime?                      GuardadaEn);

/// <summary>Una de las 4 tomas obligatorias (equipo, indicador, plataforma, placa). Estado: pendiente | completa.</summary>
public record TomaEvaluacionEquipoDto(string Codigo, string Nombre, bool Obligatoria, string Estado, long? IdFoto, DateTime? CapturadaEn, string? Comentario);

/// <summary>Foto adicional = falla encontrada (opcional, varias).</summary>
public record AdicionalEvaluacionEquipoDto(long IdFoto, int Numero, DateTime? CapturadaEn, string? Comentario);

/// <summary>Registro fotográfico del equipo evaluado (sin foto del informe). Completas = tomas obligatorias hechas (de Total = 4).</summary>
public record EvidenciasEvaluacionEquipoDto(
    List<TomaEvaluacionEquipoDto>       Tomas,
    List<AdicionalEvaluacionEquipoDto>  Adicionales,
    int                                 Completas,
    int                                 Total,
    bool                                PuedeRegistrar);

/// <summary>Informe de Evaluación del equipo. Generado = ya tiene número (IE-####-AAAA). ResultadoGlobal: dentro | fuera (lecturas fuera del EMP).</summary>
public record InformeEvaluacionEquipoDto(bool Generado, string? Numero, DateTime? GeneradoEn, string? ResultadoGlobal);

/// <summary>Todo el trabajo del equipo en la evaluación. Variables, Ensayos, Cabecera e Informe son null mientras no haya nada guardado. PuedeEditar = false con el informe ya generado.</summary>
public record TrabajoEvaluacionEquipoDto(
    EvaluacionTrabajoEquipoCabeceraDto  Evaluacion,
    EquipoTrabajoEvaluacionDto          Equipo,
    List<EtapaEvaluacionEquipoDto>      Etapas,
    VariablesEvaluacionEquipoDto?       Variables,
    EnsayosEvaluacionEquipoDto?         Ensayos,
    CabeceraEvaluacionEquipoDto?        Cabecera,
    EvidenciasEvaluacionEquipoDto       Fotos,
    InformeEvaluacionEquipoDto?         Informe,
    bool                                PuedeEditar,
    string?                             TipoEquipo = null,
    string?                             TipoEquipoSugerido = null,
    int?                                CantidadCeldas = null);

public record ResultadoFotoEvaluacionDto(long IdFoto, string Codigo, int Numero, int Intento, bool Repetida);

public record ResultadoFinalizarEquipoEvaluacionDto(bool Generado, string Numero, DateTime? GeneradoEn, string ResultadoGlobal, bool Repetida);

// ── Lo que envía la app ──────────────────────────────────────────────────────────────────────

public class PeticionVariablesEvaluacionDto
{
    public decimal? Temperatura { get; set; }
    public decimal? Humedad     { get; set; }
    public string?  Procedencia { get; set; }
    /// <summary>Hora (ISO 8601, UTC) en que el teléfono tomó el dato (sin señal).</summary>
    public string?  CapturadoEn { get; set; }
}

/// <summary>Solo carga e indicación: el servidor calcula error, EMP y conformidad. Forma = rectangular | circular | triangular (por defecto rectangular).</summary>
public class GuardarEnsayosEvaluacionEquipoDto
{
    public string?                           Forma              { get; set; }
    public List<CargaPesajeEnvioDto>?         Pesaje             { get; set; }
    public List<CargaExcentricidadEnvioDto>?  Excentricidad      { get; set; }
    public string?                           MotivoErrorCritico { get; set; }
    public bool                              Finalizar          { get; set; }
    public int?                              Posiciones         { get; set; }
    /// <summary>Tipo de equipo del formato (laboratorio | sobremesa | unicelda | plataforma | camiones | determinadora | otros); null = no cambia el guardado.</summary>
    public string?                           TipoEquipo         { get; set; }
    /// <summary>Camiones: cuántas celdas de carga tiene (1 a 12).</summary>
    public int?                              CantidadCeldas     { get; set; }
}

/// <summary>El técnico ajusta Cap. máx, d y e del equipo en esta evaluación (kg). El motivo es obligatorio cuando los valores difieren de los del equipo.</summary>
public class PeticionEspecificacionesEvaluacionDto
{
    public decimal? CapMax      { get; set; }
    public decimal? D           { get; set; }
    public decimal? E           { get; set; }
    public string?  Motivo      { get; set; }
    /// <summary>Hora (ISO 8601, UTC) en que el teléfono guardó el cambio (sin señal).</summary>
    public string?  CapturadoEn { get; set; }
}

public class CondicionesEvaluacionEnvioDto
{
    public string? Cie              { get; set; }
    /// <summary>yyyy-MM-dd.</summary>
    public string? FechaEvaluacion  { get; set; }
    public bool?   Fuente           { get; set; }
    public bool?   Enciende         { get; set; }
    public bool?   Pesa             { get; set; }
    public string? DetalleCondicion { get; set; }
}

public class EstadoComponentesEvaluacionEnvioDto
{
    public Dictionary<string, string?>? Indicador  { get; set; }
    public Dictionary<string, string?>? Plataforma { get; set; }
}

public class CeldaEvaluacionEnvioDto
{
    public string? Celda        { get; set; }
    public string? SenalEnVacio { get; set; }
    public string? Balanceo     { get; set; }
    public string? Aislamiento  { get; set; }
}

public class GuardarCabeceraEvaluacionEquipoDto
{
    public CondicionesEvaluacionEnvioDto?        Condiciones        { get; set; }
    public EstadoComponentesEvaluacionEnvioDto?  EstadoComponentes  { get; set; }
    public List<CeldaEvaluacionEnvioDto>?        Celdas             { get; set; }
    public int?                                  TiempoEjecucionMin { get; set; }
    public string?                               DetalleResultado   { get; set; }
    public string?                               ResumenResultado   { get; set; }
    public string?                               Recomendaciones    { get; set; }
    public string?                               CapturadoEn        { get; set; }
    public string?                               TipoEquipo         { get; set; }
    public int?                                  CantidadCeldas     { get; set; }
}

/// <summary>Toma que llega de la app (multipart): el código va en la ruta. Los números llegan como texto con punto decimal.</summary>
public record CapturaFotoEvaluacionDto(decimal? Latitud, decimal? Longitud, decimal? Precision, DateTime? CapturadoUtc, string? Comentario);
