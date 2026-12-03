using System.Text.Json;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ── App Mobile — Lectura con IA del informe a mano (formato de campo) ───────────────────────────────────────────────
// La IA solo PROPONE: lo leído se sanea aquí (mismos rangos y límites que Variables y Ensayos) y la app lo pone en los formularios para que el técnico lo revise
// y lo guarde con los endpoints de siempre. Nunca se escribe en Variables ni en Ensayos desde aquí.

/// <summary>Saneamiento de lo que leyó la IA (público y sin dependencias: se prueba sin base de datos ni IA).</summary>
public static class ReglasLecturaInformeFisico
{
    public const int MaxHojas = 4;
    public const long MaxBytesHoja = 10 * 1024 * 1024;
    public const int MaxPatron = 120;
    public const int MaxObservaciones = 500;
    public static readonly string[] Legibilidades = ["BUENA", "REGULAR", "MALA"];
    public static readonly string[] Unidades = ["mg", "g", "kg", "t"];

    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    private static string? Texto(string? s, int max)
    {
        var t = EntradaObjetivosMovil.Limpiar(s);
        return t is null ? null : t.Length > max ? t[..max] : t;
    }

    private static decimal? EnRango(decimal? v, decimal min, decimal max, string campo, List<string> avisos)
    {
        if (v is null) return null;
        if (v < min || v > max) { avisos.Add($"{campo}: el valor leído ({v}) está fuera de rango y no se usó."); return null; }
        return Math.Round(v.Value, 4);
    }

