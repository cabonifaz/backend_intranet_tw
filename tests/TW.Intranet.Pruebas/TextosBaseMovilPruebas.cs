using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Adaptadores;

namespace TW.Intranet.Pruebas;

/// <summary>Repositorio de textos base falso: devuelve el texto configurado por categoría (o ninguno).</summary>
internal sealed class TextosBaseRepoFalso(Dictionary<string, (string Nombre, string Texto)>? textos = null) : ITextosBaseRepositorio
{
    public List<string> Pedidas { get; } = [];

    public Task<RespuestaDto<TextoBasePredeterminadoDto?>> ObtenerTextoBasePredeterminadoAsync(string tipoCategoria, CancellationToken ct)
    {
        Pedidas.Add(tipoCategoria);
        return Task.FromResult(textos is not null && textos.TryGetValue(tipoCategoria, out var t)
            ? new RespuestaDto<TextoBasePredeterminadoDto?>(2, "OK", new TextoBasePredeterminadoDto(1, "TXT", t.Nombre, t.Texto))
            : new RespuestaDto<TextoBasePredeterminadoDto?>(2, "OK", null));
    }

    public Task<RespuestaDto<TextosBasePaginadoDto>> ObtenerTextosBaseAsync(string? busqueda, string? tipoCategoria, string? estado, bool soloPredeterminados, int pagina, int porPagina, CancellationToken ct) => throw new NotImplementedException();
    public Task<RespuestaDto<TextoBaseDetalleDto>> ObtenerTextoBasePorIdAsync(long idTextoBase, CancellationToken ct) => throw new NotImplementedException();
    public Task<RespuestaDto<long>> GuardarTextoBaseAsync(GuardarTextoBaseDto dto, long idUsuario, CancellationToken ct) => throw new NotImplementedException();
    public Task<RespuestaDto<object>> CambiarEstadoTextoBaseAsync(long idTextoBase, string estado, long idUsuario, CancellationToken ct) => throw new NotImplementedException();
}

/// <summary>#4512 Fase D: los correos de la constancia de recepción de OM y el PDF de la constancia de servicio leen los textos base de la intranet; sin texto configurado quedan como siempre.</summary>
public class TextosBaseMovilPruebas
{
    static TextosBaseMovilPruebas() => QuestPDF.Settings.License = LicenseType.Community;

    private static (RegistrarRecepcionOmMovilCasoDeUso Caso, EnviadorCorreoFalso Correo) ArmarRecepcion(TextosBaseRepoFalso textos)
    {
        var repo = new RecepcionOmRepoFalso();
        var datos = PruebasRecepcionOm.Constancia();
        repo.RespuestaConstancia = new(2, "OK", datos with { Cabecera = datos.Cabecera with { EnvioActivo = true, ContactoCorreo = "c@x.com" } });
        var correo = new EnviadorCorreoFalso(true);
        var emitir = new EmitirConstanciaRecepcionOmMovilCasoDeUso(repo, new GeneradorRecepcionFalso(), new AlmacenFalso(), new NotificadorCorreo(correo, new CorreoRepoFalso()),
                                                                   new ResolverTextoBaseCliente(textos));
        return (new RegistrarRecepcionOmMovilCasoDeUso(repo, emitir), correo);
    }

    [Fact]
    public async Task El_correo_de_recepcion_usa_el_texto_base_con_sus_variables()
    {
        var textos = new TextosBaseRepoFalso(new() { [CategoriasTextoBaseCliente.RecepcionOmCorreo] = ("Recibimos tus instrumentos {Orden}", "Hola {Contacto}, recibimos la guía {Guia} de {Cliente}.") });
        var (caso, correo) = ArmarRecepcion(textos);

        await caso.EjecutarAsync(5, 1, PruebasRecepcionOm.Peticion());

        Assert.Equal(1, correo.Enviados);
        Assert.StartsWith("Recibimos tus instrumentos ", correo.Ultimo!.Asunto);
        Assert.DoesNotContain("{", correo.Ultimo.Asunto);
        Assert.Contains("recibimos la guía", correo.Ultimo.Texto);
        Assert.DoesNotContain("{Guia}", correo.Ultimo.Texto);
        Assert.Contains(CategoriasTextoBaseCliente.RecepcionOmCorreo, textos.Pedidas);
    }

    [Fact]
    public async Task Sin_texto_base_el_correo_de_recepcion_sale_como_siempre()
    {
        var (caso, correo) = ArmarRecepcion(new TextosBaseRepoFalso());

        await caso.EjecutarAsync(5, 1, PruebasRecepcionOm.Peticion());

        Assert.Equal(1, correo.Enviados);
        Assert.StartsWith("Constancia de recepción ", correo.Ultimo!.Asunto);
        Assert.Contains("Adjuntamos la constancia de recepción", correo.Ultimo.Texto);
    }

    [Fact]
    public async Task Si_falla_la_lectura_del_texto_base_el_correo_sale_como_siempre()
    {
        var repo = new RecepcionOmRepoFalso();
        var datos = PruebasRecepcionOm.Constancia();
        repo.RespuestaConstancia = new(2, "OK", datos with { Cabecera = datos.Cabecera with { EnvioActivo = true, ContactoCorreo = "c@x.com" } });
        var correo = new EnviadorCorreoFalso(true);
        var emitir = new EmitirConstanciaRecepcionOmMovilCasoDeUso(repo, new GeneradorRecepcionFalso(), new AlmacenFalso(), new NotificadorCorreo(correo, new CorreoRepoFalso()),
                                                                   new ResolverTextoBaseCliente(new TextosBaseQueFallaFalso()));

        await new RegistrarRecepcionOmMovilCasoDeUso(repo, emitir).EjecutarAsync(5, 1, PruebasRecepcionOm.Peticion());

        Assert.Equal(1, correo.Enviados);
        Assert.StartsWith("Constancia de recepción ", correo.Ultimo!.Asunto);
    }

    [Fact]
    public void El_texto_del_pdf_de_la_constancia_es_opcional()
    {
        var d = new DatosConstanciaPdf(null!, null!);
        Assert.Null(d.TextoCuerpo);
        Assert.Equal("Hola", (d with { TextoCuerpo = "Hola" }).TextoCuerpo);
    }
}

internal sealed class TextosBaseQueFallaFalso : ITextosBaseRepositorio
{
    public Task<RespuestaDto<TextoBasePredeterminadoDto?>> ObtenerTextoBasePredeterminadoAsync(string tipoCategoria, CancellationToken ct) => throw new InvalidOperationException("sin base de datos");
    public Task<RespuestaDto<TextosBasePaginadoDto>> ObtenerTextosBaseAsync(string? busqueda, string? tipoCategoria, string? estado, bool soloPredeterminados, int pagina, int porPagina, CancellationToken ct) => throw new NotImplementedException();
    public Task<RespuestaDto<TextoBaseDetalleDto>> ObtenerTextoBasePorIdAsync(long idTextoBase, CancellationToken ct) => throw new NotImplementedException();
    public Task<RespuestaDto<long>> GuardarTextoBaseAsync(GuardarTextoBaseDto dto, long idUsuario, CancellationToken ct) => throw new NotImplementedException();
    public Task<RespuestaDto<object>> CambiarEstadoTextoBaseAsync(long idTextoBase, string estado, long idUsuario, CancellationToken ct) => throw new NotImplementedException();
}
