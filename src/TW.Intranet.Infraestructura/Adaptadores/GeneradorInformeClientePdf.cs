using System.Globalization;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// Firma por enlace — PDF A4 que lee el cliente antes de firmar: la hoja del informe LLENA (HojaCabeceraPdf, la misma de siempre) y después el detalle del trabajo
/// realizado: servicio, ensayos, fallas con sus pruebas y fotos, recomendaciones, diagnóstico y registro fotográfico. Las marcas internas del diagnóstico
/// (revisión de Jefatura, segunda visita, garantía) no se muestran al cliente.
/// </summary>
public class GeneradorInformeClientePdf : IGeneradorInformeClientePdf
{
    private const string Azul = "#1E4E9B";
    private const string Rojo = "#C62828";
    private const string Tinta = "#111827";
    private const string Gris = "#64748B";
    private const string Borde = "#CBD5E1";
    private const string Fondo = "#EFF4FF";

    private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

    private static string Num(decimal? n) => n is null ? "—" : n.Value.ToString("0.####", Inv);
    private static string Texto(string? s) => string.IsNullOrWhiteSpace(s) ? "—" : s.Trim();

    private static string Resultado(string? r) => r switch
    {
        "conforme" => "Conforme", "no_conforme" => "No conforme", _ => Texto(r),
    };

    private static string Prioridad(string? p) => p switch
    {
        "alta" => "Alta", "media" => "Media", "baja" => "Baja", _ => Texto(p),
    };

    public byte[] Generar(DatosInformeClientePdf datos)
    {
        var c = datos.Cabecera;
        return Document.Create(documento =>
        {
            HojaCabeceraPdf.Pagina(documento, c, "PARA CONFORMIDAD DEL CLIENTE", enBlanco: false);
            documento.Page(pagina =>
            {
                pagina.Size(PageSizes.A4);
                pagina.Margin(30);
                pagina.DefaultTextStyle(t => t.FontSize(9).FontColor(Tinta));
                pagina.Header().Element(e => Encabezado(e, c.Datos));
                pagina.Content().PaddingTop(8).Column(col =>
                {
                    col.Spacing(11);
                    Servicio(col, c);
                    Ensayos(col, c);
                    Fallas(col, c, datos.FotosFalla);
                    Recomendaciones(col, c);
                    Diagnostico(col, c);
                    RegistroFotografico(col, datos.Fotos);
                });
                pagina.Footer().PaddingTop(5).Row(r =>
                {
                    r.RelativeItem().Text($"Generado el {datos.GeneradoEn.ToString("dd/MM/yyyy HH:mm", Inv)} (hora de Lima) con los datos registrados por el técnico.")
                        .FontSize(7.5f).FontColor(Gris);
                    r.ConstantItem(70).AlignRight().Text(t =>
                    {
                        t.DefaultTextStyle(x => x.FontSize(7.5f).FontColor(Gris));
                        t.Span("Pág. ");
                        t.CurrentPageNumber();
                        t.Span(" / ");
                        t.TotalPages();
                    });
                });
            });
        }).WithSettings(new DocumentSettings { ImageRasterDpi = 150, ImageCompressionQuality = ImageCompressionQuality.Medium }).GeneratePdf();
    }

    private static void Encabezado(IContainer contenedor, DatosInformeMovilDto d) =>
        contenedor.BorderBottom(1.2f).BorderColor(Rojo).PaddingBottom(5).Row(r =>
        {
            r.RelativeItem().Column(c =>
            {
                c.Item().Text("DETALLE DEL TRABAJO REALIZADO").FontSize(13).Bold().FontColor(Azul);
                c.Item().Text($"{Texto(d.Empresa)} · {Texto(d.Marca)} {d.Modelo} · Serie {Texto(d.NumSerie)}").FontSize(8).FontColor(Gris);
            });
            r.ConstantItem(150).Column(c =>
            {
                c.Item().AlignRight().Text($"Informe N° {Texto(d.NumeroInforme)}").Bold();
                c.Item().AlignRight().Text($"{d.TipoOrden} {d.NumeroOs}").FontSize(8).FontColor(Gris);
            });
        });

    private static void Titulo(ColumnDescriptor col, string texto) =>
        col.Item().Background(Fondo).BorderLeft(3).BorderColor(Azul).PaddingHorizontal(6).PaddingVertical(3).Text(texto).FontSize(10.5f).Bold().FontColor(Azul);

    private static void Vacio(ColumnDescriptor col, string texto) => col.Item().Text(texto).FontColor(Gris);

