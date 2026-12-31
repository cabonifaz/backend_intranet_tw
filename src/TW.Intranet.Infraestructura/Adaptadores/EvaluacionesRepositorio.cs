using System.Text.Json;
using MySqlConnector;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>M18 Evaluaciones de Servicio Técnico. Todo pasa por SPs parametrizados.</summary>
public class EvaluacionesRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), IEvaluacionesRepositorio
{
    private static object FechaParam(DateOnly? f) => f is { } d ? d.ToDateTime(TimeOnly.MinValue) : DBNull.Value;

    private static async Task<EvaluacionGuardadaDto?> LeerGuardadaAsync(MySqlDataReader r, CancellationToken ct)
    {
        await r.NextResultAsync(ct);
        if (!await r.ReadAsync(ct)) return null;
        return new EvaluacionGuardadaDto(EnteroLargo(r, "id_evaluacion"), Texto(r, "numero_evaluacion") ?? "", Texto(r, "estado") ?? "")
        {
            Emitida              = Booleano(r, "emitida"),
            IdTecnicoResponsable = EnteroLargoNulo(r, "id_tecnico_responsable"),
            IdTecnicoApoyo       = EnteroLargoNulo(r, "id_tecnico_apoyo"),
            FechaEvaluacion      = Fecha(r, "fecha_evaluacion"),
        };
    }

    private Task<RespuestaDto<EvaluacionGuardadaDto>> EjecutarGuardadoAsync(string sp, Action<MySqlParameterCollection> parametros, CancellationToken ct)
        => EjecutarAsync(sp, parametros,
            async (r, mensaje) => await LeerGuardadaAsync(r, ct) is { } e
                ? new RespuestaDto<EvaluacionGuardadaDto>(2, mensaje, e)
                : new RespuestaDto<EvaluacionGuardadaDto>(3, "El procedimiento no devolvió la evaluación."),
            ct);

    // ══════════════════════ Catálogos de la ficha ══════════════════════

