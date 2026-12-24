namespace TW.Intranet.Aplicacion.Dtos;

// Centro de Notificaciones — aprobar o rechazar desde la notificación (solicitudes que llegan de la app móvil)

/// <summary>
/// La solicitud a la que apunta una notificación de tipo aprobacion_pendiente. <c>Tipo</c>: reprogramacion | cierre. <c>Estado</c>: pendiente | aprobada | rechazada.
/// <c>PuedeResolver</c> = sigue pendiente y este usuario es el encargado del área (o supervisión general): solo entonces se muestran Aprobar / Rechazar.
/// </summary>
public record AprobacionNotificacionDto(string Tipo, long IdSolicitud, string Estado, bool PuedeResolver, long IdOs, string NumeroOs, string? Tecnico, string Titulo,
                                        string? Detalle, string? Motivo, string? Comentario, string? ResueltoPor);
