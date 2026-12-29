using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ══════════════════════ M18 Evaluaciones de Servicio Técnico (HU-102 a HU-104) ══════════════════════
// La ficha de evaluación ya programa (fecha + técnicos): no pasa por Mód 8. La parte de la app móvil (mostrarla al técnico y moverla a
// en_ejecucion / finalizada) la hace Cristopher; aquí id_servicio queda vacío.

/// <summary>Validaciones de entrada comunes de las evaluaciones.</summary>
internal static class EntradaEvaluacion
{
    public const int MaxEquipos         = 200;
    public const int MaxObservaciones   = 2000;
    public const int MaxMotivo          = 400;
    public const int ComentarioMinimo   = 20;
    public const int ComentarioMaximo   = 500;
    public const int MaxTextoBusqueda   = 100;

    /// <summary>[responsable, apoyo?] → (responsable, apoyo) o error.</summary>
    public static (long? Responsable, long? Apoyo, string? Error) Tecnicos(List<long>? ids)
    {
        var lista = (ids ?? []).ToList();
        if (lista.Any(i => i <= 0)) return (null, null, "Los técnicos no son válidos.");
        if (lista.Count > 2) return (null, null, "Una evaluación admite un técnico responsable y un técnico de apoyo.");
        if (lista.Count == 2 && lista[0] == lista[1]) return (null, null, "El técnico de apoyo debe ser distinto del responsable.");
        return (lista.Count > 0 ? lista[0] : null, lista.Count > 1 ? lista[1] : null, null);
    }

    public static string? Busqueda(string? q)
    {
        var t = q?.Trim();
        return string.IsNullOrEmpty(t) ? null : t.Length > MaxTextoBusqueda ? t[..MaxTextoBusqueda] : t;
    }
}

/// <summary>GET tecnicos-disponibles: técnicos activos de Servicio Técnico para responsable y apoyo.</summary>
public class ObtenerTecnicosEvaluacionCasoDeUso(IEvaluacionesRepositorio repositorio)
{
    public Task<RespuestaDto<IReadOnlyList<TecnicoEvaluacionDto>>> EjecutarAsync(long idUsuario, CancellationToken ct = default)
        => repositorio.ListarTecnicosAsync(idUsuario, ct);
}

/// <summary>GET clientes/{idCliente}/equipos: equipos activos del cliente (filtro opcional por sede y texto).</summary>
public class ObtenerEquiposClienteEvaluacionCasoDeUso(IEvaluacionesRepositorio repositorio)
{
    public Task<RespuestaDto<IReadOnlyList<EquipoClienteEvaluacionDto>>> EjecutarAsync(long idCliente, long? idSede, string? q, long? idEvaluacion,
                                                                                      long idUsuario, CancellationToken ct = default)
        => idCliente <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<EquipoClienteEvaluacionDto>>(1, "Indica el cliente."))
            : repositorio.ListarEquiposClienteAsync(idCliente, idSede is > 0 ? idSede : null, EntradaEvaluacion.Busqueda(q),
                                                   idEvaluacion is > 0 ? idEvaluacion : null, idUsuario, ct);
}

/// <summary>GET rqs-elegibles: RQ derivados a Servicio Técnico, activos y sin evaluación activa.</summary>
public class ObtenerRqsElegiblesEvaluacionCasoDeUso(IEvaluacionesRepositorio repositorio)
{
    public Task<RespuestaDto<IReadOnlyList<RqElegibleEvaluacionDto>>> EjecutarAsync(string? q, long idUsuario, CancellationToken ct = default)
        => repositorio.ListarRqsElegiblesAsync(EntradaEvaluacion.Busqueda(q), idUsuario, ct);
}

/// <summary>GET motivos-anulacion.</summary>
public class ObtenerMotivosAnulacionEvaluacionCasoDeUso(IEvaluacionesRepositorio repositorio)
{
    public Task<RespuestaDto<IReadOnlyList<MotivoAnulacionEvaluacionDto>>> EjecutarAsync(long idUsuario, CancellationToken ct = default)
        => repositorio.ListarMotivosAnulacionAsync(idUsuario, ct);
}

