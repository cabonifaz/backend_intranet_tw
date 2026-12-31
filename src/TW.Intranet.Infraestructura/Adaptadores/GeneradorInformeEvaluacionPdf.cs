using System.Globalization;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// App Mobile M18 — PDF A4 del «INFORME DE EVALUACIÓN» de un equipo (QuestPDF), con el estilo del Informe de Mantenimiento y Ajuste (logo, membrete, marco rojo):
/// cliente y origen (RQ / evaluación), datos del equipo y de la evaluación, variables ambientales, condiciones iniciales, estado de componentes B/R/M/N-A, celdas,
/// ensayos (pesaje y excentricidad con el error y el EMP que calculó el servidor), resultado, resumen visible en el presupuesto, recomendaciones, registro
/// fotográfico y espacio de firmas. Es determinista a partir de lo guardado y tolera datos faltantes (guion). Una a dos hojas.
/// </summary>
public class GeneradorInformeEvaluacionPdf : IGeneradorInformeEvaluacionPdf
{
    private const string Azul = "#1E4E9B";
    private const string Rojo = "#C62828";
    private const string Tinta = "#111827";
    private const string Gris = "#64748B";
    private const string Suave = "#EFF4FF";
    private const string Verde = "#166534";

    private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

    private static readonly (string Clave, string Nombre)[] ComponentesIndicador =
    [
        ("carcaza", "Carcaza"), ("teclado", "Teclado"), ("conectores", "Conectores"), ("cables", "Cables"), ("bateria", "Batería"),
        ("cablePoder", "Cable de poder"), ("adaptador", "Adaptador"), ("baseParante", "Base parante"), ("baseIndicador", "Base indicador"),
    ];

    private static readonly (string Clave, string Nombre)[] ComponentesPlataforma =
    [
        ("estructura", "Estructura"), ("cubierta", "Cubierta"), ("montMec", "Mont. mec."), ("patas", "Patas"),
        ("pernosFij", "Pernos de fij."), ("cajaSumat", "Caja sumat."), ("tarjetaSumat", "Tarjeta sumat."),
    ];

    private static string Texto(string? s) => string.IsNullOrWhiteSpace(s) ? "—" : s.Trim();
    private static string Num(decimal? n) => n is null ? "—" : n.Value.ToString("0.####", Inv);
    private static string Numero(decimal? n, string unidad) => n is null ? "—" : $"{n.Value.ToString("0.####", Inv)} {unidad}";
    private static string SiNo(bool? b) => b is null ? "—" : b.Value ? "Sí" : "No";
    private static string FechaCorta(string? f) => DateTime.TryParse(f, Inv, DateTimeStyles.None, out var x) ? x.ToString("dd/MM/yyyy", Inv) : Texto(f);

    /// <summary>Estado general: el peor de los componentes marcados (M &gt; R &gt; B); NA y vacíos no cuentan.</summary>
    public static string EstadoGeneral(EstadoComponentesEvaluacionDto c)
    {
        var valores = c.Indicador.Values.Concat(c.Plataforma.Values).ToList();
        if (valores.Contains("M")) return "Malo";
        if (valores.Contains("R")) return "Regular";
        return valores.Contains("B") ? "Bueno" : "—";
    }

    private static bool EsImagen(byte[]? b) =>
        b is { Length: > 8 } && ((b[0] == 0xFF && b[1] == 0xD8) || (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47));

    private static string RotuloFoto(FotoInformeEvaluacionPdfDto f)
    {
        if (f.Codigo == EntradaEvaluacionEquipoMovil.CodigoAdicional) return $"Falla encontrada {f.Numero}";
        return EntradaEvaluacionEquipoMovil.Tomas.FirstOrDefault(t => t.Codigo == f.Codigo).Nombre ?? f.Codigo;
    }

