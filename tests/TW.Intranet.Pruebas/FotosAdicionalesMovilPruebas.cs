using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Pruebas;

/// <summary>Repositorio del registro fotográfico: guarda lo que recibe y responde lo configurado.</summary>
internal sealed class EvidenciasRepoFalso : IEvidenciasMovilRepositorio
{
    public bool PuedeRegistrar { get; set; } = true;
    public int Llamadas { get; private set; }
    public (string Codigo, int Pagina, string? Ruta, string IaEstado)? Registrado { get; private set; }
    public long? Quitada { get; private set; }
    /// <summary>Ruta de la foto Inicial ya registrada (null = el equipo todavía no la tiene).</summary>
    public string? RutaInicial { get; set; }
    public (long IdEvidencia, string? Texto)? Comentado { get; private set; }
    public bool FallaComentario { get; set; }
    /// <summary>Evidencias que el servidor aceptó solas (toma sin señal rechazada por la IA).</summary>
    public List<long> ForzadasDiferidas { get; } = [];

    public Task<RespuestaDto<ResultadoForzarEvidenciaMovilDto>> ForzarDiferidaAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, CancellationToken ct)
    {
        ForzadasDiferidas.Add(idEvidencia);
        return Task.FromResult(new RespuestaDto<ResultadoForzarEvidenciaMovilDto>(2, "OK", new ResultadoForzarEvidenciaMovilDto(idEvidencia, DateTime.UtcNow, 0, 1)));
    }

    public Task<RespuestaDto<object>> ComentarAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, string? comentario, CancellationToken ct)
    {
        Llamadas++;
        Comentado = (idEvidencia, comentario);
        return Task.FromResult(FallaComentario ? new RespuestaDto<object>(3, "Error") : new RespuestaDto<object>(2, "Comentario guardado."));
    }

    private RespuestaDto<EvidenciasMovilDto> Panel() => new(2, "OK", new EvidenciasMovilDto(
        new CabeceraEvidenciasMovilDto(1, 2, "OS-000003", "Balanza", 1, null, null, null, null, null, null, "en_ejecucion", PuedeRegistrar, null, 9, 0, 0, 0, 2, false),
        RutaInicial is null ? [] : [new EvidenciaMovilDto(2, "inicial", "Inicial", "", true, "foto", "aprobada", 10, 1, false, null, 1, null, null, null, null, 0, null, null, false)],
        []));

    public Task<RespuestaDto<EvidenciasMovilDto>> ObtenerAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct, bool previo = false) => Task.FromResult(Panel());

    public Task<RespuestaDto<ResultadoEvidenciaMovilDto>> RegistrarAsync(
        long idUsuario, long idOs, long idOsEquipo, string codigo, int pagina, string? rutaArchivo, string? rutaCuadro, decimal? duracionSeg,
        decimal? latitud, decimal? longitud, decimal? precision, DateTime? capturadoUtc, string? qrTexto, ResultadoValidacionEvidenciaIa ia, CancellationToken ct)
    {
        Llamadas++;
        Registrado = (codigo, pagina, rutaArchivo, ia.Estado);
        return Task.FromResult(new RespuestaDto<ResultadoEvidenciaMovilDto>(2, "Foto adicional guardada.", new ResultadoEvidenciaMovilDto(77, ia.Estado, null, 1, null, null, null, "Foto adicional guardada.")));
    }

    public Task<RespuestaDto<ResultadoForzarEvidenciaMovilDto>> ForzarAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, string motivo, CancellationToken ct)
    { Llamadas++; return Task.FromResult(new RespuestaDto<ResultadoForzarEvidenciaMovilDto>(1, "No")); }

    public Task<RespuestaDto<object>> QuitarAdicionalAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, CancellationToken ct)
    { Llamadas++; Quitada = idEvidencia; return Task.FromResult(new RespuestaDto<object>(2, "Foto adicional quitada.")); }

    public Task<RespuestaDto<ArchivoEvidenciaMovilDto>> ObtenerArchivoAsync(long idUsuario, long idOs, long idOsEquipo, long idEvidencia, CancellationToken ct)
    {
        Llamadas++;
        return Task.FromResult(RutaInicial is null
            ? new RespuestaDto<ArchivoEvidenciaMovilDto>(1, "No")
            : new RespuestaDto<ArchivoEvidenciaMovilDto>(2, "OK", new ArchivoEvidenciaMovilDto(RutaInicial, null, false)));
    }
}

