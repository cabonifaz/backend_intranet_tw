namespace TW.Intranet.Aplicacion.Dtos;

/// <summary>Ficha del suministro (HU-86). Coincide con SuministroDetalle del front.</summary>
public record SuministroDetalleDto(
    // Datos del listado
    long   IdSuministro,
    string Codigo,
    string Clase,
    string ClaseLabel,
    string Tipo,
    string TipoLabel,
    string Subtipo,
    string SubtipoLabel,
    string Descripcion,
    string Marca,
    string Modelo,
    string CtaContable,
    string Procedencia,
    string ProcedenciaLabel,
    string Estado,
    bool   EsActivoEnCatalogo,
    bool   UsarEnPropuestas,

    // Descripciones
    string DescripcionAuto,
    string DescripcionManual,

    // Alcance
    string Alcance,

    // Panel cotización
    decimal?              PrecioMinReferencia,
    List<EscalaTarifaDto> Escalas,
    bool                  AplicaServicio,
    bool                  AplicaMetrologia,

    // Procedimientos (solo clase "servicio")
    string? IdPrimerProcedimiento,
    string? IdSegundoProcedimiento,

    // Trazabilidad
    string    UsuarioRegistro,
    DateTime? FechaRegistro,
    DateTime? FechaModificacion,
    int       TotalEdiciones,
    string    FirmaDigital,

    // Adjuntos (aún sin carga real de archivos)
    string UrlFoto,
    string UrlManualPdf,

    // #4482 Tipos de servicio base vinculados (solo clase "servicio")
    List<TipoServicioBaseDto>? TiposServicio = null
);
