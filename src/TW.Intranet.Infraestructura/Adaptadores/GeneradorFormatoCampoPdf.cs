using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// App Mobile · Servicio Programado — PDF A4 "CABECERA DEL INFORME · FORMATO DE CAMPO" (QuestPDF). Primera página: la hoja según el trabajo (HojaCabeceraPdf) con los datos
/// ya conocidos. Después, EN BLANCO para llenar a mano si se imprime:
///   - Variables ambientales: temperatura y humedad (inicial / final), procedencia, fecha y hora.
///   - Ensayos y calibración: patrón, pesaje (linealidad, 10 filas) y excentricidad (forma del plato, carga, centro y esquinas 2 a 5).
/// Observaciones y firmas van en la hoja.
/// Documento NO oficial: los valores escritos a mano se registran luego en la app.
/// </summary>
public class GeneradorFormatoCampoPdf : IGeneradorFormatoCampoPdf
{
    private const string Primario = "#0057B8";
    private const string Titulo   = "#0F172A";
    private const string Gris     = "#64748B";
    private const string Borde    = "#CBD5E1";
    private const string Fondo    = "#EFF4FF";

    /// <summary>Filas de pesaje en blanco (la app acepta hasta 12).</summary>
    public const int FilasPesaje = 10;

    /// <summary>Posiciones de excentricidad en blanco: 1 centro y 2 a 5 esquinas (plato triangular usa 4).</summary>
    public static readonly string[] PosicionesExcentricidad = ["Centro", "Esquina 2", "Esquina 3", "Esquina 4", "Esquina 5"];


    public byte[] Generar(DatosPreInformePdf datos)
    {
        var d = datos.Cabecera.Datos;

        return Document.Create(container =>
        {
            container.Page(page =>
            {
                page.Size(PageSizes.A4);
                page.Margin(22);
                page.DefaultTextStyle(t => t.FontSize(9.5f).FontColor(Titulo));

                page.Header().Element(e => HojaCabeceraPdf.Encabezado(e, d, "PARA LLENAR A MANO"));

                page.Content().Column(col =>
                {
                    col.Spacing(10);

                    // Página 1: la hoja con el diseño según el trabajo; lo que se registra en planta sale vacío
                    col.Item().Element(e => HojaCabeceraPdf.Componer(e, datos.Cabecera, enBlanco: true));
                    col.Item().PageBreak();

                    // ── Variables ambientales (en blanco) ──
                    col.Item().ShowEntire().Column(s =>
                    {
                        s.Spacing(4);
                        Encabezado(s, "Variables ambientales", "Mide al inicio y al final del trabajo en el equipo.");
                        s.Item().Table(t =>
                        {
                            t.ColumnsDefinition(cd => { cd.RelativeColumn(3); cd.RelativeColumn(2); cd.RelativeColumn(2); cd.RelativeColumn(2); cd.RelativeColumn(2); });
                            foreach (var h in new[] { "Variable", "Inicial", "Hora", "Final", "Hora" }) CabeceraCelda(t, h);
                            foreach (var v in new[] { "Temperatura (°C)", "Humedad relativa (%HR)" })
                            {
                                CeldaTexto(t, v);
                                for (var i = 0; i < 4; i++) CeldaVacia(t);
                            }
                        });
                        s.Item().PaddingTop(4).Row(r =>
                        {
                            r.Spacing(14);
                            r.RelativeItem(2).Element(e => CampoLinea(e, "Procedencia del equipo (N.I = no indicado)"));
                            r.RelativeItem().Element(e => CampoLinea(e, "Fecha"));
                        });
                    });

                    // ── Ensayos y calibración (en blanco) ──
                    col.Item().Column(s =>
                    {
                        s.Spacing(4);
                        Encabezado(s, "Ensayos y calibración", "Error E = Indicación I − Carga L. Marca el resultado según el EMP.");
                        s.Item().Row(r =>
                        {
                            r.Spacing(14);
                            r.RelativeItem(2).Element(e => CampoLinea(e, "Patrón / juego de pesas usado"));
                            r.RelativeItem().Element(e => CampoLinea(e, "Certificado del patrón"));
                        });

                        s.Item().PaddingTop(4).Text("Pesaje (linealidad)").Bold().FontSize(9.5f);
                        s.Item().Table(t =>
                        {
                            t.ColumnsDefinition(cd => { cd.ConstantColumn(28); cd.RelativeColumn(); cd.RelativeColumn(); cd.RelativeColumn(); cd.RelativeColumn(); cd.ConstantColumn(120); });
                            foreach (var h in new[] { "N°", "Carga L", "Indicación I", "Error E", "EMP (±)", "Resultado" }) CabeceraCelda(t, h);
                            for (var i = 1; i <= FilasPesaje; i++)
                            {
                                CeldaTexto(t, i.ToString());
                                for (var k = 0; k < 4; k++) CeldaVacia(t);
                                CeldaResultado(t);
                            }
                        });
                    });

                    col.Item().ShowEntire().Column(s =>
                    {
                        s.Spacing(4);
                        s.Item().Row(r =>
                        {
                            r.RelativeItem().Text("Excentricidad").Bold().FontSize(9.5f);
                            r.AutoItem().Row(f =>
                            {
                                f.Spacing(5);
                                f.AutoItem().Text("Forma del plato:").FontSize(8.5f).FontColor(Gris);
                                foreach (var forma in new[] { "Rectangular", "Circular", "Triangular" })
                                {
                                    f.AutoItem().PaddingTop(1).Width(9).Height(9).Border(1).BorderColor(Titulo);
                                    f.AutoItem().Text(forma).FontSize(8.5f);
                                }
                            });
                        });
                        s.Item().Element(e => CampoLinea(e, "Carga de excentricidad (L)"));
                        s.Item().Table(t =>
                        {
                            t.ColumnsDefinition(cd => { cd.RelativeColumn(); cd.RelativeColumn(); cd.RelativeColumn(); cd.RelativeColumn(); cd.ConstantColumn(120); });
                            foreach (var h in new[] { "Posición", "Indicación I", "Error E", "EMP (±)", "Resultado" }) CabeceraCelda(t, h);
                            foreach (var p in PosicionesExcentricidad)
                            {
                                CeldaTexto(t, p);
                                for (var k = 0; k < 3; k++) CeldaVacia(t);
                                CeldaResultado(t);
                            }
                        });
                        s.Item().Text("Plato triangular: deja en blanco la Esquina 5.").FontSize(8).FontColor(Gris);
                    });

                });

                page.Footer().Row(r =>
                {
                    r.RelativeItem().Text($"Formato de campo generado el {datos.GeneradoEn:dd/MM/yyyy HH:mm} (hora de Lima) por la app de campo de Total Weight. Los valores escritos a mano se registran luego en la app; no reemplaza al informe técnico oficial.")
                        .FontSize(7.5f).FontColor(Gris);
                    r.ConstantItem(60).AlignRight().Text(t =>
                    {
                        t.DefaultTextStyle(x => x.FontSize(7.5f).FontColor(Gris));
                        t.Span("Pág. ");
                        t.CurrentPageNumber();
                        t.Span(" / ");
                        t.TotalPages();
                    });
                });
            });
        }).GeneratePdf();
    }

