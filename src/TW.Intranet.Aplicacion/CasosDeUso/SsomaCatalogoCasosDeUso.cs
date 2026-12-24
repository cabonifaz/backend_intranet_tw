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
/// Cada transición emite ssoma.os_cambio_estado (y, al tocar la matriz, ssoma.matriz_modificada).
/// </summary>
public class MotorValidacionSsoma(ISsomaRepositorio repositorio, INotificadorTiempoReal notificador)
{
    /// <summary>Tras emitir o re-emitir una OS/OM.</summary>
    public async Task<RespuestaDto<CambioEstadoSsomaDto>> AlEmitirAsync(long idOs, long idUsuario, CancellationToken ct = default)
    {
        var r = await repositorio.IniciarValidacionOsAsync(idOs, idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { EstadoNuevo: not null } c && c.EstadoAnterior != c.EstadoNuevo)
            await notificador.SsomaOsCambioEstadoAsync(c, "emision");
        return r;
    }

    public async Task<RespuestaDto<RevalidacionSsomaDto>> PorCeldaAsync(long idCliente, long idTipoServicio, string causa, long idUsuario, CancellationToken ct = default)
    {
        var r = await Revalidar("celda", idCliente, idTipoServicio, causa, idUsuario, ct);
        if (causa == "matriz" && r.IdTipoMensaje == 2)
            await notificador.SsomaMatrizModificadaAsync(idCliente, idTipoServicio, r.Datos?.Cambios.Select(c => c.IdOs).ToList() ?? []);
        return r;
    }

    public async Task<RespuestaDto<RevalidacionSsomaDto>> PorClienteAsync(long idCliente, string causa, long idUsuario, CancellationToken ct = default)
    {
        var r = await Revalidar("cliente", idCliente, null, causa, idUsuario, ct);
        if (causa == "matriz" && r.IdTipoMensaje == 2)
            await notificador.SsomaMatrizModificadaAsync(idCliente, null, r.Datos?.Cambios.Select(c => c.IdOs).ToList() ?? []);
        return r;
    }

    public Task<RespuestaDto<RevalidacionSsomaDto>> PorRequisitoAsync(long idRequisito, string causa, long idUsuario, CancellationToken ct = default) =>
        Revalidar("requisito", idRequisito, null, causa, idUsuario, ct);

    public Task<RespuestaDto<RevalidacionSsomaDto>> PorOsAsync(long idOs, string causa, long idUsuario, CancellationToken ct = default) =>
        Revalidar("os", idOs, null, causa, idUsuario, ct);

    /// <summary>Todas las OS con registro SSOMA activo (job diario de vencimientos).</summary>
    public Task<RespuestaDto<RevalidacionSsomaDto>> TodasAsync(string causa, CancellationToken ct = default) =>
        Revalidar("todas", null, null, causa, 0, ct);

    /// <summary>Emite ssoma.os_cambio_estado por un cambio hecho fuera del motor (excepción, envío, respuesta del cliente).</summary>
    public Task NotificarCambioAsync(long idOs, string? estadoAnterior, string? estadoNuevo, string causa) =>
        estadoAnterior == estadoNuevo
            ? Task.CompletedTask
            : notificador.SsomaOsCambioEstadoAsync(new CambioEstadoSsomaDto(idOs, null, null, estadoAnterior, estadoNuevo, false), causa);

    /// <summary>ssoma.requisito_actualizado: se subió o reemplazó un documento de proyecto de la OS.</summary>
    public Task NotificarRequisitoActualizadoAsync(long idOs) => notificador.SsomaRequisitoActualizadoAsync(idOs);

    private async Task<RespuestaDto<RevalidacionSsomaDto>> Revalidar(string alcance, long? id, long? id2, string causa, long idUsuario, CancellationToken ct)
    {
        var r = await repositorio.RevalidarAsync(alcance, id, id2, causa, idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is not null)
            foreach (var c in r.Datos.Cambios)
                await notificador.SsomaOsCambioEstadoAsync(c, causa);
        return r;
    }

    public Task<RespuestaDto<ValidacionSsomaOsDto>> ObtenerAsync(long idOs, long idUsuario, CancellationToken ct = default) =>
        idOs <= 0
            ? Task.FromResult(new RespuestaDto<ValidacionSsomaOsDto>(1, "Orden no encontrada."))
            : repositorio.ObtenerValidacionOsAsync(idOs, idUsuario, ct);
}

/// <summary>
/// Job diario de vencimientos (fase 9): notificaciones de «por vencer» y «vencido» (SP), re-validación de todas las OS en validación
/// (causa vencimiento) y eventos ssoma.doc_vencido + ssoma.os_cambio_estado. Corre una sola vez por día (lo garantiza el SP).
/// </summary>
public class ProcesarVencimientosSsomaCasoDeUso(ISsomaRepositorio repositorio, MotorValidacionSsoma motor, INotificadorTiempoReal notificador)
{
    public async Task<RespuestaDto<JobVencimientosSsomaDto>> EjecutarAsync(bool forzar = false, CancellationToken ct = default)
    {
        var r = await repositorio.ProcesarVencimientosAsync(forzar, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null || r.Datos.YaEjecutado) return r;

        var reval = await motor.TodasAsync("vencimiento", ct);
        var cambiaron = reval.Datos?.Cambios.Select(c => c.IdOs).ToList() ?? [];
        foreach (var (origen, idDoc) in r.Datos.Vencidos)
            await notificador.SsomaDocVencidoAsync(idDoc, origen, cambiaron);

        return new(2, r.Mensaje, r.Datos with { NOsReevaluadas = reval.Datos?.NEvaluadas ?? 0, NOsCambiaron = reval.Datos?.NCambios ?? 0 });
    }
}

