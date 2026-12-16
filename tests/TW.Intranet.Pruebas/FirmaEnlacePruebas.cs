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
        public Task<RespuestaDto<EnlaceFirmaDto>> CrearAsync(long idUsuario, long idOs, string token, CancellationToken ct, long? idProgramacion = null) =>
            Task.FromResult(new RespuestaDto<EnlaceFirmaDto>(2, "Éxito.", new EnlaceFirmaDto(token, null, "OS-1")));
        public Task<RespuestaDto<EnlaceFirmaDto>> CrearResponsableAsync(long idUsuario, long idOs, string clave, string token, CancellationToken ct, long? idProgramacion = null) =>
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

    private sealed class EnlaceValido : IFirmaEnlaceRepositorio
    {
        public Task<RespuestaDto<ContextoFirmaPublicaDto>> ObtenerAsync(string token, CancellationToken ct) =>
            Task.FromResult(new RespuestaDto<ContextoFirmaPublicaDto>(2, "Éxito.", new ContextoFirmaPublicaDto(9, 7, null,
                new FirmaPublicaDto("conformidad", "OS-1", "Cliente", null, [new InformeFirmaPublicaDto(3, "0001-2026", "Balanza", null)]))));
        public Task<RespuestaDto<EnlaceFirmaDto>> CrearAsync(long idUsuario, long idOs, string token, CancellationToken ct, long? idProgramacion = null) => throw new NotSupportedException();
        public Task<RespuestaDto<EnlaceFirmaDto>> CrearResponsableAsync(long idUsuario, long idOs, string clave, string token, CancellationToken ct, long? idProgramacion = null) => throw new NotSupportedException();
        public Task<RespuestaDto<FirmanteEnlaceDto>> FirmarAsync(string token, string trazos, string hash, string nombre, string? ip, CancellationToken ct) => throw new NotSupportedException();
    }

    private sealed class PanelFalso : IEvidenciasMovilRepositorio
    {
        private static EvidenciaMovilDto Toma(int orden, string nombre, long id, string estado, bool video = false) =>
            new(orden, nombre, nombre, "", false, video ? "video" : "foto", estado, id, 1, video, null, 1, null, null, null, null, 0, null, null, video, TieneFoto: true);

        public Task<RespuestaDto<EvidenciasMovilDto>> ObtenerAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct, bool previo = false) =>
            Task.FromResult(new RespuestaDto<EvidenciasMovilDto>(2, "OK", new EvidenciasMovilDto(
                new CabeceraEvidenciasMovilDto(9, 3, "OS-1", "Balanza", 1, null, null, null, null, null, null, "finalizado", false, null, 9, 0, 0, 0, 0, false),
                [Toma(1, "Inicial", 10, "aprobada"), Toma(2, "Desmontaje", 11, "rechazada"), Toma(3, "Encendido", 12, "forzada", video: true)],
                [new AdicionalEvidenciaMovilDto(13, 1, null, "Vista lateral")])));

        public Task<RespuestaDto<ArchivoEvidenciaMovilDto>> ObtenerArchivoAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, CancellationToken ct) =>
            Task.FromResult(new RespuestaDto<ArchivoEvidenciaMovilDto>(2, "OK",
                idEvidencia == 12 ? new ArchivoEvidenciaMovilDto("12.mp4", "12.jpg", true) : new ArchivoEvidenciaMovilDto($"{idEvidencia}.jpg", null, false)));

        public Task<RespuestaDto<ResultadoEvidenciaMovilDto>> RegistrarAsync(long idUsuario, long idOs, long idOsEquipo, string codigo, int pagina, string? rutaArchivo, string? rutaCuadro,
            decimal? duracionSeg, decimal? latitud, decimal? longitud, decimal? precision, DateTime? capturadoUtc, string? qrTexto, ResultadoValidacionEvidenciaIa ia, CancellationToken ct) => throw new NotSupportedException();
        public Task<RespuestaDto<ResultadoForzarEvidenciaMovilDto>> ForzarAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, string motivo, CancellationToken ct) => throw new NotSupportedException();
        public Task<RespuestaDto<object>> QuitarAdicionalAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, CancellationToken ct) => throw new NotSupportedException();
        public Task<RespuestaDto<object>> ComentarAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, string? comentario, CancellationToken ct) => throw new NotSupportedException();
    }

    private sealed class PdfClienteFalso : IGeneradorInformeClientePdf
    {
        public DatosInformeClientePdf? Datos;
        public byte[] Generar(DatosInformeClientePdf datos) { Datos = datos; return [1]; }
    }

    private static (InformePublicoPdfCasoDeUso Caso, PdfClienteFalso Pdf) InformeCliente()
    {
        var almacen = new AlmacenFalso();
        foreach (var ruta in new[] { "5.jpg", "10.jpg", "11.jpg", "12.jpg", "13.jpg" }) almacen.Archivos[ruta] = [0xFF, 0xD8, 0xFF, 0, 0, 0, 0, 0, 0, 0];
        var pdf = new PdfClienteFalso();
        var informes = new InformeCabeceraRepoFalso(new(2, "Éxito.", PreInformeMovilPruebas.Completa()));
        return (new InformePublicoPdfCasoDeUso(new ObtenerFirmaPublicaCasoDeUso(new EnlaceValido()), informes, new PanelFalso(), almacen, pdf), pdf);
    }

    [Fact]
    public async Task El_pdf_del_cliente_lleva_lo_registrado_con_las_fotos_validas()
    {
        var (caso, pdf) = InformeCliente();
        var r = await caso.EjecutarAsync(ReglasEnlaceFirma.NuevoToken(), 3);

        Assert.Equal(2, r.IdTipoMensaje);
        // La rechazada no sale; del video sale su cuadro
        Assert.Equal(["Inicial", "Encendido (imagen del video)", "Foto adicional 1"], pdf.Datos!.Fotos.Select(f => f.Titulo));
        Assert.Equal("Vista lateral", pdf.Datos.Fotos[2].Comentario);
        Assert.Equal([5L], pdf.Datos.FotosFalla.Keys);
    }

    [Fact]
    public async Task El_enlace_no_abre_informes_de_otro_servicio()
    {
        var (caso, pdf) = InformeCliente();
        var r = await caso.EjecutarAsync(ReglasEnlaceFirma.NuevoToken(), 99);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(pdf.Datos);
    }
}
