using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Pruebas;

/// <summary>App Mobile M18 — Evaluaciones de Servicio Técnico: validación de entrada de los casos de uso (las reglas de estado viven en el SP).</summary>
public class EvaluacionesMovilPruebas
{
    private class RepoFalso : IEvaluacionesMovilRepositorio
    {
        public int Llamadas { get; private set; }
        public string? Accion { get; private set; }
        public string? Observacion { get; private set; }
        public DateTime? Captura { get; private set; }

        public Task<RespuestaDto<List<EvaluacionMovilDto>>> ObtenerAsync(long idUsuario, CancellationToken ct)
        {
            Llamadas++;
            return Task.FromResult(new RespuestaDto<List<EvaluacionMovilDto>>(2, "Éxito.", []));
        }

        public Task<RespuestaDto<ResultadoEstadoEvaluacionMovilDto>> CambiarEstadoAsync(
            long idUsuario, long idEvaluacion, string accion, string? observacion, DateTime? capturadoUtc, CancellationToken ct)
        {
            Llamadas++;
            Accion = accion;
            Observacion = observacion;
            Captura = capturadoUtc;
            return Task.FromResult(new RespuestaDto<ResultadoEstadoEvaluacionMovilDto>(2, "OK", new(idEvaluacion, "en_ejecucion", false, false)));
        }
    }

    [Fact]
    public async Task Lista_rechaza_usuario_invalido_sin_llegar_a_la_base()
    {
        var repo = new RepoFalso();
        var r = await new ObtenerEvaluacionesMovilCasoDeUso(repo).EjecutarAsync(0);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    [Theory]
    [InlineData(0, 5, "iniciar")]
    [InlineData(7, 0, "iniciar")]
    [InlineData(7, 5, "pausar")]
    [InlineData(7, 5, null)]
    [InlineData(7, 5, "")]
    public async Task Cambiar_estado_rechaza_datos_invalidos(long usuario, long evaluacion, string? accion)
    {
        var repo = new RepoFalso();
        var r = await new CambiarEstadoEvaluacionMovilCasoDeUso(repo).EjecutarAsync(usuario, evaluacion, accion, null);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    [Fact]
    public async Task Observacion_de_mas_de_500_caracteres_se_rechaza()
    {
        var repo = new RepoFalso();
        var r = await new CambiarEstadoEvaluacionMovilCasoDeUso(repo)
            .EjecutarAsync(7, 5, "finalizar", new PeticionEstadoEvaluacionMovilDto { Observacion = new string('a', 501) });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    [Fact]
    public async Task Finalizar_envia_la_observacion_limpia_y_la_hora_capturada_en_utc()
    {
        var repo = new RepoFalso();
        var r = await new CambiarEstadoEvaluacionMovilCasoDeUso(repo).EjecutarAsync(7, 5, " FINALIZAR ",
            new PeticionEstadoEvaluacionMovilDto { Observacion = "  Todo conforme  ", CapturadoEn = "2026-12-28T20:15:00.000Z" });
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal("finalizar", repo.Accion);
        Assert.Equal("Todo conforme", repo.Observacion);
        Assert.Equal(new DateTime(2026, 12, 28, 20, 15, 0), repo.Captura);
    }

    [Fact]
    public async Task Iniciar_ignora_la_observacion()
    {
        var repo = new RepoFalso();
        await new CambiarEstadoEvaluacionMovilCasoDeUso(repo).EjecutarAsync(7, 5, "iniciar", new PeticionEstadoEvaluacionMovilDto { Observacion = "no aplica" });
        Assert.Equal("iniciar", repo.Accion);
        Assert.Null(repo.Observacion);
    }

    [Fact]
    public async Task Hora_capturada_invalida_se_manda_vacia_y_vale_la_del_servidor()
    {
        var repo = new RepoFalso();
        await new CambiarEstadoEvaluacionMovilCasoDeUso(repo).EjecutarAsync(7, 5, "iniciar", new PeticionEstadoEvaluacionMovilDto { CapturadoEn = "mañana" });
        Assert.Null(repo.Captura);
    }
}