    public byte[] Generar(DatosInformeEvaluacionPdfDto d) =>
        Document.Create(documento =>
        {
            documento.Page(pagina =>
            {
                pagina.Size(PageSizes.A4);
                pagina.Margin(22);
                pagina.DefaultTextStyle(t => t.FontSize(8.8f).FontColor(Tinta));
                pagina.Header().Element(e => Encabezado(e, d));
                pagina.Content().Element(e => Contenido(e, d));
                pagina.Footer().Row(r =>
                {
                    r.RelativeItem().Text($"{d.Numero} · Evaluación {Texto(d.NumeroEvaluacion)} · SERVICIO TÉCNICO").FontSize(8).Bold().FontColor(Rojo);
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
        }).GeneratePdf();

    private static void Encabezado(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.PaddingBottom(4).Column(col =>
        {
            col.Item().Row(r =>
            {
                r.ConstantItem(150).AlignMiddle().Image(HojaCabeceraPdf.Logo).FitWidth();
                r.RelativeItem().PaddingLeft(10).AlignMiddle().Column(c =>
                {
                    c.Spacing(1.5f);
                    foreach (var linea in new[] { HojaCabeceraPdf.EmpresaDireccion, HojaCabeceraPdf.EmpresaTelefonos, $"{HojaCabeceraPdf.EmpresaWeb}      {HojaCabeceraPdf.EmpresaCorreo}" })
                        c.Item().AlignRight().Text(linea).FontSize(7.3f).FontColor(Azul);
                });
            });
            col.Item().Row(r =>
            {
                r.ConstantItem(125).AlignBottom().Text(d.RecojoEquipos ? "EVALUACIÓN EN OFICINA" : "EVALUACIÓN EN PLANTA").FontSize(7).Bold().FontColor(Rojo);
                r.RelativeItem().AlignBottom().AlignCenter().Text("INFORME DE EVALUACIÓN").FontSize(13).Bold().FontColor(Azul);
                r.ConstantItem(125).AlignBottom().AlignRight().Text($"N° {d.Numero}").FontSize(9).Bold().FontColor(Tinta);
            });
        });

    private static void Contenido(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Border(1.2f).BorderColor(Rojo).Padding(5).Column(col =>
        {
            col.Spacing(5);
            col.Item().ShowEntire().Element(e => Cliente(e, d));
            col.Item().ShowEntire().Element(e => Equipo(e, d));
            col.Item().ShowEntire().Element(e => Evaluacion(e, d));
            col.Item().ShowEntire().Element(e => Condiciones(e, d));
            col.Item().ShowEntire().Element(e => Componentes(e, d));
            if (d.Celdas.Count > 0 && EntradaEvaluacionEquipoMovil.CeldasPermitidas(d.TipoEquipo, d.CantidadCeldas) > 0) col.Item().ShowEntire().Element(e => Celdas(e, d));
            col.Item().Element(e => Ensayos(e, d));
            col.Item().Element(e => Resultado(e, d));
            if (d.Fotos.Count > 0) col.Item().Element(e => Fotos(e, d));
            col.Item().ShowEntire().Element(e => Firmas(e, d));
        });

    // ── Bloques ─────────────────────────────────────────────────────────────────────────────
    private static IContainer Celda(IContainer c) => c.Border(0.6f).BorderColor(Azul).PaddingVertical(2).PaddingHorizontal(3);
    private static IContainer CeldaTitulo(IContainer c) => c.Border(0.6f).BorderColor(Azul).Background(Suave).PaddingVertical(2).PaddingHorizontal(3);

    private static void Titulo(ColumnDescriptor col, string texto) =>
        col.Item().Background(Azul).PaddingVertical(1.5f).PaddingHorizontal(4).Text(texto).FontSize(8.8f).Bold().FontColor(Colors.White);

    private static void Par(RowDescriptor r, string etiqueta, string valor, float ancho = 0)
    {
        var celda = ancho > 0 ? r.ConstantItem(ancho) : r.RelativeItem();
        celda.Text(t =>
        {
            t.Span($"{etiqueta}: ").FontColor(Gris).FontSize(8);
            t.Span(valor).Bold();
        });
    }

    /// <summary>Casillas de tipo de equipo del formato (las mismas de Detalle Serv. de una OS).</summary>
    private static readonly (string Codigo, string Rotulo)[] TiposEquipo =
    [
        ("laboratorio", "Laboratorio"), ("sobremesa", "Sobremesa"), ("unicelda", "Unicelda"), ("plataforma", "Plataforma"),
        ("camiones", "Camiones"), ("determinadora", "Determinadora Hum."), ("otros", "Otros"),
    ];

    private static void Casilla(RowDescriptor r, string etiqueta, bool marcada) =>
        r.AutoItem().PaddingRight(10).Row(x =>
        {
            x.AutoItem().Element(c => Marca(c, marcada));
            x.AutoItem().PaddingLeft(3).AlignMiddle().Text(etiqueta).FontSize(8.3f);
        });

    private static void Marca(IContainer c, bool marcada) =>
        c.Border(0.8f).BorderColor(Tinta).Width(11).Height(11).AlignCenter().AlignMiddle().Text(marcada ? "X" : "").Bold().FontSize(8.5f);

    private static void Cliente(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(2);
            Titulo(col, "DATOS DEL CLIENTE Y ORIGEN");
            col.Item().Row(r => { Par(r, "Empresa", Texto(d.Cliente)); Par(r, "RUC", Texto(d.Ruc), 140); });
            col.Item().Row(r => Par(r, "Sede / Dirección", string.Join(" · ", new[] { d.Sede, d.Direccion }.Where(x => !string.IsNullOrWhiteSpace(x)).Select(x => x!.Trim())) is { Length: > 0 } s ? s : "—"));
            col.Item().Row(r =>
            {
                Par(r, "Contacto", Texto(d.Contacto));
                Par(r, "Teléfono", Texto(d.ContactoTelefono), 140);
            });
            col.Item().Row(r =>
            {
                Par(r, "RQ de origen", Texto(d.NumeroRq));
                Par(r, "Evaluación", Texto(d.NumeroEvaluacion));
                r.AutoItem().Row(x =>
                {
                    Casilla(x, "En planta", !d.RecojoEquipos);
                    Casilla(x, "En oficina", d.RecojoEquipos);
                });
            });
        });

    private static void Equipo(IContainer contenedor, DatosInformeEvaluacionPdfDto d)
    {
        var e = d.Equipo;
        contenedor.Column(col =>
        {
            col.Spacing(2);
            Titulo(col, "DATOS DEL EQUIPO");
            col.Item().Row(r =>
            {
                foreach (var (codigo, rotulo) in TiposEquipo)
                    Casilla(r, rotulo, EntradaEvaluacionEquipoMovil.Tipo(d.TipoEquipo) == codigo);
            });
            col.Item().Row(r => { Par(r, "Equipo", Texto(e.Nombre)); Par(r, "Clase", Texto(e.Clase), 90); });
            col.Item().Row(r => { Par(r, "Marca", Texto(e.Marca)); Par(r, "Modelo", Texto(e.Modelo)); Par(r, "Serie", Texto(e.NumSerie)); });
            col.Item().Row(r => { Par(r, "Código TW", Texto(e.CodigoTw)); Par(r, "Código del cliente", Texto(e.CodigoCliente)); });
            col.Item().Row(r =>
            {
                Par(r, "Capacidad máx.", Numero(e.CapacidadMax, "kg"));
                Par(r, "d", Numero(e.D, "kg"));
                Par(r, "e", Numero(e.E, "kg"));
                Par(r, "Ubicación", Texto(e.Ubicacion));
            });
            if (e.Originales is { } o)
                col.Item().Text(t =>
                {
                    t.Span("Especificaciones ajustadas en la evaluación ").Bold().FontColor(Rojo).FontSize(8);
                    t.Span($"(del equipo: capacidad {Numero(o.CapacidadMax, "kg")}, d {Numero(o.D, "kg")}, e {Numero(o.E, "kg")}). Motivo: {Texto(e.AjusteMotivo)}.").FontSize(8);
                });
        });
    }

    private static void Evaluacion(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(2);
            Titulo(col, "DATOS DE LA EVALUACIÓN");
            col.Item().Row(r =>
            {
                Par(r, "Fecha de evaluación", FechaCorta(d.Condiciones.FechaEvaluacion));
                Par(r, "CIE", Texto(d.Condiciones.Cie));
                Par(r, "Tiempo de ejecución", d.TiempoEjecucionMin is { } m ? $"{m} min" : "—");
            });
            col.Item().Row(r =>
            {
                Par(r, "Técnico responsable", Texto(d.Responsable));
                Par(r, "Apoyo", Texto(d.Apoyo));
            });
            col.Item().Row(r =>
            {
                Par(r, "Temperatura", d.Temperatura is { } t ? $"{Num(t)} °C" : "—");
                Par(r, "Humedad", d.Humedad is { } h ? $"{Num(h)} %" : "—");
                Par(r, "Procedencia", Texto(d.Procedencia));
                Par(r, "Plato", Texto(d.FormaPlato));
            });
        });

    private static void Condiciones(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(2);
            Titulo(col, "CONDICIONES INICIALES");
            col.Item().Row(r =>
            {
                Par(r, "Fuente", SiNo(d.Condiciones.Fuente));
                Par(r, "Enciende", SiNo(d.Condiciones.Enciende));
                Par(r, "Pesa", SiNo(d.Condiciones.Pesa));
            });
            col.Item().Text(t =>
            {
                t.Span("Detalle de la condición: ").FontColor(Gris).FontSize(8);
                t.Span(Texto(d.Condiciones.DetalleCondicion));
            });
        });

    private static void Componentes(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(2);
            Titulo(col, "ESTADO DE COMPONENTES  (B bueno · R regular · M malo · N/A no aplica)");
            col.Item().Row(r =>
            {
                r.RelativeItem().Element(e => TablaComponentes(e, "INDICADOR", ComponentesIndicador, d.Componentes.Indicador));
                r.ConstantItem(8);
                r.RelativeItem().Element(e => TablaComponentes(e, "PLATAFORMA", ComponentesPlataforma, d.Componentes.Plataforma));
            });
            col.Item().Text(t =>
            {
                t.Span("Estado general de componentes: ").FontColor(Gris).FontSize(8);
                t.Span(EstadoGeneral(d.Componentes)).Bold();
            });
        });

    private static void TablaComponentes(IContainer contenedor, string titulo, (string Clave, string Nombre)[] lista, Dictionary<string, string> valores) =>
        contenedor.Table(t =>
        {
            t.ColumnsDefinition(c =>
            {
                c.RelativeColumn();
                for (var i = 0; i < 4; i++) c.ConstantColumn(24);
            });
            t.Cell().Element(CeldaTitulo).Text(titulo).Bold().FontSize(8);
            foreach (var h in new[] { "B", "R", "M", "N/A" }) t.Cell().Element(CeldaTitulo).AlignCenter().Text(h).Bold().FontSize(8);
            foreach (var (clave, nombre) in lista)
            {
                valores.TryGetValue(clave, out var v);
                t.Cell().Element(Celda).Text(nombre).FontSize(8.3f);
                foreach (var codigo in new[] { "B", "R", "M", "NA" })
                    t.Cell().Element(Celda).AlignCenter().Text(v == codigo ? "X" : "").Bold();
            }
        });

    private static void Celdas(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(2);
            Titulo(col, "CELDA(S)");
            col.Item().Table(t =>
            {
                t.ColumnsDefinition(c => { c.ConstantColumn(60); c.RelativeColumn(); c.RelativeColumn(); c.RelativeColumn(); });
                foreach (var h in new[] { "Celda", "Señal en vacío", "Balanceo", "Aislamiento" }) t.Cell().Element(CeldaTitulo).Text(h).Bold().FontSize(8);
                foreach (var c in d.Celdas)
                {
                    t.Cell().Element(Celda).Text(Texto(c.Celda));
                    t.Cell().Element(Celda).Text(Texto(c.SenalEnVacio));
                    t.Cell().Element(Celda).Text(Texto(c.Balanceo));
                    t.Cell().Element(Celda).Text(Texto(c.Aislamiento));
                }
            });
        });

    private static string Resultado(string? r) => r switch { "conforme" => "Conforme", "no_conforme" => "No conforme", _ => "—" };

    private static void Ensayos(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(3);
            col.Item().Background(Azul).PaddingVertical(1.5f).PaddingHorizontal(4).Text("ENSAYOS").FontSize(8.8f).Bold().FontColor(Colors.White);

            if (d.Pesaje.Count == 0 && d.Excentricidad.Count == 0)
            {
                col.Item().Text("Sin ensayos registrados.").FontColor(Gris);
                return;
            }

            if (d.Pesaje.Count > 0)
            {
                col.Item().ShowEntire().Column(p =>
                {
                    p.Spacing(2);
                    p.Item().Text("ENSAYO DE PESAJE (linealidad)  ·  E = I − L").Bold().FontSize(8.3f).FontColor(Azul);
                    p.Item().Table(t =>
                    {
                        t.ColumnsDefinition(c => { c.ConstantColumn(24); c.RelativeColumn(); c.RelativeColumn(); c.RelativeColumn(); c.RelativeColumn(); c.RelativeColumn(1.3f); });
                        foreach (var h in new[] { "N°", "Carga L (kg)", "Indicación I (kg)", "Error E (kg)", "EMP (±kg)", "Resultado" }) t.Cell().Element(CeldaTitulo).Text(h).Bold().FontSize(7.8f);
                        var n = 0;
                        foreach (var l in d.Pesaje)
                        {
                            n++;
                            t.Cell().Element(Celda).AlignCenter().Text(n.ToString(Inv));
                            t.Cell().Element(Celda).Text(Num(l.Carga));
                            t.Cell().Element(Celda).Text(Num(l.Indicacion));
                            t.Cell().Element(Celda).Text(Num(l.Error));
                            t.Cell().Element(Celda).Text(Num(l.Emp));
                            t.Cell().Element(Celda).Text(Resultado(l.Resultado) + (l.Critico ? " (crítico)" : "")).FontColor(l.Resultado == "no_conforme" ? Rojo : Tinta);
                        }
                    });
                });
            }

            foreach (var g in d.Excentricidad)
                col.Item().ShowEntire().Element(e => Excentricidad(e, g, d.FormaPlato));

            col.Item().Text(t =>
            {
                t.Span("Resultado global: ").FontColor(Gris).FontSize(8);
                var fuera = d.Criticos > 0 || string.Equals(d.ResultadoGlobal, "fuera", StringComparison.OrdinalIgnoreCase);
                t.Span(fuera ? "FUERA DEL MARGEN DE ERROR (EMP)" : "DENTRO DEL MARGEN DE ERROR (EMP)").Bold().FontColor(fuera ? Rojo : Verde);
                t.Span($"   ·   Error máximo: {Numero(d.ErrorMaximo, "kg")}").FontSize(8.3f);
                if (d.Criticos > 0) t.Span($"   ·   Lecturas críticas: {d.Criticos}").FontSize(8.3f).FontColor(Rojo);
            });
            // Observaciones automáticas: una línea por lectura fuera del EMP (se arman de las lecturas; el técnico no escribe motivo)
            var observaciones = ObservacionesEnsayoEvaluacion.Generar(d.Pesaje, d.Excentricidad);
            if (observaciones.Count > 0)
            {
                col.Item().PaddingTop(3).Text("OBSERVACIONES").Bold().FontSize(8.3f).FontColor(Azul);
                foreach (var o in observaciones)
                    col.Item().Text($"•  {o}").FontSize(8.1f).FontColor(Rojo);
            }
            // Informes anteriores a este cambio pueden traer un motivo escrito por el técnico
            if (!string.IsNullOrWhiteSpace(d.MotivoCritico))
                col.Item().Text($"Motivo registrado por el técnico: {d.MotivoCritico.Trim()}").FontSize(8.3f).FontColor(Rojo);
        });

