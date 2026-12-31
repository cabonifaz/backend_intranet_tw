using System.Text.Json;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Pruebas;

/// <summary>App Mobile M18 — Informe de Evaluación por equipo: validación de entrada, JSON hacia el SP, etapas y manejo de archivos (las reglas de acceso y de cálculo viven en los SP).</summary>
public class EvaluacionEquipoMovilPruebas
{
    private class RepoFalso : IEvaluacionEquipoMovilRepositorio
    {
        public int Llamadas { get; private set; }
        public decimal? Temperatura { get; private set; }
        public DateTime? Captura { get; private set; }
        public string? Forma { get; private set; }
        public string? Json { get; private set; }
        public string? TipoEnsayos { get; private set; }
        public string? MotivoEnsayos { get; private set; } = "sin llamar";
        public int? CantidadEnsayos { get; private set; }
        public DatosCabeceraEvaluacionEquipo? Cabecera { get; private set; }
        public (decimal Cap, decimal D, decimal E, string? Motivo, DateTime? Captura)? Especificaciones { get; private set; }
        public RespuestaDto<object> ResultadoEspecificaciones { get; set; } = new(2, "Especificaciones ajustadas.");
        public string? CodigoFoto { get; private set; }
        public string? RutaFoto { get; private set; }
        public bool PuedeRegistrar { get; set; } = true;
        public RespuestaDto<ResultadoFotoEvaluacionDto> ResultadoFoto { get; set; } = new(2, "Foto guardada.", new(1, "equipo", 1, 1, false));

        private static readonly EvidenciasEvaluacionEquipoDto Panel = new([], [], 0, 4, true);

        public Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> ObtenerTrabajoAsync(long u, long ev, long eq, CancellationToken ct)
        {
            Llamadas++;
            return Task.FromResult(new RespuestaDto<TrabajoEvaluacionEquipoDto>(2, "Éxito.", new(
                new(ev, "EV-0001-2026", "en_ejecucion"), new(eq, "EQ-1", null, "Balanza", null, null, null, "III", 300m, 0.1m, 0.1m, true),
                EntradaEvaluacionEquipoMovil.ArmarEtapas(false, false, false, false, 0, true), null, null, null, Panel, null, true)));
        }

        public Task<RespuestaDto<object>> GuardarVariablesAsync(long u, long ev, long eq, decimal t, decimal h, string? p, DateTime? c, CancellationToken ct)
        {
            Llamadas++; Temperatura = t; Captura = c;
            return Task.FromResult(new RespuestaDto<object>(2, "Guardadas."));
        }

        public Task<RespuestaDto<object>> GuardarEspecificacionesAsync(long u, long ev, long eq, decimal cap, decimal d, decimal e, string? motivo, DateTime? c, CancellationToken ct)
        {
            Llamadas++; Especificaciones = (cap, d, e, motivo, c);
            return Task.FromResult(ResultadoEspecificaciones);
        }

        public Task<RespuestaDto<object>> GuardarEnsayosAsync(long u, long ev, long eq, string forma, string json, string? motivo, bool fin, string? tipo, int? celdas, CancellationToken ct)
        {
            Llamadas++; Forma = forma; Json = json; MotivoEnsayos = motivo; TipoEnsayos = tipo; CantidadEnsayos = celdas;
            return Task.FromResult(new RespuestaDto<object>(2, "Guardado."));
        }

        public Task<RespuestaDto<object>> GuardarCabeceraAsync(long u, long ev, long eq, DatosCabeceraEvaluacionEquipo d, CancellationToken ct)
        {
            Llamadas++; Cabecera = d;
            return Task.FromResult(new RespuestaDto<object>(2, "Guardada."));
        }

        public Task<RespuestaDto<EvidenciasEvaluacionEquipoDto>> ObtenerFotosAsync(long u, long ev, long eq, CancellationToken ct)
        {
            Llamadas++;
            return Task.FromResult(new RespuestaDto<EvidenciasEvaluacionEquipoDto>(2, "Éxito.", Panel with { PuedeRegistrar = PuedeRegistrar }));
        }

        public Task<RespuestaDto<ResultadoFotoEvaluacionDto>> RegistrarFotoAsync(long u, long ev, long eq, string codigo, string ruta, CapturaFotoEvaluacionDto c, CancellationToken ct)
        {
            Llamadas++; CodigoFoto = codigo; RutaFoto = ruta;
            return Task.FromResult(ResultadoFoto);
        }

