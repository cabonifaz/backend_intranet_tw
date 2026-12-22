using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Pruebas;

/// <summary>Repositorio de ensayos que solo cuenta los ajustes de especificación que le llegan.</summary>
internal sealed class EnsayosAjusteRepoFalso(RespuestaDto<ResultadoAjusteEspecificacionMovilDto> respuesta) : IEnsayosMovilRepositorio
{
    public int Ajustes { get; private set; }
    public (decimal Capacidad, decimal D, decimal E)? Ultimo { get; private set; }

    public Task<RespuestaDto<ResultadoAjusteEspecificacionMovilDto>> AjustarEspecificacionAsync(
        long idUsuario, long idOs, long idOsEquipo, decimal capacidad, decimal d, decimal e, CancellationToken ct)
    { Ajustes++; Ultimo = (capacidad, d, e); return Task.FromResult(respuesta); }

    public Task<RespuestaDto<EnsayosMovilDto>> ObtenerAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) =>
        Task.FromResult(new RespuestaDto<EnsayosMovilDto>(2, "Éxito.", null));

    public Task<RespuestaDto<ResultadoGuardarEnsayosMovilDto>> GuardarAsync(
        long idUsuario, long idOs, long idOsEquipo, string formaPlato, string json, string? motivo, bool finalizar, CancellationToken ct) => throw new NotSupportedException();

    public Task<RespuestaDto<ResultadoLlamadaEnsayoMovilDto>> RegistrarLlamadaAsync(long idUsuario, long idOs, long idOsEquipo, string? detalle, CancellationToken ct) =>
        throw new NotSupportedException();
}

/// <summary>El técnico corrige la capacidad, d y e del equipo: lo que valida la API antes de llegar al procedimiento (que vuelve a validar y avisa a Jefatura).</summary>
public class AjusteEspecificacionEquipoPruebas
{
    private static AjustarEspecificacionEquipoMovilDto Dto(decimal? cap, decimal? d, decimal? e) => new() { Capacidad = cap, D = d, E = e };

    [Fact]
    public void Valores_correctos_pasan_la_validacion()
        => Assert.Null(AjustarEspecificacionEquipoMovilCasoDeUso.Validar(Dto(20, 0.0001m, 0.0001m)));

    [Fact]
    public void Faltan_valores()
    {
        const string mensaje = "Indica la capacidad, d y e.";
        Assert.Equal(mensaje, AjustarEspecificacionEquipoMovilCasoDeUso.Validar(Dto(null, 1, 1)));
        Assert.Equal(mensaje, AjustarEspecificacionEquipoMovilCasoDeUso.Validar(Dto(20, null, 1)));
        Assert.Equal(mensaje, AjustarEspecificacionEquipoMovilCasoDeUso.Validar(Dto(20, 1, null)));
        Assert.Equal(mensaje, AjustarEspecificacionEquipoMovilCasoDeUso.Validar(null));
    }

    [Theory]
    [InlineData(0, 1, 1)]
    [InlineData(20, -1, 1)]
    [InlineData(20, 1, 0)]
    public void Ceros_y_negativos_se_rechazan(double cap, double d, double e)
        => Assert.Equal("La capacidad, d y e deben ser mayores que 0.",
            AjustarEspecificacionEquipoMovilCasoDeUso.Validar(Dto((decimal)cap, (decimal)d, (decimal)e)));

    [Fact]
    public void Mas_de_cuatro_decimales_se_rechaza()
        => Assert.Contains("4 decimales", AjustarEspecificacionEquipoMovilCasoDeUso.Validar(Dto(20, 0.00001m, 0.0001m)));

    [Fact]
    public void Un_valor_gigante_se_rechaza()
        => Assert.Contains("demasiado grandes", AjustarEspecificacionEquipoMovilCasoDeUso.Validar(Dto(200_000_000m, 1, 1)));

    [Fact]
    public async Task Con_datos_invalidos_no_llega_al_repositorio()
    {
        var repo = new EnsayosAjusteRepoFalso(new(2, "Éxito.", new(1, 1)));
        var r = await new AjustarEspecificacionEquipoMovilCasoDeUso(repo).EjecutarAsync(1, 2, 3, Dto(20, 0, 1));
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal(0, repo.Ajustes);
    }

    [Fact]
    public async Task Con_datos_validos_guarda_y_devuelve_los_ensayos()
    {
        var repo = new EnsayosAjusteRepoFalso(new(2, "Datos del equipo actualizados. Jefatura fue avisada.", new(2, 1)));
        var r = await new AjustarEspecificacionEquipoMovilCasoDeUso(repo).EjecutarAsync(1, 2, 3, Dto(25, 0.001m, 0.005m));
        Assert.Equal(2, r.IdTipoMensaje);
        Assert.Equal(1, repo.Ajustes);
        Assert.Equal((25m, 0.001m, 0.005m), repo.Ultimo);
    }

    [Fact]
    public async Task La_regla_de_negocio_del_procedimiento_se_reenvia_sin_leer_los_ensayos()
    {
        var repo = new EnsayosAjusteRepoFalso(new(1, "Inicia el equipo (en ejecución) para modificar sus datos."));
        var r = await new AjustarEspecificacionEquipoMovilCasoDeUso(repo).EjecutarAsync(1, 2, 3, Dto(25, 0.001m, 0.005m));
        Assert.Equal(1, r.IdTipoMensaje);
        Assert.Equal("Inicia el equipo (en ejecución) para modificar sus datos.", r.Mensaje);
        Assert.Null(r.Datos);
    }
}