internal sealed class ValidadorIaFalso : IValidadorEvidenciaIa
{
    public int Llamadas { get; private set; }
    public string Estado { get; set; } = "aprobada";
    public SolicitudValidacionEvidenciaIa? Ultima { get; private set; }
    public Task<ResultadoValidacionEvidenciaIa> ValidarAsync(SolicitudValidacionEvidenciaIa solicitud, CancellationToken ct)
    { Llamadas++; Ultima = solicitud; return Task.FromResult(new ResultadoValidacionEvidenciaIa(Estado, Estado == "rechazada" ? "Placa ilegible" : null, null)); }
}

/// <summary>Fotos adicionales del Registro fotográfico: extras opcionales, sin IA y fuera de las 9 del panel.</summary>
public class FotosAdicionalesMovilPruebas
{
    private static readonly byte[] Jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0];

    private static CapturaEvidenciaMovilDto Captura(string codigo, int pagina = 1) => new(codigo, pagina, null, null, null, null, null, null);

    private static (RegistrarEvidenciaMovilCasoDeUso Caso, EvidenciasRepoFalso Repo, ValidadorIaFalso Ia, AlmacenFalso Almacen) Armar()
    {
        var repo = new EvidenciasRepoFalso();
        var ia = new ValidadorIaFalso();
        var almacen = new AlmacenFalso();
        return (new RegistrarEvidenciaMovilCasoDeUso(repo, ia, almacen), repo, ia, almacen);
    }

    [Theory]
    [InlineData(true, "forzada", 1)]
    [InlineData(false, "rechazada", 0)]
    public async Task Toma_sin_senal_rechazada_por_la_ia_se_acepta_sola_solo_si_se_pidio(bool aceptarSiRechaza, string estadoFinal, int forzadas)
    {
        var (caso, repo, ia, _) = Armar();
        ia.Estado = "rechazada";
        await using var foto = new MemoryStream(Jpeg);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("placa") with { AceptarSiRechaza = aceptarSiRechaza }, foto, foto.Length, null, 0);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(estadoFinal, r.Datos!.Estado);
        Assert.Equal(forzadas, repo.ForzadasDiferidas.Count);
    }

    [Fact]
    public async Task Toma_sin_senal_aprobada_por_la_ia_no_se_fuerza()
    {
        var (caso, repo, _, _) = Armar();
        await using var foto = new MemoryStream(Jpeg);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("placa") with { AceptarSiRechaza = true }, foto, foto.Length, null, 0);

        Assert.Equal("aprobada", r.Datos!.Estado);
        Assert.Empty(repo.ForzadasDiferidas);
    }

    [Fact]
    public void Adicional_es_un_codigo_valido_y_no_exige_numero_de_hoja()
        => Assert.Null(RegistrarEvidenciaMovilCasoDeUso.Validar(Captura("adicional", 99)));

    [Fact]
    public void El_informe_sigue_limitado_a_diez_hojas()
    {
        Assert.NotNull(RegistrarEvidenciaMovilCasoDeUso.Validar(Captura("informe", 11)));
        Assert.Null(RegistrarEvidenciaMovilCasoDeUso.Validar(Captura("informe", 10)));
    }

    [Fact]
    public void Un_codigo_desconocido_se_rechaza()
        => Assert.NotNull(RegistrarEvidenciaMovilCasoDeUso.Validar(Captura("adicionales")));

    [Fact]
    public async Task Adicional_se_guarda_sin_pasar_por_la_ia_y_queda_omitida()
    {
        var (caso, repo, ia, almacen) = Armar();
        await using var foto = new MemoryStream(Jpeg);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("adicional"), foto, foto.Length, null, 0);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(0, ia.Llamadas);
        Assert.Equal("adicional", repo.Registrado!.Value.Codigo);
        Assert.Equal("omitida", repo.Registrado.Value.IaEstado);
        Assert.Single(almacen.Archivos);
    }

    [Theory]
    [InlineData(1.0, true)]
    [InlineData(5.0, true)]
    [InlineData(0.2, false)]
    [InlineData(6.0, false)]
    [InlineData(null, false)]
    public void El_video_adicional_dura_hasta_cinco_segundos(double? segundos, bool valido)
    {
        var captura = Captura("video_adicional") with { DuracionSeg = (decimal?)segundos };
        Assert.Equal(valido, RegistrarEvidenciaMovilCasoDeUso.Validar(captura) is null);
    }

    [Fact]
    public async Task Video_adicional_se_guarda_como_mp4_con_su_cuadro_y_sin_ia()
    {
        var (caso, repo, ia, almacen) = Armar();
        await using var video = new MemoryStream([0, 0, 0, 24, (byte)'f', (byte)'t', (byte)'y', (byte)'p', 0, 0]);
        await using var cuadro = new MemoryStream(Jpeg);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("video_adicional") with { DuracionSeg = 2m }, video, video.Length, cuadro, cuadro.Length);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(0, ia.Llamadas);
        Assert.EndsWith(".mp4", repo.Registrado!.Value.Ruta);
        Assert.Equal("omitida", repo.Registrado.Value.IaEstado);
        Assert.Equal(2, almacen.Archivos.Count);
    }

    [Fact]
    public async Task Una_evidencia_del_panel_si_pasa_por_la_ia()
    {
        var (caso, repo, ia, _) = Armar();
        await using var foto = new MemoryStream(Jpeg);

        await caso.EjecutarAsync(5, 1, 2, Captura("inicial"), foto, foto.Length, null, 0);

        Assert.Equal(1, ia.Llamadas);
        Assert.Equal("aprobada", repo.Registrado!.Value.IaEstado);
    }

    [Theory]
    [InlineData("final", true)]
    [InlineData("desmontaje", true)]
    [InlineData("placa", false)]
    [InlineData("informe", false)]
    public async Task La_ia_compara_con_la_foto_inicial_solo_las_tomas_del_equipo(string codigo, bool compara)
    {
        var (caso, repo, ia, almacen) = Armar();
        repo.RutaInicial = "evidencias/1/2/inicial.jpg";
        await almacen.GuardarAsync(repo.RutaInicial, new MemoryStream(Jpeg), CancellationToken.None);
        await using var foto = new MemoryStream(Jpeg);

        await caso.EjecutarAsync(5, 1, 2, Captura(codigo), foto, foto.Length, null, 0);

        Assert.Equal(compara, ia.Ultima!.Referencia is not null);
    }

    [Fact]
    public async Task Sin_foto_inicial_no_se_compara_y_no_se_bloquea()
    {
        var (caso, repo, ia, _) = Armar();
        await using var foto = new MemoryStream(Jpeg);

        await caso.EjecutarAsync(5, 1, 2, Captura("final"), foto, foto.Length, null, 0);

        Assert.Null(ia.Ultima!.Referencia);
        Assert.Equal("final", repo.Registrado!.Value.Codigo);
    }

    [Fact]
    public async Task Adicional_que_no_es_jpeg_se_rechaza_y_no_se_guarda()
    {
        var (caso, repo, _, almacen) = Armar();
        await using var archivo = new MemoryStream([1, 2, 3, 4, 5, 6, 7, 8]);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("adicional"), archivo, archivo.Length, null, 0);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Registrado);
        Assert.Empty(almacen.Archivos);
    }

    [Fact]
    public async Task Adicional_con_el_equipo_pausado_no_se_registra()
    {
        var (caso, repo, _, _) = Armar();
        repo.PuedeRegistrar = false;
        await using var foto = new MemoryStream(Jpeg);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("adicional"), foto, foto.Length, null, 0);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Registrado);
    }

    [Fact]
    public async Task Quitar_delega_en_el_sp_y_devuelve_el_panel()
    {
        var repo = new EvidenciasRepoFalso();
        var r = await new QuitarEvidenciaAdicionalMovilCasoDeUso(repo).EjecutarAsync(5, 1, 2, 77);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(77, repo.Quitada);
        Assert.NotNull(r.Datos);
    }

    [Theory]
    [InlineData(0, 1, 2, 3)]
    [InlineData(5, 0, 2, 3)]
    [InlineData(5, 1, 0, 3)]
    [InlineData(5, 1, 2, 0)]
    public async Task Quitar_con_ids_no_validos_no_llega_al_sp(long idUsuario, long idOs, long idOsEquipo, long idEvidencia)
    {
        var repo = new EvidenciasRepoFalso();
        var r = await new QuitarEvidenciaAdicionalMovilCasoDeUso(repo).EjecutarAsync(idUsuario, idOs, idOsEquipo, idEvidencia);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }

    [Fact]
    public async Task El_comentario_que_llega_con_la_foto_se_guarda_en_esa_evidencia()
    {
        var (caso, repo, _, _) = Armar();
        await using var foto = new MemoryStream(Jpeg);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("inicial") with { Comentario = "  Tapa golpeada  " }, foto, foto.Length, null, 0);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal((77L, (string?)"Tapa golpeada"), repo.Comentado);
    }

    [Fact]
    public async Task Sin_comentario_no_se_llama_al_sp_de_comentar()
    {
        var (caso, repo, _, _) = Armar();
        await using var foto = new MemoryStream(Jpeg);

        await caso.EjecutarAsync(5, 1, 2, Captura("inicial") with { Comentario = "   " }, foto, foto.Length, null, 0);

        Assert.Null(repo.Comentado);
    }

    [Fact]
    public async Task Si_el_comentario_falla_la_foto_queda_registrada_y_se_avisa()
    {
        var (caso, repo, _, almacen) = Armar();
        repo.FallaComentario = true;
        await using var foto = new MemoryStream(Jpeg);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("adicional") with { Comentario = "Nota" }, foto, foto.Length, null, 0);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Contains("El comentario no se guardó", r.Datos!.Mensaje);
        Assert.Single(almacen.Archivos);
    }

    [Fact]
    public void Un_comentario_de_mas_de_200_caracteres_se_rechaza_antes_de_subir()
    {
        Assert.NotNull(RegistrarEvidenciaMovilCasoDeUso.Validar(Captura("inicial") with { Comentario = new string('a', 201) }));
        Assert.Null(RegistrarEvidenciaMovilCasoDeUso.Validar(Captura("inicial") with { Comentario = new string('a', 200) }));
    }

    [Fact]
    public async Task El_qr_con_foto_pasa_por_la_ia_y_guarda_el_archivo()
    {
        var (caso, repo, ia, almacen) = Armar();
        await using var foto = new MemoryStream(Jpeg);

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("qr"), foto, foto.Length, null, 0);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(1, ia.Llamadas);
        Assert.NotNull(repo.Registrado!.Value.Ruta);
        Assert.Single(almacen.Archivos);
    }

    [Fact]
    public async Task El_qr_solo_con_texto_se_registra_sin_archivo_ni_ia()
    {
        var (caso, repo, ia, almacen) = Armar();

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("qr") with { QrTexto = "ABC-123" }, null, 0, null, 0);

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(0, ia.Llamadas);
        Assert.Null(repo.Registrado!.Value.Ruta);
        Assert.Empty(almacen.Archivos);
    }

    [Fact]
    public async Task El_qr_sin_foto_ni_texto_se_rechaza()
    {
        var (caso, repo, _, _) = Armar();

        var r = await caso.EjecutarAsync(5, 1, 2, Captura("qr"), null, 0, null, 0);

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Null(repo.Registrado);
    }

    [Fact]
    public async Task Comentar_vacio_borra_el_comentario_y_devuelve_el_panel()
    {
        var repo = new EvidenciasRepoFalso();
        var r = await new ComentarEvidenciaMovilCasoDeUso(repo).EjecutarAsync(5, 1, 2, 77, new PeticionComentarEvidenciaMovilDto { Comentario = " " });

        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal((77L, (string?)null), repo.Comentado);
        Assert.NotNull(r.Datos);
    }

    [Theory]
    [InlineData(0, 77, "Nota")]
    [InlineData(5, 0, "Nota")]
    public async Task Comentar_con_ids_no_validos_no_llega_al_sp(long idUsuario, long idEvidencia, string texto)
    {
        var repo = new EvidenciasRepoFalso();
        var r = await new ComentarEvidenciaMovilCasoDeUso(repo).EjecutarAsync(idUsuario, 1, 2, idEvidencia, new PeticionComentarEvidenciaMovilDto { Comentario = texto });

        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Llamadas);
    }
}
