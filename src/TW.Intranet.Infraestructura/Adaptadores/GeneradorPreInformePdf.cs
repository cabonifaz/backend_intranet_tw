using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// App Mobile — PDF A4 del PRE-INFORME (QuestPDF): UNA sola página, la hoja de la cabecera con el diseño según el trabajo (HojaCabeceraPdf), con las firmas del técnico y del
/// cliente. Lo usan el técnico y la descarga de Jefatura. Es un documento NO oficial: el informe técnico se genera al finalizar el trabajo en el equipo.
/// </summary>
public class GeneradorPreInformePdf : IGeneradorPreInformePdf
{
    private static string Texto(string? s) => string.IsNullOrWhiteSpace(s) ? "—" : s.Trim();

    public static string Severidad(string? s) => s switch
    {
        "baja" => "Baja", "media" => "Media", "alta" => "Alta", "critica" => "Crítica", _ => Texto(s),
    };

    public static string EstadoEquipo(string? s) => s switch
    {
        "operativo" => "Operativo", "con_observaciones" => "Operativo con observaciones", "inoperativo" => "Inoperativo", _ => Texto(s),
    };

    public byte[] Generar(DatosPreInformePdf datos) => HojaCabeceraPdf.Documento(datos.Cabecera, "DOCUMENTO NO OFICIAL", enBlanco: false);
}
