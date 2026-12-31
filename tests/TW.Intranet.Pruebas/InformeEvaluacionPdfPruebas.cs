using System.Text;
using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Adaptadores;

namespace TW.Intranet.Pruebas;

/// <summary>App Mobile M18 — PDF del Informe de Evaluación por equipo: generador real (datos completos y mínimos) y reglas del caso de uso.</summary>
public class InformeEvaluacionPdfPruebas
{
    static InformeEvaluacionPdfPruebas() => QuestPDF.Settings.License = LicenseType.Community;

    private static readonly byte[] Png = Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==");

    private static DatosInformeEvaluacionPdfDto Completo() => new(
        "IE-0001-2026", new DateTime(2026, 12, 29, 17, 30, 0), "dentro",
        "EV-0001-2026", "RQ-0009-2026", false,
        "Antamina", "20330262428", "Planta Concentradora", "Zona Industrial Sector Sulfuros Mz. B Lote 4", "Carlos Mendoza", "987654321",
        "Edwar Quispe", "Bryan Manayay", "Edwar Quispe",
        new(10, "EQ-TW-2026-0004", "GAL-ECJ5-LB-006", "Balanza de precisión", "OHAUS", "SPX622", "C135452067", "Laboratorio", "II", 620m, 0.01m, 0.01m),
        24.5m, 55m, "Laboratorio",
        new("0060-2026", "2026-12-29", true, true, true, "Equipo con display golpeado."),
        new(new() { ["carcaza"] = "B", ["teclado"] = "R", ["bateria"] = "NA", ["cablePoder"] = "M" }, new() { ["estructura"] = "B", ["patas"] = "R" }),
        [new("1", "0.1", "OK", "OK"), new("2", null, null, null)],
        45, "Equipo se encontró con display con segmento golpeado.\nSe ajustó a capacidad máxima.", "Equipo inoperativo. Cotizar reemplazo de balanza.", "Reemplazar la celda de carga.",
        "rectangular", 0.02m, 0, null,
        [new(1, 100m, 100.01m, 0.01m, 0.02m, "conforme", false), new(2, 500m, 500.05m, 0.05m, 0.02m, "no_conforme", true)],
        [new(1, 300m, [300m, 300.01m, 300m, 299.99m, 300m],
            [new(1, 0m, 0.02m, "conforme", false), new(2, 0.01m, 0.02m, "conforme", false), new(3, 0m, 0.02m, "conforme", false)])],
        [
            new(1, "equipo", 1, null, null, "a", Png),
            new(2, "indicador", 1, "Display golpeado", null, "b", [1, 2, 3]),
            new(3, "placa", 1, null, null, "c", null),
            new(4, "adicional", 1, "Celda dañada", null, "d", Png),
        ]);

    private static DatosInformeEvaluacionPdfDto Minimo() => new(
        "IE-0002-2026", null, null, "EV-0002-2026", null, true,
        null, null, null, null, null, null, null, null, null,
        new(11, null, null, null, null, null, null, null, null, null, null, null),
        null, null, null, new(null, null, null, null, null, null), new([], []), [], null, null, null, null,
        "rectangular", null, 0, null, [], [], []);

    private static string Cabecera(byte[] b) => Encoding.ASCII.GetString(b, 0, 4);

    [Fact]
    public void El_pdf_real_con_datos_completos_y_fotos_es_valido()
    {
        var bytes = new GeneradorInformeEvaluacionPdf().Generar(Completo());
        Assert.True(bytes.Length > 1000);
        Assert.Equal("%PDF", Cabecera(bytes));
    }

    [Fact]
    public void El_pdf_real_soporta_datos_minimos()
    {
        var bytes = new GeneradorInformeEvaluacionPdf().Generar(Minimo());
        Assert.Equal("%PDF", Cabecera(bytes));
    }

