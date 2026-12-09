using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>
/// #4480: la IA lee la evidencia de aceptación (correo, captura o PDF) y dictamina si el cliente aceptó la propuesta.
/// Nunca lanza excepción: si la IA falla o no está configurada devuelve Estado = "omitida".
/// </summary>
public interface IValidadorAceptacionIa
{
    Task<DictamenAceptacionDto> ValidarAsync(SolicitudValidacionAceptacionIa solicitud, CancellationToken ct);
}
