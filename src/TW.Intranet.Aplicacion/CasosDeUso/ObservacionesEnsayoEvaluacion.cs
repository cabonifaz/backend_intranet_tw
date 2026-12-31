using System.Globalization;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// Observaciones automáticas de los ensayos de una evaluación: una línea por cada lectura fuera del margen de error (EMP). El técnico no escribe el motivo:
/// el texto se arma siempre a partir de las lecturas guardadas (no se almacena, no se duplica). Valores en kg, como los entrega el servidor.
/// La app móvil usa la misma redacción para mostrarlas en vivo (utilidades/evaluacionEquipo.ts).
/// </summary>
public static class ObservacionesEnsayoEvaluacion
{
    private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

    public static List<string> Generar(IEnumerable<LecturaPesajeEvaluacionDto>? pesaje, IEnumerable<CargaExcentricidadEvaluacionDto>? excentricidad, string unidad = "kg")
    {
        var lista = new List<string>();
        foreach (var l in (pesaje ?? []).OrderBy(x => x.Orden))
        {
            if (!FueraDelEmp(l.Resultado, l.Critico)) continue;
            lista.Add($"Pesaje: carga {Num(l.Carga)} {unidad} con indicación {Num(l.Indicacion)} {unidad} (E {Con(l.Error)} {unidad}, EMP ±{Num(l.Emp)} {unidad}) fuera del margen de error.");
        }
        foreach (var g in (excentricidad ?? []).OrderBy(x => x.Grupo))
            foreach (var c in g.Calculos.OrderBy(x => x.Posicion))
            {
                if (!FueraDelEmp(c.Resultado, c.Critico)) continue;
                var ind = c.Posicion >= 1 && c.Posicion <= g.Lecturas.Count ? g.Lecturas[c.Posicion - 1] : null;
                lista.Add($"Excentricidad: carga {Num(g.Carga)} {unidad}, posición {c.Posicion} con indicación {Num(ind)} {unidad} (E {Con(c.Error)} {unidad}, EMP ±{Num(c.Emp)} {unidad}) fuera del margen de error.");
            }
        return lista;
    }

    private static bool FueraDelEmp(string? resultado, bool critico) => critico || string.Equals(resultado, "no_conforme", StringComparison.OrdinalIgnoreCase);

    /// <summary>Hasta 5 decimales y sin ceros sobrantes (0.005, 1, 12.5).</summary>
    private static string Num(decimal? v) => v is null ? "—" : Math.Abs(v.Value).ToString("0.#####", Inv).Insert(0, v < 0 ? "-" : "");

    private static string Con(decimal? v) => v is null ? "—" : (v > 0 ? "+" : "") + Num(v);
}
