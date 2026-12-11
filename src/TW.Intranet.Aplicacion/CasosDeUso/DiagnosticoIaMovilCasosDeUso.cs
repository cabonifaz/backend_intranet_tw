using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ── App Mobile — Diagnóstico final del informe elaborado por IA con análisis de conformidad ──────

/// <summary>Reglas del diagnóstico: los datos que se analizan, el resultado de conformidad (lo decide el servidor) y su huella.</summary>
public static class DiagnosticoMovil
{
    public const string Conforme = "conforme";
    public const string ConObservaciones = "con_observaciones";
    public const string NoConforme = "no_conforme";

    public const string AvisoFalta = "Falta el Diagnóstico final: genéralo con IA en Observación y pruebas";
    public const string AvisoDesactualizado = "Los datos cambiaron: vuelve a generar el diagnóstico con IA";

    public static string TextoConformidad(string conformidad) => conformidad switch
    {
        NoConforme => "NO CONFORME",
        ConObservaciones => "CONFORME CON OBSERVACIONES",
        _ => "CONFORME",
    };

    /// <summary>No conforme: equipo inoperativo o lecturas finales fuera de EMP. Con observaciones: hubo fallas, severidad alta o el equipo queda observado.</summary>
    public static string Conformidad(CabeceraInformeMovilDto c)
    {
        var lecturas = c.PruebasGenerales.Pesaje.Concat(c.PruebasGenerales.Excentricidad.SelectMany(g => g.Lecturas));
        if (c.Diagnostico.EstadoEquipo == "inoperativo" || !string.IsNullOrWhiteSpace(c.PruebasGenerales.ErrorCritico)
            || lecturas.Any(l => l.Critico || l.Resultado == NoConforme))
            return NoConforme;
        return c.Diagnostico.EstadoEquipo == "con_observaciones" || c.Diagnostico.SeveridadGeneral is "alta" or "critica" || c.Fallas.Count > 0
            ? ConObservaciones
            : Conforme;
    }

    private static string N(decimal? v) => v is null ? "—" : v.Value.ToString("0.####", CultureInfo.InvariantCulture);
    private static string Si(bool v) => v ? "Sí" : "No";

    /// <summary>Datos técnicos del trabajo (sin cliente, contactos ni técnico). Es lo que recibe la IA y de aquí sale la huella.</summary>
    public static string Hechos(CabeceraInformeMovilDto c)
    {
        var d = c.Datos;
        var s = new StringBuilder();
        s.AppendLine($"Trabajo: {d.Trabajo ?? d.TipoServicio ?? "Servicio"} ({d.TipoOrden})");
        s.AppendLine($"Equipo: {d.Marca} {d.Modelo}; tipo {c.Detalle.TipoEquipo ?? "sin indicar"}; capacidad {d.CapacidadMax}; d {d.D}; e {d.E}; clase {d.Clase}");
        s.AppendLine($"Celdas (mV): {(c.Detalle.Celdas.Count == 0 ? "sin registrar" : string.Join(", ", c.Detalle.Celdas.Select(x => N(x))))}; anillos de fijación: {(c.Detalle.AnillosFijacion is { } a ? Si(a) : "sin indicar")}");
        s.AppendLine("Pasos realizados: " + Unir(c.Detalle.Checklist.Where(p => p.Marcado).Select(p => p.Titulo)));
        s.AppendLine("Pasos no realizados: " + Unir(c.Detalle.Checklist.Where(p => !p.Marcado).Select(p => p.Titulo)));

        s.AppendLine("Pruebas de pesaje (kg):");
        foreach (var l in c.PruebasGenerales.Pesaje) s.AppendLine($"- carga {N(l.Carga)}, indicación {N(l.Indicacion)}, error {N(l.Error)}, EMP {N(l.Emp)}, {l.Resultado}{(l.Critico ? ", CRÍTICO" : "")}");
        s.AppendLine("Pruebas de excentricidad (kg):");
        foreach (var g in c.PruebasGenerales.Excentricidad)
            foreach (var l in g.Lecturas) s.AppendLine($"- carga {N(g.Carga)}, posición {l.Orden}, indicación {N(l.Indicacion)}, error {N(l.Error)}, EMP {N(l.Emp)}, {l.Resultado}");
        if (!string.IsNullOrWhiteSpace(c.PruebasGenerales.ErrorCritico)) s.AppendLine($"Error crítico registrado: {c.PruebasGenerales.ErrorCritico}");
        if (!string.IsNullOrWhiteSpace(c.ComentarioPruebas)) s.AppendLine($"Comentario de las pruebas: {c.ComentarioPruebas.Trim()}");

        s.AppendLine(c.Fallas.Count == 0 ? "Fallas halladas: ninguna" : "Fallas halladas:");
        foreach (var f in c.Fallas)
        {
            s.AppendLine($"- {f.ClasificacionNombre ?? f.Clasificacion}, severidad {f.Severidad}: {f.Descripcion}");
            foreach (var p in f.Pruebas) s.AppendLine($"  prueba de {p.Tipo}: carga {N(p.Carga)}, indicación {N(p.Indicacion)}, error {N(p.Error)}, EMP {N(p.Emp)}, {p.Resultado}");
        }

        s.AppendLine("Recomendaciones: " + Unir(c.Recomendaciones.Select(r => string.IsNullOrWhiteSpace(r.Descripcion) ? r.Titulo : $"{r.Titulo} ({r.Descripcion})")));
        s.AppendLine($"Severidad general: {c.Diagnostico.SeveridadGeneral}; estado final del equipo: {c.Diagnostico.EstadoEquipo?.Replace('_', ' ')}");
        s.Append($"Requiere precotización: {Si(c.Diagnostico.Precotizacion)}; segunda visita: {Si(c.Diagnostico.SegundaVisita)}; aplica garantía: {Si(c.Diagnostico.AplicaGarantia)}");
        return s.ToString().Replace("\r\n", "\n");
    }

