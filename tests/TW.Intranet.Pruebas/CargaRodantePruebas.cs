using System.Text.Json;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using Xunit;

namespace TW.Intranet.Pruebas;

public class CargaRodantePruebas
{
    private static GuardarEnsayosMovilDto Base() => new()
    {
        Pesaje = [new CargaPesajeEnvioDto { Carga = 1000, Indicacion = 1000 }],
        Excentricidad = [],
    };

    [Fact]
    public void Sin_rodante_el_json_no_lleva_la_clave()
    {
        var json = EntradaEnsayosMovil.ArmarJson(Base());
        Assert.False(JsonDocument.Parse(json).RootElement.TryGetProperty("rodante", out _));
    }

    [Fact]
    public void Con_rodante_el_json_lleva_carga_e_indicacion_de_salida()
    {
        var d = Base();
        d.Rodante = [new CargaRodanteEnvioDto { Carga = 5000, Indicacion = 5010 }, new CargaRodanteEnvioDto { Carga = 10000, Indicacion = null }];
        var raiz = JsonDocument.Parse(EntradaEnsayosMovil.ArmarJson(d)).RootElement.GetProperty("rodante");
        Assert.Equal(2, raiz.GetArrayLength());
        Assert.Equal(5010m, raiz[0].GetProperty("indicacion").GetDecimal());
        Assert.Equal(JsonValueKind.Null, raiz[1].GetProperty("indicacion").ValueKind);
    }

    [Fact]
    public void Rodante_vacio_viaja_para_vaciar_lo_guardado()
    {
        var d = Base();
        d.Rodante = [];
        Assert.Equal(0, JsonDocument.Parse(EntradaEnsayosMovil.ArmarJson(d)).RootElement.GetProperty("rodante").GetArrayLength());
    }

    [Fact]
    public void Mas_de_tres_filas_se_rechaza()
    {
        var d = Base();
        d.Rodante = Enumerable.Range(1, 4).Select(i => new CargaRodanteEnvioDto { Carga = i * 1000 }).ToList();
        Assert.NotNull(EntradaEnsayosMovil.Validar(d));
    }

    [Theory]
    [InlineData(0, 10)]
    [InlineData(-5, 10)]
    [InlineData(1000, -1)]
    public void Carga_o_indicacion_invalida_se_rechaza(double carga, double ind)
    {
        var d = Base();
        d.Rodante = [new CargaRodanteEnvioDto { Carga = (decimal)carga, Indicacion = (decimal)ind }];
        Assert.NotNull(EntradaEnsayosMovil.Validar(d));
    }

    [Fact]
    public void Tres_filas_validas_pasan()
    {
        var d = Base();
        d.Rodante = [new CargaRodanteEnvioDto { Carga = 5000, Indicacion = 5005 }, new CargaRodanteEnvioDto { Carga = 10000, Indicacion = 10010 }, new CargaRodanteEnvioDto { Carga = 15000 }];
        Assert.Null(EntradaEnsayosMovil.Validar(d));
    }
}