    private static void Encabezado(ColumnDescriptor s, string titulo, string ayuda)
    {
        s.Item().Row(r =>
        {
            r.AutoItem().Text(titulo).Bold().FontSize(11).FontColor(Primario);
            r.RelativeItem().PaddingLeft(8).PaddingTop(2).Text(ayuda).FontSize(8).FontColor(Gris);
        });
    }

    private static void CampoLinea(IContainer contenedor, string etiqueta) =>
        contenedor.Column(c =>
        {
            c.Item().Height(16).BorderBottom(0.6f).BorderColor(Gris);
            c.Item().Text(etiqueta).FontSize(7.5f).FontColor(Gris);
        });

    private static void CabeceraCelda(TableDescriptor t, string texto) =>
        t.Cell().Background(Fondo).Border(0.6f).BorderColor(Borde).Padding(3).Text(texto).Bold().FontSize(8);

    private static void CeldaTexto(TableDescriptor t, string texto) =>
        t.Cell().Border(0.6f).BorderColor(Borde).Height(20).PaddingHorizontal(4).AlignMiddle().Text(texto).FontSize(8.5f);

    private static void CeldaVacia(TableDescriptor t) =>
        t.Cell().Border(0.6f).BorderColor(Borde).Height(20);

    /// <summary>Casillas "Conforme" / "Fuera de EMP" para marcar a mano.</summary>
    private static void CeldaResultado(TableDescriptor t) =>
        t.Cell().Border(0.6f).BorderColor(Borde).Height(20).PaddingHorizontal(4).AlignMiddle().Row(r =>
        {
            r.Spacing(4);
            r.AutoItem().Width(8).Height(8).Border(0.8f).BorderColor(Titulo);
            r.AutoItem().Text("Conforme").FontSize(7.5f);
            r.AutoItem().Width(8).Height(8).Border(0.8f).BorderColor(Titulo);
            r.AutoItem().Text("Fuera EMP").FontSize(7.5f);
        });
}