    private static void Excentricidad(IContainer contenedor, CargaExcentricidadEvaluacionDto g, string forma) =>
        contenedor.Column(col =>
        {
            col.Spacing(2);
            col.Item().Text($"ENSAYO DE EXCENTRICIDAD  ·  carga {Num(g.Carga)} kg  ·  plato {Texto(forma)}").Bold().FontSize(8.3f).FontColor(Azul);
            col.Item().Row(r =>
            {
                r.ConstantItem(62).PaddingRight(6).Element(e => EsquemaPosiciones(e));
                r.RelativeItem().Table(t =>
                {
                    t.ColumnsDefinition(c => { c.ConstantColumn(44); c.RelativeColumn(); c.RelativeColumn(); c.RelativeColumn(); c.RelativeColumn(1.3f); });
                    foreach (var h in new[] { "Posición", "Indicación (kg)", "Error E (kg)", "EMP (±kg)", "Resultado" }) t.Cell().Element(CeldaTitulo).Text(h).Bold().FontSize(7.8f);
                    for (var i = 0; i < g.Lecturas.Count; i++)
                    {
                        var calc = g.Calculos.FirstOrDefault(c => c.Posicion == i + 1);
                        t.Cell().Element(Celda).AlignCenter().Text(i == 0 ? "1 (centro)" : (i + 1).ToString(Inv)).FontSize(8);
                        t.Cell().Element(Celda).Text(Num(g.Lecturas[i]));
                        t.Cell().Element(Celda).Text(Num(calc?.Error));
                        t.Cell().Element(Celda).Text(Num(calc?.Emp));
                        t.Cell().Element(Celda).Text(Resultado(calc?.Resultado) + (calc?.Critico == true ? " (crítico)" : "")).FontColor(calc?.Resultado == "no_conforme" ? Rojo : Tinta);
                    }
                });
            });
        });

