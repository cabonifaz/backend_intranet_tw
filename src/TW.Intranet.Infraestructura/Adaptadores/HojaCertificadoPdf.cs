using System.Globalization;
using System.Text;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// La hoja de una OM (metrología): el certificado, en lugar del informe de la OS. La llama <see cref="HojaCabeceraPdf.Pagina"/>, así que sale por los mismos sitios
/// (pre-informe, formato para llenar a mano, Jefatura y firma del cliente). Es el mismo diseño que `hojaCertificadoHtml.ts` de la app.
/// Con enBlanco = true lo que se registra durante la calibración sale vacío.
/// </summary>
public static class HojaCertificadoPdf
{
    private const string Azul = "#1E4E9B";
    private const string Rojo = "#C62828";
    private const string Tinta = "#111827";
    private const string Verde = "#15803D";

    private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

    /// <summary>Casillas de la hoja: los tipos del catálogo TIPO_CERTIFICADO_MET, en su orden.</summary>
    private static readonly string[] Tipos = ["Metrológico", "Calibración", "Temperatura", "Masa", "Volumen"];

    public static string Titulo(DatosInformeMovilDto d)
    {
        var tipo = d.Certificado?.Tipo?.Trim().ToUpperInvariant();
        if (string.IsNullOrEmpty(tipo) || tipo.Contains("CALIBRACIÓN CON PESAS")) return "CERTIFICADO DE CALIBRACIÓN";
        return tipo.StartsWith("CERTIFICADO") || tipo.StartsWith("CONSTANCIA") ? tipo : "CERTIFICADO DE " + tipo;
    }

    /// <summary>Casilla que se marca: uno de los cinco tipos, "Otro" para lo escrito a mano o los tipos antiguos; null si todavía no se sabe.</summary>
    public static string? CasillaTipo(string? tipo)
    {
        var t = tipo?.Trim();
        if (string.IsNullOrEmpty(t)) return null;
        foreach (var casilla in Tipos)
        {
            var nombre = casilla == "Metrológico" ? "Certificado metrológico" : "Certificado de " + casilla;
            if (string.Equals(t, nombre, StringComparison.OrdinalIgnoreCase)) return casilla;
        }
        return "Otro";
    }

    private static IEnumerable<LecturaGeneralMovilDto> Lecturas(CabeceraInformeMovilDto c) =>
        c.PruebasGenerales.Pesaje.Concat(c.PruebasGenerales.Excentricidad.SelectMany(g => g.Lecturas));

    /// <summary>El sello: null mientras los ensayos no estén finalizados (no se afirma nada todavía).</summary>
    public static bool? Conforme(CabeceraInformeMovilDto c)
    {
        var lecturas = Lecturas(c).ToList();
        if (!c.PruebasGenerales.Finalizado || lecturas.Count == 0) return null;
        if (c.PruebasGenerales.ErrorCritico is not null || lecturas.Any(l => l.Resultado == "no_conforme")) return false;
        return lecturas.All(l => l.Resultado == "conforme") ? true : null;
    }

    private static string Num(decimal? n) => n is null ? "" : n.Value.ToString("0.####", Inv);
    private static string ConSigno(decimal? n) => n is > 0 ? "+" + Num(n) : Num(n);
    private static string Unir(params string?[] partes) => string.Join(" / ", partes.Where(p => !string.IsNullOrWhiteSpace(p)).Select(p => p!.Trim()));
    private static string FechaCorta(string? f) => DateTime.TryParse(f, Inv, DateTimeStyles.None, out var x) ? x.ToString("dd/MM/yyyy", Inv) : f ?? "";

    public static void Pagina(IDocumentContainer documento, CabeceraInformeMovilDto c, string marca, bool enBlanco) =>
        documento.Page(pagina =>
        {
            pagina.Size(PageSizes.A4);
            pagina.Margin(20);
            pagina.DefaultTextStyle(t => t.FontSize(8.5f).FontColor(Tinta));
            pagina.Header().Element(e => Encabezado(e, c.Datos, marca));
            pagina.Content().ScaleToFit().Element(e => Componer(e, c, enBlanco));
            pagina.Footer().PaddingTop(3).AlignRight().Text("METROLOGÍA").FontSize(9).Bold().FontColor(Rojo);
        });

