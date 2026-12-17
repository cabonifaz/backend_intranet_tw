using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ── Flujo Operaciones antes de SSOMA (reunión con el cliente 14/12/2026, bloque 1) ──────────────

/// <summary>
/// Paso 1 de M8: Operaciones pre-asigna técnicos tentativos y fecha tentativa a una o varias OS/OM emitidas (masiva: hasta 20,
/// mismo cliente) y las envía a SSOMA, que valida a ESOS técnicos. Todo o nada; las reglas las valida SP_PreAsignarOs.
/// Cada orden emite ssoma.os_cambio_estado (causa preasignacion) para refrescar la bandeja SSOMA.
/// </summary>
public class PreAsignarOsCasoDeUso(IProgramacionRepositorio repositorio, INotificadorTiempoReal notificador)
{
    public const int MaxOrdenes = 20;

    public async Task<RespuestaDto<IReadOnlyList<PreasignacionOsDto>>> EjecutarAsync(PreAsignarOsDto? d, long idUsuario, CancellationToken ct = default)
    {
        var (preasignacion, error) = Normalizar(d);
        if (error is not null) return new(1, error);

        var r = await repositorio.PreAsignarAsync(preasignacion!, idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { } ordenes)
            foreach (var o in ordenes)
                await notificador.SsomaOsCambioEstadoAsync(new CambioEstadoSsomaDto(o.IdOs, o.Numero, null, null, o.EstadoSsoma, false),
                                                           "preasignacion");
        return r;
    }

    internal static (NuevaPreasignacion? Preasignacion, string? Error) Normalizar(PreAsignarOsDto? d)
    {
        if (d is null) return (null, "Indica las órdenes, los técnicos y la fecha tentativa.");

        var ordenes = (d.IdsOs ?? []).Distinct().ToList();
        if (ordenes.Count == 0) return (null, "Selecciona al menos una orden.");
        if (ordenes.Any(id => id <= 0)) return (null, "Una o más órdenes no son válidas.");
        if (ordenes.Count > MaxOrdenes) return (null, $"La pre-asignación masiva admite hasta {MaxOrdenes} órdenes.");

        if (d.FechaTentativa is null) return (null, "Indica la fecha tentativa.");
        if (!EntradaProgramar.FechaEnRango(d.FechaTentativa.Value)) return (null, "La fecha tentativa no es válida.");
        if (d.FechaTentativa.Value.Date < DateTime.Today) return (null, "La fecha tentativa no puede ser anterior a hoy.");

        TimeSpan? inicio = null, fin = null;
        var conInicio = !string.IsNullOrWhiteSpace(d.HoraInicio);
        var conFin    = !string.IsNullOrWhiteSpace(d.HoraFin);
        if (conInicio || conFin)
        {
            if (!conInicio || !conFin) return (null, "Indica la franja horaria completa (inicio y fin) o déjala vacía.");
            if (!EntradaProgramar.TryHora(d.HoraInicio, out var i) || !EntradaProgramar.TryHora(d.HoraFin, out var f))
                return (null, "Las horas deben tener el formato HH:mm.");
            if (f <= i) return (null, "La hora fin de la franja debe ser posterior a la hora de inicio.");
            inicio = i; fin = f;
        }

        if (d.IdTecnicoPrincipal <= 0) return (null, "Selecciona el técnico principal.");
        var apoyo = (d.IdsTecnicosApoyo ?? []).Distinct().ToList();
        if (apoyo.Any(id => id <= 0)) return (null, "Los técnicos de apoyo no son válidos.");
        apoyo.Remove(d.IdTecnicoPrincipal);
        if (apoyo.Count > EntradaProgramar.MaxApoyo) return (null, $"Una pre-asignación admite hasta {EntradaProgramar.MaxApoyo} técnicos de apoyo.");

        var obs = d.Observaciones?.Trim();
        if (obs is { Length: > EntradaProgramar.MaxObservaciones })
            return (null, $"Las observaciones no pueden superar {EntradaProgramar.MaxObservaciones} caracteres.");

        return (new NuevaPreasignacion(ordenes, d.FechaTentativa.Value.Date, inicio, fin, d.IdTecnicoPrincipal, apoyo,
                                       string.IsNullOrEmpty(obs) ? null : obs), null);
    }
}

/// <summary>
/// SSOMA devuelve la OS/OM a Operaciones para reasignar técnicos (un técnico pre-asignado no puede habilitarse): la orden
/// sale de SSOMA y vuelve al paso 1 de M8 con el motivo. Emite ssoma.os_cambio_estado (causa devuelta_operaciones).
/// </summary>
public class DevolverPreasignacionSsomaCasoDeUso(ISsomaRepositorio repositorio, INotificadorTiempoReal notificador)
{
    public const int MinMotivo = 10;
    public const int MaxMotivo = 500;

    public async Task<RespuestaDto<DevolucionOperacionesSsomaDto>> EjecutarAsync(long idOs, DevolverOperacionesSsomaDto? d, long idUsuario,
                                                                                 CancellationToken ct = default)
    {
        if (idOs <= 0) return new(1, "Indica la orden.");
        var motivo = d?.Motivo?.Trim();
        if (string.IsNullOrEmpty(motivo) || motivo.Length < MinMotivo)
            return new(1, $"Indica el motivo de la devolución (al menos {MinMotivo} caracteres): qué técnico y por qué.");
        if (motivo.Length > MaxMotivo) return new(1, $"El motivo no puede superar {MaxMotivo} caracteres.");

        var r = await repositorio.DevolverOperacionesAsync(idOs, motivo, idUsuario, ct);
        if (r.IdTipoMensaje == 2)
            await notificador.SsomaOsCambioEstadoAsync(new CambioEstadoSsomaDto(idOs, r.Datos?.Numero, null, null, null, false),
                                                       "devuelta_operaciones");
        return r;
    }
}
