using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// App Mobile M18 — PDF del Informe de Evaluación de un equipo. Solo el responsable o el apoyo de la evaluación y solo si el informe del equipo ya está generado
/// (lo decide el SP). Se regenera siempre a partir de lo guardado; las fotos se leen del almacén (las que ya no estén salen como «no disponible»).
/// </summary>
public class ObtenerInformeEvaluacionPdfMovilCasoDeUso(IInformeEvaluacionPdfRepositorio repositorio, IAlmacenArchivos almacen, IGeneradorInformeEvaluacionPdf generador)
{
    /// <summary>Tope de fotos en el PDF (4 tomas + fallas): evita un documento enorme.</summary>
    public const int MaximoFotos = 16;

    public Task<RespuestaDto<InformeEvaluacionPdfArchivoDto>> EjecutarAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct = default) =>
        ArmarAsync(idUsuario, idEvaluacion, idEquipo, intranet: false, ct);

    /// <summary>Desde la intranet (detalle de la evaluación): el acceso lo valida el SP por permiso, no por ser el técnico.</summary>
    public Task<RespuestaDto<InformeEvaluacionPdfArchivoDto>> EjecutarIntranetAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct = default) =>
        ArmarAsync(idUsuario, idEvaluacion, idEquipo, intranet: true, ct);

    private async Task<RespuestaDto<InformeEvaluacionPdfArchivoDto>> ArmarAsync(long idUsuario, long idEvaluacion, long idEquipo, bool intranet, CancellationToken ct)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0) return new(1, "Evaluación o equipo no encontrado.");
        var r = intranet
            ? await repositorio.ObtenerDatosIntranetAsync(idUsuario, idEvaluacion, idEquipo, ct)
            : await repositorio.ObtenerDatosAsync(idUsuario, idEvaluacion, idEquipo, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        if (string.IsNullOrWhiteSpace(r.Datos.Numero)) return new(1, "El Informe de Evaluación de este equipo aún no se ha generado: finaliza el trabajo en el equipo.");

        var fotos = new List<FotoInformeEvaluacionPdfDto>();
        foreach (var f in r.Datos.Fotos.Take(MaximoFotos))
        {
            byte[]? contenido = null;
            if (!string.IsNullOrWhiteSpace(f.RutaArchivo))
            {
                try
                {
                    await using var s = await almacen.AbrirLecturaAsync(f.RutaArchivo, ct);
                    if (s is not null)
                    {
                        using var m = new MemoryStream();
                        await s.CopyToAsync(m, ct);
                        if (m.Length > 0) contenido = m.ToArray();
                    }
                }
                catch (IOException) { /* el archivo no se pudo leer: la foto sale como «no disponible» */ }
            }
            fotos.Add(f with { Contenido = contenido });
        }

        try
        {
            return new(2, "Éxito.", new InformeEvaluacionPdfArchivoDto(r.Datos.Numero, generador.Generar(r.Datos with { Fotos = fotos })));
        }
        catch (Exception)
        {
            return new(3, "No se pudo generar el PDF del Informe de Evaluación.");
        }
    }
}
