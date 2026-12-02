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

/// <summary>
/// Motor de validación automática SSOMA (fase 5). Reemplaza al botón «Habilitar OS»: cada acción que afecta la validación
/// re-evalúa las OS/OM afectadas. Un fallo del motor NUNCA anula la acción que lo disparó (ya quedó guardada):
/// la siguiente re-validación o el job diario corrige el estado.
/// Los eventos SignalR (ssoma.os_cambio_estado, ssoma.matriz_modificada…) se emitirán desde aquí en la fase 9.
/// </summary>
public class MotorValidacionSsoma(ISsomaRepositorio repositorio)
{
    /// <summary>Tras emitir o re-emitir una OS/OM.</summary>
    public Task<RespuestaDto<CambioEstadoSsomaDto>> AlEmitirAsync(long idOs, long idUsuario, CancellationToken ct = default) =>
        repositorio.IniciarValidacionOsAsync(idOs, idUsuario, ct);

    public Task<RespuestaDto<RevalidacionSsomaDto>> PorCeldaAsync(long idCliente, long idTipoServicio, string causa, long idUsuario, CancellationToken ct = default) =>
        repositorio.RevalidarAsync("celda", idCliente, idTipoServicio, causa, idUsuario, ct);

    public Task<RespuestaDto<RevalidacionSsomaDto>> PorClienteAsync(long idCliente, string causa, long idUsuario, CancellationToken ct = default) =>
        repositorio.RevalidarAsync("cliente", idCliente, null, causa, idUsuario, ct);

    public Task<RespuestaDto<RevalidacionSsomaDto>> PorRequisitoAsync(long idRequisito, string causa, long idUsuario, CancellationToken ct = default) =>
        repositorio.RevalidarAsync("requisito", idRequisito, null, causa, idUsuario, ct);

    public Task<RespuestaDto<RevalidacionSsomaDto>> PorOsAsync(long idOs, string causa, long idUsuario, CancellationToken ct = default) =>
        repositorio.RevalidarAsync("os", idOs, null, causa, idUsuario, ct);

    /// <summary>Todas las OS con registro SSOMA activo (job diario de vencimientos).</summary>
    public Task<RespuestaDto<RevalidacionSsomaDto>> TodasAsync(string causa, CancellationToken ct = default) =>
        repositorio.RevalidarAsync("todas", null, null, causa, 0, ct);

    public Task<RespuestaDto<ValidacionSsomaOsDto>> ObtenerAsync(long idOs, long idUsuario, CancellationToken ct = default) =>
        idOs <= 0
            ? Task.FromResult(new RespuestaDto<ValidacionSsomaOsDto>(1, "Orden no encontrada."))
            : repositorio.ObtenerValidacionOsAsync(idOs, idUsuario, ct);
}