    private static void Encabezado(IContainer contenedor, DatosInformeMovilDto d, string marca) =>
        contenedor.PaddingBottom(5).Column(col =>
        {
            col.Item().Row(r =>
            {
                r.ConstantItem(150).AlignMiddle().Image(HojaCabeceraPdf.Logo).FitWidth();
                r.RelativeItem().PaddingLeft(10).Column(x =>
                {
                    x.Spacing(1.5f);
                    foreach (var linea in new[] { HojaCabeceraPdf.EmpresaDireccion, HojaCabeceraPdf.EmpresaTelefonos, $"{HojaCabeceraPdf.EmpresaWeb}      {HojaCabeceraPdf.EmpresaCorreo}" })
                        x.Item().AlignRight().Text(linea).FontSize(7.3f).FontColor(Azul);
                });
            });
            col.Item().PaddingHorizontal(4).Row(r =>
            {
                r.RelativeItem().AlignBottom().Column(x =>
                {
                    x.Item().Text(Titulo(d)).FontSize(16).Bold().FontColor(Azul);
                    x.Item().Text("LABORATORIO DE METROLOGÍA").FontSize(7).LetterSpacing(0.3f).FontColor(Azul);
                });
                r.ConstantItem(175).AlignBottom().Column(x =>
                {
                    x.Item().AlignRight().Text(marca).FontSize(7).Bold().FontColor(Rojo);
                    var numero = d.Certificado?.Numero;
                    x.Item().AlignRight().Text(t =>
                    {
                        t.Span("N° ").FontSize(9).FontColor(Azul);
                        if (string.IsNullOrWhiteSpace(numero)) t.Span("pendiente de correlativo").FontSize(9).FontColor(Rojo);
                        else t.Span(numero).FontSize(12.5f).Bold().FontColor(Rojo);
                    });
                });
            });
        });

