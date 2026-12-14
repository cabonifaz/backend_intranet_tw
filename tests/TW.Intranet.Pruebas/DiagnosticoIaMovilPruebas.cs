using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Pruebas;

internal sealed class RedactorFalso(string? error = null) : IRedactorDiagnosticoIa
{
    public int Llamadas { get; private set; }

    public Task<DiagnosticoRedactadoIa> RedactarAsync(string hechos, CancellationToken ct)
    {
        Llamadas++;
        return Task.FromResult(error is null
            ? new DiagnosticoRedactadoIa("Se revisó el equipo.", "Las pruebas sustentan el resultado.", "Equipo en servicio.", null, "baja", "operativo", false, true, false)
            : new DiagnosticoRedactadoIa(null, null, null, error));
    }
}

internal sealed class RepoDiagnosticoFalso(CabeceraInformeMovilDto cabecera) : IInformeEquipoMovilRepositorio
{
    public CabeceraInformeMovilDto Cabecera { get; private set; } = cabecera;
    public string? Guardado { get; private set; }
    public bool Generado { get; private set; }

    public Task<RespuestaDto<CabeceraInformeMovilDto>> ObtenerCabeceraAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct, bool previo = false) =>
        Task.FromResult(new RespuestaDto<CabeceraInformeMovilDto>(2, "Éxito.", Cabecera));

    public Task<RespuestaDto<object>> GuardarDiagnosticoIaAsync(long idUsuario, long idOs, long idOsEquipo, DiagnosticoInformeMovilDto diagnostico, CancellationToken ct)
    {
        Guardado = diagnostico.Texto;
        Cabecera = Cabecera with { Diagnostico = diagnostico with { Origen = "ia" } };
        return Task.FromResult(new RespuestaDto<object>(2, "Diagnóstico generado con IA."));
    }

    public Task<RespuestaDto<CierreEquipoMovilDto>> ValidarCierreAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) =>
        Task.FromResult(new RespuestaDto<CierreEquipoMovilDto>(2, "Éxito.", new CierreEquipoMovilDto(true, false, null, 1, 1, 0, "en_ejecucion", "Balanza", "OS-1",
            [new EtapaCierreMovilDto(4, "cabecera", "Cabecera del informe", "conforme", "Cabecera completa", [])])));

    public Task<RespuestaDto<InformeGeneradoMovilDto>> GenerarInformeAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct)
    {
        Generado = true;
        return Task.FromResult(new RespuestaDto<InformeGeneradoMovilDto>(2, "Éxito.", new InformeGeneradoMovilDto(1, "0001-2026", "completado", false)));
    }

    public Task<RespuestaDto<List<CabeceraJefaturaMovilDto>>> ListarCabecerasJefaturaAsync(long idUsuario, long idOs, CancellationToken ct) => throw new NotSupportedException();
    public Task<RespuestaDto<CabeceraInformeMovilDto>> ObtenerCabeceraJefaturaAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) => throw new NotSupportedException();
    public Task<RespuestaDto<ResultadoGuardarCabeceraMovilDto>> GuardarCabeceraAsync(long idUsuario, long idOs, long idOsEquipo, string json, CancellationToken ct) => throw new NotSupportedException();
    public Task<RespuestaDto<FotoFallaMovilDto>> RegistrarFotoFallaAsync(long idUsuario, long idOs, long idOsEquipo, string rutaArchivo, decimal? latitud, decimal? longitud, decimal? precision, DateTime? capturadoUtc, CancellationToken ct) => throw new NotSupportedException();
}

/// <summary>Diagnóstico final con IA: resultado de conformidad, guardado, desactualización y bloqueo del informe en la app.</summary>
public class DiagnosticoIaMovilPruebas
{
    private static CabeceraInformeMovilDto Base() => PreInformeMovilPruebas.Completa();

    private static CabeceraInformeMovilDto Limpia()
    {
        var c = Base();
        return c with
        {
            Fallas = [],
            SinFallas = true,
            PruebasGenerales = c.PruebasGenerales with { Excentricidad = [] },
            Diagnostico = c.Diagnostico with { SeveridadGeneral = "baja", EstadoEquipo = "operativo" },
        };
    }

    [Fact]
    public void Resultado_de_conformidad_segun_pruebas_fallas_y_estado()
    {
        Assert.Equal(DiagnosticoMovil.Conforme, DiagnosticoMovil.Conformidad(Limpia()));
        Assert.Equal(DiagnosticoMovil.ConObservaciones, DiagnosticoMovil.Conformidad(Limpia() with { Fallas = Base().Fallas }));
        Assert.Equal(DiagnosticoMovil.NoConforme, DiagnosticoMovil.Conformidad(Base()));   // excentricidad fuera de EMP
        var inoperativo = Limpia() with { Diagnostico = Limpia().Diagnostico with { EstadoEquipo = "inoperativo" } };
        Assert.Equal(DiagnosticoMovil.NoConforme, DiagnosticoMovil.Conformidad(inoperativo));
    }

    [Fact]
    public void La_IA_no_recibe_datos_del_cliente()
    {
        var hechos = DiagnosticoMovil.Hechos(Base());
        foreach (var dato in new[] { "ANTAMINA", "20330262428", "Carlos Mendoza", "Luis Pérez", "Pedro", "c@x.com" }) Assert.DoesNotContain(dato, hechos);
        Assert.Contains("Celda con humedad", hechos);
    }

