using System.Globalization;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// La HOJA de la cabecera del informe (la única página de los PDF de la app), con el diseño según el trabajo del equipo:
///   - "mantenimiento" → Informe de Mantenimiento y Ajuste (checklist del servicio con su descripción complementaria).
///   - "servicio"      → Informe de Servicio (motivo de intervención, detalle libre, dibujo).
/// En una OM (metrología) la hoja es el certificado: <see cref="HojaCertificadoPdf"/>.
/// Con enBlanco = true (formato de campo) lo que se registra durante el trabajo sale vacío para escribirlo a mano.
/// </summary>
public static class HojaCabeceraPdf
{
    private const string Azul = "#1E4E9B";
    private const string Rojo = "#C62828";
    private const string Tinta = "#111827";

    /// <summary>Columnas de lecturas por tabla de pesaje: las que pasen siguen en otra tabla.</summary>
    private const int CargasPorTabla = 5;

    private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

    internal static readonly byte[] Logo = LeerLogo();

    private static byte[] LeerLogo()
    {
        using var origen = typeof(HojaCabeceraPdf).Assembly.GetManifestResourceStream("logo-total-weight.png")
            ?? throw new InvalidOperationException("Falta el recurso del logo.");
        using var memoria = new MemoryStream();
        origen.CopyTo(memoria);
        return memoria.ToArray();
    }

    public static bool EsMantenimiento(DatosInformeMovilDto d) => d.Formato == "mantenimiento";

    public static bool EsCertificado(DatosInformeMovilDto d) => d.TipoOrden == "OM";

    public static string Titulo(DatosInformeMovilDto d) => EsCertificado(d) ? HojaCertificadoPdf.Titulo(d) : EsMantenimiento(d) ? "INFORME DE MANTENIMIENTO Y AJUSTE" : "INFORME DE SERVICIO";

    /// <summary>Casilla de motivo del Informe de Servicio que corresponde al trabajo: correctivo, instalacion, asistencia u otro.</summary>
    public static string Motivo(string? trabajoCodigo) => trabajoCodigo switch
    {
        "MANTENIMIENTO_CORR" or "REPARACION" => "correctivo",
        "INSTALACION" => "instalacion",
        "VERIFICACION" => "asistencia",
        _ => "otro",
    };

    /// <summary>Casilla de tipo de equipo de la hoja (según el catálogo CLASIFICACION_EQUIPO); null si no se conoce.</summary>
    public static string? CasillaEquipo(string? tipoEquipo) => tipoEquipo switch
    {
        null or "" => null,
        "balanza_laboratorio" or "balanza_precision_analitica" => "Laboratorio",
        "balanza_comercial_sobremesa" => "Sobremesa",
        "balanza_plataforma_industrial" => "Plataforma",
        "bascula_camionera" => "Camiones",
        _ => "Otros",
    };

    private static string Num(decimal? n) => n is null ? "" : n.Value.ToString("0.####", Inv);
    private static string Unir(params string?[] partes) => string.Join(" / ", partes.Where(p => !string.IsNullOrWhiteSpace(p)).Select(p => p!.Trim()));
    private static string FechaCorta(string? f) => DateTime.TryParse(f, Inv, DateTimeStyles.None, out var x) ? x.ToString("dd/MM/yyyy", Inv) : f ?? "";

    /// <summary>Datos de la empresa que van en el membrete (los mismos de `hojaCabeceraHtml.ts` en la app).</summary>
    public const string EmpresaDireccion = "Jr. Alfonso Bernal Montoya Nº 1020 Urb. San Amadeo de Garagay S.M.P. - Lima";
    public const string EmpresaTelefonos = "Telf.: 569-9749 / 569-9750 / 569-9751   Entel: 983512979 / 983513075";
    public const string EmpresaWeb = "Web site: www.totalweight.com";
    public const string EmpresaCorreo = "E-mail: comercial@totalweight.com";