    private static void Componer(IContainer contenedor, CabeceraInformeMovilDto c, bool enBlanco)
    {
        var d = c.Datos;
        contenedor.Border(1.2f).BorderColor(Rojo).CornerRadius(5).Padding(7).Column(col =>
        {
            col.Spacing(5);
            col.Item().Element(e => Cliente(e, d));
            col.Item().Row(r =>
            {
                var tipo = CasillaTipo(d.Certificado?.Tipo);
                r.AutoItem().AlignMiddle().Text("TIPO DE CERTIFICADO:").FontSize(8).Bold().FontColor(Azul);
                foreach (var casilla in Tipos)
                    r.RelativeItem().AlignRight().Element(e => Casilla(e, casilla, tipo == casilla));
                r.RelativeItem().AlignRight().Element(e => Casilla(e, "Otro", tipo == "Otro"));
            });

            col.Item().Element(e => Seccion(e, "DATOS DEL EQUIPO"));
            col.Item().Row(r =>
            {
                var marcada = HojaCabeceraPdf.CasillaEquipo(c.Detalle.TipoEquipo);
                foreach (var tipo in new[] { "Laboratorio", "Sobremesa", "Unicelda", "Plataforma", "Camiones", "Otros" })
                    r.RelativeItem().AlignLeft().Element(e => Casilla(e, tipo, marcada == tipo));
            });
            col.Item().Row(r =>
            {
                r.Spacing(8);
                r.RelativeItem(5).Column(x => { Dato(x, "Marca", d.Marca, 40); Dato(x, "Modelo", d.Modelo, 40); });
                r.RelativeItem(5).Column(x => { Dato(x, "Serie", d.NumSerie, 38); Dato(x, "Código", Unir(d.CodigoCliente, d.CodigoTw), 38); });
                r.RelativeItem(4).Column(x =>
                {
                    Dato(x, "Max", d.CapacidadMax, 28);
                    x.Item().Row(f =>
                    {
                        foreach (var (rotulo, valor) in new[] { ("d", d.D), ("e", d.E) })
                            f.RelativeItem().Element(Celda).MinHeight(12).Row(g =>
                            {
                                g.ConstantItem(12).Text(rotulo).FontColor(Azul);
                                g.RelativeItem().Text(valor ?? "");
                            });
                    });
                });
            });
            col.Item().Column(x => Dato(x, "Ubic.", d.Ubicacion, 40));

            col.Item().Element(e => Seccion(e, "CONDICIONES DE LA CALIBRACIÓN"));
            col.Item().Row(r =>
            {
                r.Spacing(8);
                var cert = enBlanco ? null : d.Certificado;
                r.RelativeItem().Column(x =>
                {
                    Dato(x, "Fecha", FechaCorta(d.Fecha), 82);
                    Dato(x, "Hora inicial", enBlanco ? "" : d.HoraInicio, 82);
                    Dato(x, "Hora final", enBlanco ? "" : d.HoraFin, 82);
                });
                r.RelativeItem().Column(x =>
                {
                    Dato(x, "Temperatura", cert?.Temperatura is { } t ? $"{Num(t)} °C" : "", 82);
                    Dato(x, "Humedad relativa", cert?.Humedad is { } h ? $"{Num(h)} %" : "", 82);
                    Dato(x, "Patrón", cert?.Patron, 82);
                    Dato(x, "Método", cert?.Metodo, 82);
                });
            });

            col.Item().Element(e => Seccion(e, "ENSAYO DE PESAJE"));
            var pesaje = enBlanco ? [] : c.PruebasGenerales.Pesaje;
            col.Item().Row(r =>
            {
                r.Spacing(8);
                r.RelativeItem().Table(t =>
                {
                    Columnas(t, ["Carga", "Indicación", "Error", "EMP", "Resultado"]);
                    foreach (var l in pesaje)
                    {
                        Valor(t, Num(l.Carga)); Valor(t, Num(l.Indicacion)); Valor(t, ConSigno(l.Error)); Valor(t, l.Emp is null ? "" : "± " + Num(l.Emp));
                        Resultado(t, l.Resultado);
                    }
                    for (var i = pesaje.Count; i < 6; i++)
                        for (var j = 0; j < 5; j++) Valor(t, "");
                });
                r.RelativeItem().Border(0.8f).BorderColor(Azul).CornerRadius(3).Padding(3).Element(e => Grafica(e, pesaje));
            });

            var grupos = enBlanco ? [] : c.PruebasGenerales.Excentricidad;
            for (var n = 0; n < Math.Max(1, grupos.Count); n++)
            {
                var grupo = n < grupos.Count ? grupos[n] : null;
                col.Item().ShowEntire().Column(x =>
                {
                    x.Spacing(5);
                    x.Item().Element(e => Seccion(e, "ENSAYO DE EXCENTRICIDAD" + (grupo?.Carga is { } carga ? $"  ·  Carga: {Num(carga)}" : "")));
                    x.Item().Row(r =>
                    {
                        r.Spacing(8);
                        r.RelativeItem().Table(t =>
                        {
                            Columnas(t, ["Posición", "Indicación", "Error", "Resultado"]);
                            for (var i = 1; i <= 5; i++)
                            {
                                var l = grupo?.Lecturas.FirstOrDefault(q => q.Orden == i);
                                Valor(t, i.ToString(Inv)); Valor(t, Num(l?.Indicacion)); Valor(t, ConSigno(l?.Error));
                                Resultado(t, l?.Resultado);
                            }
                        });
                        r.RelativeItem().Border(0.8f).BorderColor(Azul).CornerRadius(3).Background("#F7FAFE").PaddingVertical(5).PaddingHorizontal(12).Element(e => Plato(e, grupo));
                    });
                });
            }

            if (!enBlanco && Conforme(c) is { } conforme)
                col.Item().ShowEntire().Element(e => Sello(e, c, conforme));

            col.Item().ShowEntire().Column(x =>
            {
                x.Item().PaddingBottom(2).Text("OBSERVACIONES Y/O RECOMENDACIONES").FontSize(8).Bold().FontColor(Azul);
                List<string> textos = enBlanco
                    ? []
                    : [
                        .. c.Fallas.Select(f => $"{f.ClasificacionNombre ?? f.Clasificacion}: {f.Descripcion}"),
                        .. c.Recomendaciones.Select(q => string.IsNullOrWhiteSpace(q.Descripcion) ? q.Titulo : $"{q.Titulo} — {q.Descripcion}"),
                        .. string.IsNullOrWhiteSpace(c.ComentarioPruebas) ? Array.Empty<string>() : [c.ComentarioPruebas!],
                    ];
                x.Item().Border(0.8f).BorderColor(Azul).Column(f =>
                {
                    for (var i = 0; i < Math.Max(3, textos.Count); i++)
                        f.Item().BorderBottom(0.4f).BorderColor(Azul).MinHeight(13).PaddingHorizontal(4).PaddingVertical(1).Text(i < textos.Count ? textos[i] : "").FontSize(8);
                });
            });

            col.Item().ShowEntire().Element(e => Firmas(e, d));
        });
    }