/// <summary>
/// #4512 fase C (pedido 24/12/2026) — Recordatorio al CLIENTE de los documentos SSOMA por vencer que ya se le enviaron.
/// SP_PrepararRecordatoriosVencimientoSsoma devuelve, por cada último envío al cliente de una OS vigente, los documentos que vencen dentro
/// de PARAMETROS_SSOMA.dias_recordatorio_cliente días (una sola vez por documento y fecha de vencimiento). Se manda un correo por envío a
/// sus mismos destinatarios con el texto base predeterminado de ssoma_correo_vencimiento (nombre = asunto, texto = cuerpo; sin texto base,
/// un texto fijo), la lista de documentos y el enlace del ZIP si sigue vigente. El resultado queda en correo_envio y en el recordatorio.
/// </summary>
public class RecordatorioVencimientoClienteSsomaCasoDeUso(ISsomaRepositorio repositorio, NotificadorCorreo correo,
                                                         ResolverTextoBaseCliente? textosBase = null)
{
    private const string Remitente = "Total Weight · SSOMA";

    /// <param name="urlBase">Base pública del enlace de descarga (FirmaCliente:UrlBase); sin ella no se incluye el enlace.</param>
    public async Task<RespuestaDto<RecordatoriosVencimientoClienteSsomaDto>> EjecutarAsync(string? urlBase, CancellationToken ct = default)
    {
        var prep = await repositorio.PrepararRecordatoriosVencimientoClienteAsync(ct);
        if (prep.IdTipoMensaje != 2 || prep.Datos is null) return new(prep.IdTipoMensaje, prep.Mensaje);

        int enviados = 0, fallidos = 0;
        foreach (var e in prep.Datos)
        {
            var ids = System.Text.Json.JsonSerializer.Serialize(e.Documentos.Select(d => d.IdRecordatorio));
            var destinatarios = Destinatarios(e.DestinatariosJson);
            if (destinatarios.Count == 0)
            {
                await repositorio.RegistrarRecordatorioVencimientoClienteAsync(e.IdEnvio, ids, false, null, "El envío no tiene destinatarios válidos.", ct);
                fallidos++;
                continue;
            }

            var (asunto, html, texto) = await ArmarCorreoAsync(e, urlBase, ct);
            var envio = await correo.EnviarAsync("ssoma_recordatorio_vencimiento",
                new MensajeCorreoDto(destinatarios[0].Correo, destinatarios[0].Nombre, asunto, html, texto,
                    ParaAdicionales: destinatarios.Skip(1).ToList(),
                    ResponderA: EsCorreo(e.CorreoUsuario) ? e.CorreoUsuario : null, NombreResponderA: e.Usuario, NombreRemitente: Remitente),
                "orden_servicio", e.IdOs, e.IdUsuario, ct);
            await repositorio.RegistrarRecordatorioVencimientoClienteAsync(e.IdEnvio, ids, envio.Enviado, envio.IdMensaje, envio.Error, ct);
            if (envio.Enviado) enviados++; else fallidos++;
        }
        return new(2, "Recordatorios procesados.", new RecordatoriosVencimientoClienteSsomaDto(prep.Datos.Count, enviados, fallidos));
    }

    private static string NombreDoc(DocPorVencerClienteSsomaDto d)
    {
        var req = string.IsNullOrWhiteSpace(d.Requisito) ? "Documento" : d.Requisito!.Trim();
        return string.IsNullOrWhiteSpace(d.Tecnico) ? req : $"{req} de {d.Tecnico!.Trim()}";
    }

    private static string Plazo(int dias) => dias <= 0 ? "vence hoy" : dias == 1 ? "vence mañana" : $"vence en {dias} días";

    private async Task<(string Asunto, string Html, string Texto)> ArmarCorreoAsync(EnvioPorVencerClienteSsomaDto e, string? urlBase, CancellationToken ct)
    {
        static string H(string? v) => System.Net.WebUtility.HtmlEncode(v ?? "");
        var orden   = $"{e.TipoOrden} {e.Numero}".Trim();
        var docs    = e.Documentos.OrderBy(d => d.FechaVencimiento).ToList();
        var primero = docs[0];
        var url     = e.EnlaceVigente && !string.IsNullOrWhiteSpace(e.TokenEnlace) && !string.IsNullOrWhiteSpace(urlBase)
            ? FlujoClienteSsomaCasoDeUso.UrlDescarga(urlBase!, e.TokenEnlace!) : null;
        var vence   = url is null ? "" : e.EnlaceVenceEn?.ToString("dd/MM/yyyy") ?? "";

        TextoBaseResueltoDto? tb = null;
        if (textosBase is not null)
            tb = await textosBase.ObtenerAsync(CategoriasTextoBaseCliente.SsomaCorreoVencimiento, new Dictionary<string, string?>
            {
                ["Cliente"]            = e.RazonSocial,
                ["Fecha"]              = DateTime.UtcNow.AddHours(-5).ToString("dd/MM/yyyy"),
                ["Orden"]              = orden,
                ["Documento"]          = $"Documentación SSOMA · {orden}".Trim(),
                ["CantidadDocumentos"] = docs.Count.ToString(),
                ["VenceEnlace"]        = vence,
                ["Usuario"]            = e.Usuario,
                ["DocumentoPorVencer"] = string.Join(", ", docs.Select(NombreDoc)),
                ["FechaVencimiento"]   = primero.FechaVencimiento.ToString("dd/MM/yyyy"),
                ["DiasRestantes"]      = Math.Max(0, primero.Dias).ToString(),
            }, ct);

        var asunto = !string.IsNullOrWhiteSpace(tb?.Asunto) ? tb!.Asunto
            : $"Recordatorio: documentos SSOMA por vencer · {orden} · Total Weight";
        var intro = $"Les recordamos que {(docs.Count == 1 ? "el siguiente documento SSOMA" : "los siguientes documentos SSOMA")} de la orden {orden}, " +
                    $"que les enviamos anteriormente, {(docs.Count == 1 ? "está" : "están")} por vencer:";

        // El texto base trae su propio saludo; sin él, va el saludo fijo
        var saludoHtml  = tb is null ? $"<p>Estimados {H(e.RazonSocial)}:</p>" : "";
        var saludoTexto = tb is null ? $"Estimados {e.RazonSocial}:\n\n" : "";
        var introHtml   = tb is null ? $"<p>{H(intro)}</p>" : tb.CuerpoHtml;
        var introTexto  = tb is null ? intro : tb.Cuerpo;

        var listaHtml  = "<ul>" + string.Concat(docs.Select(d =>
            $"<li>{H(NombreDoc(d))}: {Plazo(d.Dias)} ({d.FechaVencimiento:dd/MM/yyyy})</li>")) + "</ul>";
        var listaTexto = string.Concat(docs.Select(d => $"- {NombreDoc(d)}: {Plazo(d.Dias)} ({d.FechaVencimiento:dd/MM/yyyy})\n"));

        var cierreHtml = url is not null
            ? $"<p>Puede descargar la documentación vigente desde el enlace del envío anterior, disponible hasta el {H(vence)}:</p>" +
              $"<p><a href=\"{H(url)}\" style=\"display:inline-block;padding:10px 18px;background:#0b5394;color:#ffffff;text-decoration:none;border-radius:4px\">" +
              $"Descargar documentación (ZIP)</a></p><p style=\"font-size:12px;color:#666\">Si el botón no funciona, copie esta dirección en su navegador:<br>{H(url)}</p>"
            : "<p>Les haremos llegar la documentación actualizada antes de su vencimiento.</p>";
        var cierreTexto = url is not null
            ? $"Puede descargar la documentación vigente aquí, disponible hasta el {vence}:\n{url}\n\n"
            : "Les haremos llegar la documentación actualizada antes de su vencimiento.\n\n";

        var html  = saludoHtml + introHtml + listaHtml + cierreHtml +
                    $"<p>Quedamos atentos a cualquier consulta.</p><p>{H(e.Usuario)}<br>SSOMA · Total Weight</p>";
        var texto = $"{saludoTexto}{introTexto}\n\n{listaTexto}\n{cierreTexto}{e.Usuario}\nSSOMA · Total Weight";
        return (asunto, html, texto);
    }

    private static List<DestinatarioCorreoDto> Destinatarios(string? json)
    {
        var lista = new List<DestinatarioCorreoDto>();
        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(string.IsNullOrWhiteSpace(json) ? "[]" : json);
            if (doc.RootElement.ValueKind != System.Text.Json.JsonValueKind.Array) return lista;
            foreach (var x in doc.RootElement.EnumerateArray())
                if (x.ValueKind == System.Text.Json.JsonValueKind.Object && x.TryGetProperty("email", out var m) && m.GetString() is { } email && EsCorreo(email)
                    && !lista.Any(d => d.Correo.Equals(email.Trim(), StringComparison.OrdinalIgnoreCase)))
                    lista.Add(new DestinatarioCorreoDto(email.Trim(), x.TryGetProperty("nombre", out var n) && n.ValueKind == System.Text.Json.JsonValueKind.String ? n.GetString() : null));
        }
        catch (System.Text.Json.JsonException) { }
        return lista.Take(10).ToList();
    }

    private static bool EsCorreo(string? v) =>
        !string.IsNullOrWhiteSpace(v) && v.Length <= 150 && System.Text.RegularExpressions.Regex.IsMatch(v.Trim(), @"^[^@\s]+@[^@\s]+\.[^@\s]+$");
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

    /// <summary>Historial unificado del expediente del técnico (subidas, reemplazos, solicitudes a Contabilidad y vencimientos).</summary>
    public Task<RespuestaDto<IReadOnlyList<EventoExpedienteTecnicoDto>>> HistorialTecnicoAsync(long idTecnico, long idUsuario, CancellationToken ct = default) =>
        idTecnico <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<EventoExpedienteTecnicoDto>>(1, "Técnico no encontrado."))
            : repositorio.ListarHistorialTecnicoAsync(idTecnico, idUsuario, ct);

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
        if (r.IdTipoMensaje == 2)
        {
            await motor.PorOsAsync(idOs, "doc_proyecto", idUsuario, ct);
            await motor.NotificarRequisitoActualizadoAsync(idOs);
        }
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

