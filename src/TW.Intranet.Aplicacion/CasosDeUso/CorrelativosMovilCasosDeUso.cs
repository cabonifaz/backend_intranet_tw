using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ── App Mobile HU-14 / HU-34 — Correlativos de Metrología ──────────────────────────────────────────────────────────
// Las reglas (Hard Stop, ensayos finalizados, un solo ticket abierto por equipo, secuencia única CC-####-AAAA, reserva diaria, permisos del área de Metrología,
// notificaciones y auditoría) viven en los procedimientos. Aquí solo se valida la entrada.

/// <summary>Validación de la entrada de Correlativos (pública y sin dependencias: se prueba sin base de datos).</summary>
public static class ValidacionCorrelativos
{
    public const int MaxObservacion = 300;
    public static readonly string[] Filtros = ["todos", "pendientes", "asignados"];
    public static readonly string[] ModosReserva = ["todos", "propia"];

    /// <summary>Largo máximo del correlativo (columna <c>correlativo_metrologia.codigo</c>).</summary>
    public const int MaxCorrelativo = 20;
    public const string MensajeCorrelativoLargo = "El correlativo puede tener hasta 20 caracteres.";

    /// <summary>Filtro de "Mis tickets": vacío = todos; otro valor distinto de los permitidos → null.</summary>
    public static string? NormalizarFiltro(string? filtro)
    {
        var f = string.IsNullOrWhiteSpace(filtro) ? "todos" : filtro.Trim().ToLowerInvariant();
        return Filtros.Contains(f) ? f : null;
    }

    /// <summary>Correlativo en mayúsculas. El formato es libre (la empresa lo genera en otro sistema; CC-####-AAAA es solo un ejemplo): vacío → (true, null); más de 20 caracteres → (false, null).</summary>
    public static (bool Valido, string? Codigo) NormalizarCorrelativo(string? texto)
    {
        var t = texto?.Trim().ToUpperInvariant();
        if (string.IsNullOrEmpty(t)) return (true, null);
        return t.Length <= MaxCorrelativo ? (true, t) : (false, null);
    }

    public const int MaxTipoOtro = 100;
    /// <summary>Responsable escrito a mano (texto libre).</summary>
    public const int MaxResponsableTexto = 100;
    public const string MensajeResponsableLargo = "El responsable puede tener hasta 100 caracteres.";

    /// <summary>Recorta el texto del responsable; vacío → null.</summary>
    public static string? LimpiarResponsable(string? texto) => string.IsNullOrWhiteSpace(texto) ? null : texto.Trim();

    public static string? ErrorSolicitud(SolicitarCorrelativoDto? d)
    {
        if (d?.IdTipoCertificado is null or <= 0) return "Elige el tipo de certificado.";
        if ((d.Observacion?.Trim().Length ?? 0) > MaxObservacion) return $"La observación puede tener hasta {MaxObservacion} caracteres.";
        if ((d.TipoOtro?.Trim().Length ?? 0) > MaxTipoOtro) return $"El tipo de certificado puede tener hasta {MaxTipoOtro} caracteres.";
        return null;
    }
}

