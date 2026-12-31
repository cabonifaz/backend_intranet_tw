using System.Text.Json;
using MySqlConnector;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Informe de Evaluación por equipo en la app móvil (M18): variables, fotos, ensayos, cabecera y cierre del equipo.</summary>
public class EvaluacionEquipoMovilRepositorio(CadenaConexionBd conexion)
    : RepositorioSpBase(conexion), IEvaluacionEquipoMovilRepositorio
{
    internal static bool? BooleanoNulo(MySqlDataReader r, string col) => EsNulo(r, col) ? null : Convert.ToBoolean(r[col]);

    // ── Trabajo del equipo ──────────────────────────────────────────────────────────────────
    public Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> ObtenerTrabajoAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct) =>
        EjecutarAsync<TrabajoEvaluacionEquipoDto>("SP_ObtenerTrabajoEvaluacionEquipoMovil",
            p => { p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo); },
            async (r, mensaje) =>
            {
                // 2. Equipo y evaluación
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<TrabajoEvaluacionEquipoDto>(3, "El procedimiento no devolvió el equipo.");
                var evaluacion = new EvaluacionTrabajoEquipoCabeceraDto(EnteroLargo(r, "id_evaluacion"), Texto(r, "numero_evaluacion") ?? string.Empty, Texto(r, "estado") ?? "en_ejecucion");
                var clase = Texto(r, "clase");
                var tipoSugerido = Texto(r, "tipo_sugerido");
                var e = DecimalNulo(r, "e");
                var equipo = new EquipoTrabajoEvaluacionDto(EnteroLargo(r, "id_equipo"), Texto(r, "codigo_tw"), Texto(r, "codigo_cliente"), Texto(r, "nombre"),
                    Texto(r, "marca"), Texto(r, "modelo"), Texto(r, "num_serie"), clase, DecimalNulo(r, "capacidad_max"), DecimalNulo(r, "d"), e,
                    !string.IsNullOrWhiteSpace(clase) && e is > 0,
                    DecimalNulo(r, "orig_cap") is null && DecimalNulo(r, "orig_d") is null && DecimalNulo(r, "orig_e") is null
                        ? null : new EspecificacionesEvaluacionDto(DecimalNulo(r, "orig_cap"), DecimalNulo(r, "orig_d"), DecimalNulo(r, "orig_e")),
                    Texto(r, "ajuste_motivo") is { } motivoAjuste || FechaHora(r, "ajuste_en") is not null
                        ? new AjusteEspecificacionesEvaluacionDto(Texto(r, "ajuste_motivo"), Texto(r, "ajuste_por"), FechaHora(r, "ajuste_en")) : null);

                // 3. Informe (0 o 1 fila)
                await r.NextResultAsync(ct);
                VariablesEvaluacionEquipoDto? variables = null;
                CabeceraEvaluacionEquipoDto? cabecera = null;
                InformeEvaluacionEquipoDto? informe = null;
                string forma = "rectangular";
                string? tipoEquipo = null;
                int? cantidadCeldas = null;
                DateTime? ensayosFin = null;
                string? motivo = null;
                int criticos = 0;
                decimal? errorMaximo = null;
                bool porRecalcular = false;
                bool etVar = false, etFot = false, etEns = false, etCab = false;
                if (await r.ReadAsync(ct))
                {
                    if (DecimalNulo(r, "temperatura_c") is { } t && DecimalNulo(r, "humedad_pct") is { } h)
                        variables = new VariablesEvaluacionEquipoDto(t, h, Texto(r, "procedencia") ?? "N.I", FechaHora(r, "variables_en"));
                    forma = Texto(r, "forma_plato") ?? "rectangular";
                    tipoEquipo = Texto(r, "tipo_equipo");
                    cantidadCeldas = EnteroNulo(r, "cantidad_celdas");
                    ensayosFin = FechaHora(r, "ensayos_finalizado_en");
                    motivo = Texto(r, "error_critico_motivo");
                    criticos = Entero(r, "criticos");
                    errorMaximo = DecimalNulo(r, "error_maximo");
                    porRecalcular = Booleano(r, "ensayos_por_recalcular");
                    etVar = Booleano(r, "etapa_variables");
                    etFot = Booleano(r, "etapa_fotos");
                    etEns = Booleano(r, "etapa_ensayos");
                    etCab = Booleano(r, "etapa_cabecera");
                    if (FechaHora(r, "cabecera_en") is not null)
                        cabecera = new CabeceraEvaluacionEquipoDto(
                            new CondicionesEvaluacionDto(Texto(r, "cie"), Fecha(r, "fecha_evaluacion"), BooleanoNulo(r, "fuente"), BooleanoNulo(r, "enciende"), BooleanoNulo(r, "pesa"), Texto(r, "detalle_condicion")),
                            LeerComponentes(Texto(r, "estado_componentes")), LeerCeldas(Texto(r, "celdas")), EnteroNulo(r, "tiempo_ejecucion_min"),
                            Texto(r, "detalle_resultado"), Texto(r, "resumen_resultado"), Texto(r, "recomendaciones"), FechaHora(r, "cabecera_en"));
                    var numero = Texto(r, "numero");
                    informe = new InformeEvaluacionEquipoDto(numero is not null, numero, FechaHora(r, "generado_en"), Texto(r, "resultado_global"));
                }

                // 4. Lecturas de ensayo vigentes
                await r.NextResultAsync(ct);
                var pesaje = new List<LecturaPesajeEvaluacionDto>();
                var grupos = new SortedDictionary<int, GrupoExcentricidad>();
                while (await r.ReadAsync(ct))
                {
                    var tipo = Texto(r, "tipo");
                    var orden = Entero(r, "orden");
                    var carga = DecimalNulo(r, "carga") ?? 0m;
                    var lectura = DecimalNulo(r, "lectura");
                    var critico = Booleano(r, "critico");
                    if (tipo == "pesaje")
                        pesaje.Add(new LecturaPesajeEvaluacionDto(orden, carga, lectura, DecimalNulo(r, "error"), DecimalNulo(r, "tolerancia"), Texto(r, "resultado"), critico));
                    else
                    {
                        var g = Entero(r, "grupo");
                        if (!grupos.TryGetValue(g, out var x)) grupos[g] = x = new GrupoExcentricidad(carga);
                        x.Filas[orden] = (lectura, new CalculoExcentricidadEvaluacionDto(orden, DecimalNulo(r, "error"), DecimalNulo(r, "tolerancia"), Texto(r, "resultado"), critico));
                    }
                }
                var excentricidad = grupos.Select(g => new CargaExcentricidadEvaluacionDto(g.Key, g.Value.Carga,
                    Enumerable.Range(1, g.Value.Filas.Keys.DefaultIfEmpty(0).Max()).Select(i => g.Value.Filas.TryGetValue(i, out var f) ? f.Ind : null).ToList(),
                    g.Value.Filas.Values.Select(f => f.Calc).ToList())).ToList();
                EnsayosEvaluacionEquipoDto? ensayos = pesaje.Count + excentricidad.Count == 0
                    ? null
                    : new EnsayosEvaluacionEquipoDto(pesaje, excentricidad, forma, ensayosFin is not null, ensayosFin, criticos > 0, criticos, motivo, errorMaximo, porRecalcular,
                        ObservacionesEnsayoEvaluacion.Generar(pesaje, excentricidad), criticos > 0 ? "fuera" : "dentro");

                // 5. Fotos
                var fotos = await LeerFotosAsync(r, true, !(informe?.Generado ?? false), ct);

                var etapas = EntradaEvaluacionEquipoMovil.ArmarEtapas(etVar, etFot, etEns, etCab, fotos.Completas, equipo.Evaluable, porRecalcular);
                return new RespuestaDto<TrabajoEvaluacionEquipoDto>(2, mensaje,
                    new TrabajoEvaluacionEquipoDto(evaluacion, equipo, etapas, variables, ensayos, cabecera, fotos, informe, !(informe?.Generado ?? false), tipoEquipo, tipoSugerido, cantidadCeldas));
            }, ct);

    internal static EstadoComponentesEvaluacionDto LeerComponentes(string? json)
    {
        var indicador = new Dictionary<string, string>();
        var plataforma = new Dictionary<string, string>();
        if (!string.IsNullOrWhiteSpace(json))
        {
            try
            {
                using var doc = JsonDocument.Parse(json);
                void Leer(string clave, Dictionary<string, string> destino)
                {
                    if (doc.RootElement.ValueKind != JsonValueKind.Object || !doc.RootElement.TryGetProperty(clave, out var o) || o.ValueKind != JsonValueKind.Object) return;
                    foreach (var p in o.EnumerateObject())
                        if (p.Value.ValueKind == JsonValueKind.String && p.Value.GetString() is { } v) destino[p.Name] = v;
                }
                Leer("indicador", indicador);
                Leer("plataforma", plataforma);
            }
            catch (JsonException) { /* texto no válido: se muestra vacío */ }
        }
        return new EstadoComponentesEvaluacionDto(indicador, plataforma);
    }

    internal static List<CeldaEvaluacionDto> LeerCeldas(string? json)
    {
        var lista = new List<CeldaEvaluacionDto>();
        if (string.IsNullOrWhiteSpace(json)) return lista;
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Array) return lista;
            static string? T(JsonElement e, string n) => e.TryGetProperty(n, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
            foreach (var c in doc.RootElement.EnumerateArray())
                if (c.ValueKind == JsonValueKind.Object) lista.Add(new CeldaEvaluacionDto(T(c, "celda"), T(c, "senalEnVacio"), T(c, "balanceo"), T(c, "aislamiento")));
        }
        catch (JsonException) { /* texto no válido: se muestra vacío */ }
        return lista;
    }

    /// <summary>Lee el result set de fotos (id_foto, codigo, numero, capturado_en, comentario) y arma el panel: 4 tomas obligatorias + adicionales.</summary>
    private static async Task<EvidenciasEvaluacionEquipoDto> LeerFotosAsync(MySqlDataReader r, bool avanzar, bool puedeRegistrar, CancellationToken ct)
    {
        if (avanzar) await r.NextResultAsync(ct);
        var porCodigo = new Dictionary<string, (long Id, DateTime? En, string? Comentario)>();
        var adicionales = new List<AdicionalEvaluacionEquipoDto>();
        while (await r.ReadAsync(ct))
        {
            var codigo = Texto(r, "codigo") ?? string.Empty;
            if (codigo == EntradaEvaluacionEquipoMovil.CodigoAdicional)
                adicionales.Add(new AdicionalEvaluacionEquipoDto(EnteroLargo(r, "id_foto"), Entero(r, "numero"), FechaHora(r, "capturado_en"), Texto(r, "comentario")));
            else
                porCodigo[codigo] = (EnteroLargo(r, "id_foto"), FechaHora(r, "capturado_en"), Texto(r, "comentario"));
        }
        var tomas = EntradaEvaluacionEquipoMovil.Tomas
            .Select(t => porCodigo.TryGetValue(t.Codigo, out var f)
                ? new TomaEvaluacionEquipoDto(t.Codigo, t.Nombre, true, "completa", f.Id, f.En, f.Comentario)
                : new TomaEvaluacionEquipoDto(t.Codigo, t.Nombre, true, "pendiente", null, null, null))
            .ToList();
        return new EvidenciasEvaluacionEquipoDto(tomas, adicionales, tomas.Count(t => t.Estado == "completa"), EntradaEvaluacionEquipoMovil.TotalTomas, puedeRegistrar);
    }

    // ── Escrituras ──────────────────────────────────────────────────────────────────────────
    public Task<RespuestaDto<object>> GuardarVariablesAsync(
        long idUsuario, long idEvaluacion, long idEquipo, decimal temperatura, decimal humedad, string? procedencia, DateTime? capturadoUtc, CancellationToken ct) =>
        EjecutarAsync<object>("SP_GuardarVariablesEvaluacionEquipoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo);
                p.AddWithValue("p_temperatura", temperatura); p.AddWithValue("p_humedad", humedad);
                p.AddWithValue("p_procedencia", Valor(procedencia)); p.AddWithValue("p_capturado_utc", Valor(capturadoUtc));
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<object>(2, mensaje)), ct);

    public Task<RespuestaDto<object>> GuardarEspecificacionesAsync(
        long idUsuario, long idEvaluacion, long idEquipo, decimal capacidad, decimal d, decimal e, string? motivo, DateTime? capturadoUtc, CancellationToken ct) =>
        EjecutarAsync<object>("SP_GuardarEspecificacionesEvaluacionEquipoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo);
                p.AddWithValue("p_capacidad", capacidad); p.AddWithValue("p_d", d); p.AddWithValue("p_e", e);
                p.AddWithValue("p_motivo", Valor(motivo)); p.AddWithValue("p_capturado_utc", Valor(capturadoUtc));
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<object>(2, mensaje)), ct);

    public Task<RespuestaDto<object>> GuardarEnsayosAsync(
        long idUsuario, long idEvaluacion, long idEquipo, string forma, string json, string? motivo, bool finalizar, string? tipoEquipo, int? cantidadCeldas, CancellationToken ct) =>
        EjecutarAsync<object>("SP_GuardarEnsayosEvaluacionEquipoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo);
                p.AddWithValue("p_forma", forma); p.AddWithValue("p_json", json); p.AddWithValue("p_motivo", Valor(motivo)); p.AddWithValue("p_finalizar", Bit(finalizar));
                p.AddWithValue("p_tipo_equipo", Valor(tipoEquipo)); p.AddWithValue("p_cantidad_celdas", Valor(cantidadCeldas));
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<object>(2, mensaje)), ct);

    public Task<RespuestaDto<object>> GuardarCabeceraAsync(long idUsuario, long idEvaluacion, long idEquipo, DatosCabeceraEvaluacionEquipo d, CancellationToken ct) =>
        EjecutarAsync<object>("SP_GuardarCabeceraEvaluacionEquipoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo);
                p.AddWithValue("p_cie", Valor(d.Cie));
                p.AddWithValue("p_fecha_evaluacion", Valor(d.FechaEvaluacion));
                p.AddWithValue("p_fuente", d.Fuente is { } f ? (object)Bit(f) : DBNull.Value);
                p.AddWithValue("p_enciende", d.Enciende is { } en ? (object)Bit(en) : DBNull.Value);
                p.AddWithValue("p_pesa", d.Pesa is { } pe ? (object)Bit(pe) : DBNull.Value);
                p.AddWithValue("p_detalle_condicion", Valor(d.DetalleCondicion));
                p.AddWithValue("p_componentes", Valor(d.ComponentesJson));
                p.AddWithValue("p_celdas", Valor(d.CeldasJson));
                p.AddWithValue("p_tiempo_min", Valor(d.TiempoEjecucionMin));
                p.AddWithValue("p_detalle_resultado", d.DetalleResultado);
                p.AddWithValue("p_resumen_resultado", d.ResumenResultado);
                p.AddWithValue("p_recomendaciones", Valor(d.Recomendaciones));
                p.AddWithValue("p_tipo_equipo", Valor(d.TipoEquipo)); p.AddWithValue("p_cantidad_celdas", Valor(d.CantidadCeldas));
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<object>(2, mensaje)), ct);

    // ── Fotos ───────────────────────────────────────────────────────────────────────────────
    public Task<RespuestaDto<EvidenciasEvaluacionEquipoDto>> ObtenerFotosAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct) =>
        EjecutarAsync<EvidenciasEvaluacionEquipoDto>("SP_ObtenerFotosEvaluacionEquipoMovil",
            p => { p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo); },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var puede = await r.ReadAsync(ct) && Booleano(r, "puede_registrar");
                return new RespuestaDto<EvidenciasEvaluacionEquipoDto>(2, mensaje, await LeerFotosAsync(r, true, puede, ct));
            }, ct);

    public Task<RespuestaDto<ResultadoFotoEvaluacionDto>> RegistrarFotoAsync(
        long idUsuario, long idEvaluacion, long idEquipo, string codigo, string rutaArchivo, CapturaFotoEvaluacionDto c, CancellationToken ct) =>
        EjecutarAsync<ResultadoFotoEvaluacionDto>("SP_RegistrarFotoEvaluacionEquipoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo);
                p.AddWithValue("p_codigo", codigo); p.AddWithValue("p_ruta_archivo", rutaArchivo);
                p.AddWithValue("p_latitud", Valor(c.Latitud)); p.AddWithValue("p_longitud", Valor(c.Longitud)); p.AddWithValue("p_precision", Valor(c.Precision));
                p.AddWithValue("p_capturado_utc", Valor(c.CapturadoUtc)); p.AddWithValue("p_comentario", Valor(c.Comentario));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<ResultadoFotoEvaluacionDto>(3, "El procedimiento no devolvió el resultado.");
                return new RespuestaDto<ResultadoFotoEvaluacionDto>(2, mensaje, new ResultadoFotoEvaluacionDto(
                    EnteroLargo(r, "id_foto"), Texto(r, "codigo") ?? codigo, Entero(r, "numero"), Entero(r, "intento"), Booleano(r, "repetida")));
            }, ct);

    public Task<RespuestaDto<object>> QuitarFotoAsync(long idUsuario, long idEvaluacion, long idEquipo, long idFoto, CancellationToken ct) =>
        EjecutarAsync<object>("SP_QuitarFotoEvaluacionEquipoMovil",
            p => { p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo); p.AddWithValue("p_id_foto", idFoto); },
            (_, mensaje) => Task.FromResult(new RespuestaDto<object>(2, mensaje)), ct);

    public Task<RespuestaDto<string>> ObtenerRutaFotoAsync(long idUsuario, long idEvaluacion, long idEquipo, long idFoto, CancellationToken ct) =>
        EjecutarAsync<string>("SP_ObtenerArchivoFotoEvaluacionEquipoMovil",
            p => { p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo); p.AddWithValue("p_id_foto", idFoto); },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct) && Texto(r, "ruta_archivo") is { } ruta
                    ? new RespuestaDto<string>(2, mensaje, ruta)
                    : new RespuestaDto<string>(1, "Foto no encontrada.");
            }, ct);

    // ── Cierre del equipo ───────────────────────────────────────────────────────────────────
    public Task<RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>> FinalizarEquipoAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct) =>
        EjecutarAsync<ResultadoFinalizarEquipoEvaluacionDto>("SP_FinalizarEquipoEvaluacionMovil",
            p => { p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo); },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>(3, "El procedimiento no devolvió el resultado.");
                return new RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>(2, mensaje, new ResultadoFinalizarEquipoEvaluacionDto(
                    true, Texto(r, "numero") ?? string.Empty, FechaHora(r, "generado_en"), Texto(r, "resultado_global") ?? "dentro", Booleano(r, "repetida")));
            }, ct);
}

/// <summary>Una carga de excentricidad mientras se lee: sus posiciones con la indicación y el cálculo del servidor.</summary>
internal sealed class GrupoExcentricidad(decimal carga)
{
    public decimal Carga { get; } = carga;
    public SortedDictionary<int, (decimal? Ind, CalculoExcentricidadEvaluacionDto Calc)> Filas { get; } = new();
}
