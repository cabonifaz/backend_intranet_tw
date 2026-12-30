namespace TW.Intranet.Aplicacion.Dtos;

/// <summary>Sede del cliente de un RQ elegible para armar propuesta.</summary>
public record SedeRqPropuestaDto(long IdSede, string Nombre, string? Direccion, string? Ciudad);

/// <summary>HU-07 — RQ derivado a Comercial o Metrología, candidato para crear propuesta nueva.</summary>
public record RqElegiblePropuestaDto(
    long IdRq, string? NumeroRq, DateTime? FechaRq, long IdCliente, string? Cliente, string? Ruc, string? DescripcionCliente,
    DateTime? FechaSolicitada, long? IdComercial, string? Comercial, long? IdSedeRq, string? AreaLabel,
    IReadOnlyList<SedeRqPropuestaDto> Sedes);
