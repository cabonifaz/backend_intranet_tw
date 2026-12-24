using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using Xunit;

namespace TW.Intranet.Pruebas;

public class EditarCorrelativoPruebas
{
    private sealed class RepoFalso : ICorrelativosMovilRepositorio
    {
        public (long Ticket, string? Codigo, long? Resp)? Llamada;
        public (long Resp, string? Texto)? Asignada;
        public Task<RespuestaDto<CorrelativoEditadoDto>> EditarAsync(long idUsuario, long idTicket, string? correlativo, long? idResponsable, string? responsableTexto, CancellationToken ct)
        {
            Llamada = (idTicket, correlativo, idResponsable);
            return Task.FromResult(new RespuestaDto<CorrelativoEditadoDto>(2, "ok", new CorrelativoEditadoDto(idTicket, "TK-MET-00001", "asignado", correlativo ?? "CC-0001-2026", idResponsable, null, null)));
        }
        public Task<RespuestaDto<SolicitudCorrelativoDto>> ObtenerSolicitudAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) => throw new NotImplementedException();
        public Task<RespuestaDto<CorrelativosJefaturaDto>> ObtenerPanelJefaturaAsync(long idUsuario, CancellationToken ct) => throw new NotImplementedException();
        public Task<RespuestaDto<AsignacionCorrelativoDto>> AsignarAsync(long idUsuario, long idTicket, string? correlativo, long idResponsable, string? responsableTexto, CancellationToken ct)
        {
            Asignada = (idResponsable, responsableTexto);
            return Task.FromResult(new RespuestaDto<AsignacionCorrelativoDto>(2, "ok", new AsignacionCorrelativoDto(idTicket, "TK-MET-00001", "asignado", correlativo ?? "", null, null, null, null)));
        }
        public Task<RespuestaDto<TicketCreadoDto>> SolicitarAsync(long idUsuario, long idOs, long idOsEquipo, int idTipo, string? obs, string? tipoOtro, CancellationToken ct) => throw new NotImplementedException();
        public Task<RespuestaDto<IReadOnlyList<TicketCorrelativoDto>>> ObtenerTicketsAsync(long idUsuario, string filtro, long? idOs, CancellationToken ct) => throw new NotImplementedException();
        public Task<RespuestaDto<CertificadoGuardadoDto>> GuardarCertificadoAsync(long idUsuario, long idOs, long idOsEquipo, string codigo, CancellationToken ct) => throw new NotImplementedException();
        public Task<RespuestaDto<CorrelativoAnticipadoDto>> ObtenerAnticipadoAsync(long idUsuario, long idOs, CancellationToken ct) => throw new NotImplementedException();
        public Task<RespuestaDto<TicketCreadoDto>> SolicitarAnticipadoAsync(long idUsuario, long idOs, long idOsEquipo, int idTipo, string? obs, string? tipoOtro, CancellationToken ct) => throw new NotImplementedException();
        public Task<RespuestaDto<ReservaGeneradaDto>> GenerarReservaAsync(long idUsuario, string alcance, CancellationToken ct) => throw new NotImplementedException();
    }

    private static (CorrelativosJefaturaMovilCasoDeUso Caso, RepoFalso Repo) Armar() { var r = new RepoFalso(); return (new CorrelativosJefaturaMovilCasoDeUso(r), r); }

    [Fact]
    public async Task Sin_cambios_no_llega_al_repositorio()
    {
        var (caso, repo) = Armar();
        var r = await caso.EditarAsync(1, 5, new EditarCorrelativoDto());
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Llamada);
    }

    [Theory]
    [InlineData("CC-12-2026")]
    [InlineData("xx-0001/26")]
    [InlineData("2026-A-15")]
    public async Task El_formato_del_correlativo_es_libre_y_se_guarda_en_mayusculas(string codigo)
    {
        var (caso, repo) = Armar();
        var r = await caso.EditarAsync(1, 5, new EditarCorrelativoDto { Correlativo = codigo });
        Assert.NotNull(repo.Llamada);
        Assert.Equal(codigo.ToUpperInvariant(), ValidacionCorrelativos.NormalizarCorrelativo(codigo).Codigo);
    }

    [Fact]
    public async Task Un_correlativo_de_mas_de_20_caracteres_se_rechaza()
    {
        var (caso, repo) = Armar();
        var r = await caso.EditarAsync(1, 5, new EditarCorrelativoDto { Correlativo = new string('A', 21) });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Llamada);
    }

    [Fact]
    public async Task Asignar_sin_elegir_el_responsable_se_rechaza_antes_del_correlativo()
    {
        var (caso, _) = Armar();
        foreach (var id in new long?[] { null, 0, -3 })
        {
            var r = await caso.AsignarAsync(1, 5, new AsignarCorrelativoDto { Correlativo = "CC-0001-2026", IdResponsable = id });
            Assert.Equal(1, r.IdTipoMensaje);
            Assert.Equal("Elige o escribe el responsable del correlativo.", r.Mensaje);
        }
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    public async Task Asignar_sin_escribir_el_correlativo_se_rechaza_porque_el_sistema_no_sugiere_ninguno(string? codigo)
    {
        var (caso, _) = Armar();
        var r = await caso.AsignarAsync(1, 5, new AsignarCorrelativoDto { Correlativo = codigo, IdResponsable = 11 });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal("Escribe el correlativo.", r.Mensaje);
    }

    [Fact]
    public async Task Asignar_con_responsable_escrito_a_mano_envia_el_texto_y_ninguna_persona()
    {
        var (caso, repo) = Armar();
        var r = await caso.AsignarAsync(1, 5, new AsignarCorrelativoDto { Correlativo = "A", Responsable = "  AC  " });
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal((0L, (string?)"AC"), repo.Asignada);
    }

    [Fact]
    public async Task Asignar_con_persona_y_texto_gana_la_persona()
    {
        var (caso, repo) = Armar();
        await caso.AsignarAsync(1, 5, new AsignarCorrelativoDto { Correlativo = "B", IdResponsable = 11, Responsable = "AC" });
        Assert.Equal((11L, (string?)null), repo.Asignada);
    }

    [Fact]
    public async Task Responsable_escrito_de_mas_de_cien_caracteres_se_rechaza()
    {
        var (caso, repo) = Armar();
        var r = await caso.AsignarAsync(1, 5, new AsignarCorrelativoDto { Correlativo = "A", Responsable = new string('x', 101) });
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Asignada);
    }

    [Fact]
    public async Task Un_responsable_invalido_se_rechaza()
    {
        var (caso, repo) = Armar();
        Assert.Equal(1, (await caso.EditarAsync(1, 5, new EditarCorrelativoDto { IdResponsable = 0 })).IdTipoMensaje);
        Assert.Null(repo.Llamada);
    }

    [Fact]
    public async Task Correlativo_y_responsable_llegan_normalizados()
    {
        var (caso, repo) = Armar();
        var r = await caso.EditarAsync(1, 5, new EditarCorrelativoDto { Correlativo = " cc-0042-2026 ", IdResponsable = 9 });
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal((5L, "CC-0042-2026", (long?)9), repo.Llamada);
    }

    [Fact]
    public async Task Solo_el_responsable_tambien_se_puede_cambiar()
    {
        var (caso, repo) = Armar();
        await caso.EditarAsync(1, 5, new EditarCorrelativoDto { IdResponsable = 7 });
        Assert.Equal((5L, (string?)null, (long?)7), repo.Llamada);
    }
}
