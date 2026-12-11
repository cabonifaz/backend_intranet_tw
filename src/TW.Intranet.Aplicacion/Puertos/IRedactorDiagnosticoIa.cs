namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>El diagnóstico final que elabora la IA. Error != null: la IA no está disponible o no respondió (lo registra el técnico).</summary>
public record DiagnosticoRedactadoIa(string? ResumenTrabajo, string? AnalisisConformidad, string? Conclusion, string? Error,
    string? SeveridadGeneral = null, string? EstadoEquipo = null, bool RevisionJefatura = false, bool Precotizacion = false, bool SegundaVisita = false);

/// <summary>Elabora el diagnóstico final de todo el trabajo realizado en un equipo: severidad, estado, acciones y análisis de conformidad.</summary>
public interface IRedactorDiagnosticoIa
{
    Task<DiagnosticoRedactadoIa> RedactarAsync(string hechos, CancellationToken ct);
}
