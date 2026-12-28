namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>
/// Dirección legible de una coordenada (calle y número, o barrio/caserío) desde un servicio externo (Nominatim / OpenStreetMap).
/// Nunca lanza: si falla, no responde a tiempo o no hay dirección, devuelve null.
/// </summary>
public interface IProveedorDireccion
{
    Task<string?> ObtenerDireccionAsync(decimal latitud, decimal longitud, CancellationToken ct);

    /// <summary>
    /// Camino inverso: coordenadas de una dirección escrita (calle, distrito, provincia, departamento). Solo devuelve un punto si el servicio lo encuentra
    /// dentro del Perú; nunca lanza: si falla, no responde a tiempo o no hay resultado, devuelve null.
    /// </summary>
    Task<(decimal Latitud, decimal Longitud)?> ObtenerCoordenadasAsync(string direccion, string? distrito, string? provincia, string? departamento, CancellationToken ct);
}
