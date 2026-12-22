using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using Xunit;

namespace TW.Intranet.Pruebas;

public class ReprogramacionOsPruebas
{
    private sealed class RepoFalso : IReprogramacionOsMovilRepositorio
    {
        public (long Os, DateOnly Fecha, TimeOnly Ini, TimeOnly Fin, string Motivo)? Llamada;
        public Task<RespuestaDto<ReprogramacionOsMovilDto>> ObtenerAsync(long idUsuario, long idOs, CancellationToken ct) =>
            Task.FromResult(new RespuestaDto<ReprogramacionOsMovilDto>(2, "OK"));
        public Task<RespuestaDto<bool>> SolicitarAsync(long idUsuario, long idOs, DateOnly fecha, TimeOnly horaInicio, TimeOnly horaFin, string motivo, CancellationToken ct)
        {
            Llamada = (idOs, fecha, horaInicio, horaFin, motivo);
            return Task.FromResult(new RespuestaDto<bool>(2, "OK", true));
        }
    }

    private static (ReprogramacionOsMovilCasoDeUso Caso, RepoFalso Repo) Armar()
    {
        var repo = new RepoFalso();
        return (new ReprogramacionOsMovilCasoDeUso(repo), repo);
    }

    private static PeticionReprogramacionOsMovilDto Valida() => new("2026-12-28", "08:00", "12:30", "Faltó tiempo para los equipos restantes.");

    [Fact]
    public async Task Una_propuesta_valida_llega_al_repositorio_limpia()
    {
        var (caso, repo) = Armar();
        var r = await caso.SolicitarAsync(3, 9, Valida() with { Motivo = "  Faltó tiempo.  " });
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal((9, new DateOnly(2026, 12, 28), new TimeOnly(8, 0), new TimeOnly(12, 30), "Faltó tiempo."), repo.Llamada);
    }

    [Theory]
    [InlineData(null, "08:00", "12:00", "Motivo")]
    [InlineData("28/12/2026", "08:00", "12:00", "Motivo")]
    [InlineData("2026-12-28", null, "12:00", "Motivo")]
    [InlineData("2026-12-28", "8am", "12:00", "Motivo")]
    [InlineData("2026-12-28", "12:00", "08:00", "Motivo")]
    [InlineData("2026-12-28", "08:00", "08:00", "Motivo")]
    [InlineData("2026-12-28", "08:00", "12:00", "ab")]
    [InlineData("2026-12-28", "08:00", "12:00", "   ")]
    public async Task Una_propuesta_incompleta_o_incoherente_no_llega_al_repositorio(string? fecha, string? ini, string? fin, string? motivo)
    {
        var (caso, repo) = Armar();
        var r = await caso.SolicitarAsync(3, 9, new PeticionReprogramacionOsMovilDto(fecha, ini, fin, motivo));
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Llamada);
    }

    [Fact]
    public async Task Un_motivo_de_mas_de_500_caracteres_se_rechaza()
    {
        var (caso, repo) = Armar();
        var r = await caso.SolicitarAsync(3, 9, Valida() with { Motivo = new string('a', 501) });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Llamada);
    }

    [Theory]
    [InlineData(0, 9)]
    [InlineData(3, 0)]
    public async Task Sin_usuario_o_servicio_no_se_consulta(long usuario, long os)
    {
        var (caso, repo) = Armar();
        Assert.Equal(1, (await caso.ObtenerAsync(usuario, os)).IdTipoMensaje);
        Assert.Equal(1, (await caso.SolicitarAsync(usuario, os, Valida())).IdTipoMensaje);
        Assert.Null(repo.Llamada);
    }

    [Fact]
    public async Task La_reprogramacion_es_un_tipo_de_aprobacion_del_jefe()
    {
        Assert.Contains("reprogramacion", EntradaAprobacionJefeMovil.Tipos);
        var repo = new GastosMovilRepoFalso();
        var caso = new ResolverAprobacionJefeMovilCasoDeUso(repo);
        var r = await caso.EjecutarAsync(5, "reprogramacion", 12, new ResolverAutorizacionSalidaDto(true, null));
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(1, repo.Reprogramaciones);
        // Rechazar sin motivo no llega al repositorio
        var sin = await caso.EjecutarAsync(5, "reprogramacion", 12, new ResolverAutorizacionSalidaDto(false, null));
        Assert.Equal(1, sin.IdTipoMensaje);
        Assert.Equal(1, repo.Reprogramaciones);
    }
}