/// <summary>HU-46 — Catálogo de requisitos SSOMA (dueño Comercial). La validación completa está en SP_GuardarRequisitoSsoma; aquí solo la de forma.</summary>
public class CatalogoRequisitosSsomaCasoDeUso(ISsomaRepositorio repositorio, MotorValidacionSsoma motor)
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

    public async Task<RespuestaDto<RequisitoSsomaDto>> EditarAsync(long idRequisito, EditarRequisitoSsomaDto? d, long idUsuario, CancellationToken ct = default)
    {
        if (idRequisito <= 0) return await Error("Requisito no encontrado.");
        if (d is null) return await Error("Envía los campos a cambiar.");
        if (d.Nombre is not null && string.IsNullOrWhiteSpace(d.Nombre)) return await Error("El nombre no puede quedar vacío.");
        var tipo   = ReglasSsoma.Codigo(d.Tipo);
        var area   = ReglasSsoma.Codigo(d.AreaResponsable);
        var estado = ReglasSsoma.Codigo(d.Estado);
        var error  = ValidarForma(d.Nombre, tipo, area, d.Descripcion, estado);
        if (error is not null) return await Error(error);

        var r = await repositorio.GuardarRequisitoAsync(idRequisito, d.Nombre, tipo, area, d.TieneVigencia, d.VigenciaMeses, d.Descripcion, estado, idUsuario, ct);
        // Activar / inactivar cambia lo que exige la matriz → re-validar las OS cuya celda lo tiene
        if (r.IdTipoMensaje == 2 && estado is not null && r.Datos is { EnUso: true })
            await motor.PorRequisitoAsync(idRequisito, "catalogo", idUsuario, ct);
        return r;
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

/// <summary>
/// HU-50 Expediente del Técnico · HU-66 Expediente TW (dueño SSOMA). Archivos: PDF, imagen u Office, hasta 20 MB.
/// Flujo de subida: el SP valida (solo_validar) → se guarda el archivo → el SP registra la versión; si el registro falla se borra el archivo.
/// </summary>
public class ExpedientesSsomaCasoDeUso(ISsomaRepositorio repositorio, IAlmacenArchivos almacen, MotorValidacionSsoma motor)
{
    public const long TamanoMaximoBytes = 20L * 1024 * 1024;
    public static readonly string[] EstadosTecnico = ["completo", "por_vencer", "incompleto"];

    private static readonly Dictionary<string, string> Tipos = new(StringComparer.OrdinalIgnoreCase)
    {
        [".pdf"]  = "application/pdf",
        [".png"]  = "image/png",
        [".jpg"]  = "image/jpeg",
        [".jpeg"] = "image/jpeg",
        [".webp"] = "image/webp",
        [".heic"] = "image/heic",
        [".doc"]  = "application/msword",
        [".docx"] = "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        [".xls"]  = "application/vnd.ms-excel",
        [".xlsx"] = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    };

    public record ArchivoEntrada(Stream Contenido, string? NombreArchivo, long TamanoBytes);

    public Task<RespuestaDto<IReadOnlyList<TecnicoSsomaDto>>> ListarTecnicosAsync(string? estado, string? q, long idUsuario, CancellationToken ct = default)
    {
        var e = ReglasSsoma.Codigo(estado);
        var error = ReglasSsoma.ValidarCodigo(e, EstadosTecnico, "Estado");
        if (error is not null) return Task.FromResult(new RespuestaDto<IReadOnlyList<TecnicoSsomaDto>>(1, error));
        var busqueda = string.IsNullOrWhiteSpace(q) ? null : q.Trim()[..Math.Min(q.Trim().Length, 100)];
        return repositorio.ListarTecnicosAsync(e, busqueda, idUsuario, ct);
    }

    /// <summary>Perfil + documentos + «Habilitado para».</summary>
    public async Task<RespuestaDto<ExpedienteTecnicoSsomaDto>> ObtenerTecnicoAsync(long idTecnico, long idUsuario, CancellationToken ct = default)
    {
        if (idTecnico <= 0) return new(1, "Técnico no encontrado.");
        var exp = await repositorio.ObtenerExpedienteTecnicoAsync(idTecnico, idUsuario, ct);
        if (exp.IdTipoMensaje != 2) return new(exp.IdTipoMensaje, exp.Mensaje);
        var hab = await repositorio.ListarClientesHabilitadosTecnicoAsync(idTecnico, idUsuario, ct);
        return new(2, exp.Mensaje, new ExpedienteTecnicoSsomaDto(exp.Datos.Perfil, exp.Datos.Docs, hab.Datos ?? []));
    }

    public Task<RespuestaDto<IReadOnlyList<ClienteHabilitadoTecnicoDto>>> ClientesHabilitadosAsync(long idTecnico, long idUsuario, CancellationToken ct = default) =>
        idTecnico <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<ClienteHabilitadoTecnicoDto>>(1, "Técnico no encontrado."))
            : repositorio.ListarClientesHabilitadosTecnicoAsync(idTecnico, idUsuario, ct);

    public Task<RespuestaDto<IReadOnlyList<DocExpedienteSsomaDto>>> ListarDocsTwAsync(long idUsuario, CancellationToken ct = default) =>
        repositorio.ListarDocsTwAsync(idUsuario, ct);

    public Task<RespuestaDto<ImpactoDocTwDto>> ImpactoDocTwAsync(long idDoc, long idUsuario, CancellationToken ct = default) =>
        idDoc <= 0
            ? Task.FromResult(new RespuestaDto<ImpactoDocTwDto>(1, "Documento no encontrado."))
            : repositorio.ObtenerImpactoDocTwAsync(idDoc, idUsuario, ct);

    public Task<RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>> HistorialDocAsync(string origen, long? idTecnico, long idDoc, long idUsuario, CancellationToken ct = default) =>
        idDoc <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>(1, "Documento no encontrado."))
            : repositorio.ObtenerHistorialDocExpedienteAsync(origen, idTecnico, idDoc, idUsuario, ct);

    /// <summary>Sube o renueva un documento. origen: "tecnico" (con idTecnico) | "tw".</summary>
    public async Task<RespuestaDto<DocSsomaGuardadoDto>> SubirDocAsync(string origen, long? idTecnico, long idRequisito, ArchivoEntrada? archivo,
                                                                      DateOnly? fechaEmision, DateOnly? fechaVencimiento, string? motivo,
                                                                      long idUsuario, CancellationToken ct = default)
    {
        if (origen == "tecnico" && (idTecnico ?? 0) <= 0) return new(1, "Técnico no encontrado.");
        if (idRequisito <= 0) return new(1, "Indica el requisito.");
        var error = ValidarArchivo(archivo);
        if (error is not null) return new(1, error);
        motivo = string.IsNullOrWhiteSpace(motivo) ? null : motivo.Trim();
        if (motivo?.Length > 500) return new(1, "El motivo puede tener hasta 500 caracteres.");

        var validacion = await repositorio.GuardarDocExpedienteAsync(origen, idTecnico, idRequisito, null, null, null, 0,
                                                                     fechaEmision, fechaVencimiento, motivo, true, idUsuario, ct);
        if (validacion.IdTipoMensaje != 2) return validacion;

        var carpeta = origen == "tecnico" ? $"ssoma/tecnicos/{idTecnico}/{idRequisito}" : $"ssoma/tw/{idRequisito}";
        var r = await GuardarYRegistrarAsync(archivo!, carpeta, (ruta, nombre, tipo) =>
            repositorio.GuardarDocExpedienteAsync(origen, idTecnico, idRequisito, ruta, nombre, tipo, archivo!.TamanoBytes,
                                                  fechaEmision, fechaVencimiento, motivo, false, idUsuario, ct), ct);
        if (r.IdTipoMensaje == 2)
            await motor.PorRequisitoAsync(idRequisito, origen == "tecnico" ? "doc_tecnico" : "doc_tw", idUsuario, ct);
        return r;
    }

    // ── HU-67 Homologaciones ──

    public static readonly string[] EstadosHomologacion = ["vigente", "por_vencer", "vencida"];

    public Task<RespuestaDto<IReadOnlyList<HomologacionSsomaDto>>> ListarHomologacionesAsync(string? estado, long? idCliente, long idUsuario, CancellationToken ct = default)
    {
        var e = ReglasSsoma.Codigo(estado);
        var error = ReglasSsoma.ValidarCodigo(e, EstadosHomologacion, "Estado");
        return error is not null
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<HomologacionSsomaDto>>(1, error))
            : repositorio.ListarHomologacionesAsync(e, idCliente is > 0 ? idCliente : null, idUsuario, ct);
    }

    /// <summary>Registra (idHomologacion 0, con idCliente + idTipoServicio) o renueva (idHomologacion > 0). El documento es obligatorio en ambos.</summary>
    public async Task<RespuestaDto<HomologacionGuardadaDto>> GuardarHomologacionAsync(long idHomologacion, long idCliente, long idTipoServicio, ArchivoEntrada? archivo,
                                                                                     DateOnly? fechaEmision, DateOnly? fechaVencimiento, string? nota,
                                                                                     long idUsuario, CancellationToken ct = default)
    {
        if (idHomologacion <= 0 && (idCliente <= 0 || idTipoServicio <= 0)) return new(1, "Indica el cliente y el tipo de servicio.");
        var error = ValidarArchivo(archivo);
        if (error is not null) return new(1, error);
        nota = string.IsNullOrWhiteSpace(nota) ? null : nota.Trim();
        if (nota?.Length > 1000) return new(1, "La nota puede tener hasta 1000 caracteres.");

        var validacion = await repositorio.GuardarHomologacionAsync(idHomologacion, idCliente, idTipoServicio, null, null, null, 0,
                                                                    fechaEmision, fechaVencimiento, nota, true, idUsuario, ct);
        if (validacion.IdTipoMensaje != 2) return validacion;

        var carpeta = idHomologacion > 0 ? $"ssoma/homologaciones/{idHomologacion}" : $"ssoma/homologaciones/c{idCliente}_s{idTipoServicio}";
        var r = await GuardarYRegistrarAsync(archivo!, carpeta, (ruta, nombre, tipo) =>
            repositorio.GuardarHomologacionAsync(idHomologacion, idCliente, idTipoServicio, ruta, nombre, tipo, archivo!.TamanoBytes,
                                                 fechaEmision, fechaVencimiento, nota, false, idUsuario, ct), ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { } h)
            await motor.PorCeldaAsync(h.IdCliente, h.IdTipoServicio, "homologacion", idUsuario, ct);
        return r;
    }

    public Task<RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>> HistorialHomologacionAsync(long idHomologacion, long idUsuario, CancellationToken ct = default) =>
        idHomologacion <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>(1, "Homologación no encontrada."))
            : repositorio.ObtenerHistorialHomologacionAsync(idHomologacion, idUsuario, ct);

    public async Task<RespuestaDto<ArchivoDescargaDto>> AbrirArchivoHomologacionAsync(long idHomologacion, long? idVersion, long idUsuario, CancellationToken ct = default)
    {
        if (idHomologacion <= 0) return new(1, "Homologación no encontrada.");
        return await AbrirAsync(await repositorio.ObtenerArchivoHomologacionAsync(idHomologacion, idVersion, idUsuario, ct), ct);
    }

    // ── Auxiliares de archivos ──

    internal static string? ValidarArchivo(ArchivoEntrada? archivo)
    {
        if (archivo is null) return "Adjunta el documento.";
        if (!Tipos.ContainsKey(Path.GetExtension(archivo.NombreArchivo ?? ""))) return "Tipo de archivo no permitido (PDF, imagen, Word o Excel).";
        if (archivo.TamanoBytes <= 0 || archivo.TamanoBytes > TamanoMaximoBytes) return "El archivo debe pesar entre 1 byte y 20 MB.";
        return null;
    }

    /// <summary>Guarda el archivo y lo registra; si el registro falla, borra el archivo.</summary>
    internal async Task<RespuestaDto<T>> GuardarYRegistrarAsync<T>(ArchivoEntrada archivo, string carpeta,
                                                                  Func<string, string, string, Task<RespuestaDto<T>>> registrar, CancellationToken ct)
    {
        var ext    = Path.GetExtension(archivo.NombreArchivo!).ToLowerInvariant();
        var nombre = SubirAdjuntosSeguimientoCasoDeUso.NormalizarNombre(archivo.NombreArchivo!, ext);
        if (nombre.Length > 200) nombre = nombre[..(200 - ext.Length)] + ext;
        var ruta = $"{carpeta}/{DateTime.UtcNow:yyyyMMddHHmmss}_{Guid.NewGuid():N}{ext}";

        await almacen.GuardarAsync(ruta, archivo.Contenido, ct);
        var registro = await registrar(ruta, nombre, Tipos[ext]);
        if (registro.IdTipoMensaje != 2) await almacen.EliminarAsync(ruta, CancellationToken.None);
        return registro;
    }

    internal async Task<RespuestaDto<ArchivoDescargaDto>> AbrirAsync(RespuestaDto<RutaDocSsomaDto> ruta, CancellationToken ct)
    {
        if (ruta.IdTipoMensaje != 2 || ruta.Datos is null) return new(ruta.IdTipoMensaje, ruta.Mensaje);
        var contenido = await almacen.AbrirLecturaAsync(ruta.Datos.Ruta, ct);
        return contenido is null
            ? new(1, "El documento está registrado pero no se encontró en el almacenamiento.")
            : new(2, ruta.Mensaje, new ArchivoDescargaDto(contenido, ruta.Datos.NombreArchivo, ruta.Datos.TipoContenido));
    }

    /// <summary>Abre el archivo de un documento (versión vigente si idVersion es null).</summary>
    public async Task<RespuestaDto<ArchivoDescargaDto>> AbrirArchivoAsync(string origen, long? idTecnico, long idDoc, long? idVersion,
                                                                          long idUsuario, CancellationToken ct = default)
    {
        if (idDoc <= 0) return new(1, "Documento no encontrado.");
        return await AbrirAsync(await repositorio.ObtenerArchivoDocExpedienteAsync(origen, idTecnico, idDoc, idVersion, idUsuario, ct), ct);
    }
}

