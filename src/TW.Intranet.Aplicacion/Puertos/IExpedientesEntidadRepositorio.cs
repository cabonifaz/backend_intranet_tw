using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>#4348 Mód 7 — Expedientes a los que pertenece una entidad (para los eventos de tiempo real del repositorio de documentos).</summary>
public interface IExpedientesEntidadRepositorio
{
    /// <summary>entidadTipo: requerimiento · propuesta · orden_compra · documento (documento_adjunto, aunque ya esté dado de baja).</summary>
    Task<RespuestaDto<List<ExpedienteEntidadDto>>> ObtenerAsync(string entidadTipo, long idEntidad, CancellationToken ct);
}
