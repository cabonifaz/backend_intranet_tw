using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// #4348 Mód 7 — Avisa en tiempo real que cambió el repositorio de documentos de los expedientes de una entidad
/// (expediente.documento_agregado / expediente.documento_eliminado). Se llama DESPUÉS de que la operación respondió éxito;
/// si la consulta del expediente falla no se envía nada (es solo una señal de refresco, nunca cambia la respuesta).
/// </summary>
public class AvisosExpedienteTiempoReal(IExpedientesEntidadRepositorio expedientes, INotificadorTiempoReal notificador)
{
    /// <summary>Documento nuevo de una entidad (requerimiento u orden_compra). Devuelve los expedientes avisados.</summary>
    public Task<List<ExpedienteEntidadDto>> DocumentoAgregadoAsync(string origen, long idEntidad, long? idDocumento)
        => AvisarAsync(EventosTiempoReal.ExpedienteDocumentoAgregado, origen, origen, idEntidad, idEntidad, idDocumento);

    /// <summary>Documento quitado (documento_adjunto). Devuelve los expedientes avisados (con su id_requerimiento).</summary>
    public Task<List<ExpedienteEntidadDto>> DocumentoEliminadoAsync(string origen, long idDocumento)
        => AvisarAsync(EventosTiempoReal.ExpedienteDocumentoEliminado, "documento", origen, idDocumento, null, idDocumento);

    private async Task<List<ExpedienteEntidadDto>> AvisarAsync(string evento, string tipoBusqueda, string origen, long idBusqueda,
                                                               long? idEntidad, long? idDocumento)
    {
        if (idBusqueda <= 0) return [];
        var r = await expedientes.ObtenerAsync(tipoBusqueda, idBusqueda, CancellationToken.None);
        if (r.IdTipoMensaje != 2 || r.Datos is not { Count: > 0 } lista) return [];

        var clave = idDocumento is > 0 ? $"doc-{idDocumento}" : null;
        foreach (var e in lista)
            await notificador.ExpedienteDocumentoAsync(evento,
                new ExpedienteDocumentoEventoDto(e.IdExpediente, idDocumento is > 0 ? idDocumento : null, clave, origen,
                                                 idEntidad ?? e.IdRequerimiento ?? 0));
        return lista;
    }
}
