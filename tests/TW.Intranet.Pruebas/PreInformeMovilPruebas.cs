using System.Text;
using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Adaptadores;

namespace TW.Intranet.Pruebas;

/// <summary>Repositorio de la cabecera del informe: responde la cabecera configurada (el pre-informe solo la lee).</summary>
internal sealed class InformeCabeceraRepoFalso(RespuestaDto<CabeceraInformeMovilDto> respuesta) : IInformeEquipoMovilRepositorio
{
    public int Llamadas { get; private set; }

    public Task<RespuestaDto<CabeceraInformeMovilDto>> ObtenerCabeceraAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct, bool previo = false)
    { Llamadas++; return Task.FromResult(respuesta); }

    public Task<RespuestaDto<List<CabeceraJefaturaMovilDto>>> ListarCabecerasJefaturaAsync(long idUsuario, long idOs, CancellationToken ct) => throw new NotSupportedException();
    public Task<RespuestaDto<CabeceraInformeMovilDto>> ObtenerCabeceraJefaturaAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct)
    { Llamadas++; return Task.FromResult(respuesta); }
    public Task<RespuestaDto<ResultadoGuardarCabeceraMovilDto>> GuardarCabeceraAsync(long idUsuario, long idOs, long idOsEquipo, string json, CancellationToken ct) => throw new NotSupportedException();
    public Task<RespuestaDto<object>> GuardarDiagnosticoIaAsync(long idUsuario, long idOs, long idOsEquipo, DiagnosticoInformeMovilDto diagnostico, CancellationToken ct) => throw new NotSupportedException();
    public Task<RespuestaDto<FotoFallaMovilDto>> RegistrarFotoFallaAsync(long idUsuario, long idOs, long idOsEquipo, string rutaArchivo, decimal? latitud, decimal? longitud, decimal? precision, DateTime? capturadoUtc, CancellationToken ct) => throw new NotSupportedException();
    public Task<RespuestaDto<CierreEquipoMovilDto>> ValidarCierreAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) => throw new NotSupportedException();
    public Task<RespuestaDto<InformeGeneradoMovilDto>> GenerarInformeAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) => throw new NotSupportedException();
}

internal sealed class PreInformePdfFalso : IGeneradorPreInformePdf
{
    public int Llamadas { get; private set; }
    public byte[] Generar(DatosPreInformePdf datos) { Llamadas++; return Encoding.ASCII.GetBytes("%PDF-falso"); }
}

internal sealed class FormatoCampoPdfFalso : IGeneradorFormatoCampoPdf
{
    public int Llamadas { get; private set; }
    public byte[] Generar(DatosPreInformePdf datos) { Llamadas++; return Encoding.ASCII.GetBytes("%PDF-blanco"); }
}

/// <summary>Pre-informe: PDF de la cabecera del informe del equipo (solo con la cabecera completa) con espacio para la firma del encargado de planta.</summary>
public class PreInformeMovilPruebas
{
    static PreInformeMovilPruebas() => QuestPDF.Settings.License = LicenseType.Community;

    internal static CabeceraInformeMovilDto Completa() => new(
        new DatosInformeMovilDto(1, "OS-000003", "OS", "RQ-1", null, null, false, true, "ANTAMINA S.A.", "20330262428", "Zona Industrial", "Carlos Mendoza", "Jefe", "+51 987", "c@x.com",
            "LOMA", "LCW-6000", "LCW-1", "GAL-1", "EQ-TW-1", "20 000 kg", "10 kg", "10 kg", "Muelle A", "III", "PR-1", "Comercial", "Pedro", "2026-11-19", "08:00", "12:00", "Mantenimiento",
            "Luis Pérez", "Jefe de planta", "999", null),
        new DetalleServicioInformeMovilDto("plataforma", [1.5m, 1.6m], 100m, 200m, true, true, [new PasoChecklistMovilDto("a", "Revisión de celda(s)", 1, true), new PasoChecklistMovilDto("b", "Pintado", 2, false)]),
        [new RecomendacionInformeMovilDto(1, "R1", "Cambiar celda 2", null, "alta", null)], false,
        [new FallaInformeMovilDto(1, "F1", "mecanica", "celda", "Mecánica", "Celda", "Celda con humedad", "media", [5], [new PruebaFallaMovilDto("pesaje", 1, null, 1000m, 1010m, 10m, 20m, "conforme")])], false,
        new PruebasGeneralesMovilDto(true, null, [new LecturaGeneralMovilDto(1, 1000m, 1000m, 0m, 10m, "conforme", false)],
            [new CargaExcentricidadMovilDto(1, 500m, [new LecturaGeneralMovilDto(1, null, 500m, 0m, 10m, "conforme", false), new LecturaGeneralMovilDto(2, null, 510m, 10m, 10m, "no_conforme", false)])]),
        "Todo correcto",
        new DiagnosticoInformeMovilDto("media", "operativo", false, true, false, false),
        new OpcionesInformeMovilDto([new OpcionInformeMovilDto("plataforma", "Balanza de plataforma", null)], [], []));