    // ── Piezas ────────────────────────────────────────────────────────────────────────────

    private static IContainer Celda(IContainer c) => c.Border(0.6f).BorderColor(Azul).PaddingHorizontal(4).PaddingVertical(1.5f);

    private static void Seccion(IContainer c, string texto) =>
        c.Background(Azul).CornerRadius(3).PaddingVertical(2.5f).PaddingHorizontal(7).Text(texto).FontSize(8).Bold().FontColor(Colors.White);

    private static void Casilla(IContainer c, string texto, bool marcada) =>
        c.Row(r =>
        {
            r.AutoItem().AlignMiddle().Text(texto).FontSize(7.8f).Bold().FontColor(Azul);
            var caja = r.AutoItem().PaddingLeft(4).AlignMiddle().Width(20).Height(11);
            if (marcada) caja.Background(Azul).CornerRadius(2.5f).AlignCenter().AlignMiddle().Text("X").FontSize(8).Bold().FontColor(Colors.White);
            else caja.Border(0.8f).BorderColor(Azul).CornerRadius(2.5f);
        });

    private static void Dato(ColumnDescriptor col, string rotulo, string? valor, float ancho) =>
        col.Item().Element(Celda).MinHeight(12).Row(r =>
        {
            r.ConstantItem(ancho).Text(rotulo).FontColor(Azul);
            r.RelativeItem().Text(valor ?? "");
        });

    private static void Cliente(IContainer contenedor, DatosInformeMovilDto d) =>
        contenedor.Border(0.8f).BorderColor(Azul).CornerRadius(3).Padding(5).Row(r =>
        {
            r.Spacing(8);
            r.RelativeItem().Column(c =>
            {
                c.Spacing(2.5f);
                foreach (var (rotulo, valor) in new[]
                {
                    ("Empresa :", Unir(d.Empresa, string.IsNullOrWhiteSpace(d.Ruc) ? null : $"RUC {d.Ruc}")),
                    ("Dirección :", d.Direccion ?? ""),
                    ("Contacto :", Unir(d.Contacto, d.ContactoTelefono, d.ContactoCorreo)),
                })
                    c.Item().Row(f =>
                    {
                        f.ConstantItem(52).Text(rotulo).Bold().FontColor(Azul);
                        f.RelativeItem().Text(valor);
                    });
            });
            r.ConstantItem(115).Column(c =>
            {
                c.Spacing(2.5f);
                foreach (var (rotulo, valor) in new[] { ("RQ", d.NumeroRq ?? ""), ("OM", d.NumeroOs) })
                    c.Item().Row(f =>
                    {
                        f.ConstantItem(22).Text(rotulo).Bold().FontColor(Azul);
                        f.RelativeItem().Text(valor);
                    });
            });
        });

    private static void Columnas(TableDescriptor t, string[] titulos)
    {
        t.ColumnsDefinition(cd =>
        {
            for (var i = 0; i < titulos.Length - 1; i++) cd.RelativeColumn();
            cd.RelativeColumn(1.35f);
        });
        t.Header(h =>
        {
            foreach (var titulo in titulos)
                h.Cell().Border(0.6f).BorderColor(Azul).Background("#EAF1FC").Padding(2).AlignCenter().Text(titulo).FontSize(7.5f).Bold().FontColor(Azul);
        });
    }

    private static void Valor(TableDescriptor t, string texto) =>
        t.Cell().Element(Celda).MinHeight(13.5f).AlignCenter().AlignMiddle().Text(texto).FontSize(8);

