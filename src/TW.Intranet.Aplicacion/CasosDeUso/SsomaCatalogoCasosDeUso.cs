using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>Reglas comunes del M10 SSOMA.</summary>
public static class ReglasSsoma
{
    /// <summary>Prefijo con el que un SP marca un conflicto (la API lo traduce a HTTP 409 y lo quita del mensaje).</summary>
    public const string PrefijoConflicto = "[409] ";

    public static readonly string[] Tipos = ["personal", "proyecto", "empresa"];
    public static readonly string[] Areas = ["ssoma", "contabilidad"];
    public static readonly string[] Estados = ["activo", "inactivo"];

    public static bool EsConflicto(string? mensaje) => mensaje is not null && mensaje.StartsWith(PrefijoConflicto, StringComparison.Ordinal);

    public static string QuitarPrefijo(string? mensaje) => EsConflicto(mensaje) ? mensaje![PrefijoConflicto.Length..] : mensaje ?? string.Empty;

    /// <summary>Minúsculas y sin espacios; null si viene vacío.</summary>
    public static string? Codigo(string? v) => string.IsNullOrWhiteSpace(v) ? null : v.Trim().ToLowerInvariant();

    /// <summary>null si el valor es válido (o no vino); si no, el mensaje de error.</summary>
    public static string? ValidarCodigo(string? v, string[] permitidos, string campo) =>
        v is null || permitidos.Contains(v) ? null : $"{campo} no válido: use {string.Join(", ", permitidos)}.";
}

/// <summary>HU-46 — Catálogo de requisitos SSOMA (dueño Comercial). La validación completa está en SP_GuardarRequisitoSsoma; aquí solo la de forma.</summary>
public class CatalogoRequisitosSsomaCasoDeUso(ISsomaRepositorio repositorio)
{
    public Task<RespuestaDto<IReadOnlyList<RequisitoSsomaDto>>> ListarAsync(FiltrosRequisitosSsomaDto f, long idUsuario, CancellationToken ct = default) =>
        repositorio.ListarRequisitosAsync(f with
        {
            Tipo     = ReglasSsoma.Codigo(f.Tipo),
            Area     = ReglasSsoma.Codigo(f.Area),
            Estado   = ReglasSsoma.Codigo(f.Estado),
            Busqueda = string.IsNullOrWhiteSpace(f.Busqueda) ? null : f.Busqueda.Trim()[..Math.Min(f.Busqueda.Trim().Length, 100)],
        }, idUsuario, ct);

    public Task<RespuestaDto<RequisitoSsomaDto>> CrearAsync(CrearRequisitoSsomaDto? d, long idUsuario, CancellationToken ct = default)
    {
        if (d is null) return Error("Envía los datos del requisito.");
        if (string.IsNullOrWhiteSpace(d.Nombre)) return Error("El nombre es obligatorio.");
        var tipo = ReglasSsoma.Codigo(d.Tipo);
        var area = ReglasSsoma.Codigo(d.AreaResponsable);
        if (tipo is null) return Error("El tipo es obligatorio.");
        if (area is null) return Error("El área responsable es obligatoria.");
        var error = ValidarForma(d.Nombre, tipo, area, d.Descripcion, null);
        if (error is not null) return Error(error);

        return repositorio.GuardarRequisitoAsync(0, d.Nombre, tipo, area, d.TieneVigencia, d.TieneVigencia ? d.VigenciaMeses : null,
                                                d.Descripcion ?? "", "activo", idUsuario, ct);
    }

    public Task<RespuestaDto<RequisitoSsomaDto>> EditarAsync(long idRequisito, EditarRequisitoSsomaDto? d, long idUsuario, CancellationToken ct = default)
    {
        if (idRequisito <= 0) return Error("Requisito no encontrado.");
        if (d is null) return Error("Envía los campos a cambiar.");
        if (d.Nombre is not null && string.IsNullOrWhiteSpace(d.Nombre)) return Error("El nombre no puede quedar vacío.");
        var tipo   = ReglasSsoma.Codigo(d.Tipo);
        var area   = ReglasSsoma.Codigo(d.AreaResponsable);
        var estado = ReglasSsoma.Codigo(d.Estado);
        var error  = ValidarForma(d.Nombre, tipo, area, d.Descripcion, estado);
        if (error is not null) return Error(error);

        return repositorio.GuardarRequisitoAsync(idRequisito, d.Nombre, tipo, area, d.TieneVigencia, d.VigenciaMeses, d.Descripcion, estado, idUsuario, ct);
    }

    public Task<RespuestaDto<RequisitoSsomaEliminadoDto>> EliminarAsync(long idRequisito, long idUsuario, CancellationToken ct = default) =>
        idRequisito <= 0
            ? Task.FromResult(new RespuestaDto<RequisitoSsomaEliminadoDto>(1, "Requisito no encontrado."))
            : repositorio.EliminarRequisitoAsync(idRequisito, idUsuario, ct);

