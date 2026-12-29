using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// Crea o edita una sede del cliente. Region = departamento del ubigeo (el nombre del campo se mantiene por compatibilidad con el front).
/// Ubicación (pin del mapa): opcional; si viene, las dos coordenadas y dentro del Perú. Al editar, sin coordenadas se conserva la guardada.
/// Si no viene ubicación (y no se pide quitarla), se busca con la dirección escrita (Nominatim): la dirección basta para que la sede quede con coordenadas.
/// Si el servicio no responde o no encuentra la dirección, la sede se guarda igual sin ubicación (queda en "sedes sin ubicación").
/// </summary>
public class GuardarSedeCasoDeUso(IMaestrosRepositorio repositorio, IProveedorDireccion proveedorDireccion)
{
    public async Task<RespuestaDto<long>> EjecutarAsync(
        GuardarSedeDto dto, string usuCre, CancellationToken ct = default)
    {
        var error = UbicacionPeru.Validar(dto.Latitud, dto.Longitud, obligatoria: false);
        if (error is not null)
            return new RespuestaDto<long>(1, error);

        if (dto.Latitud is null && dto.Longitud is null && !dto.QuitarUbicacion)
        {
            var punto = await proveedorDireccion.ObtenerCoordenadasAsync(dto.DireccionExacta, dto.Distrito, dto.Provincia, dto.Region, ct);
            if (punto is not null)
                dto = dto with { Latitud = punto.Value.Latitud, Longitud = punto.Value.Longitud, UbicacionEstimada = true };
        }

        return await repositorio.GuardarSedeAsync(dto, usuCre, ct);
    }
}
