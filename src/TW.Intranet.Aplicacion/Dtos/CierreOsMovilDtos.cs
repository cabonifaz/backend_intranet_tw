namespace TW.Intranet.Aplicacion.Dtos;

// App Mobile — Cierre de una OS / OM con objetivos sin terminar (con aprobación de Jefatura)

/// <summary>Objetivos de la orden (toda, con sus visitas) y la última solicitud de cierre. <c>Estado</c>: null · pendiente · aprobada · rechazada.</summary>
public record CierreOsMovilDto(string NumeroOs, string EstadoOs, int Objetivos, int SinTerminar, int Firmados, string? Estado, string? Motivo, string? Comentario);

public record PeticionCierreOsMovilDto(string? Motivo);