/// <summary>HU-48 Bandeja · HU-49 Ficha OS SSOMA (dueño SSOMA). Los archivos usan las reglas de ExpedientesSsomaCasoDeUso.</summary>
public class OperacionSsomaCasoDeUso(ISsomaRepositorio repositorio, ExpedientesSsomaCasoDeUso archivos, MotorValidacionSsoma motor)
{
    public static readonly string[] EstadosSsoma = ["pendiente_ssoma", "habilitada_ssoma", "habilitada_con_excepcion", "enviada_cliente", "aceptada_cliente"];
    public static readonly string[] Alertas      = ["sin_matriz", "sin_tipo_servicio", "sin_asignar"];

    public Task<RespuestaDto<BandejaSsomaDto>> BandejaAsync(FiltrosBandejaSsomaDto f, long idUsuario, CancellationToken ct = default)
    {
        var estado = ReglasSsoma.Codigo(f.Estado);
        var alerta = ReglasSsoma.Codigo(f.Alerta);
        var error  = ReglasSsoma.ValidarCodigo(estado, EstadosSsoma, "Estado SSOMA") ?? ReglasSsoma.ValidarCodigo(alerta, Alertas, "Alerta");
        if (error is not null) return Task.FromResult(new RespuestaDto<BandejaSsomaDto>(1, error));
        var q = string.IsNullOrWhiteSpace(f.Busqueda) ? null : f.Busqueda.Trim()[..Math.Min(f.Busqueda.Trim().Length, 100)];
        return repositorio.ListarBandejaAsync(f with
        {
            Estado = estado, Alerta = alerta, Busqueda = q,
            IdCliente = f.IdCliente is > 0 ? f.IdCliente : null, IdTipoServicio = f.IdTipoServicio is > 0 ? f.IdTipoServicio : null,
            Pagina = Math.Max(f.Pagina, 1), Tamano = Math.Clamp(f.Tamano, 1, 500),
        }, idUsuario, ct);
    }