    [Fact]
    public void El_estado_general_es_el_peor_componente_marcado()
    {
        Assert.Equal("Malo", GeneradorInformeEvaluacionPdf.EstadoGeneral(new(new() { ["a"] = "B", ["b"] = "M" }, new())));
        Assert.Equal("Regular", GeneradorInformeEvaluacionPdf.EstadoGeneral(new(new() { ["a"] = "B" }, new() { ["x"] = "R" })));
        Assert.Equal("Bueno", GeneradorInformeEvaluacionPdf.EstadoGeneral(new(new() { ["a"] = "B", ["b"] = "NA" }, new())));
        Assert.Equal("—", GeneradorInformeEvaluacionPdf.EstadoGeneral(new(new() { ["a"] = "NA" }, new())));
    }

    // ── Caso de uso ─────────────────────────────────────────────────────────────────────────
    private class RepoFalso(RespuestaDto<DatosInformeEvaluacionPdfDto> respuesta) : IInformeEvaluacionPdfRepositorio
    {
        public int Llamadas { get; private set; }
        public int LlamadasIntranet { get; private set; }
        public Task<RespuestaDto<DatosInformeEvaluacionPdfDto>> ObtenerDatosAsync(long u, long ev, long eq, CancellationToken ct) { Llamadas++; return Task.FromResult(respuesta); }
        public Task<RespuestaDto<DatosInformeEvaluacionPdfDto>> ObtenerDatosIntranetAsync(long u, long ev, long eq, CancellationToken ct) { LlamadasIntranet++; return Task.FromResult(respuesta); }
    }

    private class AlmacenFalso : IAlmacenArchivos
    {
        public List<string> Abiertos { get; } = [];
        public Task GuardarAsync(string ruta, Stream contenido, CancellationToken ct) => Task.CompletedTask;
        public Task<Stream?> AbrirLecturaAsync(string ruta, CancellationToken ct)
        {
            Abiertos.Add(ruta);
            return Task.FromResult<Stream?>(ruta == "falta" ? null : new MemoryStream(Png));
        }
        public Task EliminarAsync(string ruta, CancellationToken ct) => Task.CompletedTask;
    }

    private class GeneradorFalso(bool falla = false) : IGeneradorInformeEvaluacionPdf
    {
        public DatosInformeEvaluacionPdfDto? Recibido { get; private set; }
        public byte[] Generar(DatosInformeEvaluacionPdfDto datos)
        {
            if (falla) throw new InvalidOperationException("falló");
            Recibido = datos;
            return [0x25, 0x50, 0x44, 0x46];
        }
    }

    [Fact]
    public async Task Un_informe_no_generado_se_rechaza_con_regla_y_sin_armar_el_pdf()
    {
        var repo = new RepoFalso(new(1, "El Informe de Evaluación de este equipo aún no se ha generado: finaliza el trabajo en el equipo."));
        var gen = new GeneradorFalso();
        var r = await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(repo, new AlmacenFalso(), gen).EjecutarAsync(1, 2, 3);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Contains("aún no se ha generado", r.Mensaje);
        Assert.Null(gen.Recibido);
    }

    [Fact]
    public async Task Un_numero_vacio_tambien_se_rechaza()
    {
        var repo = new RepoFalso(new(2, "Éxito.", Completo() with { Numero = "" }));
        var r = await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(repo, new AlmacenFalso(), new GeneradorFalso()).EjecutarAsync(1, 2, 3);
        Assert.Equal(1, r.IdTipoMensaje);
    }