    /// <summary>Deja solo lo que se puede proponer: rangos de Variables (-20 a 60 °C, 0 a 100 %HR), hasta 12 cargas de pesaje y 10 de excentricidad, cargas &gt; 0,
    /// indicaciones ≥ 0, posiciones según la forma del plato, textos sin caracteres de control y recortados. Lo descartado queda en Avisos.</summary>
    public static ContenidoInformeFisicoDto Sanear(ContenidoInformeFisicoDto c)
    {
        var avisos = (c.Avisos ?? []).Select(a => Texto(a, 200)).OfType<string>().Take(10).ToList();
        var v = c.Variables ?? new VariablesLeidasDto(null, null, null, null, null);
        const decimal tMin = GuardarVariablesAmbientalesMovilCasoDeUso.TemperaturaMin, tMax = GuardarVariablesAmbientalesMovilCasoDeUso.TemperaturaMax;
        const decimal hMin = GuardarVariablesAmbientalesMovilCasoDeUso.HumedadMin, hMax = GuardarVariablesAmbientalesMovilCasoDeUso.HumedadMax;
        var variables = new VariablesLeidasDto(
            EnRango(v.TemperaturaInicial, tMin, tMax, "Temperatura inicial", avisos),
            EnRango(v.TemperaturaFinal, tMin, tMax, "Temperatura final", avisos),
            EnRango(v.HumedadInicial, hMin, hMax, "Humedad inicial", avisos),
            EnRango(v.HumedadFinal, hMin, hMax, "Humedad final", avisos),
            Texto(v.Procedencia, GuardarVariablesAmbientalesMovilCasoDeUso.MaxProcedencia));

        var e = c.Ensayos ?? new EnsayosLeidosDto(null, null, [], []);
        var forma = Texto(e.FormaPlato, 20)?.ToLowerInvariant();
        if (forma is not null && !EntradaEnsayosMovil.Formas.Contains(forma)) forma = null;
        var posiciones = EntradaEnsayosMovil.Posiciones(forma ?? "rectangular");
        const decimal maxV = EntradaEnsayosMovil.MaxValor;

        var pesaje = new List<CargaPesajeLeidaDto>();
        var n = 0;
        foreach (var p in e.Pesaje ?? [])
        {
            n++;
            if (p is null || (p.Carga is null && p.Indicacion is null && p.IndicacionAntes is null)) continue;
            var carga = p.Carga is > 0 and <= maxV ? Math.Round(p.Carga.Value, 4) : (decimal?)null;
            var ind = p.Indicacion is >= 0 and <= maxV ? Math.Round(p.Indicacion.Value, 4) : (decimal?)null;
            if (p.Carga is not null && carga is null) avisos.Add($"Pesaje fila {n}: la carga leída no es válida.");
            if (p.Indicacion is not null && ind is null) avisos.Add($"Pesaje fila {n}: la indicación leída no es válida.");
            var antes = p.IndicacionAntes is >= 0 and <= maxV ? Math.Round(p.IndicacionAntes.Value, 4) : (decimal?)null;
            if (p.IndicacionAntes is not null && antes is null) avisos.Add($"Pesaje fila {n}: la indicación «Antes» leída no es válida.");
            if (carga is null && ind is null && antes is null) continue;
            pesaje.Add(new CargaPesajeLeidaDto(carga, ind, antes));
        }
        if (pesaje.Count > EntradaEnsayosMovil.MaxCargasPesaje)
        {
            avisos.Add($"Se leyeron más de {EntradaEnsayosMovil.MaxCargasPesaje} cargas de pesaje: solo se usan las primeras.");
            pesaje = pesaje.Take(EntradaEnsayosMovil.MaxCargasPesaje).ToList();
        }

        var grupos = new List<GrupoExcentricidadLeidoDto>();
        foreach (var g in e.Excentricidad ?? [])
        {
            if (g is null) continue;
            var carga = g.Carga is > 0 and <= maxV ? Math.Round(g.Carga.Value, 4) : (decimal?)null;
            var lecturas = (g.Lecturas ?? []).Take(posiciones).Select(x => x is >= 0 and <= maxV ? Math.Round(x.Value, 4) : (decimal?)null).ToList();
            while (lecturas.Count < posiciones) lecturas.Add(null);
            if (carga is null && lecturas.All(x => x is null)) continue;
            grupos.Add(new GrupoExcentricidadLeidoDto(carga, lecturas));
        }
        if (grupos.Count > EntradaEnsayosMovil.MaxCargasExcentricidad) grupos = grupos.Take(EntradaEnsayosMovil.MaxCargasExcentricidad).ToList();

        var legibilidad = Legibilidades.Contains(c.Legibilidad?.Trim().ToUpperInvariant()) ? c.Legibilidad!.Trim().ToUpperInvariant() : "REGULAR";
        var unidad = Texto(e.Unidad, 10)?.ToLowerInvariant().TrimEnd('.');
        if (!Unidades.Contains(unidad)) unidad = null;
        return new ContenidoInformeFisicoDto(legibilidad, variables, new EnsayosLeidosDto(Texto(e.Patron, MaxPatron), forma, pesaje, grupos, unidad),
            Texto(c.Observaciones, MaxObservaciones), avisos.Distinct().Take(20).ToList());
    }

    /// <summary>¿Se leyó algo que se pueda proponer?</summary>
    public static bool TieneDatos(ContenidoInformeFisicoDto c) =>
        c.Variables.TemperaturaInicial is not null || c.Variables.TemperaturaFinal is not null || c.Variables.HumedadInicial is not null || c.Variables.HumedadFinal is not null
        || c.Ensayos.Pesaje.Count > 0 || c.Ensayos.Excentricidad.Count > 0;

    public static string Serializar(ContenidoInformeFisicoDto c) => JsonSerializer.Serialize(c, Json);

    public static ContenidoInformeFisicoDto? Deserializar(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try { var c = JsonSerializer.Deserialize<ContenidoInformeFisicoDto>(json, Json); return c is null ? null : Sanear(c); }
        catch (JsonException) { return null; }
    }
}