    /// <summary>CSV (UTF-8 con BOM, separador «;») de la bandeja con los filtros aplicados, sin paginar.</summary>
    public async Task<RespuestaDto<byte[]>> ExportarCsvAsync(FiltrosBandejaSsomaDto f, long idUsuario, CancellationToken ct = default)
    {
        var estado = ReglasSsoma.Codigo(f.Estado);
        var alerta = ReglasSsoma.Codigo(f.Alerta);
        var error  = ReglasSsoma.ValidarCodigo(estado, EstadosSsoma, "Estado SSOMA") ?? ReglasSsoma.ValidarCodigo(alerta, Alertas, "Alerta");
        if (error is not null) return new(1, error);
        var r = await repositorio.ListarBandejaAsync(f with { Estado = estado, Alerta = alerta, Pagina = 1, Tamano = 0 }, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);

        static string C(object? v)
        {
            var s = v switch { null => "", bool b => b ? "Sí" : "No", DateTime d => d.ToString("yyyy-MM-dd HH:mm"), _ => v.ToString() ?? "" };
            return s.IndexOfAny([';', '"', '\n', '\r']) >= 0 ? $"\"{s.Replace("\"", "\"\"")}\"" : s;
        }
        var sb = new System.Text.StringBuilder();
        sb.AppendLine("Orden;Tipo;Cliente;Tipo de servicio;Estado SSOMA;Personal;Proyecto;Empresa;Técnicos habilitados;Homologación;Sin matriz;Asignado a;Programada desde;Programada hasta;Estado OS;Días en estado");
        foreach (var x in r.Datos.Filas)
            sb.AppendLine(string.Join(';', new object?[] { x.Numero, x.Tipo, x.RazonSocial, x.TipoServicio, x.EstadoSsoma, x.PersonalOk, x.ProyectoOk,
                x.EmpresaOk, x.TecnicosHabilitados, x.ConHomologacion, x.SinMatriz, x.UsuarioAsignado, x.FechaProgramadaDesde,
                x.FechaProgramadaHasta, x.EstadoOs, x.DiasEnEstado }.Select(C)));
        return new(2, "OK", [.. System.Text.Encoding.UTF8.GetPreamble(), .. System.Text.Encoding.UTF8.GetBytes(sb.ToString())]);
    }

    public Task<RespuestaDto<FichaSsomaOsDto>> FichaAsync(long idOs, long idUsuario, CancellationToken ct = default) =>
        idOs <= 0
            ? Task.FromResult(new RespuestaDto<FichaSsomaOsDto>(1, "Orden no encontrada."))
            : repositorio.ObtenerFichaOsAsync(idOs, idUsuario, ct);

    /// <summary>Sube o reemplaza el documento de proyecto y re-valida la OS.</summary>
    public async Task<RespuestaDto<DocProyectoGuardadoDto>> SubirDocProyectoAsync(long idOs, long idRequisito, ExpedientesSsomaCasoDeUso.ArchivoEntrada? archivo,
                                                                                 DateOnly? fechaEmision, DateOnly? fechaVencimiento, long idUsuario,
                                                                                 CancellationToken ct = default)
    {
        if (idOs <= 0) return new(1, "Orden no encontrada.");
        if (idRequisito <= 0) return new(1, "Indica el requisito.");
        var error = ExpedientesSsomaCasoDeUso.ValidarArchivo(archivo);
        if (error is not null) return new(1, error);

        var validacion = await repositorio.GuardarDocProyectoAsync(idOs, idRequisito, null, null, null, 0, fechaEmision, fechaVencimiento, true, idUsuario, ct);
        if (validacion.IdTipoMensaje != 2) return validacion;

        var r = await archivos.GuardarYRegistrarAsync(archivo!, $"ssoma/os/{idOs}/{idRequisito}", (ruta, nombre, tipo) =>
            repositorio.GuardarDocProyectoAsync(idOs, idRequisito, ruta, nombre, tipo, archivo!.TamanoBytes, fechaEmision, fechaVencimiento, false, idUsuario, ct), ct);
        if (r.IdTipoMensaje == 2) await motor.PorOsAsync(idOs, "doc_proyecto", idUsuario, ct);
        return r;
    }

    public async Task<RespuestaDto<ArchivoDescargaDto>> AbrirDocProyectoAsync(long idOs, long idDocProyecto, long idUsuario, CancellationToken ct = default)
    {
        if (idOs <= 0 || idDocProyecto <= 0) return new(1, "Documento no encontrado.");
        return await archivos.AbrirAsync(await repositorio.ObtenerArchivoDocProyectoAsync(idOs, idDocProyecto, idUsuario, ct), ct);
    }

    public Task<RespuestaDto<UsuarioAsignadoSsomaDto>> AsignarUsuarioAsync(long idOs, AsignarUsuarioSsomaDto? d, long idUsuario, CancellationToken ct = default) =>
        idOs <= 0
            ? Task.FromResult(new RespuestaDto<UsuarioAsignadoSsomaDto>(1, "Orden no encontrada."))
            : repositorio.AsignarUsuarioOsAsync(idOs, d?.IdUsuario is > 0 ? d.IdUsuario : null, idUsuario, ct);

    /// <summary>Completa o corrige el tipo de servicio de la OS y la re-valida contra su celda.</summary>
    public async Task<RespuestaDto<TipoServicioAsignadoSsomaDto>> AsignarTipoServicioAsync(long idOs, AsignarTipoServicioSsomaDto? d, long idUsuario,
                                                                                          CancellationToken ct = default)
    {
        if (idOs <= 0) return new(1, "Orden no encontrada.");
        if (d is null || d.IdTipoServicio <= 0) return new(1, "Indica el tipo de servicio.");
        var r = await repositorio.AsignarTipoServicioOsAsync(idOs, d.IdTipoServicio, idUsuario, ct);
        if (r.IdTipoMensaje == 2) await motor.PorOsAsync(idOs, "matriz", idUsuario, ct);
        return r;
    }
}