        public Task<RespuestaDto<object>> QuitarFotoAsync(long u, long ev, long eq, long idFoto, CancellationToken ct)
        {
            Llamadas++;
            return Task.FromResult(new RespuestaDto<object>(2, "Foto quitada."));
        }

        public Task<RespuestaDto<string>> ObtenerRutaFotoAsync(long u, long ev, long eq, long idFoto, CancellationToken ct) =>
            Task.FromResult(new RespuestaDto<string>(2, "Éxito.", "evaluaciones/1/2/a.jpg"));

        public Task<RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>> FinalizarEquipoAsync(long u, long ev, long eq, CancellationToken ct)
        {
            Llamadas++;
            return Task.FromResult(new RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>(2, "Generado.", new(true, "IE-0001-2026", null, "dentro", false)));
        }
    }

    private class AlmacenFalso : IAlmacenArchivos
    {
        public List<string> Guardados { get; } = [];
        public List<string> Eliminados { get; } = [];
        public Task GuardarAsync(string ruta, Stream contenido, CancellationToken ct) { Guardados.Add(ruta); return Task.CompletedTask; }
        public Task<Stream?> AbrirLecturaAsync(string ruta, CancellationToken ct) => Task.FromResult<Stream?>(new MemoryStream([1, 2, 3]));
        public Task EliminarAsync(string ruta, CancellationToken ct) { Eliminados.Add(ruta); return Task.CompletedTask; }
    }