    private static void Servicio(ColumnDescriptor col, CabeceraInformeMovilDto c) =>
        col.Item().Column(s =>
        {
            s.Spacing(3);
            Titulo(s, "Trabajos realizados");
            var hechos = c.Detalle.Checklist.Where(p => p.Marcado).OrderBy(p => p.Orden).ToList();
            foreach (var paso in hechos) s.Item().PaddingLeft(8).Text($"• {paso.Titulo}");
            if (hechos.Count == 0) Vacio(s, "Sin trabajos marcados en la lista del servicio.");

            var d = c.Detalle;
            var tipo = c.Opciones.TiposEquipo.FirstOrDefault(o => o.Codigo == d.TipoEquipo)?.Nombre;
            var datos = new List<string>();
            if (tipo is not null) datos.Add($"Tipo de equipo: {tipo}");
            if (d.AnillosFijacion is { } anillos) datos.Add($"Anillos de fijación: {(anillos ? "Sí" : "No")}");
            if (d.Celdas.Count > 0) datos.Add($"Celdas (mV): {string.Join(" · ", d.Celdas.Select(x => Num(x)))}");
            if (d.SumatoriaHasta is not null) datos.Add($"Pruebas por sumatoria hasta: {Num(d.SumatoriaHasta)}");
            if (d.ComparacionHasta is not null) datos.Add($"Pruebas por comparación hasta: {Num(d.ComparacionHasta)}");
            foreach (var linea in datos) s.Item().Text(linea);
        });

    private static void Ensayos(ColumnDescriptor col, CabeceraInformeMovilDto c) =>
        col.Item().Column(s =>
        {
            s.Spacing(4);
            Titulo(s, "Ensayos y calibración");
            var p = c.PruebasGenerales;
            if (p.Pesaje.Count == 0 && p.Excentricidad.Count == 0) Vacio(s, "Sin lecturas registradas.");
            if (p.Pesaje.Count > 0) TablaLecturas(s, "Ensayo de pesaje", "N°", p.Pesaje, null);
            foreach (var grupo in p.Excentricidad)
                TablaLecturas(s, $"Ensayo de excentricidad · carga {Num(grupo.Carga)}", "Posición", grupo.Lecturas, grupo.Carga);
            if (!string.IsNullOrWhiteSpace(c.ComentarioPruebas)) s.Item().Text($"Comentario: {c.ComentarioPruebas.Trim()}");
        });

    private static void TablaLecturas(ColumnDescriptor s, string titulo, string primera, IReadOnlyList<LecturaGeneralMovilDto> lecturas, decimal? cargaDelGrupo)
    {
        s.Item().PaddingTop(2).Text(titulo).Bold();
        s.Item().Table(t =>
        {
            t.ColumnsDefinition(cd => { cd.ConstantColumn(52); for (var i = 0; i < 5; i++) cd.RelativeColumn(); });
            t.Header(h =>
            {
                foreach (var rotulo in new[] { primera, "Carga", "Indicación", "Error", "EMP", "Resultado" })
                    h.Cell().Element(CabeceraCelda).Text(rotulo).Bold().FontSize(8);
            });
            foreach (var l in lecturas.OrderBy(x => x.Orden))
            {
                t.Cell().Element(Celda).Text(l.Orden.ToString(Inv));
                t.Cell().Element(Celda).Text(Num(l.Carga ?? cargaDelGrupo));
                t.Cell().Element(Celda).Text(Num(l.Indicacion));
                t.Cell().Element(Celda).Text(Num(l.Error));
                t.Cell().Element(Celda).Text(l.Emp is null ? "—" : $"±{Num(l.Emp)}");
                t.Cell().Element(Celda).Text(Resultado(l.Resultado)).FontColor(l.Resultado == "no_conforme" ? Rojo : Tinta);
            }
        });
    }

    private static IContainer CabeceraCelda(IContainer c) => c.Background(Fondo).BorderBottom(1).BorderColor(Borde).Padding(3);
    private static IContainer Celda(IContainer c) => c.BorderBottom(0.5f).BorderColor(Borde).Padding(3);

