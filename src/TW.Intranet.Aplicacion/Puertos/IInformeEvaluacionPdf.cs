using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Lee de la BD lo guardado del Informe de Evaluación de un equipo (SP_ObtenerDatosInformeEvaluacionMovil). Sin archivos: solo las rutas de las fotos.</summary>
public interface IInformeEvaluacionPdfRepositorio
{
    Task<RespuestaDto<DatosInformeEvaluacionPdfDto>> ObtenerDatosAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct);
}

/// <summary>Arma el PDF «INFORME DE EVALUACIÓN» del equipo (determinista a partir de lo guardado).</summary>
public interface IGeneradorInformeEvaluacionPdf
{
    byte[] Generar(DatosInformeEvaluacionPdfDto datos);
}