    /// <summary>Código del formato y su fecha, como figuran al pie de la hoja impresa.</summary>
    public static (string Codigo, string Fecha) Formato(DatosInformeMovilDto d) => EsMantenimiento(d) ? ("STW10-01", "2013-03-20") : ("STW11-01", "2015-03-12");

    /// <summary>Encabezado de la hoja: logo y datos de la empresa arriba; debajo el título, el N° y el estado del documento.</summary>
    public static void Encabezado(IContainer contenedor, DatosInformeMovilDto d, string marca) =>
        contenedor.PaddingBottom(4).Column(col =>
        {
            col.Item().Row(r =>
            {
                r.ConstantItem(150).AlignMiddle().Image(Logo).FitWidth();
                r.RelativeItem().PaddingLeft(10).AlignMiddle().Column(c =>
                {
                    c.Spacing(1.5f);
                    foreach (var linea in new[] { EmpresaDireccion, EmpresaTelefonos, $"{EmpresaWeb}      {EmpresaCorreo}" })
                        c.Item().AlignRight().Text(linea).FontSize(7.3f).FontColor(Azul);
                });
            });
            col.Item().Row(r =>
            {
                r.ConstantItem(125).AlignBottom().Text(marca).FontSize(7).Bold().FontColor(Rojo);
                r.RelativeItem().AlignBottom().AlignCenter().Text(Titulo(d)).FontSize(12.5f).Bold().FontColor(Azul);
                r.ConstantItem(125).AlignBottom().AlignRight().Text(d.Generado && !string.IsNullOrWhiteSpace(d.NumeroInforme) ? $"N° {d.NumeroInforme}" : "N° se asigna al generar").FontSize(8).FontColor(Tinta);
            });
        });

    /// <summary>El PDF completo: siempre UNA hoja A4. Si lo registrado no entra (muchas fallas o lecturas), la hoja se reduce en vez de pasar a otra página.</summary>
    public static byte[] Documento(CabeceraInformeMovilDto c, string marca, bool enBlanco) =>
        Document.Create(documento => Pagina(documento, c, marca, enBlanco)).GeneratePdf();

    /// <summary>Agrega la hoja como una página del documento (para anteponerla a otras páginas).</summary>
    public static void Pagina(IDocumentContainer documento, CabeceraInformeMovilDto c, string marca, bool enBlanco)
    {
        if (EsCertificado(c.Datos))
        {
            HojaCertificadoPdf.Pagina(documento, c, marca, enBlanco);
            return;
        }

        documento.Page(pagina =>
        {
            pagina.Size(PageSizes.A4);
            pagina.Margin(22);
            pagina.DefaultTextStyle(t => t.FontSize(9.5f).FontColor(Tinta));
            pagina.Header().Element(e => Encabezado(e, c.Datos, marca));
            pagina.Content().ScaleToFit().Element(e => Componer(e, c, enBlanco));
            pagina.Footer().PaddingTop(3).AlignRight().Text("SERVICIO TÉCNICO").FontSize(9).Bold().FontColor(Rojo);
        });
    }

    public static void Componer(IContainer contenedor, CabeceraInformeMovilDto c, bool enBlanco)
    {
        var mantenimiento = EsMantenimiento(c.Datos);
        contenedor.Border(1.2f).BorderColor(Rojo).Padding(5).Column(col =>
        {
            col.Spacing(5);
            col.Item().Element(e => Cliente(e, c.Datos));
            if (!mantenimiento) col.Item().Element(e => MotivoIntervencion(e, c.Datos));
            col.Item().Element(e => Equipo(e, c, mantenimiento));

            if (mantenimiento) DetalleMantenimiento(col, c, enBlanco);
            else DetalleServicio(col, c, enBlanco);

            col.Item().ShowEntire().Element(e => Ensayos(e, c, enBlanco));
            col.Item().ShowEntire().Element(Recomendacion);
            col.Item().ShowEntire().Element(e => Cierre(e, c, mantenimiento, enBlanco));
            col.Item().Row(r =>
            {
                var (codigo, fecha) = Formato(c.Datos);
                r.RelativeItem().Text(codigo).FontSize(6.5f).FontColor(Azul);
                r.RelativeItem().AlignRight().Text(fecha).FontSize(6.5f).FontColor(Azul);
            });
        });
    }