    private static void Fallas(ColumnDescriptor col, CabeceraInformeMovilDto c, IReadOnlyDictionary<long, byte[]> fotos) =>
        col.Item().Column(s =>
        {
            s.Spacing(5);
            Titulo(s, "Fallas y observaciones");
            if (c.Fallas.Count == 0) Vacio(s, "Sin fallas ni observaciones.");
            foreach (var f in c.Fallas)
                s.Item().Border(0.8f).BorderColor(Borde).Padding(6).Column(x =>
                {
                    x.Spacing(3);
                    var componente = string.IsNullOrWhiteSpace(f.ComponenteNombre) ? "" : $" · {f.ComponenteNombre}";
                    x.Item().Text($"{f.ClasificacionNombre ?? f.Clasificacion}{componente} — Severidad {GeneradorPreInformePdf.Severidad(f.Severidad)}").Bold();
                    if (!string.IsNullOrWhiteSpace(f.Descripcion)) x.Item().Text(f.Descripcion.Trim());
                    if (f.Pruebas.Count > 0)
                        x.Item().Table(t =>
                        {
                            t.ColumnsDefinition(cd => { cd.RelativeColumn(1.6f); for (var i = 0; i < 5; i++) cd.RelativeColumn(); });
                            t.Header(h =>
                            {
                                foreach (var rotulo in new[] { "Prueba", "Carga", "Indicación", "Error", "EMP", "Resultado" })
                                    h.Cell().Element(CabeceraCelda).Text(rotulo).Bold().FontSize(8);
                            });
                            foreach (var p in f.Pruebas)
                            {
                                var nombre = p.Tipo == "excentricidad" ? "Excentricidad" : p.Tipo == "pesaje" ? "Pesaje" : Texto(p.Tipo);
                                t.Cell().Element(Celda).Text(p.Posicion is null ? nombre : $"{nombre} · pos. {p.Posicion}");
                                t.Cell().Element(Celda).Text(Num(p.Carga));
                                t.Cell().Element(Celda).Text(Num(p.Indicacion));
                                t.Cell().Element(Celda).Text(Num(p.Error));
                                t.Cell().Element(Celda).Text(p.Emp is null ? "—" : $"±{Num(p.Emp)}");
                                t.Cell().Element(Celda).Text(Resultado(p.Resultado)).FontColor(p.Resultado == "no_conforme" ? Rojo : Tinta);
                            }
                        });
                    var imagenes = f.Fotos.Where(fotos.ContainsKey).Select(id => new FotoInformeClientePdf("", null, fotos[id])).ToList();
                    if (imagenes.Count > 0) Cuadricula(x, imagenes, 120);
                });
        });

    private static void Recomendaciones(ColumnDescriptor col, CabeceraInformeMovilDto c) =>
        col.Item().Column(s =>
        {
            s.Spacing(3);
            Titulo(s, "Recomendaciones");
            if (c.Recomendaciones.Count == 0) Vacio(s, "Sin recomendaciones.");
            foreach (var r in c.Recomendaciones)
                s.Item().PaddingLeft(8).Text(
                    $"• {r.Titulo} — Prioridad {Prioridad(r.Prioridad)}" +
                    $"{(string.IsNullOrWhiteSpace(r.Plazo) ? "" : $" · Plazo: {r.Plazo}")}" +
                    $"{(string.IsNullOrWhiteSpace(r.Descripcion) ? "" : $". {r.Descripcion.Trim()}")}");
        });

    private static void Diagnostico(ColumnDescriptor col, CabeceraInformeMovilDto c) =>
        col.Item().ShowEntire().Column(s =>
        {
            s.Spacing(3);
            Titulo(s, "Diagnóstico final");
            var d = c.Diagnostico;
            if (d.SeveridadGeneral is null && d.EstadoEquipo is null) { Vacio(s, "Sin diagnóstico registrado."); return; }
            s.Item().Text($"Estado del equipo: {GeneradorPreInformePdf.EstadoEquipo(d.EstadoEquipo)}").Bold();
            s.Item().Text($"Severidad general: {GeneradorPreInformePdf.Severidad(d.SeveridadGeneral)}");
            if (!string.IsNullOrWhiteSpace(d.Texto)) s.Item().PaddingTop(3).Text(d.Texto.Trim());
        });

    private static void RegistroFotografico(ColumnDescriptor col, IReadOnlyList<FotoInformeClientePdf> fotos) =>
        col.Item().Column(s =>
        {
            s.Spacing(6);
            Titulo(s, "Registro fotográfico");
            if (fotos.Count == 0) Vacio(s, "Sin fotos.");
            else Cuadricula(s, fotos, 135);
        });

    /// <summary>Fotos de tres en tres; una fila nunca se parte entre dos páginas.</summary>
    private static void Cuadricula(ColumnDescriptor col, IReadOnlyList<FotoInformeClientePdf> fotos, float alto)
    {
        foreach (var fila in fotos.Chunk(3))
            col.Item().ShowEntire().Row(r =>
            {
                r.Spacing(6);
                foreach (var f in fila)
                    r.RelativeItem().Border(0.8f).BorderColor(Borde).Padding(4).Column(x =>
                    {
                        x.Spacing(2);
                        x.Item().Height(alto).AlignCenter().AlignMiddle().Image(f.Imagen).FitArea();
                        if (f.Titulo.Length > 0) x.Item().Text(f.Titulo).FontSize(8).Bold();
                        if (!string.IsNullOrWhiteSpace(f.Comentario)) x.Item().Text(f.Comentario.Trim()).FontSize(7.5f);
                    });
                for (var k = fila.Length; k < 3; k++) r.RelativeItem();
            });
    }
}
