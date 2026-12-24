using System.Text.Json;
using QuestPDF.Infrastructure;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Infraestructura.Adaptadores;

namespace TW.Intranet.Pruebas;

/// <summary>Excentricidad con una posición por celda de carga (plataforma, camiones): lo que valida la API y el JSON que recibe el procedimiento.</summary>
public class PosicionesExcentricidadPruebas
{
    private static GuardarEnsayosMovilDto Dto(int? posiciones, int lecturas, string forma = "rectangular") => new()
    {
        FormaPlato = forma,
        Posiciones = posiciones,
        Pesaje = [new() { Carga = 10, Indicacion = 10 }],
        Excentricidad = [new() { Carga = 5, Lecturas = Enumerable.Range(0, lecturas).Select(_ => (decimal?)5).ToList() }],
    };

    [Fact]
    public void Sin_posiciones_rige_la_forma_del_plato()
    {
        Assert.Null(EntradaEnsayosMovil.Validar(Dto(null, 5)));
        Assert.NotNull(EntradaEnsayosMovil.Validar(Dto(null, 6)));
        Assert.Null(EntradaEnsayosMovil.Validar(Dto(null, 4, "triangular")));
        Assert.NotNull(EntradaEnsayosMovil.Validar(Dto(null, 5, "triangular")));
    }

    [Fact]
    public void Con_una_posicion_por_celda_se_aceptan_las_que_pide_el_tipo()
    {
        Assert.Null(EntradaEnsayosMovil.Validar(Dto(8, 8)));
        Assert.Null(EntradaEnsayosMovil.Validar(Dto(4, 4)));
        Assert.Null(EntradaEnsayosMovil.Validar(Dto(12, 12)));
    }

    [Fact]
    public void No_se_aceptan_mas_lecturas_que_las_posiciones_indicadas()
        => Assert.NotNull(EntradaEnsayosMovil.Validar(Dto(4, 5)));

    [Theory]
    [InlineData(0)]
    [InlineData(13)]
    [InlineData(-1)]
    public void Posiciones_fuera_de_rango_se_rechazan(int posiciones)
        => Assert.Contains("entre 1 y 12", EntradaEnsayosMovil.Validar(Dto(posiciones, 4)));

    [Fact]
    public void El_json_lleva_las_posiciones_solo_si_se_indican()
    {
        using var con = JsonDocument.Parse(EntradaEnsayosMovil.ArmarJson(Dto(8, 8)));
        Assert.Equal(8, con.RootElement.GetProperty("posiciones").GetInt32());

        using var sin = JsonDocument.Parse(EntradaEnsayosMovil.ArmarJson(Dto(null, 5)));
        Assert.False(sin.RootElement.TryGetProperty("posiciones", out _));
        Assert.Equal(5, sin.RootElement.GetProperty("excentricidad")[0].GetProperty("lecturas").GetArrayLength());
    }

    // ── La hoja para llenar a mano sigue el tipo de equipo ─────────────────────────────

    static PosicionesExcentricidadPruebas() => QuestPDF.Settings.License = LicenseType.Community;

    private static CabeceraInformeMovilDto Hoja(string tipoEquipo, string? tipoFormato, int? cantidadCeldas, string formato = "mantenimiento")
    {
        var c = PreInformeMovilPruebas.Completa();
        var f = tipoFormato is null ? null : new FormatoEquipoInformeMovilDto(tipoFormato, null, null, null, null, null, null, null, null, null, null, null, null, cantidadCeldas);
        return c with { Datos = c.Datos with { Formato = formato }, Detalle = c.Detalle with { TipoEquipo = tipoEquipo, Formato = f } };
    }

    [Theory]
    [InlineData("balanza_plataforma_industrial", null, null, 4)]
    [InlineData("otro", "plataforma", null, 4)]
    [InlineData("bascula_camionera", null, null, 2)]      // sin cantidad guardada se usan las celdas con mV (aquí 2)
    [InlineData("otro", "camiones", 8, 8)]
    [InlineData("otro", "camiones", 30, 12)]
    [InlineData("otro", "laboratorio", null, null)]
    [InlineData("otro", "unicelda", null, 1)]
    [InlineData("balanza_precision_analitica", null, null, null)]
    public void El_tipo_de_equipo_fija_las_posiciones(string tipoEquipo, string? tipoFormato, int? celdas, int? esperado)
        => Assert.Equal(esperado, HojaCabeceraPdf.PosicionesExcentricidad(Hoja(tipoEquipo, tipoFormato, celdas)));

    [Fact]
    public void Un_informe_de_servicio_o_una_calibracion_no_cambian_las_posiciones()
        => Assert.Null(HojaCabeceraPdf.PosicionesExcentricidad(Hoja("otro", "camiones", 8, "servicio")));

    [Theory]
    [InlineData("plataforma", 4)]
    [InlineData("camiones", 5)]
    [InlineData("camiones", 7)]
    [InlineData("camiones", 8)]
    [InlineData("camiones", 12)]
    [InlineData("unicelda", 1)]
    [InlineData("laboratorio", null)]
    public void La_hoja_se_genera_con_cualquier_cantidad_de_posiciones(string tipo, int? celdas)
    {
        foreach (var enBlanco in new[] { true, false })
            Assert.NotEmpty(HojaCabeceraPdf.Documento(Hoja("otro", tipo, celdas), "STW10-01", enBlanco));
    }

    [Theory]
    [InlineData("bascula_camionera", null, true)]
    [InlineData("otro", "camiones", true)]
    [InlineData("bascula_camionera", "plataforma", false)]
    [InlineData("balanza_plataforma_industrial", null, false)]
    public void Solo_las_balanzas_de_camiones_llevan_la_carga_rodante(string tipoEquipo, string? tipoFormato, bool esperado)
        => Assert.Equal(esperado, HojaCabeceraPdf.EsCamiones(Hoja(tipoEquipo, tipoFormato, null)));

    [Fact]
    public void La_hoja_de_camiones_con_carga_rodante_se_genera_y_tambien_en_una_OM()
    {
        Assert.NotEmpty(HojaCabeceraPdf.Documento(Hoja("otro", "camiones", 6), "STW10-01", true));
        Assert.NotEmpty(HojaCabeceraPdf.Documento(Hoja("otro", "camiones", 6, "servicio"), "STW10-01", true));
    }
}