/// <summary>
/// HU-68 Excepción · HU-69 Solicitud a Contabilidad · HU-73 Envío al cliente y su ciclo de respuesta.
/// Correos por Brevo (IEnviadorCorreo). Flujo de los envíos: el SP valida y devuelve los datos → se envía el correo →
/// solo si salió, el SP registra (así un correo fallido no cambia el estado de la OS).
/// </summary>
public class FlujoClienteSsomaCasoDeUso(ISsomaRepositorio repositorio, IAlmacenArchivos almacen, IEnviadorCorreo correo,
                                        MotorValidacionSsoma motor, INotificadorTiempoReal notificador,
                                        ResolverTextoBaseCliente? textosBase = null)
{
    private const string Remitente = "Total Weight · SSOMA";

    public Task<RespuestaDto<IReadOnlyList<MotivoExcepcionSsomaDto>>> MotivosExcepcionAsync(long idUsuario, CancellationToken ct = default) =>
        repositorio.ListarMotivosExcepcionAsync(idUsuario, ct);

    public async Task<RespuestaDto<ExcepcionAutorizadaDto>> AutorizarExcepcionAsync(long idOs, AutorizarExcepcionSsomaDto? d, long idUsuario, CancellationToken ct = default)
    {
        if (idOs <= 0) return new(1, "Orden no encontrada.");
        if (d is null || string.IsNullOrWhiteSpace(d.Motivo)) return new(1, "Selecciona el motivo de la excepción.");
        if (string.IsNullOrWhiteSpace(d.Sustento) || d.Sustento.Trim().Length < 10) return new(1, "El sustento debe tener al menos 10 caracteres.");
        var reqs = d.RequisitosIncumplidos is { Count: > 0 }
            ? System.Text.Json.JsonSerializer.Serialize(d.RequisitosIncumplidos.Select(x => new { idRequisito = x.IdRequisito, tipo = x.Tipo, nombre = x.Nombre }))
            : null;
        var r = await repositorio.AutorizarExcepcionAsync(idOs, d.Motivo.Trim(), d.Sustento.Trim(), reqs, idUsuario, ct);
        if (r.IdTipoMensaje == 2) await motor.NotificarCambioAsync(idOs, "pendiente_ssoma", "habilitada_con_excepcion", "excepcion");
        return r;
    }

    /// <summary>URL pública del link de descarga del envío.</summary>
    public static string UrlDescarga(string urlBase, string token) => $"{urlBase.TrimEnd('/')}/descargas/ssoma/{token}";

    /// <summary>
    /// #4488: conteos reales desduplicados por bloque (empresa, proyecto, personal) para los contadores del modal
    /// "Enviar al cliente". Es solo lectura: reutiliza la misma preparación que usa el envío real, sin registrar nada.
    /// </summary>
    public async Task<RespuestaDto<PreviewEnvioClienteSsomaDto>> PreviewEnvioClienteAsync(long idOs, long idUsuario, CancellationToken ct = default)
    {
        if (idOs <= 0) return new(1, "Orden no encontrada.");
        var prep = await repositorio.PrepararEnvioClienteAsync(idOs, "[]", idUsuario, ct);
        if (prep.IdTipoMensaje != 2 || prep.Datos is null) return new(prep.IdTipoMensaje, prep.Mensaje);
        var docs = prep.Datos.Docs;
        return new(2, "Éxito.", new PreviewEnvioClienteSsomaDto(
            Empresa:  docs.Count(x => x.Tipo == "empresa"),
            Proyecto: docs.Count(x => x.Tipo == "proyecto"),
            Personal: docs.Count(x => x.Tipo == "personal")));
    }

    /// <summary>
    /// #4488 (14/12/2026): envía la documentación al cliente con un link de descarga (30 días), nunca con adjuntos, y deja la OS
    /// en enviada_cliente. El link baja un ZIP con TODOS los documentos vigentes de proyecto y personal (sin selección manual).
    /// </summary>
    public async Task<RespuestaDto<EnvioClienteRegistradoDto>> EnviarClienteAsync(long idOs, EnviarClienteSsomaDto? d, string urlBase, long idUsuario,
                                                                                 CancellationToken ct = default)
    {
        if (idOs <= 0) return new(1, "Orden no encontrada.");
        var destinatarios = (d?.Destinatarios ?? []).Where(x => !string.IsNullOrWhiteSpace(x.Email))
            .Select(x => new DestinatarioEnvioSsomaDto { IdContacto = x.IdContacto, Email = x.Email!.Trim(), Nombre = x.Nombre?.Trim() })
            .DistinctBy(x => x.Email!.ToLowerInvariant()).ToList();
        if (destinatarios.Count == 0) return new(1, "Indica al menos un destinatario.");
        if (destinatarios.Count > 10) return new(1, "Máximo 10 destinatarios.");
        if (destinatarios.Any(x => !EsCorreo(x.Email))) return new(1, "Hay un correo de destinatario no válido.");
        var mensaje = string.IsNullOrWhiteSpace(d?.Mensaje) ? null : d!.Mensaje!.Trim();
        if (mensaje?.Length > 4000) return new(1, "El mensaje puede tener hasta 4000 caracteres.");
        var prep = await repositorio.PrepararEnvioClienteAsync(idOs, "[]", idUsuario, ct);
        if (prep.IdTipoMensaje != 2 || prep.Datos is null) return new(prep.IdTipoMensaje, prep.Mensaje);
        var p = prep.Datos;

        // El link solo sirve si los archivos existen: se revisa antes de mandar el correo
        foreach (var doc in p.Docs)
        {
            await using var s = await almacen.AbrirLecturaAsync(doc.Ruta, ct);
            if (s is null) return new(1, $"No se encontró el archivo de «{doc.NombreArchivo}» ({doc.Requisito}) en el almacenamiento. La orden no cambió de estado.");
        }

        var token = p.Docs.Count == 0 ? null : ReglasEnlaceFirma.NuevoToken();
        var url   = token is null ? null : UrlDescarga(urlBase, token);
        var vence = DateTime.UtcNow.AddHours(-5).AddDays(30);

        // #4512 fase C: el texto base predeterminado de ssoma_correo_envio pone el asunto (nombre) y la introducción (texto);
        // el mensaje escrito en el modal sigue mandando sobre la introducción. Sin texto base: el correo de siempre.
        TextoBaseResueltoDto? tb = null;
        if (textosBase is not null)
            tb = await textosBase.ObtenerAsync(CategoriasTextoBaseCliente.SsomaCorreoEnvio, new Dictionary<string, string?>
            {
                ["Cliente"]            = p.RazonSocial,
                ["Fecha"]              = DateTime.UtcNow.AddHours(-5).ToString("dd/MM/yyyy"),
                ["Orden"]              = $"{p.Tipo} {p.Numero}".Trim(),
                ["Documento"]          = $"Documentación SSOMA · {p.Tipo} {p.Numero}".Trim(),
                ["CantidadDocumentos"] = p.Docs.Count.ToString(),
                ["VenceEnlace"]        = vence.ToString("dd/MM/yyyy"),
                ["Usuario"]            = p.Usuario,
            }, ct);
        var (asunto, html, texto) = ArmarCorreo(p.Tipo, p.Numero, p.RazonSocial, p.Usuario, mensaje, url, vence,
            p.Docs.Select(x => (x.Tipo, x.Requisito, x.Tecnico, x.NombreArchivo)).ToList(), false,
            mensaje is null ? tb : null, tb?.Asunto);

        var primero = destinatarios[0];
        var envio = await correo.EnviarAsync(new MensajeCorreoDto(primero.Email!, primero.Nombre, asunto, html, texto,
            ParaAdicionales: destinatarios.Skip(1).Select(x => new DestinatarioCorreoDto(x.Email!, x.Nombre)).ToList(),
            ResponderA: EsCorreo(p.CorreoUsuario) ? p.CorreoUsuario : null, NombreResponderA: p.Usuario, NombreRemitente: Remitente), ct);
        if (!envio.Enviado) return new(1, $"No se pudo enviar el correo al cliente: {envio.Error}. La orden no cambió de estado.");

        var destJson = System.Text.Json.JsonSerializer.Serialize(destinatarios.Select(x => new { idContacto = x.IdContacto, email = x.Email, nombre = x.Nombre }));
        var docsJson = System.Text.Json.JsonSerializer.Serialize(p.Docs.Where(x => x.Tipo == "proyecto").Select(x => x.IdDoc));
        var enviadosJson = System.Text.Json.JsonSerializer.Serialize(p.Docs.Select(x => new
        {
            tipo = x.Tipo, id = x.IdDoc, requisito = x.Requisito, tecnico = x.Tecnico, nombre = x.NombreArchivo, ruta = x.Ruta, tamano = x.TamanoBytes,
        }));
        var r = await repositorio.RegistrarEnvioClienteAsync(idOs, destJson, docsJson, mensaje, envio.IdMensaje, enviadosJson, token, idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { } e)
        {
            await notificador.SsomaEnvioClienteAsync(idOs, e.IdEnvio);
            await motor.NotificarCambioAsync(idOs, null, "enviada_cliente", "envio_cliente");
            return new(2, r.Mensaje, e with { UrlDescarga = url, NDocumentos = p.Docs.Count });
        }
        return r;
    }

    /// <summary>
    /// #4488: link nuevo para un envío (el anterior deja de servir) con 30 días más, y se reenvía el correo a los mismos destinatarios.
    /// No es un reenvío: no crea otra ronda ni cambia el estado SSOMA. Si el correo falla, el link igual queda regenerado.
    /// </summary>
    public async Task<RespuestaDto<EnlaceRegeneradoSsomaDto>> RegenerarEnlaceAsync(long idOs, long idEnvio, string urlBase, long idUsuario,
                                                                                  CancellationToken ct = default)
    {
        if (idOs <= 0 || idEnvio <= 0) return new(1, "Envío no encontrado.");
        var token = ReglasEnlaceFirma.NuevoToken();
        var r = await repositorio.RegenerarEnlaceEnvioAsync(idOs, idEnvio, token, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        var x   = r.Datos;
        var url = UrlDescarga(urlBase, token);

        var destinatarios = new List<DestinatarioCorreoDto>();
        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(x.DestinatariosJson ?? "[]");
            foreach (var e in doc.RootElement.EnumerateArray())
                if (e.TryGetProperty("email", out var m) && m.GetString() is { } email && EsCorreo(email))
                    destinatarios.Add(new DestinatarioCorreoDto(email, e.TryGetProperty("nombre", out var n) ? n.GetString() : null));
        }
        catch (System.Text.Json.JsonException) { }

        if (destinatarios.Count == 0)
            return new(2, r.Mensaje, new EnlaceRegeneradoSsomaDto(idEnvio, url, x.EnlaceVenceEn, false, "El envío no tiene destinatarios válidos: comparte el link a mano."));

        var (asunto, html, texto) = ArmarCorreo(x.Tipo, x.Numero, x.RazonSocial, x.Usuario, null, url, x.EnlaceVenceEn, [], true);
        var envio = await correo.EnviarAsync(new MensajeCorreoDto(destinatarios[0].Correo, destinatarios[0].Nombre, asunto, html, texto,
            ParaAdicionales: destinatarios.Skip(1).ToList(),
            ResponderA: EsCorreo(x.CorreoUsuario) ? x.CorreoUsuario : null, NombreResponderA: x.Usuario, NombreRemitente: Remitente), ct);
        return new(2, r.Mensaje, new EnlaceRegeneradoSsomaDto(idEnvio, url, x.EnlaceVenceEn, envio.Enviado,
            envio.Enviado ? null : $"El link se regeneró, pero el correo no salió ({envio.Error}): comparte el link a mano."));
    }

    /// <summary>Asunto, HTML y texto del correo con el link (sin adjuntos). docs vacío en la regeneración (no se repite la lista).</summary>
    private static (string Asunto, string Html, string Texto) ArmarCorreo(string? tipo, string? numero, string? razonSocial, string? usuario, string? mensaje,
                                                                          string? url, DateTime? vence,
                                                                          IReadOnlyList<(string Tipo, string? Requisito, string? Tecnico, string Nombre)> docs,
                                                                          bool regenerado, TextoBaseResueltoDto? introTextoBase = null,
                                                                          string? asuntoTextoBase = null)
    {
        static string H(string? v) => System.Net.WebUtility.HtmlEncode(v ?? "");
        var hasta  = vence?.ToString("dd/MM/yyyy") ?? "";
        var asunto = !string.IsNullOrWhiteSpace(asuntoTextoBase) ? asuntoTextoBase!
            : $"{(regenerado ? "Nuevo link · " : "")}Documentación SSOMA · {tipo} {numero} · Total Weight";
        var intro  = regenerado
            ? $"Les compartimos un nuevo link para descargar la documentación SSOMA de la orden {numero}. El link anterior ya no funciona."
            : introTextoBase?.Cuerpo ?? mensaje ?? $"Les compartimos la documentación SSOMA de la orden {numero} para su revisión y aprobación.";
        var introHtml = introTextoBase is not null && !regenerado ? introTextoBase.CuerpoHtml : $"<p>{H(intro).Replace("\n", "<br>")}</p>";

        string ListaHtml(string bloque, string titulo)
        {
            var items = docs.Where(x => x.Tipo == bloque).ToList();
            return items.Count == 0 ? "" : $"<p><b>{titulo}</b></p><ul>" + string.Concat(items.Select(x =>
                $"<li>{(x.Tecnico is null ? "" : H(x.Tecnico) + " · ")}{H(x.Requisito)}: {H(x.Nombre)}</li>")) + "</ul>";
        }
        string ListaTexto(string bloque, string titulo)
        {
            var items = docs.Where(x => x.Tipo == bloque).ToList();
            return items.Count == 0 ? "" : $"{titulo}:\n" + string.Concat(items.Select(x =>
                $"- {(x.Tecnico is null ? "" : x.Tecnico + " · ")}{x.Requisito}: {x.Nombre}\n")) + "\n";
        }

        var enlaceHtml = url is null ? "" :
            $"<p><a href=\"{H(url)}\" style=\"display:inline-block;padding:10px 18px;background:#0b5394;color:#ffffff;text-decoration:none;border-radius:4px\">" +
            $"Descargar documentación (ZIP)</a></p><p style=\"font-size:12px;color:#666\">El link estará disponible hasta el {H(hasta)}. " +
            $"Si el botón no funciona, copie esta dirección en su navegador:<br>{H(url)}</p>";
        // El texto base ya trae su propio saludo (pedido 24/12/2026): sin él, va el saludo fijo de siempre
        var conTextoBase = introTextoBase is not null && !regenerado;
        var saludoHtml   = conTextoBase ? "" : $"<p>Estimados {H(razonSocial)}:</p>";
        var saludoTexto  = conTextoBase ? "" : $"Estimados {razonSocial}:\n\n";
        var html = saludoHtml + introHtml + enlaceHtml +
                   ListaHtml("empresa", "Documentos de la empresa (Total Weight)") +
                   ListaHtml("proyecto", "Documentos del proyecto") + ListaHtml("personal", "Documentos del personal") +
                   $"<p>Quedamos atentos a su conformidad.</p><p>{H(usuario)}<br>SSOMA · Total Weight</p>";
        var texto = $"{saludoTexto}{intro}\n\n" +
                    (url is null ? "" : $"Descargue la documentación (ZIP) aquí, disponible hasta el {hasta}:\n{url}\n\n") +
                    ListaTexto("empresa", "Documentos de la empresa (Total Weight)") +
                    ListaTexto("proyecto", "Documentos del proyecto") + ListaTexto("personal", "Documentos del personal") +
                    $"{usuario}\nSSOMA · Total Weight";
        return (asunto, html, texto);
    }

    public Task<RespuestaDto<RespuestaClienteSsomaRegistradaDto>> AceptacionAsync(long idOs, AceptacionClienteSsomaDto? d, long idUsuario, CancellationToken ct = default) =>
        idOs <= 0
            ? Task.FromResult(new RespuestaDto<RespuestaClienteSsomaRegistradaDto>(1, "Orden no encontrada."))
            : ResponderAsync(idOs, "aceptacion", d?.FechaAceptacion is { } f ? DateOnly.FromDateTime(f) : null, d?.Nota, null, idUsuario, ct);

    public Task<RespuestaDto<RespuestaClienteSsomaRegistradaDto>> ObservacionAsync(long idOs, ObservacionClienteSsomaDto? d, long idUsuario, CancellationToken ct = default)
    {
        if (idOs <= 0) return Task.FromResult(new RespuestaDto<RespuestaClienteSsomaRegistradaDto>(1, "Orden no encontrada."));
        if (d?.FechaObservacion is null) return Task.FromResult(new RespuestaDto<RespuestaClienteSsomaRegistradaDto>(1, "Indica la fecha de la observación."));
        var docs = System.Text.Json.JsonSerializer.Serialize((d.DocsObservados ?? []).Where(x => x > 0).Distinct());
        return ResponderAsync(idOs, "observacion", DateOnly.FromDateTime(d.FechaObservacion.Value), d.Comentario, docs, idUsuario, ct);
    }

    public Task<RespuestaDto<RespuestaClienteSsomaRegistradaDto>> CancelarEnvioAsync(long idOs, CancelarEnvioSsomaDto? d, long idUsuario, CancellationToken ct = default) =>
        idOs <= 0
            ? Task.FromResult(new RespuestaDto<RespuestaClienteSsomaRegistradaDto>(1, "Orden no encontrada."))
            : ResponderAsync(idOs, "cancelacion", null, d?.Motivo, null, idUsuario, ct);

    private async Task<RespuestaDto<RespuestaClienteSsomaRegistradaDto>> ResponderAsync(long idOs, string accion, DateOnly? fecha, string? texto, string? docs,
                                                                                       long idUsuario, CancellationToken ct)
    {
        var r = await repositorio.RegistrarRespuestaClienteAsync(idOs, accion, fecha, texto, docs, idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { } x)
        {
            await notificador.SsomaRespuestaClienteAsync(idOs, accion);
            await motor.NotificarCambioAsync(idOs, x.EstadoAnterior, x.EstadoSsoma, accion == "cancelacion" ? "cancelacion_envio" : accion + "_cliente");
        }
        return r;
    }

    /// <summary>Historial de envíos; UrlDescarga se arma con el token guardado (el token no sale en la respuesta).</summary>
    public async Task<RespuestaDto<IReadOnlyList<EnvioClienteSsomaDto>>> EnviosAsync(long idOs, string urlBase, long idUsuario, CancellationToken ct = default)
    {
        if (idOs <= 0) return new(1, "Orden no encontrada.");
        var r = await repositorio.ListarEnviosClienteAsync(idOs, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return r;
        return new(2, r.Mensaje, r.Datos.Select(e => e.TokenEnlace is { Length: > 0 } t
            ? e with { UrlDescarga = UrlDescarga(urlBase, t), TokenEnlace = null }
            : e).ToList());
    }

    /// <summary>Nueva solicitud a Contabilidad (idSolicitud 0) o reenvío (idSolicitud > 0, se ignora d).</summary>
    public async Task<RespuestaDto<SolicitudContabilidadRegistradaDto>> SolicitarContabilidadAsync(long idSolicitud, SolicitudContabilidadSsomaDto? d, long idUsuario,
                                                                                                  CancellationToken ct = default)
    {
        string? tecnicosJson = null;
        if (idSolicitud <= 0)
        {
            if (d is null || d.IdRequisito <= 0) return new(1, "Indica el requisito.");
            var tecnicos = (d.Tecnicos ?? []).Where(x => x > 0).Distinct().ToList();
            if (tecnicos.Count == 0) return new(1, "Indica al menos un técnico.");
            tecnicosJson = System.Text.Json.JsonSerializer.Serialize(tecnicos);
        }

        var prep = await repositorio.PrepararSolicitudContabilidadAsync(Math.Max(idSolicitud, 0), tecnicosJson, d?.IdRequisito ?? 0,
                                                                        d?.IdOs is > 0 ? d.IdOs : null, d?.Nota, idUsuario, ct);
        if (prep.IdTipoMensaje != 2 || prep.Datos is null) return new(prep.IdTipoMensaje, prep.Mensaje);
        var p = prep.Datos;

        static string H(string? v) => System.Net.WebUtility.HtmlEncode(v ?? "");
        var asunto = $"{(idSolicitud > 0 ? "Recordatorio: " : "")}Solicitud de documentos del personal · {p.Requisito}";
        var filas  = string.Concat(p.Tecnicos.Select(t => $"<li>{H(t.Nombre)}{(string.IsNullOrWhiteSpace(t.Documento) ? "" : $" (DNI {H(t.Documento)})")}</li>"));
        var html = $"<p>Hola:</p><p>SSOMA solicita el documento <b>{H(p.Requisito)}</b> de los siguientes técnicos:</p><ul>{filas}</ul>" +
                   (p.NumeroOs is null ? "" : $"<p>Para la orden {H(p.NumeroOs)}.</p>") +
                   (p.Nota is null ? "" : $"<p>Nota: {H(p.Nota)}</p>") +
                   $"<p>Gracias.<br>{H(p.Usuario)}<br>SSOMA · Total Weight</p>";
        var texto = $"SSOMA solicita el documento {p.Requisito} de los siguientes técnicos:\n" +
                    string.Concat(p.Tecnicos.Select(t => $"- {t.Nombre}{(string.IsNullOrWhiteSpace(t.Documento) ? "" : $" (DNI {t.Documento})")}\n")) +
                    (p.NumeroOs is null ? "" : $"\nPara la orden {p.NumeroOs}.\n") + (p.Nota is null ? "" : $"\nNota: {p.Nota}\n") +
                    $"\n{p.Usuario}\nSSOMA · Total Weight";

        var envio = await correo.EnviarAsync(new MensajeCorreoDto(p.CorreoDestino, "Contabilidad", asunto, html, texto,
            ResponderA: EsCorreo(p.CorreoUsuario) ? p.CorreoUsuario : null, NombreResponderA: p.Usuario, NombreRemitente: Remitente), ct);
        if (!envio.Enviado) return new(1, $"No se pudo enviar el correo a Contabilidad: {envio.Error}.");

        return await repositorio.RegistrarSolicitudContabilidadAsync(Math.Max(idSolicitud, 0), tecnicosJson, p.IdRequisito, p.IdOs, p.Nota,
                                                                     p.CorreoDestino, envio.IdMensaje, idUsuario, ct);
    }

    private static bool EsCorreo(string? v) =>
        !string.IsNullOrWhiteSpace(v) && v.Length <= 150 && System.Text.RegularExpressions.Regex.IsMatch(v.Trim(), @"^[^@\s]+@[^@\s]+\.[^@\s]+$");
}

/// <summary>HU-70 Vencimientos (con CSV) · HU-71 Línea de tiempo (con PDF de auditoría armado desde ssoma_evento).</summary>
public class SeguimientoSsomaCasoDeUso(ISsomaRepositorio repositorio, IGeneradorPdfTabla pdf)
{
    public static readonly string[] Origenes     = ["tecnico", "tw", "homologacion"];
    public static readonly string[] Criticidades = ["vencido", "hoy", "semana", "mes"];

    /// <summary>Nombre legible de cada tipo de evento de la línea de tiempo.</summary>
    public static readonly IReadOnlyDictionary<string, string> TiposEvento = new Dictionary<string, string>
    {
        ["os_recibida"]               = "Orden recibida en SSOMA",
        ["asignacion_usuario"]        = "Asignación de usuario SSOMA",
        ["tipo_servicio_asignado"]    = "Tipo de servicio asignado",
        ["doc_proyecto_subido"]       = "Documento de proyecto cargado",
        ["doc_proyecto_reemplazado"]  = "Documento de proyecto reemplazado",
        ["solicitud_contabilidad"]    = "Solicitud a Contabilidad",
        ["re_validacion_matriz"]      = "Re-validación por cambio en la matriz",
        ["re_validacion_doc_tecnico"] = "Re-validación por documento del técnico",
        ["vencimiento_doc_tw"]        = "Re-validación por documento TW",
        ["re_validacion"]             = "Re-validación",
        ["habilitada_ssoma"]          = "Habilitada por SSOMA",
        ["excepcion_autorizada"]      = "Excepción autorizada",
        ["enviada_cliente"]           = "Enviada al cliente",
        ["cancelacion_envio"]         = "Envío cancelado",
        ["aceptacion_cliente"]        = "Aceptada por el cliente",
        ["observacion_cliente"]       = "Observada por el cliente",
    };

    public Task<RespuestaDto<VencimientosSsomaDto>> VencimientosAsync(string? origen, string? criticidad, string? q, long idUsuario, CancellationToken ct = default)
    {
        var o = ReglasSsoma.Codigo(origen);
        var c = ReglasSsoma.Codigo(criticidad);
        var error = ReglasSsoma.ValidarCodigo(o, Origenes, "Origen") ?? ReglasSsoma.ValidarCodigo(c, Criticidades, "Criticidad");
        if (error is not null) return Task.FromResult(new RespuestaDto<VencimientosSsomaDto>(1, error));
        var busqueda = string.IsNullOrWhiteSpace(q) ? null : q.Trim()[..Math.Min(q.Trim().Length, 100)];
        return repositorio.ListarVencimientosAsync(o, c, busqueda, idUsuario, ct);
    }

    /// <summary>CSV (UTF-8 con BOM, separador «;») de los vencimientos con los filtros aplicados.</summary>
    public async Task<RespuestaDto<byte[]>> VencimientosCsvAsync(string? origen, string? criticidad, string? q, long idUsuario, CancellationToken ct = default)
    {
        var r = await VencimientosAsync(origen, criticidad, q, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        var sb = new System.Text.StringBuilder();
        sb.AppendLine("Criticidad;Origen;Documento;Titular;Vence;Días;OS afectadas");
        foreach (var x in r.Datos.Filas)
            sb.AppendLine(string.Join(';', new object?[] { x.Criticidad, x.Origen, x.Documento, x.Titular, x.FechaVencimiento, x.Dias, x.ImpactoOs }
                .Select(v => { var s = v?.ToString() ?? ""; return s.IndexOfAny([';', '"', '\n']) >= 0 ? $"\"{s.Replace("\"", "\"\"")}\"" : s; })));
        return new(2, "OK", [.. System.Text.Encoding.UTF8.GetPreamble(), .. System.Text.Encoding.UTF8.GetBytes(sb.ToString())]);
    }

    public Task<RespuestaDto<TimelineSsomaDto>> TimelineAsync(long idOs, string? tipo, int pagina, int tamano, long idUsuario, CancellationToken ct = default) =>
        idOs <= 0
            ? Task.FromResult(new RespuestaDto<TimelineSsomaDto>(1, "Orden no encontrada."))
            : repositorio.ListarTimelineAsync(idOs, ReglasSsoma.Codigo(tipo), Math.Max(pagina, 1), Math.Clamp(tamano, 1, 500), idUsuario, ct);

    /// <summary>PDF de auditoría con toda la línea de tiempo de la OS (sin paginar).</summary>
    public async Task<RespuestaDto<(byte[] Pdf, string Nombre)>> TimelinePdfAsync(long idOs, long idUsuario, CancellationToken ct = default)
    {
        if (idOs <= 0) return new(1, "Orden no encontrada.");
        var r = await repositorio.ListarTimelineAsync(idOs, null, 1, 0, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        var t = r.Datos;

        var filas = t.Eventos.OrderBy(e => e.RegistradoEn).ThenBy(e => e.IdEvento)
            .Select(e => (IReadOnlyList<object?>)[e.RegistradoEn.ToString("dd/MM/yyyy HH:mm"),
                                                 TiposEvento.TryGetValue(e.Tipo, out var n) ? n : e.Tipo,
                                                 e.Usuario ?? "Sistema", DetalleLegible(e.Payload)]).ToList();
        var doc = new DocumentoTablaPdf(
            $"Línea de tiempo SSOMA · {t.Cabecera.Tipo} {t.Cabecera.Numero}",
            $"{t.Cabecera.RazonSocial} · Estado SSOMA: {t.Cabecera.EstadoSsoma ?? "sin validación"} · {t.Total} eventos",
            new HojaExcel("Línea de tiempo", ["Fecha", "Evento", "Usuario", "Detalle"], filas),
            $"Generado el {DateTime.Now:dd/MM/yyyy HH:mm}. Registro de solo inserción (no editable).");
        return new(2, "OK", (pdf.Generar(doc), $"timeline-ssoma-{t.Cabecera.Numero ?? idOs.ToString()}.pdf"));
    }

    /// <summary>Convierte el payload JSON del evento en «clave: valor · …» legible.</summary>
    internal static string DetalleLegible(string? payload)
    {
        if (string.IsNullOrWhiteSpace(payload)) return "";
        try
        {
            using var j = System.Text.Json.JsonDocument.Parse(payload);
            if (j.RootElement.ValueKind != System.Text.Json.JsonValueKind.Object) return payload;
            var partes = j.RootElement.EnumerateObject()
                .Where(p => p.Value.ValueKind is not (System.Text.Json.JsonValueKind.Null or System.Text.Json.JsonValueKind.Undefined))
                .Select(p => $"{p.Name}: {(p.Value.ValueKind == System.Text.Json.JsonValueKind.String ? p.Value.GetString() : p.Value.GetRawText())}");
            var texto = string.Join(" · ", partes);
            return texto.Length > 600 ? texto[..600] + "…" : texto;
        }
        catch (System.Text.Json.JsonException) { return payload.Length > 600 ? payload[..600] + "…" : payload; }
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