    private static void Resultado(TableDescriptor t, string? resultado)
    {
        var celda = t.Cell().Element(Celda).MinHeight(13.5f).AlignCenter().AlignMiddle();
        if (resultado == "conforme") celda.Text("Conforme").FontSize(7.8f).Bold().FontColor(Verde);
        else if (resultado == "no_conforme") celda.Text("No conforme").FontSize(7.8f).Bold().FontColor(Rojo);
        else celda.Text("");
    }

    /// <summary>Error de cada carga contra la banda verde del error máximo permitido (± EMP).</summary>
    private static void Grafica(IContainer contenedor, IReadOnlyList<LecturaGeneralMovilDto> pesaje)
    {
        var puntos = pesaje.Where(l => l.Carga is not null && l.Error is not null).OrderBy(l => l.Carga).ToList();
        if (puntos.Count < 2 || puntos[^1].Carga == puntos[0].Carga)
        {
            contenedor.MinHeight(105).AlignCenter().AlignMiddle().Text("Gráfica de errores: se dibuja con dos o más cargas registradas").FontSize(7).FontColor("#94A3B8");
            return;
        }

        contenedor.Column(col =>
        {
            col.Item().Text("Error por carga  (banda verde: error máximo permitido)").FontSize(6.8f).FontColor(Azul);
            var tope = puntos.Max(l => Math.Max(Math.Abs(l.Error!.Value), Math.Abs(l.Emp ?? 0)));
            if (tope == 0) tope = 1;
            col.Item().Row(r =>
            {
                r.ConstantItem(30).Height(92).Column(e =>
                {
                    e.Item().Height(46).AlignRight().PaddingRight(3).Text(ConSigno(tope)).FontSize(6.5f).FontColor(Azul);
                    e.Item().Height(46).AlignRight().AlignBottom().PaddingRight(3).Text(Num(-tope)).FontSize(6.5f).FontColor(Azul);
                });
                r.RelativeItem().Height(92).Svg(tam => SvgGrafica(puntos, tope, tam.Width, tam.Height));
            });
            col.Item().PaddingLeft(30).Row(r =>
            {
                r.RelativeItem().Text(Num(puntos[0].Carga)).FontSize(6.5f).FontColor(Azul);
                r.RelativeItem().AlignCenter().Text("Carga").FontSize(6.5f).FontColor(Azul);
                r.RelativeItem().AlignRight().Text(Num(puntos[^1].Carga)).FontSize(6.5f).FontColor(Azul);
            });
        });
    }

