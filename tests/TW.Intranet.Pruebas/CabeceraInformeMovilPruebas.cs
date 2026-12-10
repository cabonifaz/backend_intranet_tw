using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Pruebas;

public class CabeceraInformeMovilPruebas
{
    [Fact]
    public void Una_falla_ya_no_necesita_componente()
    {
        var falla = new FallaGuardarInformeMovilDto("mecanica", null, "media", "Plataforma golpeada", null,
            [new PruebaGuardarInformeMovilDto("pesaje", null, 100m, 101m)]);

        Assert.Null(EntradaInformeEquipoMovil.Validar(new GuardarCabeceraInformeMovilDto(null, null, null, null, [falla], null, null, null)));
    }
}
