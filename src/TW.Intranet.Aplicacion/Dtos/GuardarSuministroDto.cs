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

    // #4482 (14/12): los tipos de servicio base ya no se guardan por suministro: se heredan de su Tipo de Suministro
    // (POST/PATCH api/maestros/tipo-suministro). Si el front aún envía idsTiposServicio, se ignora.
}

/// <summary>#4482 Tipo de servicio base del negocio (catálogo TIPO_SERVICIO vigente).</summary>
public record TipoServicioBaseDto(int IdTipoServicio, string Nombre, string? Codigo = null);

/// <summary>#4482 Tipo de Suministro (TIPO_SUMINISTRO) con los tipos de servicio base que lo componen.</summary>
public record TipoSuministroDto(int Id, string Codigo, string Nombre, string? Clase, int Suministros,
    List<TipoServicioBaseDto> TiposServicio);

/// <summary>Body de POST api/maestros/tipo-suministro. Codigo opcional (se arma desde el nombre).</summary>
public class CrearTipoSuministroDto
{
    public string?    Label            { get; set; }
    public string?    Codigo           { get; set; }
    /// <summary>servicio | equipo | instrumento | pesa.</summary>
    public string?    Clase            { get; set; }
    /// <summary>Num1 del catálogo TIPO_SERVICIO. Clase servicio: al menos uno; otra clase: vacío.</summary>
    public List<int>? IdsTiposServicio { get; set; }
}

/// <summary>Body de PATCH api/maestros/tipo-suministro/{id}. null u omitido = no se toca.</summary>
public class EditarTipoSuministroDto
{
    public string?    Label            { get; set; }
    public List<int>? IdsTiposServicio { get; set; }
}