    public Task<RespuestaDto<IReadOnlyList<HistorialRequisitoSsomaDto>>> HistorialAsync(long idRequisito, long idUsuario, CancellationToken ct = default) =>
        idRequisito <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<HistorialRequisitoSsomaDto>>(1, "Requisito no encontrado."))
            : repositorio.ObtenerHistorialRequisitoAsync(idRequisito, idUsuario, ct);

    private static string? ValidarForma(string? nombre, string? tipo, string? area, string? descripcion, string? estado) =>
        nombre?.Trim().Length > 200 ? "El nombre puede tener hasta 200 caracteres."
        : descripcion?.Trim().Length > 1000 ? "La descripción puede tener hasta 1000 caracteres."
        : ReglasSsoma.ValidarCodigo(tipo, ReglasSsoma.Tipos, "Tipo")
          ?? ReglasSsoma.ValidarCodigo(area, ReglasSsoma.Areas, "Área responsable")
          ?? ReglasSsoma.ValidarCodigo(estado, ReglasSsoma.Estados, "Estado");

    private static Task<RespuestaDto<RequisitoSsomaDto>> Error(string mensaje) => Task.FromResult(new RespuestaDto<RequisitoSsomaDto>(1, mensaje));
}

/// <summary>HU-47 — Matriz Cliente × Servicio (dueño Comercial). Validación completa en los SP.</summary>
public class MatrizSsomaCasoDeUso(ISsomaRepositorio repositorio)
{
    public Task<RespuestaDto<MatrizSsomaDto>> ObtenerAsync(string? busqueda, long idUsuario, CancellationToken ct = default) =>
        repositorio.ObtenerMatrizAsync(string.IsNullOrWhiteSpace(busqueda) ? null : busqueda.Trim()[..Math.Min(busqueda.Trim().Length, 100)], idUsuario, ct);

    public Task<RespuestaDto<CeldaMatrizDto>> ObtenerCeldaAsync(long idCliente, long idTipoServicio, long idUsuario, CancellationToken ct = default) =>
        idCliente <= 0 || idTipoServicio <= 0
            ? Task.FromResult(new RespuestaDto<CeldaMatrizDto>(1, "Indica el cliente y el tipo de servicio."))
            : repositorio.ObtenerCeldaAsync(idCliente, idTipoServicio, idUsuario, ct);

    /// <summary>Guarda la celda y devuelve su detalle actualizado.</summary>
    public async Task<RespuestaDto<CeldaMatrizGuardadaDto>> GuardarCeldaAsync(GuardarCeldaMatrizDto? d, long idUsuario, CancellationToken ct = default)
    {
        if (d is null || d.IdCliente <= 0 || d.IdTipoServicio <= 0)
            return new RespuestaDto<CeldaMatrizGuardadaDto>(1, "Indica el cliente y el tipo de servicio.");
        if (d.Requisitos is null)
            return new RespuestaDto<CeldaMatrizGuardadaDto>(1, "Envía la lista de requisitos (puede ser vacía).");
        if (d.Requisitos.Any(id => id <= 0))
            return new RespuestaDto<CeldaMatrizGuardadaDto>(1, "Alguno de los requisitos enviados no existe.");

        var r = await repositorio.GuardarCeldaAsync(d.IdCliente, d.IdTipoServicio, d.Requisitos.Distinct().ToList(), idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return r;

        var celda = await repositorio.ObtenerCeldaAsync(d.IdCliente, d.IdTipoServicio, idUsuario, ct);
        return new RespuestaDto<CeldaMatrizGuardadaDto>(2, r.Mensaje, r.Datos with { Celda = celda.Datos });
    }

    public Task<RespuestaDto<MatrizCopiadaDto>> CopiarAsync(CopiarMatrizSsomaDto? d, long idUsuario, CancellationToken ct = default) =>
        d is null || d.IdClienteOrigen <= 0 || d.IdClienteDestino <= 0
            ? Task.FromResult(new RespuestaDto<MatrizCopiadaDto>(1, "Indica el cliente origen y el destino."))
            : repositorio.CopiarMatrizAsync(d.IdClienteOrigen, d.IdClienteDestino, idUsuario, ct);

    public Task<RespuestaDto<IReadOnlyList<ClienteSinMatrizDto>>> ClientesSinConfigurarAsync(long idUsuario, CancellationToken ct = default) =>
        repositorio.ListarClientesSinMatrizAsync(idUsuario, ct);

    public Task<RespuestaDto<IReadOnlyList<HistorialCeldaMatrizDto>>> HistorialCeldaAsync(long idCelda, long idUsuario, CancellationToken ct = default) =>
        idCelda <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<HistorialCeldaMatrizDto>>(1, "Celda no encontrada."))
            : repositorio.ObtenerHistorialCeldaAsync(idCelda, idUsuario, ct);
}