    [Fact]
    public async Task Ids_invalidos_no_consultan_nada()
    {
        var repo = new RepoFalso(new(2, "Éxito.", Completo()));
        var r = await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(repo, new AlmacenFalso(), new GeneradorFalso()).EjecutarAsync(0, 2, 3);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    [Fact]
    public async Task Lee_las_fotos_del_almacen_y_entrega_el_numero_del_archivo()
    {
        var datos = Completo() with { Fotos = [new(1, "equipo", 1, null, null, "ruta/a.jpg"), new(2, "placa", 1, null, null, "falta"), new(3, "adicional", 1, null, null, null)] };
        var almacen = new AlmacenFalso();
        var gen = new GeneradorFalso();
        var r = await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(new RepoFalso(new(2, "Éxito.", datos)), almacen, gen).EjecutarAsync(1, 2, 3);
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("IE-0001-2026", r.Datos!.Numero);
        Assert.Equal(["ruta/a.jpg", "falta"], almacen.Abiertos);
        Assert.Equal(Png, gen.Recibido!.Fotos[0].Contenido);
        Assert.Null(gen.Recibido.Fotos[1].Contenido);
        Assert.Null(gen.Recibido.Fotos[2].Contenido);
    }

    [Fact]
    public async Task Limita_las_fotos_del_pdf()
    {
        var muchas = Enumerable.Range(1, 40).Select(i => new FotoInformeEvaluacionPdfDto(i, "adicional", i, null, null, $"f{i}")).ToList();
        var gen = new GeneradorFalso();
        await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(new RepoFalso(new(2, "Éxito.", Completo() with { Fotos = muchas })), new AlmacenFalso(), gen).EjecutarAsync(1, 2, 3);
        Assert.Equal(ObtenerInformeEvaluacionPdfMovilCasoDeUso.MaximoFotos, gen.Recibido!.Fotos.Count);
    }

    [Fact]
    public async Task Si_el_generador_falla_responde_error_de_sistema()
    {
        var r = await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(new RepoFalso(new(2, "Éxito.", Completo())), new AlmacenFalso(), new GeneradorFalso(falla: true)).EjecutarAsync(1, 2, 3);
        Assert.Equal(3, r.IdTipoMensaje);
    }

    // ── Intranet (detalle de la evaluación) ─────────────────────────────────────────────────
    [Fact]
    public async Task Desde_la_intranet_usa_el_lector_por_permiso_y_no_el_del_tecnico()
    {
        var repo = new RepoFalso(new(2, "Éxito.", Completo()));
        var r = await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(repo, new AlmacenFalso(), new GeneradorFalso()).EjecutarIntranetAsync(5, 1, 10);
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("IE-0001-2026", r.Datos!.Numero);
        Assert.Equal(1, repo.LlamadasIntranet);
        Assert.Equal(0, repo.Llamadas);
    }

    [Fact]
    public async Task Desde_la_intranet_rechaza_un_informe_no_generado()
    {
        var repo = new RepoFalso(new(2, "Éxito.", Completo() with { Numero = "" }));
        var r = await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(repo, new AlmacenFalso(), new GeneradorFalso()).EjecutarIntranetAsync(5, 1, 10);
        Assert.Equal(1, r.IdTipoMensaje);
    }

    [Fact]
    public async Task Desde_la_intranet_reenvia_la_regla_del_sp_sin_generar()
    {
        var gen = new GeneradorFalso();
        var r = await new ObtenerInformeEvaluacionPdfMovilCasoDeUso(new RepoFalso(new(1, "No tienes permiso para ver las evaluaciones.")), new AlmacenFalso(), gen).EjecutarIntranetAsync(5, 1, 10);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(gen.Recibido);
    }

    [Fact]
    public void El_informe_del_detalle_mantiene_el_contrato_anterior_con_valores_por_defecto()
    {
        var anterior = new InformeEvaluacionDto(false, "pendiente");
        Assert.False(anterior.Disponible);
        Assert.Equal(0, anterior.Generados);
        Assert.Null(anterior.Equipos);
        var nuevo = new InformeEvaluacionDto(true, "1 de 2 informes generados", 1, 2, [new(10, "EQ-1", null, "Balanza", "IE-0001-2026", null, "dentro", 4, "Edwar", "plataforma", false)]);
        Assert.Single(nuevo.Equipos!);
    }
}