/// <summary>
/// POST (idEvaluacion = 0) y PUT: registra o edita. emitir = true la deja programada (requiere equipos, responsable y fecha desde hoy;
/// lo valida el SP). Al emitir avisa a la bandeja con evaluacion.creada.
/// </summary>
public class GuardarEvaluacionCasoDeUso(IEvaluacionesRepositorio repositorio, INotificadorTiempoReal notificador)
{
    public async Task<RespuestaDto<EvaluacionGuardadaDto>> EjecutarAsync(long idEvaluacion, GuardarEvaluacionDto? d, long idUsuario,
                                                                        CancellationToken ct = default)
    {
        if (d is null) return new(1, "Envía los datos de la evaluación.");
        if (idEvaluacion < 0) return new(1, "La evaluación no es válida.");
        if (d.IdRq <= 0) return new(1, "Elige el RQ de origen.");
        if (d.IdSede <= 0) return new(1, "Elige la sede del cliente.");

        var equipos = (d.IdsEquipos ?? []).Distinct().ToList();
        if (equipos.Any(i => i <= 0)) return new(1, "Los equipos seleccionados no son válidos.");
        if (equipos.Count > EntradaEvaluacion.MaxEquipos) return new(1, $"Una evaluación admite hasta {EntradaEvaluacion.MaxEquipos} equipos.");
        if (d.Emitir && equipos.Count == 0) return new(1, "Selecciona al menos un equipo para emitir la evaluación.");

        var (responsable, apoyo, error) = EntradaEvaluacion.Tecnicos(d.IdsTecnicos);
        if (error is not null) return new(1, error);
        if (d.Emitir && responsable is null) return new(1, "Elige el técnico responsable para emitir la evaluación.");
        if (d.Emitir && d.FechaEvaluacion is null) return new(1, "Indica la fecha de la evaluación.");

        var obs = d.ObservacionesInternas?.Trim();
        if (obs is { Length: > EntradaEvaluacion.MaxObservaciones })
            return new(1, $"Las observaciones no pueden superar {EntradaEvaluacion.MaxObservaciones} caracteres.");

        var r = await repositorio.GuardarAsync(new NuevaEvaluacion(idEvaluacion, d.IdRq, d.IdSede, d.RecojoEquipos, equipos, d.FechaEvaluacion,
                                                                   responsable, apoyo, string.IsNullOrEmpty(obs) ? null : obs, d.Emitir),
                                               idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { Emitida: true } e)
            await notificador.EvaluacionEventoAsync(EventosTiempoReal.EvaluacionCreada, e);
        return r;
    }
}

/// <summary>GET bandeja (HU-103).</summary>
public class ObtenerBandejaEvaluacionesCasoDeUso(IEvaluacionesRepositorio repositorio)
{
    private static readonly string[] Estados = ["todos", "borrador", "programada", "en_ejecucion", "finalizada", "anulada"];

    public Task<RespuestaDto<BandejaEvaluacionesDto>> EjecutarAsync(FiltrosBandejaEvaluacionesDto f, long idUsuario, CancellationToken ct = default)
    {
        var estado = string.IsNullOrWhiteSpace(f.Estado) ? null : f.Estado.Trim().ToLowerInvariant();
        if (estado is not null && !Estados.Contains(estado))
            return Task.FromResult(new RespuestaDto<BandejaEvaluacionesDto>(1, "El estado del filtro no es válido."));
        if (f.Desde is { } desde && f.Hasta is { } hasta && hasta < desde)
            return Task.FromResult(new RespuestaDto<BandejaEvaluacionesDto>(1, "La fecha final no puede ser anterior a la inicial."));

        var normal = f with
        {
            Estado    = estado,
            IdTecnico = f.IdTecnico is > 0 ? f.IdTecnico : null,
            Q         = EntradaEvaluacion.Busqueda(f.Q),
            Pagina    = Math.Max(f.Pagina, 1),
            PorPagina = Math.Clamp(f.PorPagina, 1, 100),
        };
        return repositorio.ListarBandejaAsync(normal, idUsuario, ct);
    }
}

