namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>
/// Genera el PDF "Cabecera del informe · formato de campo" (App Mobile · Servicio Programado): los datos de la cabecera ya conocidos del equipo y, en blanco para
/// llenar a mano al imprimirlo, las Variables ambientales y los Ensayos y calibración. Usa los mismos datos que el pre-informe (DatosPreInformePdf).
/// </summary>
public interface IGeneradorFormatoCampoPdf
{
    byte[] Generar(DatosPreInformePdf datos);
}