    // ── Piezas ────────────────────────────────────────────────────────────────────────────

    private static IContainer Celda(IContainer c) => c.Border(0.6f).BorderColor(Azul).PaddingHorizontal(3).PaddingVertical(1.5f);

    private static void Rotulo(IContainer c, string texto) => c.Text(texto).FontColor(Azul).FontSize(8.5f).Bold();

    private static void Casilla(RowDescriptor r, string texto, bool marcada)
    {
        r.AutoItem().AlignMiddle().Text(texto).FontColor(Azul).FontSize(8.5f).Bold();
        r.AutoItem().PaddingLeft(3).AlignMiddle().Width(13).Height(10).Border(0.8f).BorderColor(Azul).AlignCenter().AlignMiddle().Text(marcada ? "X" : "").FontSize(8).Bold();
    }

    /// <summary>Caja con título y renglones; si hay menos textos que renglones, los demás quedan vacíos para escribir.</summary>
    private static void Renglones(IContainer contenedor, string titulo, IReadOnlyList<string> textos, int minimo) =>
        contenedor.Column(col =>
        {
            col.Item().PaddingBottom(1).Element(e => Rotulo(e, titulo));
            col.Item().Border(0.6f).BorderColor(Azul).Column(f =>
            {
                for (var i = 0; i < Math.Max(minimo, textos.Count); i++)
                    f.Item().BorderBottom(0.4f).BorderColor(Azul).MinHeight(12.5f).PaddingHorizontal(3).Text(i < textos.Count ? textos[i] : "").FontSize(8.5f);
            });
        });

    private static void Dato(ColumnDescriptor col, string rotulo, string? valor, float ancho = 52) =>
        col.Item().Element(Celda).MinHeight(13).Row(r =>
        {
            r.ConstantItem(ancho).Element(e => Rotulo(e, rotulo));
            r.RelativeItem().Text(valor ?? "").FontSize(8.5f);
        });

    private static void Cliente(IContainer contenedor, DatosInformeMovilDto d) =>
        contenedor.Border(0.8f).BorderColor(Azul).Padding(4).Row(r =>
        {
            r.Spacing(8);
            r.RelativeItem().Column(c =>
            {
                foreach (var (rotulo, valor) in new[]
                {
                    ("Empresa :", Unir(d.Empresa, string.IsNullOrWhiteSpace(d.Ruc) ? null : $"RUC {d.Ruc}")),
                    ("Dirección :", d.Direccion ?? ""),
                    ("Contacto :", Unir(d.Contacto, d.ContactoTelefono, d.ContactoCorreo)),
                })
                    c.Item().Row(f =>
                    {
                        f.ConstantItem(52).Element(e => Rotulo(e, rotulo));
                        f.RelativeItem().Text(valor).FontSize(8.5f);
                    });
            });
            r.ConstantItem(110).Column(c =>
            {
                foreach (var (rotulo, valor) in new[] { ("RQ", d.NumeroRq ?? ""), (d.TipoOrden, d.NumeroOs) })
                    c.Item().Row(f =>
                    {
                        f.ConstantItem(24).Element(e => Rotulo(e, rotulo));
                        f.RelativeItem().Text(valor).FontSize(8.5f);
                    });
            });
        });

    private static void MotivoIntervencion(IContainer contenedor, DatosInformeMovilDto d)
    {
        var motivo = Motivo(d.TrabajoCodigo);
        contenedor.Row(r =>
        {
            r.Spacing(10);
            r.AutoItem().AlignMiddle().Element(e => Rotulo(e, "MOTIVO DE INTERVENCIÓN:"));
            r.AutoItem().Row(x => Casilla(x, "Correctivo", motivo == "correctivo"));
            r.AutoItem().Row(x => Casilla(x, "Instalación", motivo == "instalacion"));
            r.AutoItem().Row(x => Casilla(x, "Asistencia Cal.", motivo == "asistencia"));
            r.AutoItem().Row(x => Casilla(x, "Otro", motivo == "otro" && !string.IsNullOrWhiteSpace(d.Trabajo)));
            r.RelativeItem().BorderBottom(0.5f).BorderColor(Azul).Text(motivo == "otro" ? d.Trabajo ?? "" : "").FontSize(8.5f);
        });
    }

