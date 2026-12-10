using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Viáticos y gastos del técnico de la app móvil (App Mobile HU-25 / HU-26).</summary>
public interface IViaticosMovilRepositorio
{
    Task<RespuestaDto<ViaticosMovilDto>> ObtenerAsync(long idUsuario, CancellationToken ct);

    /// <summary>HU-27: conceptos del catálogo para elegir en un reembolso.</summary>
    Task<RespuestaDto<List<ConceptoGastoMovilDto>>> ObtenerConceptosAsync(long idUsuario, CancellationToken ct);

    /// <summary>OS / OM (también finalizadas) sobre las que el técnico puede registrar un gasto.</summary>
    Task<RespuestaDto<List<OrdenGastoMovilDto>>> ObtenerOrdenesGastoAsync(long idUsuario, CancellationToken ct);
}