    private static RespuestaDto<CabeceraInformeMovilDto> Ok(CabeceraInformeMovilDto c) => new(2, "Éxito.", c);

    // ── Regla de cabecera completa ──────────────────────────────────────────

    [Fact]
    public void Cabecera_completa_no_tiene_pendientes()
        => Assert.Empty(ReglasPreInformeMovil.Pendientes(Completa()));

    [Fact]
    public void Sin_encargado_de_planta_falta_ese_dato()
    {
        var c = Completa();
        var sin = c with { Datos = c.Datos with { ResponsableNombre = "  " } };
        Assert.Equal(["Quién atiende en planta"], ReglasPreInformeMovil.Pendientes(sin));
    }

    [Fact]
    public void Una_falla_sin_prueba_deja_las_fallas_pendientes()
    {
        var c = Completa();
        var sin = c with { Fallas = [c.Fallas[0] with { Pruebas = [] }] };
        Assert.Equal(["Fallas y su prueba"], ReglasPreInformeMovil.Pendientes(sin));
    }

    [Fact]
    public void Sin_fallas_basta_marcar_que_no_hay()
    {
        var c = Completa();
        Assert.Empty(ReglasPreInformeMovil.Pendientes(c with { Fallas = [], SinFallas = true }));
        Assert.Equal(["Fallas y su prueba"], ReglasPreInformeMovil.Pendientes(c with { Fallas = [], SinFallas = false }));
    }

    [Fact]
    public void Sin_recomendaciones_ni_marca_de_que_no_hay_falta_el_bloque()
    {
        var c = Completa();
        Assert.Equal(["Recomendaciones inmediatas"], ReglasPreInformeMovil.Pendientes(c with { Recomendaciones = [], SinRecomendaciones = false }));
        Assert.Empty(ReglasPreInformeMovil.Pendientes(c with { Recomendaciones = [], SinRecomendaciones = true }));
    }

    [Fact]
    public void Faltan_ensayos_detalle_y_diagnostico()
    {
        var c = Completa();
        var sin = c with
        {
            Detalle = c.Detalle with { Guardado = false },
            PruebasGenerales = c.PruebasGenerales with { Finalizado = false },
            Diagnostico = c.Diagnostico with { EstadoEquipo = null },
        };
        Assert.Equal(3, ReglasPreInformeMovil.Pendientes(sin).Count);
    }

    // ── Caso de uso ─────────────────────────────────────────────────────────

    [Fact]
    public async Task Cabecera_completa_genera_el_pdf()
    {
        var pdf = new PreInformePdfFalso();
        var r = await new GenerarPreInformeMovilCasoDeUso(new InformeCabeceraRepoFalso(Ok(Completa())), pdf).EjecutarAsync(5, 1, 2);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.NotEmpty(r.Datos!);
        Assert.Equal(1, pdf.Llamadas);
    }

    [Fact]
    public async Task Cabecera_incompleta_no_genera_el_pdf_y_dice_que_falta()
    {
        var c = Completa();
        var pdf = new PreInformePdfFalso();
        var r = await new GenerarPreInformeMovilCasoDeUso(new InformeCabeceraRepoFalso(Ok(c with { Diagnostico = c.Diagnostico with { SeveridadGeneral = null } })), pdf).EjecutarAsync(5, 1, 2);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Contains("Diagnóstico final", r.Mensaje);
        Assert.Equal(0, pdf.Llamadas);
    }