    private static void Equipo(IContainer contenedor, CabeceraInformeMovilDto c, bool mantenimiento)
    {
        var d = c.Datos;
        var marcada = CasillaEquipo(c.Detalle.TipoEquipo);
        contenedor.Column(col =>
        {
            col.Spacing(3);
            col.Item().Row(r =>
            {
                r.RelativeItem(2).Element(Celda).AlignCenter().Element(e => Rotulo(e, "DATOS DEL EQUIPO"));
                if (!mantenimiento) r.RelativeItem().Element(Celda).Element(e => Rotulo(e, "Última intervención"));
            });
            col.Item().Row(r =>
            {
                foreach (var tipo in new[] { "Laboratorio", "Sobremesa", "Unicelda", "Plataforma", "Camiones", "Otros" })
                    r.RelativeItem().Row(x => Casilla(x, tipo, marcada == tipo));
            });
            col.Item().Row(r =>
            {
                r.Spacing(8);
                r.RelativeItem(5).Column(x => { Dato(x, "Marca", d.Marca); Dato(x, "Modelo", d.Modelo); });
                r.RelativeItem(5).Column(x => { Dato(x, "Serie", d.NumSerie); Dato(x, "Código", Unir(d.CodigoCliente, d.CodigoTw)); });
                r.RelativeItem(4).Column(x =>
                {
                    Dato(x, "Max", d.CapacidadMax, 28);
                    x.Item().Row(f =>
                    {
                        foreach (var (rotulo, valor) in new[] { ("d", d.D), ("e", d.E) })
                            f.RelativeItem().Element(Celda).MinHeight(13).Row(g =>
                            {
                                g.ConstantItem(12).Element(e => Rotulo(e, rotulo));
                                g.RelativeItem().Text(valor ?? "").FontSize(8.5f);
                            });
                    });
                });
            });
            col.Item().Column(x => Dato(x, "Ubic.", d.Ubicacion));
        });
    }

    private static void DetalleMantenimiento(ColumnDescriptor col, CabeceraInformeMovilDto c, bool enBlanco)
    {
        var taller = c.Datos.TrabajoCodigo == "TALLER";
        col.Item().Row(r =>
        {
            r.Spacing(40);
            r.AutoItem().Row(x => Casilla(x, "SERVICIO EN PLANTA", !taller));
            r.AutoItem().Row(x => Casilla(x, "SERVICIO EN OFICINAS", taller));
        });
        col.Item().Row(r =>
        {
            r.Spacing(8);
            r.RelativeItem(5).Column(x =>
            {
                x.Item().PaddingBottom(1).Element(e => Rotulo(e, "DETALLE DEL SERVICIO"));
                foreach (var paso in c.Detalle.Checklist.OrderBy(p => p.Orden))
                    x.Item().MinHeight(12.5f).Row(f =>
                    {
                        f.RelativeItem().Text(paso.Titulo).FontColor(Azul).FontSize(8.5f);
                        f.ConstantItem(18).Border(0.5f).BorderColor(Azul).AlignCenter().Text(!enBlanco && paso.Marcado ? "X" : "").FontSize(8).Bold();
                    });
            });
            var complementaria = enBlanco ? [] : c.Fallas.Select(f => $"{f.ClasificacionNombre ?? f.Clasificacion}: {f.Descripcion}").ToList();
            r.RelativeItem(5).Element(e => Renglones(e, "DESCRIPCIÓN COMPLEMENTARIA DEL MANTENIMIENTO", complementaria, Math.Max(11, c.Detalle.Checklist.Count)));
        });
        var observaciones = enBlanco ? [] : Recomendaciones(c);
        col.Item().Element(e => Renglones(e, "OBSERVACIONES Y/O RECOMENDACIONES", observaciones, 6));
        col.Item().Element(e => Rotulo(e, "ENSAYOS"));
    }