    private static string SvgGrafica(IReadOnlyList<LecturaGeneralMovilDto> puntos, decimal tope, float ancho, float alto)
    {
        double min = (double)puntos[0].Carga!.Value, max = (double)puntos[^1].Carga!.Value, m = 4;
        string X(LecturaGeneralMovilDto l) => (m + ((double)l.Carga!.Value - min) / (max - min) * (ancho - 2 * m)).ToString("0.#", Inv);
        string Y(decimal v) => (m + (double)((tope - v) / (2 * tope)) * (alto - 2 * m)).ToString("0.#", Inv);

        var s = new StringBuilder();
        s.Append($"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 {ancho.ToString("0.#", Inv)} {alto.ToString("0.#", Inv)}'>");
        var conEmp = puntos.Where(l => l.Emp is not null).ToList();
        if (conEmp.Count >= 2)
        {
            var banda = conEmp.Select(l => $"{X(l)},{Y(Math.Abs(l.Emp!.Value))}").Concat(conEmp.AsEnumerable().Reverse().Select(l => $"{X(l)},{Y(-Math.Abs(l.Emp!.Value))}"));
            s.Append($"<polygon points='{string.Join(' ', banda)}' fill='#DCFCE7' stroke='#16A34A' stroke-width='0.6'/>");
        }
        s.Append($"<line x1='{m}' x2='{(ancho - m).ToString("0.#", Inv)}' y1='{Y(0)}' y2='{Y(0)}' stroke='#94A3B8' stroke-width='0.6'/>");
        s.Append($"<polyline points='{string.Join(' ', puntos.Select(l => $"{X(l)},{Y(l.Error!.Value)}"))}' fill='none' stroke='{Azul}' stroke-width='1.2'/>");
        foreach (var l in puntos)
            s.Append($"<circle cx='{X(l)}' cy='{Y(l.Error!.Value)}' r='2.6' fill='#FFFFFF' stroke='{(l.Resultado == "no_conforme" ? Rojo : Azul)}' stroke-width='1.2'/>");
        return s.Append("</svg>").ToString();
    }

    /// <summary>El plato con sus posiciones (2 y 5 arriba, 1 al centro, 3 y 4 abajo) y el error de cada una.</summary>
    private static void Plato(IContainer contenedor, CargaExcentricidadMovilDto? grupo)
    {
        void Posicion(IContainer c, int n)
        {
            var l = grupo?.Lecturas.FirstOrDefault(q => q.Orden == n);
            c.Column(x =>
            {
                x.Item().AlignCenter().Width(19).Height(19).Background(l?.Resultado == "no_conforme" ? Rojo : Azul).CornerRadius(9.5f).AlignCenter().AlignMiddle()
                    .Text(n.ToString(Inv)).FontSize(9).Bold().FontColor(Colors.White);
                x.Item().AlignCenter().Text(ConSigno(l?.Error)).FontSize(6.8f).FontColor(Azul);
            });
        }

        contenedor.Column(col =>
        {
            col.Item().Row(r => { r.ConstantItem(34).Element(e => Posicion(e, 2)); r.RelativeItem(); r.ConstantItem(34).Element(e => Posicion(e, 5)); });
            col.Item().AlignCenter().Width(34).Element(e => Posicion(e, 1));
            col.Item().Row(r => { r.ConstantItem(34).Element(e => Posicion(e, 3)); r.RelativeItem(); r.ConstantItem(34).Element(e => Posicion(e, 4)); });
        });
    }

    private static void Sello(IContainer contenedor, CabeceraInformeMovilDto c, bool conforme)
    {
        var color = conforme ? Verde : Rojo;
        var pesaje = c.PruebasGenerales.Pesaje;
        var exc = c.PruebasGenerales.Excentricidad.SelectMany(g => g.Lecturas).ToList();
        var maximo = Lecturas(c).Where(l => l.Error is not null).OrderByDescending(l => Math.Abs(l.Error!.Value)).FirstOrDefault()?.Error;

        contenedor.Border(1).BorderColor(color).Background(conforme ? "#F0FDF4" : "#FEF2F2").CornerRadius(5).Padding(6).Row(r =>
        {
            r.ConstantItem(135).AlignMiddle().Border(1.8f).BorderColor(color).CornerRadius(5).PaddingVertical(5).AlignCenter()
                .Text(conforme ? "CONFORME" : "NO CONFORME").FontSize(12).Bold().LetterSpacing(0.08f).FontColor(color);
            void Cifra(string valor, string texto) => r.RelativeItem().AlignMiddle().Column(x =>
            {
                x.Item().AlignCenter().Text(valor).FontSize(11).Bold().FontColor(color);
                x.Item().AlignCenter().Text(texto).FontSize(6.8f).FontColor(color);
            });
            Cifra($"{pesaje.Count(l => l.Resultado == "conforme")} de {pesaje.Count}", "puntos de pesaje conformes");
            Cifra($"{exc.Count(l => l.Resultado == "conforme")} de {exc.Count}", "posiciones de excentricidad conformes");
            Cifra(maximo is null ? "—" : ConSigno(maximo), "error máximo encontrado");
        });
    }

    private static void Firmas(IContainer contenedor, DatosInformeMovilDto d) =>
        contenedor.BorderTop(0.8f).BorderColor(Rojo).PaddingTop(4).Row(r =>
        {
            r.Spacing(18);
            void Firma(string titulo, params string[] lineas) => r.RelativeItem().Column(x =>
            {
                x.Item().Height(34);
                x.Item().LineHorizontal(0.8f).LineColor(Azul);
                x.Item().AlignCenter().PaddingVertical(2).Text(titulo).FontSize(8).Bold().FontColor(Azul);
                foreach (var linea in lineas) x.Item().Text(linea).FontSize(7.8f);
            });
            Firma("Metrólogo responsable", $"Nombre: {d.Tecnico}");
            Firma("Cliente (Firma y Sello)", $"Nombre: {d.ResponsableNombre}", $"Cargo: {d.ResponsableCargo}", $"Teléfono: {d.ResponsableTelefono}");
            Firma("V°B° Jefatura de Metrología", "Nombre:", "Cargo:");
        });
}