/// <summary>GET {id} (HU-104).</summary>
public class ObtenerDetalleEvaluacionCasoDeUso(IEvaluacionesRepositorio repositorio)
{
    public Task<RespuestaDto<DetalleEvaluacionDto>> EjecutarAsync(long idEvaluacion, long idUsuario, CancellationToken ct = default)
        => idEvaluacion <= 0
            ? Task.FromResult(new RespuestaDto<DetalleEvaluacionDto>(1, "La evaluación no es válida."))
            : repositorio.ObtenerDetalleAsync(idEvaluacion, idUsuario, ct);
}

/// <summary>POST {id}/reprogramar: fecha y técnicos de una evaluación programada (no los equipos).</summary>
public class ReprogramarEvaluacionCasoDeUso(IEvaluacionesRepositorio repositorio, INotificadorTiempoReal notificador)
{
    public async Task<RespuestaDto<EvaluacionGuardadaDto>> EjecutarAsync(long idEvaluacion, ReprogramarEvaluacionDto? d, long idUsuario,
                                                                        CancellationToken ct = default)
    {
        if (idEvaluacion <= 0) return new(1, "La evaluación no es válida.");
        if (d?.FechaEvaluacion is null) return new(1, "Indica la nueva fecha de la evaluación.");

        var (responsable, apoyo, error) = EntradaEvaluacion.Tecnicos(d.IdsTecnicos);
        if (error is not null) return new(1, error);
        if (responsable is null) return new(1, "Elige el técnico responsable.");

        var motivo = d.Motivo?.Trim();
        if (motivo is { Length: > EntradaEvaluacion.MaxMotivo })
            return new(1, $"El motivo no puede superar {EntradaEvaluacion.MaxMotivo} caracteres.");

        var r = await repositorio.ReprogramarAsync(new NuevaReprogramacionEvaluacion(idEvaluacion, d.FechaEvaluacion.Value, responsable.Value, apoyo,
                                                                                    string.IsNullOrEmpty(motivo) ? null : motivo), idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { } e)
            await notificador.EvaluacionEventoAsync(EventosTiempoReal.EvaluacionReprogramada, e);
        return r;
    }
}

/// <summary>POST {id}/anular: motivo tipificado + comentario de 20 a 500 caracteres (desde borrador o programada).</summary>
public class AnularEvaluacionCasoDeUso(IEvaluacionesRepositorio repositorio, INotificadorTiempoReal notificador)
{
    public async Task<RespuestaDto<EvaluacionGuardadaDto>> EjecutarAsync(long idEvaluacion, AnularEvaluacionDto? d, long idUsuario,
                                                                        CancellationToken ct = default)
    {
        if (idEvaluacion <= 0) return new(1, "La evaluación no es válida.");
        if (d is null || d.IdMotivoAnulacion <= 0) return new(1, "Elige el motivo de anulación.");
        var comentario = d.Comentario?.Trim() ?? "";
        if (comentario.Length < EntradaEvaluacion.ComentarioMinimo)
            return new(1, $"La justificación es obligatoria (mínimo {EntradaEvaluacion.ComentarioMinimo} caracteres).");
        if (comentario.Length > EntradaEvaluacion.ComentarioMaximo)
            return new(1, $"La justificación no puede superar {EntradaEvaluacion.ComentarioMaximo} caracteres.");

        var r = await repositorio.AnularAsync(idEvaluacion, d.IdMotivoAnulacion, comentario, idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { } e)
            await notificador.EvaluacionEventoAsync(EventosTiempoReal.EvaluacionAnulada, e);
        return r;
    }
}