/// <summary>
/// Lado del técnico (HU-14): datos de la solicitud, solicitar, mis tickets, guardar el certificado y su reserva diaria.
/// Al guardar el N° de certificado de un equipo de OM avisa al M17 en tiempo real (equipo.finalizado si quedó listo para subir, y om.avance).
/// </summary>
public class CorrelativosTecnicoMovilCasoDeUso(ICorrelativosMovilRepositorio repositorio, IEmisionCertificadosRepositorio certificados,
                                               INotificadorTiempoReal notificador)
{
    private const string SinUsuario = "No se pudo identificar al usuario.";
    private const string SinEquipo = "Servicio o equipo no válido.";

    public Task<RespuestaDto<SolicitudCorrelativoDto>> ObtenerSolicitudAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct = default) =>
        idUsuario <= 0 ? Task.FromResult(new RespuestaDto<SolicitudCorrelativoDto>(1, SinUsuario))
        : idOs <= 0 || idOsEquipo <= 0 ? Task.FromResult(new RespuestaDto<SolicitudCorrelativoDto>(1, SinEquipo))
        : repositorio.ObtenerSolicitudAsync(idUsuario, idOs, idOsEquipo, ct);

    public Task<RespuestaDto<TicketCreadoDto>> SolicitarAsync(long idUsuario, long idOs, long idOsEquipo, SolicitarCorrelativoDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0) return Task.FromResult(new RespuestaDto<TicketCreadoDto>(1, SinUsuario));
        if (idOs <= 0 || idOsEquipo <= 0) return Task.FromResult(new RespuestaDto<TicketCreadoDto>(1, SinEquipo));
        var error = ValidacionCorrelativos.ErrorSolicitud(d);
        if (error is not null) return Task.FromResult(new RespuestaDto<TicketCreadoDto>(1, error));
        var obs = string.IsNullOrWhiteSpace(d!.Observacion) ? null : d.Observacion.Trim();
        return repositorio.SolicitarAsync(idUsuario, idOs, idOsEquipo, d.IdTipoCertificado!.Value, obs, string.IsNullOrWhiteSpace(d.TipoOtro) ? null : d.TipoOtro.Trim(), ct);
    }

    public Task<RespuestaDto<IReadOnlyList<TicketCorrelativoDto>>> ObtenerTicketsAsync(long idUsuario, string? filtro, long? idOs, CancellationToken ct = default)
    {
        if (idUsuario <= 0) return Task.FromResult(new RespuestaDto<IReadOnlyList<TicketCorrelativoDto>>(1, SinUsuario));
        var f = ValidacionCorrelativos.NormalizarFiltro(filtro);
        return f is null
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<TicketCorrelativoDto>>(1, "El filtro de tickets no es válido."))
            : repositorio.ObtenerTicketsAsync(idUsuario, f, idOs is > 0 ? idOs : null, ct);
    }

    public async Task<RespuestaDto<CertificadoGuardadoDto>> GuardarCertificadoAsync(long idUsuario, long idOs, long idOsEquipo, GuardarCertificadoDto? d,
                                                                                   CancellationToken ct = default)
    {
        if (idUsuario <= 0) return new(1, SinUsuario);
        if (idOs <= 0 || idOsEquipo <= 0) return new(1, SinEquipo);
        var (valido, codigo) = ValidacionCorrelativos.NormalizarCorrelativo(d?.NumeroCertificado);
        if (!valido || codigo is null) return new(1, "El certificado debe ser el correlativo que asignó Metrología (hasta 20 caracteres).");
        var r = await repositorio.GuardarCertificadoAsync(idUsuario, idOs, idOsEquipo, codigo, ct);
        if (r.IdTipoMensaje == 2) await notificador.EquipoOmActualizadoAsync(certificados, idOs, idOsEquipo);
        return r;
    }

    /// <summary>"Pedir correlativo anticipado" (Servicio Programado): objetivos de la OS, tipos de certificado y si ya se puede pedir (en ruta a la planta).</summary>
    public Task<RespuestaDto<CorrelativoAnticipadoDto>> ObtenerAnticipadoAsync(long idUsuario, long idOs, CancellationToken ct = default) =>
        idUsuario <= 0 ? Task.FromResult(new RespuestaDto<CorrelativoAnticipadoDto>(1, SinUsuario))
        : idOs <= 0 ? Task.FromResult(new RespuestaDto<CorrelativoAnticipadoDto>(1, "Servicio no válido."))
        : repositorio.ObtenerAnticipadoAsync(idUsuario, idOs, ct);

    /// <summary>Pide el correlativo de UN objetivo mientras el técnico va en ruta (no exige llegada ni ensayos; el SP valida OS propia, salida marcada y equipo libre).</summary>
    public Task<RespuestaDto<TicketCreadoDto>> SolicitarAnticipadoAsync(long idUsuario, long idOs, long idOsEquipo, SolicitarCorrelativoDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0) return Task.FromResult(new RespuestaDto<TicketCreadoDto>(1, SinUsuario));
        if (idOs <= 0 || idOsEquipo <= 0) return Task.FromResult(new RespuestaDto<TicketCreadoDto>(1, "Elige el objetivo al que se refiere el correlativo."));
        var error = ValidacionCorrelativos.ErrorSolicitud(d);
        if (error is not null) return Task.FromResult(new RespuestaDto<TicketCreadoDto>(1, error));
        var obs = string.IsNullOrWhiteSpace(d!.Observacion) ? null : d.Observacion.Trim();
        return repositorio.SolicitarAnticipadoAsync(idUsuario, idOs, idOsEquipo, d.IdTipoCertificado!.Value, obs, string.IsNullOrWhiteSpace(d.TipoOtro) ? null : d.TipoOtro.Trim(), ct);
    }

    /// <summary>La reserva diaria del propio técnico de Metrología (idempotente; quien no es técnico de Metrología no recibe nada).</summary>
    public Task<RespuestaDto<ReservaGeneradaDto>> GenerarMiReservaAsync(long idUsuario, CancellationToken ct = default) =>
        idUsuario <= 0 ? Task.FromResult(new RespuestaDto<ReservaGeneradaDto>(1, SinUsuario)) : repositorio.GenerarReservaAsync(idUsuario, "propia", ct);
}

