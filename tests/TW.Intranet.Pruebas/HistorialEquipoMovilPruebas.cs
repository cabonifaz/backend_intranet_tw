using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Pruebas;

public class HistorialEquipoMovilPruebas
{
    private sealed class RepoFalso : IHistorialEquipoMovilRepositorio
    {
        public (long Usuario, long Os, long Equipo)? Pedido { get; private set; }

        public Task<RespuestaDto<HistorialEquipoMovilDto>> ObtenerAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct)
        {
            Pedido = (idUsuario, idOs, idOsEquipo);
            return Task.FromResult(new RespuestaDto<HistorialEquipoMovilDto>(2, "OK", new HistorialEquipoMovilDto(new("Balanza", null, null, null, null, null), [])));
        }
    }

    [Theory]
    [InlineData(0, 1, 2)]
    [InlineData(5, 0, 2)]
    [InlineData(5, 1, 0)]
    public async Task Sin_usuario_servicio_o_equipo_no_consulta(long usuario, long os, long equipo)
    {
        var repo = new RepoFalso();

        var r = await new ObtenerHistorialEquipoMovilCasoDeUso(repo).EjecutarAsync(usuario, os, equipo);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Pedido);
    }

    [Fact]
    public async Task Consulta_con_el_usuario_de_la_sesion()
    {
        var repo = new RepoFalso();

        var r = await new ObtenerHistorialEquipoMovilCasoDeUso(repo).EjecutarAsync(5, 1, 2);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal((5, 1, 2), repo.Pedido);
    }
}