    private static string Unir(IEnumerable<string> textos)
    {
        var t = string.Join("; ", textos);
        return t.Length == 0 ? "ninguno" : t;
    }

    public static string Huella(CabeceraInformeMovilDto c) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Hechos(c))));

    /// <summary>Marca como desactualizado el diagnóstico de IA cuando los datos ya no son los que se analizaron. Con el informe generado ya no aplica.</summary>
    public static CabeceraInformeMovilDto Marcar(CabeceraInformeMovilDto c) =>
        !c.Datos.Generado && c.Diagnostico.Origen == "ia" && !string.IsNullOrWhiteSpace(c.Diagnostico.Texto) && c.Diagnostico.Huella != Huella(c)
            ? c with { Diagnostico = c.Diagnostico with { Desactualizado = true } }
            : c;

    /// <summary>Lo que impide generar el informe desde la app; null si el diagnóstico está al día.</summary>
    public static string? Pendiente(CabeceraInformeMovilDto c) =>
        string.IsNullOrWhiteSpace(c.Diagnostico.Texto) ? AvisoFalta : Marcar(c).Diagnostico.Desactualizado ? AvisoDesactualizado : null;

    /// <summary>Texto que se guarda en el informe: el resultado de conformidad primero, para que se lea en la app, el PDF y la intranet.</summary>
    public static string Componer(string conformidad, DiagnosticoRedactadoIa r) => string.Join("\n\n",
        new[] { $"Resultado de conformidad: {TextoConformidad(conformidad)}.", r.ResumenTrabajo, r.AnalisisConformidad, r.Conclusion }
            .Where(x => !string.IsNullOrWhiteSpace(x))!);
}

/// <summary>Elabora el diagnóstico final con IA y lo guarda en el informe. El técnico no lo edita: si los datos cambian, lo vuelve a generar.</summary>
public class GenerarDiagnosticoIaMovilCasoDeUso(IInformeEquipoMovilRepositorio repositorio, IRedactorDiagnosticoIa redactor)
{
    public async Task<RespuestaDto<DiagnosticoIaMovilDto>> EjecutarAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idOs <= 0 || idOsEquipo <= 0) return new(1, "Servicio o equipo no encontrado.");

        var r = await repositorio.ObtenerCabeceraAsync(idUsuario, idOs, idOsEquipo, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        var c = r.Datos;

        if (!c.Datos.PuedeEditar) return new(1, "El diagnóstico solo se genera con el equipo en ejecución y el informe sin generar.");
        if (!c.PruebasGenerales.Finalizado) return new(1, "Finaliza Ensayos y Calibración antes de generar el diagnóstico.");
        if (string.IsNullOrWhiteSpace(c.Diagnostico.SeveridadGeneral) || string.IsNullOrWhiteSpace(c.Diagnostico.EstadoEquipo))
            return new(1, "Elige y guarda la severidad general y el estado del equipo antes de generar el diagnóstico.");

        var conformidad = DiagnosticoMovil.Conformidad(c);
        var redactado = await redactor.RedactarAsync(DiagnosticoMovil.Hechos(c), DiagnosticoMovil.TextoConformidad(conformidad), ct);
        // La IA no respondió: no es un error de la operación, la app deja escribir el diagnóstico a mano
        if (redactado.Error is not null)
            return new(2, $"{redactado.Error} Escribe el diagnóstico a mano o vuelve a intentarlo.", new DiagnosticoIaMovilDto(false, null));

        var guardado = await repositorio.GuardarDiagnosticoIaAsync(idUsuario, idOs, idOsEquipo, DiagnosticoMovil.Componer(conformidad, redactado), conformidad, DiagnosticoMovil.Huella(c), ct);
        if (guardado.IdTipoMensaje != 2) return new(guardado.IdTipoMensaje, guardado.Mensaje);

        var nueva = await repositorio.ObtenerCabeceraAsync(idUsuario, idOs, idOsEquipo, ct);
        return new(2, guardado.Mensaje, new DiagnosticoIaMovilDto(true, nueva.IdTipoMensaje == 2 && nueva.Datos is not null ? DiagnosticoMovil.Marcar(nueva.Datos) : null));
    }
}