/// <summary>
/// "Leer el informe a mano": toma las hojas válidas del informe del equipo (SP: OS del técnico, equipo de la OS, servicio con informe físico, límite de uso), las manda a la
/// IA, sanea lo leído, lo guarda y lo devuelve para que la app lo proponga en Variables ambientales y Ensayos. No escribe en esas etapas.
/// </summary>
public class LeerInformeFisicoMovilCasoDeUso(IInformeFisicoMovilRepositorio repositorio, IAlmacenArchivos almacen, ILectorInformeFisicoIa ia)
{
    public async Task<RespuestaDto<LecturaInformeFisicoDto>> EjecutarAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idOs <= 0 || idOsEquipo <= 0) return new(1, "Servicio o equipo no válido.");

        var h = await repositorio.ObtenerHojasAsync(idUsuario, idOs, idOsEquipo, ct);
        if (h.IdTipoMensaje != 2 || h.Datos is null) return new(h.IdTipoMensaje, h.Mensaje);

        var imagenes = new List<byte[]>();
        foreach (var ruta in h.Datos.Rutas.Take(ReglasLecturaInformeFisico.MaxHojas))
        {
            await using var s = await almacen.AbrirLecturaAsync(ruta, ct);
            if (s is null) continue;
            using var ms = new MemoryStream();
            var buffer = new byte[81920];
            int leidos;
            while ((leidos = await s.ReadAsync(buffer, ct)) > 0)
            {
                if (ms.Length + leidos > ReglasLecturaInformeFisico.MaxBytesHoja) return new(1, "La foto del informe es demasiado grande para leerla.");
                ms.Write(buffer, 0, leidos);
            }
            if (ms.Length > 0) imagenes.Add(ms.ToArray());
        }
        if (imagenes.Count == 0) return new(1, "La foto del informe ya no está disponible. Vuelve a tomarla.");

        var r = await ia.LeerAsync(imagenes, ct);
        if (r.Contenido is null) return new(1, r.Error ?? "No se pudo leer el informe. Llena los datos a mano.");

        var contenido = ReglasLecturaInformeFisico.Sanear(r.Contenido);
        if (!ReglasLecturaInformeFisico.TieneDatos(contenido))
            return new(1, "No se encontraron variables ni lecturas en la foto del informe. Revisa que la hoja esté completa y legible, o llena los datos a mano.");

        var g = await repositorio.GuardarAsync(idUsuario, idOs, idOsEquipo, h.Datos.IdEvidencia, imagenes.Count, ReglasLecturaInformeFisico.Serializar(contenido), r.Motor, ct);
        if (g.IdTipoMensaje != 2 || g.Datos is null) return new(g.IdTipoMensaje, g.Mensaje);

        var mensaje = contenido.Legibilidad == "MALA" || contenido.Avisos.Count > 0
            ? "Informe leído: revisa los valores antes de guardar (hay datos dudosos)."
            : "Informe leído: revisa los valores antes de guardar.";
        return new(2, mensaje, new LecturaInformeFisicoDto(g.Datos.IdLectura, g.Datos.LeidoEn, imagenes.Count, true, contenido));
    }
}

/// <summary>La última lectura del informe a mano del equipo (para proponerla sin volver a llamar a la IA). Datos = null si aún no se leyó.</summary>
public class ObtenerLecturaInformeFisicoMovilCasoDeUso(IInformeFisicoMovilRepositorio repositorio)
{
    public async Task<RespuestaDto<LecturaInformeFisicoDto?>> EjecutarAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idOs <= 0 || idOsEquipo <= 0) return new(1, "Servicio o equipo no válido.");
        var r = await repositorio.ObtenerUltimaAsync(idUsuario, idOs, idOsEquipo, ct);
        if (r.IdTipoMensaje != 2) return new(r.IdTipoMensaje, r.Mensaje);
        if (r.Datos is null) return new(2, r.Mensaje, null);
        var c = ReglasLecturaInformeFisico.Deserializar(r.Datos.Datos);
        return c is null
            ? new(2, r.Mensaje, null)
            : new(2, r.Mensaje, new LecturaInformeFisicoDto(r.Datos.IdLectura, r.Datos.LeidoEn, r.Datos.Hojas, r.Datos.Vigente, c));
    }
}