    private static void DetalleServicio(ColumnDescriptor col, CabeceraInformeMovilDto c, bool enBlanco)
    {
        List<string> detalle = enBlanco
            ? []
            : [
                .. c.Detalle.Checklist.Where(p => p.Marcado).OrderBy(p => p.Orden).Select(p => p.Titulo),
                .. c.Fallas.Select(f => $"{f.ClasificacionNombre ?? f.Clasificacion}: {f.Descripcion}"),
            ];
        col.Item().Element(e => Renglones(e, "DETALLE DEL SERVICIO", detalle, 10));
        col.Item().Row(r =>
        {
            r.Spacing(10);
            r.RelativeItem(3).Element(e => Renglones(e, "OBSERVACIONES Y/O RECOMENDACIONES", enBlanco ? [] : Recomendaciones(c), 6));
            r.RelativeItem(2).Column(x =>
            {
                x.Item().PaddingBottom(1).Element(e => Rotulo(e, "DIBUJO"));
                x.Item().Border(0.6f).BorderColor(Azul).Height(75);
            });
        });
    }

    private static List<string> Recomendaciones(CabeceraInformeMovilDto c) =>
        c.Recomendaciones.Select(r => string.IsNullOrWhiteSpace(r.Descripcion) ? r.Titulo : $"{r.Titulo} — {r.Descripcion}").ToList();

    /// <summary>Pesaje y excentricidad como en la hoja. Las lecturas registradas en la app van en la fila "Después".</summary>
    /// <summary>
    /// Posiciones de la prueba de excentricidad según el tipo de equipo (informe de mantenimiento): una por celda de carga. Unicelda = 1, plataforma = 4 y camiones = las celdas que
    /// tenga; el resto de tipos conservan las 5 de siempre (centro + 4 esquinas). Misma regla que la app (`posicionesPorTipo`).
    /// </summary>
    public static int? PosicionesExcentricidad(CabeceraInformeMovilDto c)
    {
        if (!EsMantenimiento(c.Datos)) return null;
        var f = c.Detalle.Formato;
        var tipo = f?.Tipo switch
        {
            "laboratorio" or "sobremesa" or "unicelda" or "plataforma" or "camiones" or "determinadora" or "otros" => f.Tipo,
            _ => c.Detalle.TipoEquipo switch { "balanza_plataforma_industrial" => "plataforma", "bascula_camionera" => "camiones", _ => "otros" },
        };
        return tipo switch
        {
            "unicelda" => 1,
            "plataforma" => 4,
            "camiones" => Math.Clamp(f?.CantidadCeldas ?? (c.Detalle.Celdas.Count > 0 ? c.Detalle.Celdas.Count : 4), 1, 12),
            _ => null,
        };
    }

