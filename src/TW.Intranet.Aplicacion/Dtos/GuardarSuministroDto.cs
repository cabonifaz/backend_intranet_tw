namespace TW.Intranet.Aplicacion.Dtos;

/// <summary>Body de POST /api/maestros/suministros. IdSuministro = 0 para crear.</summary>
public class GuardarSuministroDto
{
    public long    IdSuministro       { get; set; }
    public string? Clase              { get; set; }
    public string? Tipo               { get; set; }
    public string? Subtipo            { get; set; }
    /// <summary>Opcional. Vacío si Clase = "servicio".</summary>
    public string? Marca              { get; set; }
    /// <summary>Opcional. Vacío si Clase = "servicio".</summary>
    public string? Modelo             { get; set; }
    public string? DescripcionAuto    { get; set; }
    public string? DescripcionManual  { get; set; }
    /// <summary>No aplica a servicios (se guarda vacío).</summary>
    public string? Alcance            { get; set; }
    public string? CtaContable        { get; set; }
    /// <summary>Texto libre (ej. "China"). No aplica a servicios.</summary>
    public string? Procedencia        { get; set; }
    public bool    EsActivoEnCatalogo { get; set; } = true;

    public bool                   UsarEnPropuestas    { get; set; }
    public decimal?               PrecioMinReferencia { get; set; }
    public List<EscalaTarifaDto>? Escalas             { get; set; }
    /// <summary>Áreas de ejecución: solo para servicios.</summary>
    public bool                   AplicaServicio      { get; set; }
    public bool                   AplicaMetrologia    { get; set; }

    /// <summary>Solo para Clase = "servicio".</summary>
    public string? IdPrimerProcedimiento  { get; set; }
    public string? IdSegundoProcedimiento { get; set; }

    public bool GuardarComoBorrador { get; set; }

    /// <summary>
    /// #4482 Tipos de servicio base (Num1 del catálogo TIPO_SERVICIO) a los que se amarra el suministro. Solo Clase = "servicio".
    /// null = no se tocan los vínculos guardados (compatibilidad); [] = sin tipos.
    /// </summary>
    public List<int>? IdsTiposServicio { get; set; }
}

/// <summary>#4482 Tipo de servicio base del negocio (catálogo TIPO_SERVICIO vigente).</summary>
public record TipoServicioBaseDto(int IdTipoServicio, string Nombre, string? Codigo = null);