    [Fact]
    public async Task Sin_acceso_al_equipo_se_devuelve_el_mensaje_del_sp()
    {
        var pdf = new PreInformePdfFalso();
        var r = await new GenerarPreInformeMovilCasoDeUso(new InformeCabeceraRepoFalso(new(1, "Servicio no encontrado.")), pdf).EjecutarAsync(5, 1, 2);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal("Servicio no encontrado.", r.Mensaje);
        Assert.Equal(0, pdf.Llamadas);
    }

    [Theory]
    [InlineData(0, 1, 2)]
    [InlineData(5, 0, 2)]
    [InlineData(5, 1, 0)]
    public async Task Ids_no_validos_no_llegan_al_repositorio(long idUsuario, long idOs, long idOsEquipo)
    {
        var repo = new InformeCabeceraRepoFalso(Ok(Completa()));
        var r = await new GenerarPreInformeMovilCasoDeUso(repo, new PreInformePdfFalso()).EjecutarAsync(idUsuario, idOs, idOsEquipo);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    // ── Cabecera desde Jefatura ─────────────────────────────────────────────

    [Theory]
    [InlineData(null, 1, 0)]
    [InlineData(7L, 0, 1)]
    public async Task Jefatura_baja_la_hoja_en_blanco_solo_si_no_hay_informe(long? idInforme, int enBlanco, int llena)
    {
        var c = Completa();
        var pdf = new PreInformePdfFalso();
        var formato = new FormatoCampoPdfFalso();
        var repo = new InformeCabeceraRepoFalso(Ok(c with { Datos = c.Datos with { IdInforme = idInforme } }));

        var r = await new DescargarCabeceraJefaturaMovilCasoDeUso(repo, pdf, formato).EjecutarAsync(5, 1, 2);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(enBlanco, formato.Llamadas);
        Assert.Equal(llena, pdf.Llamadas);
    }

    // ── Generador real ──────────────────────────────────────────────────────

    [Fact]
    public void El_generador_real_produce_un_pdf_valido()
    {
        var bytes = new GeneradorPreInformePdf().Generar(new DatosPreInformePdf(Completa(), new DateTime(2026, 11, 19, 16, 30, 0)));

        Assert.True(bytes.Length > 1000);
        Assert.Equal("%PDF", Encoding.ASCII.GetString(bytes, 0, 4));
    }

    [Fact]
    public void El_generador_real_soporta_una_cabecera_sin_fallas_ni_lecturas()
    {
        var c = Completa() with { Fallas = [], SinFallas = true, Recomendaciones = [], SinRecomendaciones = true, PruebasGenerales = new PruebasGeneralesMovilDto(true, null, [], []) };
        var bytes = new GeneradorPreInformePdf().Generar(new DatosPreInformePdf(c, DateTime.UtcNow));

        Assert.Equal("%PDF", Encoding.ASCII.GetString(bytes, 0, 4));
    }

    /// <summary>Con muchas fallas y lecturas la hoja se reduce: nunca pasa a una segunda página.</summary>
    [Theory]
    [InlineData("mantenimiento")]
    [InlineData("servicio")]
    public void Los_dos_pdf_son_siempre_de_una_sola_pagina(string formato)
    {
        var c = Completa();
        c = c with
        {
            Datos = c.Datos with { Formato = formato },
            Fallas = Enumerable.Repeat(c.Fallas[0], 30).ToList(),
            PruebasGenerales = c.PruebasGenerales with { Pesaje = Enumerable.Repeat(c.PruebasGenerales.Pesaje[0], 12).ToList() },
        };
        var datos = new DatosPreInformePdf(c, new DateTime(2026, 11, 19, 16, 30, 0));

        foreach (var bytes in new[] { new GeneradorPreInformePdf().Generar(datos), new GeneradorFormatoCampoPdf().Generar(datos) })
        {
            using var pdf = UglyToad.PdfPig.PdfDocument.Open(bytes);
            Assert.Equal(1, pdf.NumberOfPages);
        }
    }
}

/// <summary>La hoja de la cabecera cambia según el trabajo del equipo.</summary>
public class HojaCabeceraPruebas
{
    private static DatosInformeMovilDto DatosDe(string tipoOrden, string? tipoCertificado) =>
        new(1, "X-1", tipoOrden, null, null, null, false, true, null, null, null, null, null, null, null,
            null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null,
            "mantenimiento", null, null, tipoOrden == "OM" ? new DatosCertificadoMovilDto(null, tipoCertificado, null, null, null, null) : null);

