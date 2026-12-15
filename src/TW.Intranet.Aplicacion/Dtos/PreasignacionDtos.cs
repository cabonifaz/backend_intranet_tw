namespace TW.Intranet.Aplicacion.Dtos;

// ── Flujo Operaciones antes de SSOMA (reunión con el cliente 14/12/2026, bloque 1) ──────────────

/// <summary>
/// Paso 1 de M8: pre-asignación de técnicos tentativos y fecha tentativa. Una orden = individual; varias (hasta 20, mismo
/// cliente) = masiva con los mismos técnicos, fecha y franja. Al guardar, las órdenes pasan a SSOMA.
/// </summary>
public class PreAsignarOsDto
{
    public List<long>? IdsOs              { get; set; }
    /// <summary>Fecha tentativa (un solo día, yyyy-MM-dd).</summary>
    public DateTime?   FechaTentativa     { get; set; }
    /// <summary>Franja horaria opcional (HH:mm): las dos o ninguna.</summary>
    public string?     HoraInicio         { get; set; }
    public string?     HoraFin            { get; set; }
    public long        IdTecnicoPrincipal { get; set; }
    public List<long>? IdsTecnicosApoyo   { get; set; }
    public string?     Observaciones      { get; set; }
}

/// <summary>Entrada ya depurada para el SP.</summary>
public record NuevaPreasignacion(IReadOnlyList<long> IdsOs, DateTime Fecha, TimeSpan? HoraInicio, TimeSpan? HoraFin,
                                 long IdTecnicoPrincipal, IReadOnlyList<long> IdsApoyo, string? Observaciones);

/// <summary>Resultado por orden: estado SSOMA con el que quedó (pendiente_ssoma o habilitada_ssoma).</summary>
public record PreasignacionOsDto(long IdOs, string? Numero, long? IdPreasignacion, string? EstadoSsoma);

/// <summary>SSOMA devuelve la orden a Operaciones para reasignar técnicos. Motivo obligatorio (10 a 500 caracteres).</summary>
public class DevolverOperacionesSsomaDto
{
    public string? Motivo { get; set; }
}

public record DevolucionOperacionesSsomaDto(long IdOs, string? Numero, string? Motivo);
