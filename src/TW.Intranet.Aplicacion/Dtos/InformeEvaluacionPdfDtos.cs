namespace TW.Intranet.Aplicacion.Dtos;

// ── App Mobile M18 — PDF del Informe de Evaluación por equipo ───────────────────────────────────

/// <summary>Una foto del registro fotográfico. RutaArchivo viene de la BD; Contenido (JPEG) lo lee el caso de uso del almacén (null si el archivo ya no está).</summary>
public record FotoInformeEvaluacionPdfDto(long IdFoto, string Codigo, int Numero, string? Comentario, DateTime? CapturadaEn, string? RutaArchivo, byte[]? Contenido = null);

/// <summary>Equipo evaluado. Capacidad, D y E en kg.</summary>
public record EquipoInformeEvaluacionPdfDto(
    long IdEquipo, string? CodigoTw, string? CodigoCliente, string? Nombre, string? Marca, string? Modelo, string? NumSerie,
    string? Ubicacion, string? Clase, decimal? CapacidadMax, decimal? D, decimal? E,
    EspecificacionesEvaluacionDto? Originales = null, string? AjusteMotivo = null);

/// <summary>Todo lo guardado del Informe de Evaluación de un equipo (ya generado: tiene número IE-####-AAAA).</summary>
public record DatosInformeEvaluacionPdfDto(
    string                              Numero,
    DateTime?                           GeneradoEn,
    string?                             ResultadoGlobal,
    string                              NumeroEvaluacion,
    string?                             NumeroRq,
    bool                                RecojoEquipos,
    string?                             Cliente,
    string?                             Ruc,
    string?                             Sede,
    string?                             Direccion,
    string?                             Contacto,
    string?                             ContactoTelefono,
    string?                             Responsable,
    string?                             Apoyo,
    string?                             TecnicoInforme,
    EquipoInformeEvaluacionPdfDto       Equipo,
    decimal?                            Temperatura,
    decimal?                            Humedad,
    string?                             Procedencia,
    CondicionesEvaluacionDto            Condiciones,
    EstadoComponentesEvaluacionDto      Componentes,
    List<CeldaEvaluacionDto>            Celdas,
    int?                                TiempoEjecucionMin,
    string?                             DetalleResultado,
    string?                             ResumenResultado,
    string?                             Recomendaciones,
    string                              FormaPlato,
    decimal?                            ErrorMaximo,
    int                                 Criticos,
    string?                             MotivoCritico,
    List<LecturaPesajeEvaluacionDto>    Pesaje,
    List<CargaExcentricidadEvaluacionDto> Excentricidad,
    List<FotoInformeEvaluacionPdfDto>   Fotos,
    string?                             TipoEquipo = null,
    int?                                CantidadCeldas = null);

/// <summary>El PDF ya armado y el número del informe (IE-####-AAAA) con el que se nombra el archivo.</summary>
public record InformeEvaluacionPdfArchivoDto(string Numero, byte[] Contenido);
