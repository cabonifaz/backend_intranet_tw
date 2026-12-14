using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// #4482 (14/12) Tipos de Suministro con sus tipos de servicio base: la vinculación vive en el tipo (migración 147) y cada
/// suministro la hereda. Los 8 tipos de servicio base son fijos; cada tipo de suministro es una combinación de ellos.
/// </summary>
public class ListarTiposSuministroCasoDeUso(ISuministrosRepositorio repositorio)
{
    public Task<RespuestaDto<List<TipoSuministroDto>>> EjecutarAsync(string? clase, CancellationToken ct = default) =>
        repositorio.ListarTiposSuministroAsync(string.IsNullOrWhiteSpace(clase) ? null : clase.Trim().ToLowerInvariant(), null, ct);

    /// <summary>Tipos de servicio base de un tipo de suministro.</summary>
    public async Task<RespuestaDto<List<TipoServicioBaseDto>>> TiposServicioAsync(int idTipo, CancellationToken ct = default)
    {
        if (idTipo <= 0) return new RespuestaDto<List<TipoServicioBaseDto>>(1, "Tipo de suministro no encontrado.");
        var r = await repositorio.ListarTiposSuministroAsync(null, idTipo, ct);
        if (r.IdTipoMensaje != 2) return new RespuestaDto<List<TipoServicioBaseDto>>(r.IdTipoMensaje, r.Mensaje);
        var tipo = r.Datos?.FirstOrDefault();
        return tipo is null
            ? new RespuestaDto<List<TipoServicioBaseDto>>(1, "Tipo de suministro no encontrado.")
            : new RespuestaDto<List<TipoServicioBaseDto>>(2, r.Mensaje, tipo.TiposServicio);
    }
}

public class GuardarTipoSuministroCasoDeUso(ISuministrosRepositorio repositorio)
{
    public Task<RespuestaDto<TipoSuministroDto>> CrearAsync(CrearTipoSuministroDto dto, long idUsuario, CancellationToken ct = default)
    {
        var nombre = dto.Label?.Trim();
        if (string.IsNullOrWhiteSpace(nombre))
            return Task.FromResult(new RespuestaDto<TipoSuministroDto>(1, "El nombre del tipo es obligatorio."));
        if (nombre.Length > 100)
            return Task.FromResult(new RespuestaDto<TipoSuministroDto>(1, "El nombre no puede superar los 100 caracteres."));

        var codigo = string.IsNullOrWhiteSpace(dto.Codigo)
            ? AgregarItemCatalogoCasoDeUso.GenerarCodigo(nombre)
            : AgregarItemCatalogoCasoDeUso.GenerarCodigo(dto.Codigo);
        if (string.IsNullOrWhiteSpace(codigo))
            return Task.FromResult(new RespuestaDto<TipoSuministroDto>(1, "No se pudo generar un código válido para ese nombre."));
        if (string.IsNullOrWhiteSpace(dto.Clase))
            return Task.FromResult(new RespuestaDto<TipoSuministroDto>(1, "Indique la clase (servicio, equipo, instrumento o pesa) del nuevo tipo."));

        return repositorio.GuardarTipoSuministroAsync(0, nombre, codigo, dto.Clase.Trim().ToLowerInvariant(),
            Limpiar(dto.IdsTiposServicio) ?? [], idUsuario, ct);
    }

    public Task<RespuestaDto<TipoSuministroDto>> EditarAsync(int idTipo, EditarTipoSuministroDto dto, long idUsuario, CancellationToken ct = default)
    {
        if (idTipo <= 0)
            return Task.FromResult(new RespuestaDto<TipoSuministroDto>(1, "Tipo de suministro no encontrado."));
        var nombre = dto.Label?.Trim();
        if (dto.Label is not null && string.IsNullOrWhiteSpace(nombre))
            return Task.FromResult(new RespuestaDto<TipoSuministroDto>(1, "El nombre del tipo no puede quedar vacío."));
        if (nombre is { Length: > 100 })
            return Task.FromResult(new RespuestaDto<TipoSuministroDto>(1, "El nombre no puede superar los 100 caracteres."));

        return repositorio.GuardarTipoSuministroAsync(idTipo, nombre, null, null, Limpiar(dto.IdsTiposServicio), idUsuario, ct);
    }

    private static List<int>? Limpiar(List<int>? ids) => ids?.Where(t => t > 0).Distinct().ToList();
}

public class EliminarTipoSuministroCasoDeUso(ISuministrosRepositorio repositorio)
{
    public Task<RespuestaDto<object>> EjecutarAsync(int idTipo, long idUsuario, CancellationToken ct = default) =>
        idTipo <= 0
            ? Task.FromResult(new RespuestaDto<object>(1, "Tipo de suministro no encontrado."))
            : repositorio.EliminarTipoSuministroAsync(idTipo, idUsuario, ct);
}
