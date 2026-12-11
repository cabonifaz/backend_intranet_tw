namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Lo que redacta la IA del diagnóstico final. Error != null: la IA no está disponible o no respondió (el técnico lo escribe a mano).</summary>
public record DiagnosticoRedactadoIa(string? ResumenTrabajo, string? AnalisisConformidad, string? Conclusion, string? Error);

/// <summary>Redacta el diagnóstico final de todo el trabajo realizado en un equipo. El resultado de conformidad ya viene decidido por el servidor: la IA lo sustenta.</summary>
public interface IRedactorDiagnosticoIa
{
    Task<DiagnosticoRedactadoIa> RedactarAsync(string hechos, string conformidad, CancellationToken ct);
}
