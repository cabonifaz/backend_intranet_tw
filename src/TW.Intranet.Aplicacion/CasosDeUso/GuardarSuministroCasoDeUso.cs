using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

public class GuardarSuministroCasoDeUso(ISuministrosRepositorio repositorio)
{
    public async Task<RespuestaDto<long>> EjecutarAsync(
        GuardarSuministroDto dto, long idUsuario, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(dto.Clase))
            return new RespuestaDto<long>(1, "La clase es obligatoria.");

        if (string.IsNullOrWhiteSpace(dto.Tipo) || string.IsNullOrWhiteSpace(dto.Subtipo))
            return new RespuestaDto<long>(1, "El tipo y el subtipo son obligatorios.");

        if (string.IsNullOrWhiteSpace(dto.DescripcionAuto))
            return new RespuestaDto<long>(1, "La descripción es obligatoria.");

        // Reunión 02-oct: marca y modelo son opcionales (si no tiene, "Genérico" o vacío);
        // en servicios el SP los deja vacíos junto con procedencia y alcance.

        if (dto.PrecioMinReferencia < 0 || (dto.Escalas ?? []).Any(e => e.Precio < 0))
            return new RespuestaDto<long>(1, "Los precios no pueden ser negativos.");

        dto.Clase = dto.Clase.Trim().ToLowerInvariant();

        // #4482: los tipos de servicio base se validan antes de guardar el suministro (no queda guardado a medias)
        var tipos = dto.IdsTiposServicio?.Where(t => t > 0).Distinct().ToList();
        if (tipos is not null)
        {
            var validacion = await repositorio.GuardarTiposServicioSuministroAsync(dto.IdSuministro, dto.Clase, tipos, true, idUsuario, ct);
            if (validacion.IdTipoMensaje != 2) return new RespuestaDto<long>(validacion.IdTipoMensaje, validacion.Mensaje);
        }

        var r = await repositorio.GuardarSuministroAsync(dto, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || tipos is null || r.Datos <= 0) return r;

        var guardado = await repositorio.GuardarTiposServicioSuministroAsync(r.Datos, dto.Clase, tipos, false, idUsuario, ct);
        return guardado.IdTipoMensaje == 2
            ? r
            : new RespuestaDto<long>(guardado.IdTipoMensaje, $"{r.Mensaje} Pero no se guardaron los tipos de servicio: {guardado.Mensaje}", r.Datos);
    }
}

/// <summary>#4482 Los tipos de servicio base del negocio, para el selector múltiple de la ficha del suministro de clase servicio.</summary>
public class ListarTiposServicioBaseCasoDeUso(ISuministrosRepositorio repositorio)
{
    public Task<RespuestaDto<List<TipoServicioBaseDto>>> EjecutarAsync(CancellationToken ct = default) =>
        repositorio.ListarTiposServicioBaseAsync(ct);
}
