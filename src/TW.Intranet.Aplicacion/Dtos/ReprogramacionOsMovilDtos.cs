namespace TW.Intranet.Aplicacion.Dtos;

// App Mobile — Reprogramación de los objetivos pendientes de una visita, dentro de la MISMA OS / OM (con aprobación de Jefatura)

/// <summary>
/// ¿Puede el técnico reprogramar lo que le quedó pendiente? <c>Disponible</c> = false trae el porqué en <c>MotivoNoDisponible</c>. <c>Codigos</c> = los equipos pendientes de su visita.
/// <c>Estado</c> (la última solicitud de la OS): null · pendiente · aprobada · rechazada; Fecha «yyyy-MM-dd», horas «HH:mm».
/// </summary>
public record ReprogramacionOsMovilDto(string NumeroOs, string EstadoOs, bool Disponible, string? MotivoNoDisponible, int Objetivos, int Pendientes, string? Codigos,
                                       string? Estado, string? FechaPropuesta, string? HoraInicio, string? HoraFin, string? Motivo, string? Comentario);

/// <summary>Propuesta del técnico: Fecha «yyyy-MM-dd» (posterior a hoy), HoraInicio y HoraFin «HH:mm», Motivo de 3 a 500 caracteres.</summary>
public record PeticionReprogramacionOsMovilDto(string? Fecha, string? HoraInicio, string? HoraFin, string? Motivo);
