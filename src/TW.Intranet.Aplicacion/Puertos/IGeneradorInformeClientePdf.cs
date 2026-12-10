using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Una foto del registro fotográfico (JPEG o PNG) con su título y el comentario del técnico.</summary>
public record FotoInformeClientePdf(string Titulo, string? Comentario, byte[] Imagen);

/// <summary>El informe completo de un equipo: la cabecera con todo lo registrado, las fotos y las de cada falla (id de evidencia → imagen).</summary>
public record DatosInformeClientePdf(
    CabeceraInformeMovilDto Cabecera, IReadOnlyList<FotoInformeClientePdf> Fotos, IReadOnlyDictionary<long, byte[]> FotosFalla, DateTime GeneradoEn);

/// <summary>PDF que lee el cliente desde el enlace de firma: la hoja del informe llena y las páginas con el detalle del trabajo realizado.</summary>
public interface IGeneradorInformeClientePdf
{
    byte[] Generar(DatosInformeClientePdf datos);
}