    public Task<RespuestaDto<IReadOnlyList<TecnicoEvaluacionDto>>> ListarTecnicosAsync(long idUsuario, CancellationToken ct)
        => EjecutarAsync<IReadOnlyList<TecnicoEvaluacionDto>>("SP_ObtenerTecnicosEvaluacion",
            p => p.AddWithValue("p_id_usuario", idUsuario),
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<TecnicoEvaluacionDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new TecnicoEvaluacionDto(EnteroLargo(r, "id_usuario"), Texto(r, "nombre") ?? "", Texto(r, "cargo"), Texto(r, "codigo_cargo")));
                return new(2, mensaje, lista);
            },
            ct);

    public Task<RespuestaDto<IReadOnlyList<EquipoClienteEvaluacionDto>>> ListarEquiposClienteAsync(long idCliente, long? idSede, string? q, long? idEvaluacion,
                                                                                                   long idUsuario, CancellationToken ct)
        => EjecutarAsync<IReadOnlyList<EquipoClienteEvaluacionDto>>("SP_ObtenerEquiposClienteEvaluacion",
            p =>
            {
                p.AddWithValue("p_id_usuario",    idUsuario);
                p.AddWithValue("p_id_cliente",    idCliente);
                p.AddWithValue("p_id_sede",       Valor(idSede));
                p.AddWithValue("p_q",             Valor(q));
                p.AddWithValue("p_id_evaluacion", Valor(idEvaluacion));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<EquipoClienteEvaluacionDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new EquipoClienteEvaluacionDto(EnteroLargo(r, "id_equipo"), Texto(r, "numero"), Texto(r, "nombre"), Texto(r, "tipo"),
                        Texto(r, "clasificacion"), Texto(r, "marca"), Texto(r, "modelo"), Texto(r, "serie"), Texto(r, "codigo_cliente"),
                        EnteroLargoNulo(r, "id_sede"), Texto(r, "sede"), Texto(r, "estado_operativo"), Booleano(r, "en_otra_evaluacion")));
                return new(2, mensaje, lista);
            },
            ct);

    public Task<RespuestaDto<IReadOnlyList<RqElegibleEvaluacionDto>>> ListarRqsElegiblesAsync(string? q, long idUsuario, CancellationToken ct)
        => EjecutarAsync<IReadOnlyList<RqElegibleEvaluacionDto>>("SP_ObtenerRqsElegiblesEvaluacion",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_q",          Valor(q));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var filas = new List<(long IdRq, string? Numero, DateTime? Fecha, long IdCliente, string? Cliente, string? Ruc, string? Descripcion,
                                      DateTime? Solicitada, long? IdComercial, string? Comercial, long? IdSedeRq)>();
                while (await r.ReadAsync(ct))
                    filas.Add((EnteroLargo(r, "id_rq"), Texto(r, "numero_rq"), FechaHora(r, "fecha_rq"), EnteroLargo(r, "id_cliente"), Texto(r, "cliente"),
                               Texto(r, "ruc"), Texto(r, "descripcion_cliente"), FechaHora(r, "fecha_solicitada"), EnteroLargoNulo(r, "id_comercial"),
                               Texto(r, "comercial"), EnteroLargoNulo(r, "id_sede_rq")));

                await r.NextResultAsync(ct);
                var sedes = new Dictionary<long, List<SedeRqEvaluacionDto>>();
                while (await r.ReadAsync(ct))
                {
                    var idCliente = EnteroLargo(r, "id_cliente");
                    if (!sedes.TryGetValue(idCliente, out var lista)) sedes[idCliente] = lista = [];
                    lista.Add(new SedeRqEvaluacionDto(EnteroLargo(r, "id_sede"), Texto(r, "nombre") ?? "", Texto(r, "direccion"), Texto(r, "ciudad")));
                }

                IReadOnlyList<RqElegibleEvaluacionDto> resultado = filas.Select(f => new RqElegibleEvaluacionDto(
                    f.IdRq, f.Numero, f.Fecha, f.IdCliente, f.Cliente, f.Ruc, f.Descripcion, f.Solicitada, f.IdComercial, f.Comercial, f.IdSedeRq,
                    sedes.TryGetValue(f.IdCliente, out var s) ? s : [])).ToList();
                return new(2, mensaje, resultado);
            },
            ct);

    public Task<RespuestaDto<IReadOnlyList<MotivoAnulacionEvaluacionDto>>> ListarMotivosAnulacionAsync(long idUsuario, CancellationToken ct)
        => EjecutarAsync<IReadOnlyList<MotivoAnulacionEvaluacionDto>>("SP_ObtenerMotivosAnulacionEvaluacion",
            p => p.AddWithValue("p_id_usuario", idUsuario),
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<MotivoAnulacionEvaluacionDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new MotivoAnulacionEvaluacionDto(Entero(r, "id_motivo"), Texto(r, "nombre") ?? "", Texto(r, "codigo")));
                return new(2, mensaje, lista);
            },
            ct);

    // ══════════════════════ Registrar, reprogramar, anular ══════════════════════

    public Task<RespuestaDto<EvaluacionGuardadaDto>> GuardarAsync(NuevaEvaluacion n, long idUsuario, CancellationToken ct)
        => EjecutarGuardadoAsync("SP_GuardarEvaluacion", p =>
        {
            p.AddWithValue("p_id_usuario",             idUsuario);
            p.AddWithValue("p_id_evaluacion",          n.IdEvaluacion);
            p.AddWithValue("p_id_rq",                  n.IdRq);
            p.AddWithValue("p_id_sede",                n.IdSede);
            p.AddWithValue("p_recojo_equipos",         Bit(n.RecojoEquipos));
            p.AddWithValue("p_ids_equipos",            JsonSerializer.Serialize(n.IdsEquipos));
            p.AddWithValue("p_fecha_evaluacion",       FechaParam(n.FechaEvaluacion));
            p.AddWithValue("p_id_tecnico_responsable", Valor(n.IdTecnicoResponsable));
            p.AddWithValue("p_id_tecnico_apoyo",       Valor(n.IdTecnicoApoyo));
            p.AddWithValue("p_observaciones",          Valor(n.ObservacionesInternas));
            p.AddWithValue("p_emitir",                 Bit(n.Emitir));
        }, ct);

    public Task<RespuestaDto<EvaluacionGuardadaDto>> ReprogramarAsync(NuevaReprogramacionEvaluacion n, long idUsuario, CancellationToken ct)
        => EjecutarGuardadoAsync("SP_ReprogramarEvaluacion", p =>
        {
            p.AddWithValue("p_id_usuario",             idUsuario);
            p.AddWithValue("p_id_evaluacion",          n.IdEvaluacion);
            p.AddWithValue("p_fecha_evaluacion",       FechaParam(n.FechaEvaluacion));
            p.AddWithValue("p_id_tecnico_responsable", n.IdTecnicoResponsable);
            p.AddWithValue("p_id_tecnico_apoyo",       Valor(n.IdTecnicoApoyo));
            p.AddWithValue("p_motivo",                 Valor(n.Motivo));
        }, ct);

    public Task<RespuestaDto<EvaluacionGuardadaDto>> AnularAsync(long idEvaluacion, int idMotivo, string comentario, long idUsuario, CancellationToken ct)
        => EjecutarGuardadoAsync("SP_AnularEvaluacion", p =>
        {
            p.AddWithValue("p_id_usuario",    idUsuario);
            p.AddWithValue("p_id_evaluacion", idEvaluacion);
            p.AddWithValue("p_id_motivo",     idMotivo);
            p.AddWithValue("p_comentario",    comentario);
        }, ct);

    // ══════════════════════ Bandeja y detalle ══════════════════════

    public Task<RespuestaDto<BandejaEvaluacionesDto>> ListarBandejaAsync(FiltrosBandejaEvaluacionesDto f, long idUsuario, CancellationToken ct)
        => EjecutarAsync("SP_ObtenerBandejaEvaluaciones",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_estado",     Valor(f.Estado));
                p.AddWithValue("p_id_tecnico", Valor(f.IdTecnico));
                p.AddWithValue("p_recojo",     f.Recojo is { } rc ? Bit(rc) : (object)DBNull.Value);
                p.AddWithValue("p_q",          Valor(f.Q));
                p.AddWithValue("p_desde",      FechaParam(f.Desde));
                p.AddWithValue("p_hasta",      FechaParam(f.Hasta));
                p.AddWithValue("p_pagina",     f.Pagina);
                p.AddWithValue("p_por_pagina", f.PorPagina);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var kpis = await r.ReadAsync(ct)
                    ? new KpisEvaluacionesDto(Entero(r, "programadas"), Entero(r, "en_ejecucion"), Entero(r, "finalizadas"), Entero(r, "este_mes_totales"))
                    : new KpisEvaluacionesDto(0, 0, 0, 0);

                await r.NextResultAsync(ct);
                var filas = new List<FilaBandejaEvaluacionDto>();
                while (await r.ReadAsync(ct))
                    filas.Add(new FilaBandejaEvaluacionDto(
                        EnteroLargo(r, "id_evaluacion"), Texto(r, "numero_evaluacion") ?? "", EnteroLargo(r, "id_rq"), Texto(r, "numero_rq"),
                        EnteroLargo(r, "id_cliente"), Texto(r, "cliente"), Texto(r, "ruc"),
                        EnteroLargo(r, "id_sede"), Texto(r, "nombre_sede"),
                        Entero(r, "cantidad_equipos"), Booleano(r, "recojo_equipos"),
                        EnteroLargoNulo(r, "id_tecnico"), Texto(r, "tecnico"),
                        EnteroLargoNulo(r, "id_tecnico_apoyo"), Texto(r, "tecnico_apoyo"),
                        Fecha(r, "fecha_evaluacion"), Texto(r, "estado") ?? "", FechaHora(r, "fecha_emision")));

                var total = await LeerTotalAsync(r, ct);
                return new RespuestaDto<BandejaEvaluacionesDto>(2, mensaje, new BandejaEvaluacionesDto(kpis, filas, total, f.Pagina, f.PorPagina));
            },
            ct);

    public Task<RespuestaDto<DetalleEvaluacionDto>> ObtenerDetalleAsync(long idEvaluacion, long idUsuario, CancellationToken ct)
        => EjecutarAsync("SP_ObtenerDetalleEvaluacion",
            p =>
            {
                p.AddWithValue("p_id_usuario",    idUsuario);
                p.AddWithValue("p_id_evaluacion", idEvaluacion);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<DetalleEvaluacionDto>(1, "La evaluación no existe.");

                var id          = EnteroLargo(r, "id_evaluacion");
                var numero      = Texto(r, "numero_evaluacion") ?? "";
                var estado      = Texto(r, "estado") ?? "";
                var recojo      = Booleano(r, "recojo_equipos");
                var fecha       = Fecha(r, "fecha_evaluacion");
                var obs         = Texto(r, "observaciones_internas");
                var idServicio  = EnteroLargoNulo(r, "id_servicio");
                var creadoEn    = FechaHora(r, "creado_en");
                var emitidoEn   = FechaHora(r, "emitido_en");
                var creadoPor   = Texto(r, "creado_por");
                var emitidoPor  = Texto(r, "emitido_por");
                var idCliente   = EnteroLargo(r, "id_cliente");
                var cliente     = Texto(r, "cliente");
                var ruc         = Texto(r, "ruc");
                var idSede      = EnteroLargo(r, "id_sede");
                var sede        = Texto(r, "nombre_sede");
                var dirSede     = Texto(r, "direccion_sede");
                var ciudadSede  = Texto(r, "ciudad_sede");
                var rq          = new RqOrigenEvaluacionDto(EnteroLargo(r, "id_rq"), Texto(r, "numero_rq"), FechaHora(r, "fecha_rq"),
                                                            Texto(r, "descripcion_cliente"), FechaHora(r, "fecha_solicitada"),
                                                            EnteroLargoNulo(r, "id_comercial"), Texto(r, "comercial"));
                var tecnicos    = new List<TecnicoAsignadoEvaluacionDto>();
                if (EnteroLargoNulo(r, "id_tecnico") is { } idTec)
                    tecnicos.Add(new TecnicoAsignadoEvaluacionDto(idTec, Texto(r, "tecnico"), Texto(r, "cargo_tecnico"), "responsable"));
                if (EnteroLargoNulo(r, "id_tecnico_apoyo") is { } idApoyo)
                    tecnicos.Add(new TecnicoAsignadoEvaluacionDto(idApoyo, Texto(r, "tecnico_apoyo"), Texto(r, "cargo_tecnico_apoyo"), "apoyo"));
                var idMotivo    = EnteroNulo(r, "id_motivo_anulacion");
                var motivo      = Texto(r, "motivo_anulacion");
                var comentario  = Texto(r, "comentario_anulacion");
                var anuladoEn   = FechaHora(r, "anulado_en");
                var anuladoPor  = Texto(r, "anulado_por");
                var acciones    = new AccionesEvaluacionDto(Booleano(r, "puede_editar"), Booleano(r, "puede_emitir"),
                                                            Booleano(r, "puede_reprogramar"), Booleano(r, "puede_anular"));

                await r.NextResultAsync(ct);
                var equipos = new List<EquipoEvaluacionDto>();
                while (await r.ReadAsync(ct))
                    equipos.Add(new EquipoEvaluacionDto(EnteroLargo(r, "id_equipo"), Texto(r, "numero"), Texto(r, "nombre"), Texto(r, "tipo"),
                        Texto(r, "marca"), Texto(r, "modelo"), Texto(r, "serie"), Texto(r, "codigo_cliente"), EnteroLargoNulo(r, "id_sede"),
                        Texto(r, "sede"), Texto(r, "estado_operativo")));

                await r.NextResultAsync(ct);
                var historial = new List<EventoHistorialEvaluacionDto>();
                while (await r.ReadAsync(ct))
                    historial.Add(new EventoHistorialEvaluacionDto(EnteroLargo(r, "id_historial"), Texto(r, "tipo") ?? "", Texto(r, "titulo") ?? "",
                        Texto(r, "descripcion"), Texto(r, "estado_anterior"), Texto(r, "estado_nuevo"), FechaHora(r, "fecha"), Texto(r, "usuario")));

                // 5. Informes de Evaluación por equipo (los genera la app móvil)
                var informes = new List<InformeEquipoEvaluacionDto>();
                if (await r.NextResultAsync(ct))
                    while (await r.ReadAsync(ct))
                        informes.Add(new InformeEquipoEvaluacionDto(EnteroLargo(r, "id_equipo"), Texto(r, "codigo_tw"), Texto(r, "codigo_cliente"), Texto(r, "nombre"),
                            Texto(r, "numero"), FechaHora(r, "generado_en"), Texto(r, "resultado_global"), Entero(r, "etapas_conformes"), Texto(r, "tecnico"),
                            Texto(r, "tipo_equipo"), Booleano(r, "especificaciones_ajustadas")));

                var resumen = new ResumenEvaluacionDto(id, numero, estado, recojo, obs, idCliente, cliente, ruc, idSede, sede, dirSede, ciudadSede,
                    equipos.Count, creadoEn, creadoPor, emitidoEn, emitidoPor, idServicio, idMotivo, motivo, comentario, anuladoEn, anuladoPor);
                var generados = informes.Count(i => !string.IsNullOrWhiteSpace(i.NumeroInforme));
                var informe = new InformeEvaluacionDto(generados > 0,
                    generados > 0
                        ? $"{generados} de {informes.Count} {(informes.Count == 1 ? "informe generado" : "informes generados")}"
                        : estado == "finalizada"
                            ? "El informe de la evaluación aún no está disponible."
                            : "Informe pendiente: el técnico aún no finaliza ningún equipo en la app.",
                    generados, informes.Count, informes);
                var documentos = informes.Where(i => !string.IsNullOrWhiteSpace(i.NumeroInforme))
                    .Select(i => new DocumentoEvaluacionDto($"informe-evaluacion:{i.IdEquipo}",
                        $"Informe de Evaluación {i.NumeroInforme}{(string.IsNullOrWhiteSpace(i.CodigoTw) ? "" : " · " + i.CodigoTw)}", "pdf", i.GeneradoEn))
                    .ToList();

                return new RespuestaDto<DetalleEvaluacionDto>(2, mensaje, new DetalleEvaluacionDto(
                    resumen, rq, equipos, new ProgramacionEvaluacionDto(fecha, recojo, tecnicos), informe, documentos, historial, acciones));
            },
            ct);
}