    [Fact]
    public async Task Genera_guarda_y_queda_al_dia_hasta_que_cambian_los_datos()
    {
        var repo = new RepoDiagnosticoFalso(Limpia());
        var r = await new GenerarDiagnosticoIaMovilCasoDeUso(repo, new RedactorFalso()).EjecutarAsync(5, 1, 2);

        Assert.True(r.Datos!.Disponible);
        Assert.StartsWith("Resultado de conformidad: CONFORME.", repo.Guardado);
        Assert.False(r.Datos.Cabecera!.Diagnostico.Desactualizado);
        Assert.Null(DiagnosticoMovil.Pendiente(repo.Cabecera));
        Assert.Equal(DiagnosticoMovil.AvisoDesactualizado, DiagnosticoMovil.Pendiente(repo.Cabecera with { ComentarioPruebas = "Otro dato" }));
    }

    [Fact]
    public async Task Si_la_IA_no_responde_no_guarda_y_deja_escribir()
    {
        var repo = new RepoDiagnosticoFalso(Limpia());
        var r = await new GenerarDiagnosticoIaMovilCasoDeUso(repo, new RedactorFalso("La IA tardó demasiado.")).EjecutarAsync(5, 1, 2);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.False(r.Datos!.Disponible);
        Assert.Null(repo.Guardado);
    }

    [Fact]
    public async Task Exige_ensayos_finalizados()
    {
        var c = Limpia();
        var repo = new RepoDiagnosticoFalso(c with { PruebasGenerales = c.PruebasGenerales with { Finalizado = false } });
        var r = await new GenerarDiagnosticoIaMovilCasoDeUso(repo, new RedactorFalso()).EjecutarAsync(5, 1, 2);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Guardado);
    }

    [Fact]
    public async Task La_app_no_genera_el_informe_sin_diagnostico_y_la_intranet_si()
    {
        var repo = new RepoDiagnosticoFalso(Limpia());

        var cierre = await new ValidarCierreEquipoMovilCasoDeUso(repo).EjecutarAsync(5, 1, 2, exigirDiagnostico: true);
        Assert.False(cierre.Datos!.PuedeGenerar);
        Assert.Equal([DiagnosticoMovil.AvisoFalta], cierre.Datos.Etapas[0].Pendientes);
        var app = await new GenerarInformeEquipoMovilCasoDeUso(repo).EjecutarAsync(5, 1, 2, exigirDiagnostico: true);
        Assert.Equal(1, app.IdTipoMensaje);
        Assert.False(repo.Generado);

        Assert.True((await new ValidarCierreEquipoMovilCasoDeUso(repo).EjecutarAsync(5, 1, 2)).Datos!.PuedeGenerar);
        Assert.Equal(2, (await new GenerarInformeEquipoMovilCasoDeUso(repo).EjecutarAsync(5, 1, 2)).IdTipoMensaje);
    }

    [Fact]
    public async Task Antes_del_cierre_se_elabora_solo_una_vez_y_respeta_el_escrito_a_mano()
    {
        var redactor = new RedactorFalso();
        var repo = new RepoDiagnosticoFalso(Limpia());
        var caso = new GenerarDiagnosticoIaMovilCasoDeUso(repo, redactor);
        await caso.AsegurarAsync(5, 1, 2);
        await caso.AsegurarAsync(5, 1, 2);
        Assert.Equal(1, redactor.Llamadas);
        Assert.Equal(("baja", "operativo", true), (repo.Cabecera.Diagnostico.SeveridadGeneral, repo.Cabecera.Diagnostico.EstadoEquipo, repo.Cabecera.Diagnostico.Precotizacion));

        var c = Limpia();
        var manual = new RepoDiagnosticoFalso(c with { Diagnostico = c.Diagnostico with { Texto = "Escrito por el técnico sin señal.", Origen = "manual" } });
        await new GenerarDiagnosticoIaMovilCasoDeUso(manual, redactor).AsegurarAsync(5, 1, 2);
        Assert.Equal(1, redactor.Llamadas);
    }

    [Fact]
    public void La_IA_no_puede_bajar_la_severidad_ni_dar_operativo_con_lecturas_fuera_de_EMP()
    {
        var d = DiagnosticoMovil.Ajustar(Base(), new DiagnosticoRedactadoIa(null, "x", null, null, "baja", "operativo"));
        Assert.Equal(("media", "con_observaciones"), (d.SeveridadGeneral, d.EstadoEquipo));
    }

    [Fact]
    public void El_diagnostico_escrito_a_mano_vale_y_exige_un_minimo()
    {
        var c = Limpia();
        Assert.Null(DiagnosticoMovil.Pendiente(c with { Diagnostico = c.Diagnostico with { Texto = "Escrito por el técnico en campo.", Origen = "manual" } }));
        Assert.NotNull(EntradaInformeEquipoMovil.Validar(new GuardarCabeceraInformeMovilDto(null, null, null, null, null, null, null, null, "corto")));
        Assert.Null(EntradaInformeEquipoMovil.Validar(new GuardarCabeceraInformeMovilDto(null, null, null, null, null, null, null, null, "Equipo operativo y calibrado sin novedades.")));
    }
}