    private static void Ensayos(IContainer contenedor, CabeceraInformeMovilDto c, bool enBlanco)
    {
        var porCelda = PosicionesExcentricidad(c);
        var posiciones = porCelda ?? 5;
        // Hasta 6 columnas por fila; si pasan, se reparten en filas parejas
        var porFila = posiciones <= 6 ? posiciones : (int)Math.Ceiling(posiciones / Math.Ceiling(posiciones / 6.0));
        var pesaje = enBlanco ? [] : c.PruebasGenerales.Pesaje;
        var excentricidad = enBlanco ? [] : c.PruebasGenerales.Excentricidad;
        contenedor.Column(bloque =>
        {
        bloque.Item().Row(r =>
        {
            r.Spacing(10);
            r.RelativeItem(11).Column(col =>
            {
                col.Item().PaddingBottom(1).Element(e => Rotulo(e, "ENSAYO DE PESAJE"));
                for (var inicio = 0; inicio < Math.Max(1, pesaje.Count); inicio += CargasPorTabla)
                {
                    var tramo = pesaje.Skip(inicio).Take(CargasPorTabla).ToList();
                    col.Item().Table(t =>
                    {
                        t.ColumnsDefinition(cd =>
                        {
                            cd.ConstantColumn(44);
                            for (var i = 0; i < CargasPorTabla; i++) cd.RelativeColumn();
                        });
                        foreach (var (rotulo, valor) in new (string, Func<LecturaGeneralMovilDto, string>)[] { ("c ( )", l => Num(l.Carga)), ("Antes", _ => ""), ("Después", l => Num(l.Indicacion)) })
                        {
                            t.Cell().Element(Celda).Element(e => Rotulo(e, rotulo));
                            for (var i = 0; i < CargasPorTabla; i++) t.Cell().Element(Celda).MinHeight(11).AlignCenter().Text(i < tramo.Count ? valor(tramo[i]) : "").FontSize(8);
                        }
                    });
                }
            });
            r.RelativeItem(9).Column(col =>
            {
                col.Item().PaddingBottom(2).Row(f =>
                {
                    f.RelativeItem().AlignMiddle().Element(e => Rotulo(e, "ENSAYO DE EXCENTRICIDAD"));
                    f.ConstantItem(58).Element(e => Croquis(e, porCelda));
                });
                for (var g = 0; g < Math.Max(1, excentricidad.Count); g++)
                {
                    var grupo = g < excentricidad.Count ? excentricidad[g] : null;
                    col.Item().Table(t =>
                    {
                        t.ColumnsDefinition(cd => { for (var i = 0; i < porFila; i++) cd.RelativeColumn(); });
                        t.Cell().ColumnSpan((uint)porFila).Element(Celda).Element(e => Rotulo(e, grupo is null ? "c ( )" : $"c ( {Num(grupo.Carga)} )"));
                        for (var inicio = 1; inicio <= posiciones; inicio += porFila)
                        {
                            for (var i = inicio; i < inicio + porFila; i++)
                                t.Cell().Element(Celda).AlignCenter().Element(e => Rotulo(e, i <= posiciones ? i.ToString(Inv) : ""));
                            for (var i = inicio; i < inicio + porFila; i++)
                            {
                                var posicion = i;
                                t.Cell().Element(Celda).MinHeight(11).AlignCenter()
                                    .Text(posicion <= posiciones ? Num(grupo?.Lecturas.FirstOrDefault(l => l.Orden == posicion)?.Indicacion) : "").FontSize(8);
                            }
                        }
                    });
                }
            });
        });
        // Balanza de camiones: el ensayo de carga rodante (inicio, medio y final) se llena a mano, como en el formato impreso
        if (EsCamiones(c)) bloque.Item().PaddingTop(4).Element(CargaRodante);
        });
    }

    /// <summary>La balanza es de camiones (cualquier tipo de orden): lleva el ensayo de carga rodante. Misma regla que la app.</summary>
    public static bool EsCamiones(CabeceraInformeMovilDto c) =>
        c.Detalle.Formato?.Tipo switch
        {
            "camiones" => true,
            "laboratorio" or "sobremesa" or "unicelda" or "plataforma" or "determinadora" or "otros" => false,
            _ => c.Detalle.TipoEquipo == "bascula_camionera",
        };

    private static void CargaRodante(IContainer contenedor) =>
        contenedor.Column(col =>
        {
            col.Item().PaddingBottom(1).Element(e => Rotulo(e, "ENSAYO DE CARGA RODANTE"));
            col.Item().Table(t =>
            {
                t.ColumnsDefinition(cd => { cd.ConstantColumn(60); cd.RelativeColumn(); cd.RelativeColumn(); });
                t.Cell().Element(Celda).Element(e => Rotulo(e, ""));
                t.Cell().Element(Celda).AlignCenter().Element(e => Rotulo(e, "Carga L (kg)"));
                t.Cell().Element(Celda).AlignCenter().Element(e => Rotulo(e, "Salida I (kg)"));
                foreach (var etapa in new[] { "Inicio", "Medio", "Final" })
                {
                    t.Cell().Element(Celda).Element(e => Rotulo(e, etapa));
                    t.Cell().Element(Celda).MinHeight(11).Text("");
                    t.Cell().Element(Celda).MinHeight(11).Text("");
                }
            });
        });

