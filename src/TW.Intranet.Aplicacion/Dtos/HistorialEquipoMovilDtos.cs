namespace TW.Intranet.Aplicacion.Dtos;

/// <summary>Equipo del que se consulta el historial.</summary>
public record EquipoHistorialMovilDto(string Nombre, string? Marca, string? Modelo, string? NumeroSerie, string? CodigoTw, string? CodigoCliente);

public record FallaHistorialMovilDto(string Titulo, string? Detalle);

/// <summary>Un informe anterior del equipo (Fecha yyyy-MM-dd). Sin precios ni datos de la precotización.</summary>
public record InformeHistorialMovilDto(
    long IdInforme, string Numero, int Version, string Estado, string? Fecha, string? NumeroOs, string? TipoServicio, string? Tecnico,
    string? Severidad, string? EstadoEquipo, string? Diagnostico, int Ensayos, int EnsayosNoConformes, bool DeEstaOrden,
    List<FallaHistorialMovilDto> Fallas, List<string> Recomendaciones);

public record HistorialEquipoMovilDto(EquipoHistorialMovilDto Equipo, List<InformeHistorialMovilDto> Informes);
