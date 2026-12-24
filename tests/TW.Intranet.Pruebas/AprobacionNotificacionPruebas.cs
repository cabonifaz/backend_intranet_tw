using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using Xunit;

namespace TW.Intranet.Pruebas;

public class AprobacionNotificacionPruebas
{
    private sealed class RepoFalso : IAprobacionNotificacionRepositorio
    {
        public (long Notificacion, bool Aprobar, string? Comentario)? Llamada;
        public Task<RespuestaDto<AprobacionNotificacionDto>> ObtenerAsync(long idUsuario, long idNotificacion, CancellationToken ct) =>
            Task.FromResult(new RespuestaDto<AprobacionNotificacionDto>(2, "OK"));
        public Task<RespuestaDto<bool>> ResolverAsync(long idUsuario, long idNotificacion, bool aprobar, string? comentario, CancellationToken ct)
        {
            Llamada = (idNotificacion, aprobar, comentario);
            return Task.FromResult(new RespuestaDto<bool>(2, "OK", true));
        }
    }

    [Fact]
    public async Task Aprobar_llega_al_repositorio_con_el_comentario_limpio()
    {
        var repo = new RepoFalso();
        var r = await new ResolverAprobacionNotificacionCasoDeUso(repo).EjecutarAsync(5, 20, new ResolverAutorizacionSalidaDto(true, "  Conforme.  "));
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal((20L, true, "Conforme."), repo.Llamada);
    }

    [Fact]
    public async Task Rechazar_exige_motivo_y_no_pasa_de_500_caracteres()
    {
        var repo = new RepoFalso();
        var caso = new ResolverAprobacionNotificacionCasoDeUso(repo);
        Assert.Equal(1, (await caso.EjecutarAsync(5, 20, new ResolverAutorizacionSalidaDto(false, "  "))).IdTipoMensaje);
        Assert.Equal(1, (await caso.EjecutarAsync(5, 20, new ResolverAutorizacionSalidaDto(true, new string('a', 501)))).IdTipoMensaje);
        Assert.Null(repo.Llamada);
    }

    [Theory]
    [InlineData(0, 20)]
    [InlineData(5, 0)]
    public async Task Sin_usuario_o_notificacion_no_se_consulta(long usuario, long notificacion)
    {
        var repo = new RepoFalso();
        Assert.Equal(1, (await new ObtenerAprobacionNotificacionCasoDeUso(repo).EjecutarAsync(usuario, notificacion)).IdTipoMensaje);
        Assert.Equal(1, (await new ResolverAprobacionNotificacionCasoDeUso(repo).EjecutarAsync(usuario, notificacion, new ResolverAutorizacionSalidaDto(true, null))).IdTipoMensaje);
        Assert.Null(repo.Llamada);
    }
}
