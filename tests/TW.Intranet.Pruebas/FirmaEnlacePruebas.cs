using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using Xunit;

namespace TW.Intranet.Pruebas;

public class FirmaEnlacePruebas
{
    private sealed class RepositorioFalso : IFirmaEnlaceRepositorio
    {
        public int Consultas;
        public Task<RespuestaDto<EnlaceFirmaDto>> CrearAsync(long idUsuario, long idOs, string token, CancellationToken ct) =>
            Task.FromResult(new RespuestaDto<EnlaceFirmaDto>(2, "Éxito.", new EnlaceFirmaDto(token, null, "OS-1")));
        public Task<RespuestaDto<EnlaceFirmaDto>> CrearResponsableAsync(long idUsuario, long idOs, string clave, string token, CancellationToken ct) =>
            CrearAsync(idUsuario, idOs, token, ct);
        public Task<RespuestaDto<ContextoFirmaPublicaDto>> ObtenerAsync(string token, CancellationToken ct)
        {
            Consultas++;
            return Task.FromResult(new RespuestaDto<ContextoFirmaPublicaDto>(1, ReglasEnlaceFirma.NoDisponible));
        }
        public Task<RespuestaDto<FirmanteEnlaceDto>> FirmarAsync(string token, string trazos, string hash, string nombre, string? ip, CancellationToken ct) =>
            throw new InvalidOperationException("No debe llegar a la base de datos.");
    }

    private sealed class QrFalso : IGeneradorQr
    {
        public byte[] Png(string texto) => [1, 2, 3];
    }

    [Fact]
    public void Cada_enlace_lleva_un_codigo_distinto_y_con_la_forma_esperada()
    {
        var a = ReglasEnlaceFirma.NuevoToken();
        var b = ReglasEnlaceFirma.NuevoToken();
        Assert.NotEqual(a, b);
        Assert.True(ReglasEnlaceFirma.TokenValido(a));
        Assert.True(ReglasEnlaceFirma.TokenValido(b));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("corto")]
    [InlineData("../../aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")]
    public async Task Un_codigo_mal_formado_no_consulta_la_base(string? token)
    {
        var repo = new RepositorioFalso();
        var r = await new ObtenerFirmaPublicaCasoDeUso(repo).EjecutarAsync(token);
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Consultas);
    }

    [Fact]
    public async Task El_enlace_se_arma_con_el_dominio_publico_y_su_qr()
    {
        var r = await new CrearEnlaceFirmaMovilCasoDeUso(new RepositorioFalso(), new QrFalso()).EjecutarAsync(7, 9, "https://ejemplo.pe/");
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.StartsWith("https://ejemplo.pe/firma/", r.Datos!.Url);
        Assert.Equal(Convert.ToBase64String(new byte[] { 1, 2, 3 }), r.Datos.QrPng);
    }

    [Fact]
    public async Task Un_responsable_mal_identificado_no_genera_enlace()
    {
        var r = await new CrearEnlaceFirmaMovilCasoDeUso(new RepositorioFalso(), new QrFalso()).EjecutarAsync(7, 9, "https://ejemplo.pe", "no-es-una-clave");
        Assert.Equal(1, r.IdTipoMensaje);
    }

    [Fact]
    public async Task Sin_nombre_no_se_firma()
    {
        var caso = new FirmarEnlaceClienteCasoDeUso(new RepositorioFalso(), null!, null!);
        var r = await caso.EjecutarAsync(ReglasEnlaceFirma.NuevoToken(), new PeticionFirmaEnlaceDto(" ", null), null);
        Assert.Equal(1, r.IdTipoMensaje);
    }
}
