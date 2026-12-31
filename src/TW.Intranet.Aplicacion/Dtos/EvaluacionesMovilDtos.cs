namespace TW.Intranet.Aplicacion.Dtos;

// ── App Mobile M18 — Evaluaciones de Servicio Técnico ──────────────────────────────────────

/// <summary>
/// Equipo del cliente que se evalúa (los datos para reconocerlo en planta). EtapasConformes = etapas del Informe de Evaluación ya conformes (0 a 4);
/// InformeGenerado / NumeroInforme = el informe del equipo ya se generó (IE-####-AAAA). La evaluación solo se puede finalizar con todos los informes generados.
/// </summary>
public record EquipoEvaluacionMovilDto(
    long    IdEquipo,
    string? CodigoTw,
    string? CodigoCliente,
    string? Nombre,
    string? Marca,
    string? Modelo,
    string? NumSerie,
    int     EtapasConformes = 0,
    bool    InformeGenerado = false,
    string? NumeroInforme = null);

/// <summary>
/// Evaluación programada del técnico (responsable o apoyo). Fecha = día de la evaluación (yyyy-MM-dd); Estado = programada | en_ejecucion;
/// Rol = responsable | apoyo; RecojoEquipos = true: los equipos van al laboratorio TW, false: se evalúan en planta; IniciadaEn = hora (Lima) en que se inició.
/// Observaciones = observaciones internas de la ficha (no van al cliente).
/// </summary>
public record EvaluacionMovilDto(
    long      IdEvaluacion,
    string    NumeroEvaluacion,
    string?   NumeroRq,
    string?   Cliente,
    string?   Sede,
    string?   Direccion,
    bool      RecojoEquipos,
    string?   FechaEvaluacion,
    string    Estado,
    string    Rol,
    string?   Responsable,
    string?   Apoyo,
    string?   Observaciones,
    DateTime? IniciadaEn,
    List<EquipoEvaluacionMovilDto> Equipos);

/// <summary>Lo que envía la app al iniciar o finalizar. CapturadoEn = hora (ISO 8601, UTC) en que el técnico tocó el botón; Observacion solo se usa al finalizar (opcional, hasta 500).</summary>
public class PeticionEstadoEvaluacionMovilDto
{
    public string? CapturadoEn { get; set; }
    public string? Observacion { get; set; }
}

/// <summary>Resultado del cambio de estado. Repetida = ya estaba en ese estado (reintento). Diferida = se guardó sin conexión y llegó después.</summary>
public record ResultadoEstadoEvaluacionMovilDto(long IdEvaluacion, string Estado, bool Repetida, bool Diferida);
