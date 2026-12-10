using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// App Mobile · Servicio Programado — PDF A4 "CABECERA DEL INFORME · FORMATO DE CAMPO" (QuestPDF): UNA sola página, la hoja según el trabajo (HojaCabeceraPdf) con los datos
/// ya conocidos y en blanco lo que se registra en planta, para llenarlo a mano. Documento NO oficial: los valores escritos a mano se registran luego en la app.
/// </summary>
public class GeneradorFormatoCampoPdf : IGeneradorFormatoCampoPdf
{
    public byte[] Generar(DatosPreInformePdf datos) => HojaCabeceraPdf.Documento(datos.Cabecera, "PARA LLENAR A MANO", enBlanco: true);
}