    [Theory]
    [InlineData("OS", null, "INFORME DE MANTENIMIENTO Y AJUSTE")]
    [InlineData("OM", null, "CERTIFICADO DE CALIBRACIÓN")]
    [InlineData("OM", "Calibración con pesas", "CERTIFICADO DE CALIBRACIÓN")]
    [InlineData("OM", "Constancia de verificación", "CONSTANCIA DE VERIFICACIÓN")]
    [InlineData("OM", "Certificado metrológico", "CERTIFICADO METROLÓGICO")]
    [InlineData("OM", "Certificado de masa", "CERTIFICADO DE MASA")]
    [InlineData("OM", "Presión", "CERTIFICADO DE PRESIÓN")]
    public void Una_OM_sale_como_certificado(string tipoOrden, string? tipoCertificado, string titulo)
        => Assert.Equal(titulo, HojaCabeceraPdf.Titulo(DatosDe(tipoOrden, tipoCertificado)));

    [Theory]
    [InlineData(null, null)]
    [InlineData("Certificado metrológico", "Metrológico")]
    [InlineData("Certificado de calibración", "Calibración")]
    [InlineData("Certificado de temperatura", "Temperatura")]
    [InlineData("Certificado de masa", "Masa")]
    [InlineData("Certificado de volumen", "Volumen")]
    [InlineData("Presión", "Otro")]
    [InlineData("Constancia de verificación", "Otro")]
    public void La_hoja_marca_el_tipo_de_certificado(string? tipo, string? casilla)
        => Assert.Equal(casilla, TW.Intranet.Infraestructura.Adaptadores.HojaCertificadoPdf.CasillaTipo(tipo));

    [Theory]
    [InlineData(100, true)]
    [InlineData(101, false)]
    public void El_tipo_escrito_a_mano_tiene_tope(int largo, bool valido)
        => Assert.Equal(valido, TW.Intranet.Aplicacion.CasosDeUso.ValidacionCorrelativos.ErrorSolicitud(
            new TW.Intranet.Aplicacion.Dtos.SolicitarCorrelativoDto { IdTipoCertificado = 1, TipoOtro = new string('a', largo) }) is null);

    [Theory]
    [InlineData(true, "conforme", null, true)]
    [InlineData(true, "no_conforme", null, false)]
    [InlineData(true, "conforme", "lectura fuera", false)]
    [InlineData(false, "conforme", null, null)]
    [InlineData(true, null, null, null)]
    public void El_sello_solo_sale_con_los_ensayos_finalizados(bool finalizado, string? resultado, string? errorCritico, bool? esperado)
    {
        var c = new CabeceraInformeMovilDto(DatosDe("OM", null), null!, [], true, [], true,
            new PruebasGeneralesMovilDto(finalizado, errorCritico, [new LecturaGeneralMovilDto(1, 10m, 10m, 0m, 5m, resultado, false)], []), null, null!, null!);
        Assert.Equal(esperado, TW.Intranet.Infraestructura.Adaptadores.HojaCertificadoPdf.Conforme(c));
    }

    [Theory]
    [InlineData("mantenimiento", "INFORME DE MANTENIMIENTO Y AJUSTE")]
    [InlineData("servicio", "INFORME DE SERVICIO")]
    public void El_titulo_sigue_al_formato(string formato, string titulo)
        => Assert.Equal(titulo, HojaCabeceraPdf.Titulo(new DatosInformeMovilDto(1, "OS-1", "OS", null, null, null, false, true, null, null, null, null, null, null, null,
            null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, formato)));

    [Theory]
    [InlineData("MANTENIMIENTO_CORR", "correctivo")]
    [InlineData("REPARACION", "correctivo")]
    [InlineData("INSTALACION", "instalacion")]
    [InlineData("VERIFICACION", "asistencia")]
    [InlineData("DIAGNOSTICO", "otro")]
    [InlineData(null, "otro")]
    public void Casilla_de_motivo(string? trabajo, string casilla) => Assert.Equal(casilla, HojaCabeceraPdf.Motivo(trabajo));
}
