using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Infraestructura.Adaptadores;

namespace TW.Intranet.Pruebas;

/// <summary>M18 — Observaciones automáticas de los ensayos de una evaluación (lecturas fuera del EMP, sin motivo escrito por el técnico).</summary>
public class ObservacionesEnsayoEvaluacionPruebas
{
    [Fact]
    public void Sin_lecturas_fuera_del_emp_no_hay_observaciones()
    {
        var pesaje = new List<LecturaPesajeEvaluacionDto> { new(1, 1m, 1m, 0m, 0.005m, "conforme", false) };
        var ecc = new List<CargaExcentricidadEvaluacionDto> { new(1, 1m, [1m, 1m], [new(1, 0m, 0.005m, "conforme", false), new(2, 0m, 0.005m, "conforme", false)]) };
        Assert.Empty(ObservacionesEnsayoEvaluacion.Generar(pesaje, ecc));
        Assert.Empty(ObservacionesEnsayoEvaluacion.Generar(null, null));
    }

    [Fact]
    public void Una_linea_por_lectura_fuera_del_emp_con_la_redaccion_acordada()
    {
        var pesaje = new List<LecturaPesajeEvaluacionDto> { new(1, 1m, 5m, 4m, 0.005m, "no_conforme", true), new(2, 2m, 2m, 0m, 0.005m, "conforme", false) };
        var ecc = new List<CargaExcentricidadEvaluacionDto>
        {
            new(1, 1m, [1m, 5m, 6m], [new(1, 0m, 0.005m, "conforme", false), new(2, 4m, 0.005m, "no_conforme", true), new(3, 5m, 0.005m, "no_conforme", true)]),
        };
        var o = ObservacionesEnsayoEvaluacion.Generar(pesaje, ecc);
        Assert.Equal(3, o.Count);
        Assert.Equal("Pesaje: carga 1 kg con indicación 5 kg (E +4 kg, EMP ±0.005 kg) fuera del margen de error.", o[0]);
        Assert.Equal("Excentricidad: carga 1 kg, posición 2 con indicación 5 kg (E +4 kg, EMP ±0.005 kg) fuera del margen de error.", o[1]);
        Assert.Contains("posición 3 con indicación 6 kg", o[2]);
    }

    [Fact]
    public void El_error_negativo_lleva_signo_y_la_indicacion_vacia_sale_con_guion()
    {
        var pesaje = new List<LecturaPesajeEvaluacionDto> { new(1, 10m, 9.9m, -0.1m, 0.05m, "no_conforme", true), new(2, 20m, null, null, null, "no_conforme", true) };
        var o = ObservacionesEnsayoEvaluacion.Generar(pesaje, null, "kg");
        Assert.Contains("(E -0.1 kg, EMP ±0.05 kg)", o[0]);
        Assert.Contains("indicación — kg", o[1]);
    }

    [Fact]
    public void El_pdf_incluye_las_observaciones_y_el_resultado_global_fuera()
    {
        var d = new DatosInformeEvaluacionPdfDto(
            "IE-0003-2026", null, "fuera", "EV-0003-2026", null, true,
            null, null, null, null, null, null, null, null, null,
            new(11, null, null, null, null, null, null, null, null, null, null, null),
            null, null, null, new(null, null, null, null, null, null), new([], []), [], null, null, null, null,
            "rectangular", 4m, 1, null,
            [new(1, 1m, 5m, 4m, 0.005m, "no_conforme", true)], [], []);
        var bytes = new GeneradorInformeEvaluacionPdf().Generar(d);
        Assert.Equal("%PDF", System.Text.Encoding.ASCII.GetString(bytes, 0, 4));
        Assert.Single(ObservacionesEnsayoEvaluacion.Generar(d.Pesaje, d.Excentricidad));
    }
}