/// <summary>HU-47 — Matriz Cliente × Servicio (dueño Comercial). Validación completa en los SP.</summary>
public class MatrizSsomaCasoDeUso(ISsomaRepositorio repositorio, MotorValidacionSsoma motor)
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

        if (r.Datos.Agregados + r.Datos.Quitados > 0)
            await motor.PorCeldaAsync(d.IdCliente, d.IdTipoServicio, "matriz", idUsuario, ct);
        var celda = await repositorio.ObtenerCeldaAsync(d.IdCliente, d.IdTipoServicio, idUsuario, ct);
        return new RespuestaDto<CeldaMatrizGuardadaDto>(2, r.Mensaje, r.Datos with { Celda = celda.Datos });
    }

    public async Task<RespuestaDto<MatrizCopiadaDto>> CopiarAsync(CopiarMatrizSsomaDto? d, long idUsuario, CancellationToken ct = default)
    {
        if (d is null || d.IdClienteOrigen <= 0 || d.IdClienteDestino <= 0)
            return new RespuestaDto<MatrizCopiadaDto>(1, "Indica el cliente origen y el destino.");
        var r = await repositorio.CopiarMatrizAsync(d.IdClienteOrigen, d.IdClienteDestino, idUsuario, ct);
        if (r.IdTipoMensaje == 2) await motor.PorClienteAsync(d.IdClienteDestino, "matriz", idUsuario, ct);
        return r;
    }

    public Task<RespuestaDto<IReadOnlyList<ClienteSinMatrizDto>>> ClientesSinConfigurarAsync(long idUsuario, CancellationToken ct = default) =>
        repositorio.ListarClientesSinMatrizAsync(idUsuario, ct);

    public Task<RespuestaDto<IReadOnlyList<HistorialCeldaMatrizDto>>> HistorialCeldaAsync(long idCelda, long idUsuario, CancellationToken ct = default) =>
        idCelda <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<HistorialCeldaMatrizDto>>(1, "Celda no encontrada."))
            : repositorio.ObtenerHistorialCeldaAsync(idCelda, idUsuario, ct);
}