    /// <summary>Dónde va cada posición de carga sobre el plato: 1 al centro y 2-3-4-5 en las esquinas; con una posición por celda, en una o dos filas.</summary>
    private static void Croquis(IContainer contenedor, int? porCelda) =>
        contenedor.Border(0.6f).BorderColor(Azul).PaddingHorizontal(6).PaddingVertical(1).Column(c =>
        {
            if (porCelda is { } n)
            {
                var columnas = n <= 2 ? n : (int)Math.Ceiling(n / 2.0);
                for (var inicio = 1; inicio <= n; inicio += columnas)
                    c.Item().Row(f =>
                    {
                        for (var i = inicio; i < inicio + columnas && i <= n; i++)
                            f.RelativeItem().AlignCenter().Text(i.ToString(Inv)).FontSize(7.5f).FontColor(Azul);
                    });
                return;
            }

            void Fila(string izquierda, string centro, string derecha) => c.Item().Row(f =>
            {
                f.RelativeItem().Text(izquierda).FontSize(7.5f).FontColor(Azul);
                f.RelativeItem().AlignCenter().Text(centro).FontSize(7.5f).FontColor(Azul);
                f.RelativeItem().AlignRight().Text(derecha).FontSize(7.5f).FontColor(Azul);
            });
            Fila("2", "", "5");
            Fila("", "1", "");
            Fila("3", "", "4");
        });

    private static void Recomendacion(IContainer contenedor) =>
        contenedor.BorderTop(0.8f).BorderColor(Rojo).PaddingTop(3).Column(c =>
        {
            c.Item().Element(e => Rotulo(e, "RECOMENDACIÓN IMPORTANTE"));
            c.Item().Text("Este equipo debe ser conectado a una línea de alimentación de 220 V VAC 60 Hz, estabilizada, libre de motores, circuito de alumbrado o equipo que genere ruido eléctrico. " +
                          "Además debe disponer de línea a tierra independiente, siendo los valores recomendados: LN=220 VAC ± 2%; LT=220 VAC ± 2%; NT=Máx. 0.5 VAC. El incumplimiento de lo anterior " +
                          "puede causar daños a los equipos y pérdida de garantía sobre estos.").FontSize(6.8f).FontColor(Azul);
        });