    /// <summary>Esquema de posiciones del plato rectangular: 2 y 5 arriba, 1 al centro, 3 y 4 abajo (como el formato de escritorio).</summary>
    private static void EsquemaPosiciones(IContainer contenedor) =>
        contenedor.Border(0.8f).BorderColor(Azul).Padding(2).Table(t =>
        {
            t.ColumnsDefinition(c => { c.RelativeColumn(); c.RelativeColumn(); c.RelativeColumn(); });
            string[] celdas = ["2", "", "5", "", "1", "", "3", "", "4"];
            foreach (var x in celdas) t.Cell().Height(15).AlignCenter().AlignMiddle().Text(x).FontSize(8).Bold().FontColor(Azul);
        });

    private static void Resultado(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(3);
            col.Item().Background(Azul).PaddingVertical(1.5f).PaddingHorizontal(4).Text("RESULTADO").FontSize(8.8f).Bold().FontColor(Colors.White);
            col.Item().ShowEntire().Column(c =>
            {
                c.Item().Text("Detalle del resultado de la evaluación realizada").Bold().FontSize(8.3f).FontColor(Azul);
                c.Item().Border(0.6f).BorderColor(Azul).Padding(4).MinHeight(40).Text(Texto(d.DetalleResultado));
            });
            col.Item().ShowEntire().Column(c =>
            {
                c.Item().Row(r =>
                {
                    r.AutoItem().Text("Resumen del resultado").Bold().FontSize(8.3f).FontColor(Azul);
                    if (!string.IsNullOrWhiteSpace(d.ResumenResultado))
                        r.RelativeItem().AlignRight().Text("Visible en el presupuesto").FontSize(7.5f).Bold().FontColor(Rojo);
                });
                c.Item().Border(0.8f).BorderColor(Rojo).Background(Suave).Padding(4).MinHeight(30).Text(Texto(d.ResumenResultado)).Bold();
            });
            col.Item().ShowEntire().Column(c =>
            {
                c.Item().Text("Recomendaciones para la próxima intervención").Bold().FontSize(8.3f).FontColor(Azul);
                c.Item().Border(0.6f).BorderColor(Azul).Padding(4).MinHeight(30).Text(Texto(d.Recomendaciones));
            });
        });

    private static void Fotos(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(3);
            col.Item().Background(Azul).PaddingVertical(1.5f).PaddingHorizontal(4).Text("REGISTRO FOTOGRÁFICO").FontSize(8.8f).Bold().FontColor(Colors.White);
            col.Item().Table(t =>
            {
                t.ColumnsDefinition(c => { c.RelativeColumn(); c.RelativeColumn(); c.RelativeColumn(); });
                foreach (var f in d.Fotos)
                    t.Cell().Padding(2).ShowEntire().Column(x =>
                    {
                        x.Spacing(1);
                        x.Item().Border(0.6f).BorderColor(Azul).Height(105).AlignCenter().AlignMiddle().Element(e =>
                        {
                            if (EsImagen(f.Contenido)) e.Image(f.Contenido!).FitArea();
                            else e.Text("Imagen no disponible").FontSize(8).FontColor(Gris);
                        });
                        x.Item().Text(RotuloFoto(f)).Bold().FontSize(7.8f);
                        if (!string.IsNullOrWhiteSpace(f.Comentario)) x.Item().Text(f.Comentario.Trim()).FontSize(7.3f).FontColor(Gris);
                    });
            });
        });

    private static void Firmas(IContainer contenedor, DatosInformeEvaluacionPdfDto d) =>
        contenedor.Column(col =>
        {
            col.Spacing(3);
            col.Item().Row(r =>
            {
                Par(r, "Generado", d.GeneradoEn is { } g ? g.ToString("dd/MM/yyyy HH:mm", Inv) : "—");
                Par(r, "Diagnóstico sugerido", Texto(d.ResumenResultado));
            });
            col.Item().PaddingTop(26).Row(r =>
            {
                r.RelativeItem().Column(c =>
                {
                    c.Item().LineHorizontal(0.8f).LineColor(Tinta);
                    c.Item().Text("Técnico responsable").Bold().FontSize(8.3f);
                    c.Item().Text($"Nombre: {Texto(d.TecnicoInforme ?? d.Responsable)}").FontSize(8.3f);
                });
                r.ConstantItem(24);
                r.RelativeItem().Column(c =>
                {
                    c.Item().LineHorizontal(0.8f).LineColor(Tinta);
                    c.Item().Text("Conformidad del cliente (firma y sello)").Bold().FontSize(8.3f);
                    c.Item().Text("Nombre:").FontSize(8.3f);
                    c.Item().Text("Cargo:").FontSize(8.3f);
                    c.Item().Text("Teléfono:").FontSize(8.3f);
                });
            });
        });
}