/// <summary>Lado del Jefe de Metrología (HU-34): solicitudes de los técnicos, asignar el correlativo y generar la reserva diaria.</summary>
public class CorrelativosJefaturaMovilCasoDeUso(ICorrelativosMovilRepositorio repositorio)
{
    private const string SinUsuario = "No se pudo identificar al usuario.";

    public Task<RespuestaDto<CorrelativosJefaturaDto>> ObtenerPanelAsync(long idUsuario, CancellationToken ct = default) =>
        idUsuario <= 0 ? Task.FromResult(new RespuestaDto<CorrelativosJefaturaDto>(1, SinUsuario)) : repositorio.ObtenerPanelJefaturaAsync(idUsuario, ct);

    public Task<RespuestaDto<AsignacionCorrelativoDto>> AsignarAsync(long idUsuario, long idTicket, AsignarCorrelativoDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0) return Task.FromResult(new RespuestaDto<AsignacionCorrelativoDto>(1, SinUsuario));
        if (idTicket <= 0) return Task.FromResult(new RespuestaDto<AsignacionCorrelativoDto>(1, "Ticket no encontrado."));
        // Primero el responsable: sin él no se asigna el correlativo (una persona de la lista o un nombre escrito a mano)
        var textoResp = ValidacionCorrelativos.LimpiarResponsable(d?.Responsable);
        if (d?.IdResponsable is not > 0 && textoResp is null) return Task.FromResult(new RespuestaDto<AsignacionCorrelativoDto>(1, "Elige o escribe el responsable del correlativo."));
        if (textoResp is { Length: > ValidacionCorrelativos.MaxResponsableTexto }) return Task.FromResult(new RespuestaDto<AsignacionCorrelativoDto>(1, ValidacionCorrelativos.MensajeResponsableLargo));
        var (valido, codigo) = ValidacionCorrelativos.NormalizarCorrelativo(d.Correlativo);
        // El correlativo lo escribe a mano el Jefe de Metrología: el sistema no sugiere ni genera ninguno
        if (valido && codigo is null) return Task.FromResult(new RespuestaDto<AsignacionCorrelativoDto>(1, "Escribe el correlativo."));
        return !valido
            ? Task.FromResult(new RespuestaDto<AsignacionCorrelativoDto>(1, ValidacionCorrelativos.MensajeCorrelativoLargo))
            : repositorio.AsignarAsync(idUsuario, idTicket, codigo, d!.IdResponsable is > 0 ? d.IdResponsable.Value : 0, d.IdResponsable is > 0 ? null : textoResp, ct);
    }

    /// <summary>Corrige el correlativo y/o el responsable de un ticket asignado y aún sin usar (antes de emitir el documento).</summary>
    public Task<RespuestaDto<CorrelativoEditadoDto>> EditarAsync(long idUsuario, long idTicket, EditarCorrelativoDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0) return Task.FromResult(new RespuestaDto<CorrelativoEditadoDto>(1, SinUsuario));
        if (idTicket <= 0) return Task.FromResult(new RespuestaDto<CorrelativoEditadoDto>(1, "Ticket no encontrado."));
        var (valido, codigo) = ValidacionCorrelativos.NormalizarCorrelativo(d?.Correlativo);
        if (!valido) return Task.FromResult(new RespuestaDto<CorrelativoEditadoDto>(1, ValidacionCorrelativos.MensajeCorrelativoLargo));
        if (d?.IdResponsable is <= 0) return Task.FromResult(new RespuestaDto<CorrelativoEditadoDto>(1, "El responsable no es válido."));
        var textoResp = ValidacionCorrelativos.LimpiarResponsable(d?.Responsable);
        if (textoResp is { Length: > ValidacionCorrelativos.MaxResponsableTexto }) return Task.FromResult(new RespuestaDto<CorrelativoEditadoDto>(1, ValidacionCorrelativos.MensajeResponsableLargo));
        if (codigo is null && d?.IdResponsable is null && textoResp is null) return Task.FromResult(new RespuestaDto<CorrelativoEditadoDto>(1, "No hay cambios que guardar."));
        return repositorio.EditarAsync(idUsuario, idTicket, codigo, d?.IdResponsable, d?.IdResponsable is > 0 ? null : textoResp, ct);
    }

    /// <summary>La reserva de TODOS los técnicos de Metrología (la dispara el jefe al abrir la pantalla; idempotente por día).</summary>
    public Task<RespuestaDto<ReservaGeneradaDto>> GenerarReservaAsync(long idUsuario, CancellationToken ct = default) =>
        idUsuario <= 0 ? Task.FromResult(new RespuestaDto<ReservaGeneradaDto>(1, SinUsuario)) : repositorio.GenerarReservaAsync(idUsuario, "todos", ct);
}
