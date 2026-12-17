namespace TW.Intranet.Aplicacion.Dtos;

/// <summary>App Mobile HU-33 — Un equipo de la OS / OM con su informe (si ya se generó).</summary>
public record EquipoOrdenRevisionDto(
    long? IdInforme, string? NumeroInforme, string? Equipo, string? CodigoEquipo, string? Trabajo, string? EstadoEjecucion, string? Responsable, bool Firmado);

/// <summary>App Mobile HU-33 — Todo lo trabajado en la OS / OM de un informe. Finalizada = en la app solo se ve.</summary>
public record OrdenRevisionDto(
    string NumeroOs, bool Finalizada, string? Cliente, string? Sede, string? Tecnico, string? FechaEjecucion, string? HoraLlegada, string? HoraFin,
    int Equipos, int Informes, int Firmados, string? ConstanciaFirmadaEn, string? ConstanciaCerradaEn, IReadOnlyList<EquipoOrdenRevisionDto> Detalle);