    private static readonly byte[] Jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0];

    private static GuardarCabeceraEvaluacionEquipoDto CabeceraValida() => new()
    {
        DetalleResultado = "Equipo con display golpeado y celda dañada.",
        ResumenResultado = "Equipo inoperativo. Cotizar reemplazo.",
    };

    [Theory]
    [InlineData("laboratorio", 0)]
    [InlineData("sobremesa", 0)]
    [InlineData("determinadora", 0)]
    [InlineData("unicelda", 1)]
    [InlineData("plataforma", 4)]
    [InlineData("otros", EntradaEvaluacionEquipoMovil.MaxCeldas)]
    public void Cada_tipo_admite_sus_celdas(string tipo, int esperadas) =>
        Assert.Equal(esperadas, EntradaEvaluacionEquipoMovil.CeldasPermitidas(tipo, null));

    [Fact]
    public void Camiones_admite_las_celdas_que_tenga_hasta_12()
    {
        Assert.Equal(6, EntradaEvaluacionEquipoMovil.CeldasPermitidas("camiones", 6));
        Assert.Equal(12, EntradaEvaluacionEquipoMovil.CeldasPermitidas("Camiones", 40));
    }

    [Fact]
    public void Un_tipo_desconocido_o_celdas_fuera_de_rango_se_rechazan()
    {
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarTipo("avion", null));
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarTipo("camiones", 0));
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarTipo("camiones", 13));
        Assert.Null(EntradaEvaluacionEquipoMovil.ValidarTipo(" Plataforma ", null));
        Assert.Null(EntradaEvaluacionEquipoMovil.ValidarTipo(null, null));
    }

    [Fact]
    public async Task Cabecera_guarda_el_tipo_y_recorta_las_celdas_a_las_del_tipo()
    {
        var repo = new RepoFalso();
        var d = CabeceraValida();
        d.TipoEquipo = " Unicelda ";
        d.Celdas = [new() { Celda = "1", SenalEnVacio = "0.1" }, new() { Celda = "2", SenalEnVacio = "0.2" }];
        var r = await new GuardarCabeceraEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2, d);
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("unicelda", repo.Cabecera!.TipoEquipo);
        using var doc = System.Text.Json.JsonDocument.Parse(repo.Cabecera.CeldasJson!);
        Assert.Equal(1, doc.RootElement.GetArrayLength());
    }

    [Fact]
    public async Task Cabecera_de_un_tipo_sin_celdas_no_guarda_celdas()
    {
        var repo = new RepoFalso();
        var d = CabeceraValida();
        d.TipoEquipo = "sobremesa";
        d.Celdas = [new() { Celda = "1" }];
        await new GuardarCabeceraEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2, d);
        Assert.Null(repo.Cabecera!.CeldasJson);
    }

    [Fact]
    public async Task Cabecera_con_tipo_invalido_responde_regla_1()
    {
        var d = CabeceraValida();
        d.TipoEquipo = "avion";
        var r = await new GuardarCabeceraEvaluacionEquipoMovilCasoDeUso(new RepoFalso()).EjecutarAsync(7, 1, 2, d);
        Assert.Equal(1, r.IdTipoMensaje);
    }

    [Fact]
    public async Task Ensayos_ya_no_exigen_ni_envian_el_motivo_del_error_critico()
    {
        var repo = new RepoFalso();
        var d = new GuardarEnsayosEvaluacionEquipoDto
        {
            Pesaje = [new() { Carga = 1, Indicacion = 5 }], Finalizar = true,
            MotivoErrorCritico = "x", // cola vieja del teléfono: se ignora (incluso si es demasiado corto)
        };
        var r = await new GuardarEnsayosEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2, d);
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Null(repo.MotivoEnsayos);
    }

    [Fact]
    public async Task Ensayos_envian_el_tipo_y_las_celdas_al_repositorio()
    {
        var repo = new RepoFalso();
        var d = new GuardarEnsayosEvaluacionEquipoDto { Pesaje = [new() { Carga = 10, Indicacion = 10 }], TipoEquipo = "Camiones", CantidadCeldas = 6 };
        var r = await new GuardarEnsayosEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2, d);
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("camiones", repo.TipoEnsayos);
        Assert.Equal(6, repo.CantidadEnsayos);
    }

    [Fact]
    public async Task Ensayos_con_tipo_invalido_responde_regla_1()
    {
        var d = new GuardarEnsayosEvaluacionEquipoDto { Pesaje = [new() { Carga = 10, Indicacion = 10 }], TipoEquipo = "avion" };
        var r = await new GuardarEnsayosEvaluacionEquipoMovilCasoDeUso(new RepoFalso()).EjecutarAsync(7, 1, 2, d);
        Assert.Equal(1, r.IdTipoMensaje);
    }

    // ── Etapas ──────────────────────────────────────────────────────────────────────────────
    [Fact]
    public void Etapas_sin_nada_dejan_los_ensayos_bloqueados_hasta_las_variables()
    {
        var e = EntradaEvaluacionEquipoMovil.ArmarEtapas(false, false, false, false, 1, true);
        Assert.Equal(["variables", "fotos", "ensayos", "cabecera"], e.Select(x => x.Codigo));
        Assert.Equal("pendiente", e[0].Estado);
        Assert.Equal("bloqueado", e[2].Estado);
        Assert.Contains("variables ambientales", e[2].Detalle);
        Assert.Contains("3 de 4", e[1].Detalle);
    }

    [Fact]
    public void Etapas_con_variables_habilitan_los_ensayos_y_todo_conforme_no_deja_detalles()
    {
        var e = EntradaEvaluacionEquipoMovil.ArmarEtapas(true, false, false, false, 0, true);
        Assert.Equal("pendiente", e[2].Estado);
        var todo = EntradaEvaluacionEquipoMovil.ArmarEtapas(true, true, true, true, 4, true);
        Assert.All(todo, x => { Assert.Equal("conforme", x.Estado); Assert.Null(x.Detalle); });
    }

    [Fact]
    public void Equipo_sin_clase_o_e_deja_los_ensayos_bloqueados_aunque_haya_variables()
    {
        var e = EntradaEvaluacionEquipoMovil.ArmarEtapas(true, true, false, false, 4, false);
        Assert.Equal("bloqueado", e[2].Estado);
        Assert.Contains("clase de exactitud", e[2].Detalle);
    }

    [Fact]
    public void Las_tomas_son_cuatro_y_no_incluyen_la_foto_del_informe()
    {
        Assert.Equal(["equipo", "indicador", "plataforma", "placa"], EntradaEvaluacionEquipoMovil.Tomas.Select(t => t.Codigo));
        Assert.DoesNotContain("informe", EntradaEvaluacionEquipoMovil.CodigosFoto);
    }

    // ── Variables ───────────────────────────────────────────────────────────────────────────
    [Theory]
    [InlineData(null, 50.0)]
    [InlineData(20.0, null)]
    [InlineData(-21.0, 50.0)]
    [InlineData(61.0, 50.0)]
    [InlineData(20.0, -1.0)]
    [InlineData(20.0, 101.0)]
    public async Task Variables_fuera_de_rango_o_incompletas_no_llegan_a_la_base(double? t, double? h)
    {
        var repo = new RepoFalso();
        var r = await new GuardarVariablesEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2,
            new PeticionVariablesEvaluacionDto { Temperatura = t is null ? null : (decimal)t, Humedad = h is null ? null : (decimal)h });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    [Fact]
    public async Task Variables_validas_envian_la_hora_capturada_y_devuelven_el_trabajo_actualizado()
    {
        var repo = new RepoFalso();
        var r = await new GuardarVariablesEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2,
            new PeticionVariablesEvaluacionDto { Temperatura = 21.5m, Humedad = 55m, CapturadoEn = "2026-12-28T20:15:00.000Z" });
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(21.5m, repo.Temperatura);
        Assert.Equal(new DateTime(2026, 12, 28, 20, 15, 0), repo.Captura);
        Assert.NotNull(r.Datos);
    }

    [Fact]
    public async Task Ids_invalidos_se_rechazan_en_todos_los_casos_de_uso()
    {
        var repo = new RepoFalso();
        Assert.Equal(1, (await new ObtenerTrabajoEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(0, 1, 2)).IdTipoMensaje);
        Assert.Equal(1, (await new FinalizarEquipoEvaluacionMovilCasoDeUso(repo).EjecutarAsync(7, 0, 2)).IdTipoMensaje);
        Assert.Equal(1, (await new ObtenerEvidenciasEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 0)).IdTipoMensaje);
        Assert.Equal(1, (await new QuitarFotoEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2, 0)).IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    // ── Ensayos ─────────────────────────────────────────────────────────────────────────────
    [Fact]
    public async Task Ensayos_envian_solo_carga_e_indicacion_y_la_forma_en_minusculas()
    {
        var repo = new RepoFalso();
        var r = await new GuardarEnsayosEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2, new GuardarEnsayosEvaluacionEquipoDto
        {
            Forma = " Circular ",
            Pesaje = [new() { Carga = 10, Indicacion = 10.1m }],
            Excentricidad = [new() { Carga = 5, Lecturas = [5m, 5.1m, null] }],
        });
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("circular", repo.Forma);
        using var doc = JsonDocument.Parse(repo.Json!);
        Assert.Equal(10m, doc.RootElement.GetProperty("pesaje")[0].GetProperty("carga").GetDecimal());
        Assert.False(doc.RootElement.GetProperty("pesaje")[0].TryGetProperty("error", out _));
        Assert.False(doc.RootElement.TryGetProperty("rodante", out _));
    }

    [Theory]
    [InlineData("hexagonal")]
    public async Task Ensayos_rechazan_forma_invalida_o_sin_lecturas(string forma)
    {
        var repo = new RepoFalso();
        var uc = new GuardarEnsayosEvaluacionEquipoMovilCasoDeUso(repo);
        Assert.Equal(1, (await uc.EjecutarAsync(7, 1, 2, new() { Forma = forma, Pesaje = [new() { Carga = 1 }] })).IdTipoMensaje);
        Assert.Equal(1, (await uc.EjecutarAsync(7, 1, 2, new())).IdTipoMensaje);
        Assert.Equal(1, (await uc.EjecutarAsync(7, 1, 2, new() { Pesaje = [new() { Carga = 0 }] })).IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    // ── Cabecera ────────────────────────────────────────────────────────────────────────────
    [Fact]
    public void Cabecera_valida_pasa_y_detalle_resumen_y_recomendaciones_son_opcionales_sin_minimo()
    {
        Assert.Null(EntradaEvaluacionEquipoMovil.ValidarCabecera(CabeceraValida()));
        Assert.Null(EntradaEvaluacionEquipoMovil.ValidarCabecera(new() { DetalleResultado = "corto", ResumenResultado = "ok" }));
        Assert.Null(EntradaEvaluacionEquipoMovil.ValidarCabecera(new() { DetalleResultado = null, ResumenResultado = "  ", Recomendaciones = "" }));
        Assert.Null(EntradaEvaluacionEquipoMovil.ValidarCabecera(new()));
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarCabecera(new() { DetalleResultado = new string('a', 3001) }));
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarCabecera(new() { ResumenResultado = new string('a', 1001) }));
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarCabecera(null));
    }

    [Fact]
    public void Cabecera_rechaza_componentes_estados_celdas_y_fecha_invalidos()
    {
        var c = CabeceraValida();
        c.EstadoComponentes = new() { Indicador = new() { ["pantalla"] = "B" } };
        Assert.Contains("no existe", EntradaEvaluacionEquipoMovil.ValidarCabecera(c));

        c.EstadoComponentes = new() { Indicador = new() { ["carcaza"] = "X" } };
        Assert.Contains("B, R, M o NA", EntradaEvaluacionEquipoMovil.ValidarCabecera(c));

        c.EstadoComponentes = new() { Plataforma = new() { ["patas"] = "na" } };
        Assert.Null(EntradaEvaluacionEquipoMovil.ValidarCabecera(c));

        c.Celdas = Enumerable.Range(1, 21).Select(i => new CeldaEvaluacionEnvioDto { Celda = i.ToString() }).ToList();
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarCabecera(c));

        c.Celdas = [];
        c.Condiciones = new() { FechaEvaluacion = "13/11/2026" };
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarCabecera(c));
        c.Condiciones = new() { FechaEvaluacion = "2026-11-13", Cie = new string('9', 41) };
        Assert.NotNull(EntradaEvaluacionEquipoMovil.ValidarCabecera(c));
    }

    [Fact]
    public void Componentes_json_ordena_claves_y_pasa_estados_a_mayusculas_para_que_el_reintento_sea_idempotente()
    {
        var a = EntradaEvaluacionEquipoMovil.ComponentesJson(new() { Indicador = new() { ["teclado"] = "r", ["carcaza"] = "b", ["cables"] = null }, Plataforma = new() { ["patas"] = "NA" } });
        var b = EntradaEvaluacionEquipoMovil.ComponentesJson(new() { Plataforma = new() { ["patas"] = "na" }, Indicador = new() { ["carcaza"] = "B", ["teclado"] = "R" } });
        Assert.Equal(a, b);
        Assert.Equal("""{"indicador":{"carcaza":"B","teclado":"R"},"plataforma":{"patas":"NA"}}""", a);
        Assert.Null(EntradaEvaluacionEquipoMovil.ComponentesJson(new() { Indicador = new() { ["carcaza"] = " " } }));
        Assert.Null(EntradaEvaluacionEquipoMovil.ComponentesJson(null));
    }

    [Fact]
    public void Celdas_json_omite_filas_vacias()
    {
        Assert.Null(EntradaEvaluacionEquipoMovil.CeldasJson([new(), new() { Celda = "  " }]));
        var json = EntradaEvaluacionEquipoMovil.CeldasJson([new() { Celda = "1", SenalEnVacio = "0.5" }, new()]);
        using var doc = JsonDocument.Parse(json!);
        Assert.Equal(1, doc.RootElement.GetArrayLength());
        Assert.Equal("1", doc.RootElement[0].GetProperty("celda").GetString());
    }

    [Fact]
    public async Task Cabecera_guarda_los_datos_limpios_y_la_fecha_como_fecha()
    {
        var repo = new RepoFalso();
        var d = CabeceraValida();
        d.Condiciones = new() { Cie = " 0060-2026 ", FechaEvaluacion = "2026-11-13", Fuente = true, Enciende = false, DetalleCondicion = "No es lineal" };
        d.TiempoEjecucionMin = 45;
        var r = await new GuardarCabeceraEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2, d);
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("0060-2026", repo.Cabecera!.Cie);
        Assert.Equal(new DateTime(2026, 11, 13), repo.Cabecera.FechaEvaluacion);
        Assert.True(repo.Cabecera.Fuente);
        Assert.False(repo.Cabecera.Enciende);
        Assert.Null(repo.Cabecera.Pesa);
        Assert.Equal(45, repo.Cabecera.TiempoEjecucionMin);
    }

    [Fact]
    public async Task Cabecera_invalida_no_llega_a_la_base()
    {
        var repo = new RepoFalso();
        var r = await new GuardarCabeceraEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(7, 1, 2, new() { DetalleResultado = new string('a', 3001) });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    // ── Fotos ───────────────────────────────────────────────────────────────────────────────
    [Theory]
    [InlineData("informe")]
    [InlineData("qr")]
    [InlineData("encendido")]
    [InlineData("")]
    public async Task Foto_con_codigo_inexistente_incluida_la_del_informe_se_rechaza(string codigo)
    {
        var repo = new RepoFalso();
        var almacen = new AlmacenFalso();
        var r = await new RegistrarFotoEvaluacionEquipoMovilCasoDeUso(repo, almacen)
            .EjecutarAsync(7, 1, 2, codigo, new CapturaFotoEvaluacionDto(null, null, null, null, null), new MemoryStream(Jpeg), Jpeg.Length);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
        Assert.Empty(almacen.Guardados);
    }

    [Fact]
    public async Task Foto_que_no_es_jpeg_se_rechaza_sin_guardar_el_archivo()
    {
        var repo = new RepoFalso();
        var almacen = new AlmacenFalso();
        var png = new byte[] { 0x89, 0x50, 0x4E, 0x47 };
        var r = await new RegistrarFotoEvaluacionEquipoMovilCasoDeUso(repo, almacen)
            .EjecutarAsync(7, 1, 2, "equipo", new CapturaFotoEvaluacionDto(null, null, null, null, null), new MemoryStream(png), png.Length);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Empty(almacen.Guardados);
    }

    [Fact]
    public async Task Foto_sin_archivo_o_muy_grande_se_rechaza()
    {
        var repo = new RepoFalso();
        var almacen = new AlmacenFalso();
        var uc = new RegistrarFotoEvaluacionEquipoMovilCasoDeUso(repo, almacen);
        var c = new CapturaFotoEvaluacionDto(null, null, null, null, null);
        Assert.Equal(1, (await uc.EjecutarAsync(7, 1, 2, "equipo", c, null, 0)).IdTipoMensaje);
        Assert.Equal(1, (await uc.EjecutarAsync(7, 1, 2, "equipo", c, new MemoryStream(Jpeg), RegistrarFotoEvaluacionEquipoMovilCasoDeUso.TamanoMaximoFotoBytes + 1)).IdTipoMensaje);
        Assert.Empty(almacen.Guardados);
    }

    [Fact]
    public async Task Foto_valida_se_guarda_en_la_carpeta_de_la_evaluacion_y_devuelve_el_panel()
    {
        var repo = new RepoFalso();
        var almacen = new AlmacenFalso();
        var r = await new RegistrarFotoEvaluacionEquipoMovilCasoDeUso(repo, almacen)
            .EjecutarAsync(7, 1, 2, " Placa ", new CapturaFotoEvaluacionDto(-12.0m, -77.0m, 8m, null, "  serie legible  "), new MemoryStream(Jpeg), Jpeg.Length);
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("placa", repo.CodigoFoto);
        Assert.StartsWith("evaluaciones/1/2/placa_", repo.RutaFoto);
        Assert.Single(almacen.Guardados);
        Assert.Empty(almacen.Eliminados);
        Assert.NotNull(r.Datos);
    }

    [Fact]
    public async Task Foto_repetida_o_rechazada_por_el_SP_no_deja_archivos_huerfanos()
    {
        var repo = new RepoFalso { ResultadoFoto = new(2, "Ya estaba.", new(1, "equipo", 1, 1, true)) };
        var almacen = new AlmacenFalso();
        var c = new CapturaFotoEvaluacionDto(null, null, null, null, null);
        await new RegistrarFotoEvaluacionEquipoMovilCasoDeUso(repo, almacen).EjecutarAsync(7, 1, 2, "equipo", c, new MemoryStream(Jpeg), Jpeg.Length);
        Assert.Single(almacen.Eliminados);

        var repo2 = new RepoFalso { ResultadoFoto = new(1, "Primero inicia la evaluación EV-0001-2026.") };
        var almacen2 = new AlmacenFalso();
        var r = await new RegistrarFotoEvaluacionEquipoMovilCasoDeUso(repo2, almacen2).EjecutarAsync(7, 1, 2, "equipo", c, new MemoryStream(Jpeg), Jpeg.Length);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Single(almacen2.Eliminados);
    }

    [Fact]
    public async Task Con_el_informe_generado_no_se_acepta_ni_se_guarda_la_foto()
    {
        var repo = new RepoFalso { PuedeRegistrar = false };
        var almacen = new AlmacenFalso();
        var r = await new RegistrarFotoEvaluacionEquipoMovilCasoDeUso(repo, almacen)
            .EjecutarAsync(7, 1, 2, "equipo", new CapturaFotoEvaluacionDto(null, null, null, null, null), new MemoryStream(Jpeg), Jpeg.Length);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Empty(almacen.Guardados);
    }

    [Fact]
    public async Task Archivo_de_la_foto_se_abre_desde_el_almacen()
    {
        var (contenido, tipo, _) = await new ObtenerArchivoFotoEvaluacionEquipoMovilCasoDeUso(new RepoFalso(), new AlmacenFalso()).EjecutarAsync(7, 1, 2, 5);
        Assert.NotNull(contenido);
        Assert.Equal("image/jpeg", tipo);
    }

    [Fact]
    public async Task Finalizar_equipo_devuelve_el_numero_del_informe()
    {
        var r = await new FinalizarEquipoEvaluacionMovilCasoDeUso(new RepoFalso()).EjecutarAsync(7, 1, 2);
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("IE-0001-2026", r.Datos!.Numero);
    }

    [Theory]
    [InlineData(null, 0.1, 0.1)]
    [InlineData(300.0, 0.0, 0.1)]
    [InlineData(300.0, 0.1, -1.0)]
    [InlineData(300.0, 0.5, 0.1)]      // d mayor que e
    [InlineData(0.05, 0.01, 0.1)]    // e mayor que la capacidad
    [InlineData(200000000.0, 0.1, 0.1)]
    public async Task Especificaciones_invalidas_se_rechazan_sin_llamar_al_servidor(double? cap, double d, double e)
    {
        var repo = new RepoFalso();
        var r = await new GuardarEspecificacionesEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(
            7, 1, 2, new PeticionEspecificacionesEvaluacionDto { CapMax = (decimal?)cap, D = (decimal)d, E = (decimal)e, Motivo = "Placa distinta" });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Especificaciones);
    }

    [Fact]
    public async Task Especificaciones_con_motivo_demasiado_largo_se_rechazan()
    {
        var repo = new RepoFalso();
        var r = await new GuardarEspecificacionesEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(
            7, 1, 2, new PeticionEspecificacionesEvaluacionDto { CapMax = 300, D = 0.1m, E = 0.1m, Motivo = new string('x', 201) });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Especificaciones);
    }

    [Fact]
    public async Task Especificaciones_validas_se_envian_limpias_con_la_hora_de_captura_y_devuelven_el_trabajo()
    {
        var repo = new RepoFalso();
        var captura = DateTime.UtcNow.AddMinutes(-10).ToString("o");
        var r = await new GuardarEspecificacionesEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(
            7, 1, 2, new PeticionEspecificacionesEvaluacionDto { CapMax = 0.6m, D = 0.001m, E = 0.01m, Motivo = "  La placa dice 600 g  ", CapturadoEn = captura });
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.NotNull(r.Datos);
        Assert.Equal((0.6m, 0.001m, 0.01m), (repo.Especificaciones!.Value.Cap, repo.Especificaciones.Value.D, repo.Especificaciones.Value.E));
        Assert.Equal("La placa dice 600 g", repo.Especificaciones.Value.Motivo);
        Assert.NotNull(repo.Especificaciones.Value.Captura);
    }

    [Fact]
    public async Task Si_el_servidor_rechaza_las_especificaciones_no_se_lee_el_trabajo()
    {
        var repo = new RepoFalso { ResultadoEspecificaciones = new(1, "Indica el motivo del cambio (mínimo 3 caracteres).") };
        var r = await new GuardarEspecificacionesEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(
            7, 1, 2, new PeticionEspecificacionesEvaluacionDto { CapMax = 0.6m, D = 0.001m, E = 0.01m });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(r.Datos);
        Assert.Equal(1, repo.Llamadas);
    }

    [Fact]
    public void Con_ensayos_por_recalcular_la_etapa_dice_que_hay_que_volver_a_guardarlos()
    {
        var etapas = EntradaEvaluacionEquipoMovil.ArmarEtapas(true, false, false, false, 0, true, ensayosPorRecalcular: true);
        var ensayos = etapas.Single(x => x.Codigo == "ensayos");
        Assert.Equal("pendiente", ensayos.Estado);
        Assert.Contains("vuelve a guardar", ensayos.Detalle);
    }
}