    private static void Cierre(IContainer contenedor, CabeceraInformeMovilDto c, bool mantenimiento, bool enBlanco)
    {
        var d = c.Datos;
        var presupuestar = !enBlanco && c.Diagnostico.Precotizacion;

        // Informe de Servicio: opciones en fila y los renglones debajo, a lo ancho. Mantenimiento: columna derecha, con las opciones una debajo de otra.
        void Comercial(IContainer e, string[] opciones, bool enFila, int renglones)
        {
            void Contenido(ColumnDescriptor x)
            {
                x.Spacing(3);
                if (enFila)
                    x.Item().Row(f =>
                    {
                        f.Spacing(34);
                        foreach (var o in opciones) f.AutoItem().Row(g => Casilla(g, o, presupuestar && o == "PRESUPUESTAR"));
                    });
                else
                    foreach (var o in opciones)
                        x.Item().Row(g =>
                        {
                            g.RelativeItem().AlignMiddle().Text(o).FontColor(Azul).FontSize(8.5f).Bold();
                            g.ConstantItem(18).Height(11).Border(0.8f).BorderColor(Azul).AlignCenter().AlignMiddle().Text(presupuestar && o == "PRESUPUESTAR" ? "X" : "").FontSize(8).Bold();
                        });
            }

            if (enFila)
                e.Column(x =>
                {
                    x.Spacing(3);
                    x.Item().Width(190).Element(Celda).AlignCenter().Element(t => Rotulo(t, "INFORMACIÓN COMERCIAL"));
                    x.Item().Column(Contenido);
                    x.Item().Border(0.6f).BorderColor(Azul).Column(f =>
                    {
                        for (var i = 0; i < renglones; i++) f.Item().Height(12).BorderBottom(0.4f).BorderColor(Azul);
                    });
                });
            else
                e.Border(0.8f).BorderColor(Azul).Column(x =>
                {
                    x.Item().BorderBottom(0.6f).BorderColor(Azul).PaddingVertical(2).AlignCenter().Element(t => Rotulo(t, "INFORMACIÓN COMERCIAL"));
                    x.Item().Padding(7).Column(y =>
                    {
                        Contenido(y);
                        for (var i = 0; i < renglones; i++) y.Item().Height(12).BorderBottom(0.4f).BorderColor(Azul);
                    });
                });
        }

        void Fechas(IContainer e) => e.Column(x =>
        {
            Dato(x, "Fecha del servicio", FechaCorta(d.Fecha), 82);
            Dato(x, "Hora Inicial", d.HoraInicio, 82);
            Dato(x, "Hora Final", d.HoraFin, 82);
        });

        void Firmas(IContainer e) => e.Row(r =>
        {
            r.Spacing(20);
            r.RelativeItem().Column(x =>
            {
                x.Item().Height(30);
                x.Item().LineHorizontal(0.8f).LineColor(Azul);
                x.Item().AlignCenter().Element(t => Rotulo(t, "Técnico responsable"));
                x.Item().Text($"Nombre: {d.Tecnico}").FontSize(8);
            });
            r.RelativeItem().Column(x =>
            {
                x.Item().Height(30);
                x.Item().LineHorizontal(0.8f).LineColor(Azul);
                x.Item().AlignCenter().Element(t => Rotulo(t, "Cliente (Firma y Sello)"));
                // Hoja para llenar a mano: los datos de quien firma por el cliente se dejan en blanco.
                foreach (var etiqueta in new[] { "Nombre:", "Cargo:", "Teléfono:" })
                {
                    x.Item().Row(f =>
                    {
                        f.AutoItem().PaddingRight(3).Text(etiqueta).FontSize(8);
                        f.RelativeItem().Height(11).BorderBottom(0.5f).BorderColor(Azul);
                    });
                }
            });
        });

        contenedor.Column(col =>
        {
            col.Spacing(5);
            if (mantenimiento)
            {
                col.Item().Row(r =>
                {
                    r.Spacing(10);
                    r.RelativeItem(8).Column(x =>
                    {
                        x.Spacing(8);
                        x.Item().Row(f =>
                        {
                            f.Spacing(8);
                            f.RelativeItem(4).Element(Fechas);
                            f.RelativeItem(4).Column(s =>
                            {
                                s.Spacing(3);
                                s.Item().AlignCenter().Element(t => Rotulo(t, "¿El sticker fue pegado?"));
                                s.Item().AlignCenter().Text("(Llenado por cliente)").FontSize(7.5f).FontColor(Azul);
                                s.Item().AlignCenter().Row(g => Casilla(g, "Sí", false));
                                s.Item().AlignCenter().Row(g => Casilla(g, "No", false));
                            });
                        });
                        x.Item().Element(Firmas);
                    });
                    r.RelativeItem(4).Element(e => Comercial(e, ["CONFORME", "REGULARIZAR", "PRESUPUESTAR"], enFila: false, renglones: 5));
                });
            }
            else
            {
                col.Item().Row(r =>
                {
                    r.Spacing(14);
                    r.RelativeItem(2).Element(Fechas);
                    r.RelativeItem(5).Element(Firmas);
                });
                col.Item().Element(e => Comercial(e, ["SIN COSTO", "REGULARIZAR", "PRESUPUESTAR"], enFila: true, renglones: 5));
            }
        });
    }
}
