using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ══════════════════════ HU-17 — Bandeja de Seguimiento Comercial ══════════════════════

public class ObtenerBandejaSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    private static readonly string[] Estados =
    [
        "", "abiertas", "en_seguimiento", "sin_respuesta", "requiere_ajuste", "vencidos",
        "aceptada", "rechazada", "oc_pendientes", "aceptadas_mes", "rechazadas_mes", "todas",
    ];

    public Task<RespuestaDto<BandejaSeguimientoDto>> EjecutarAsync(
        FiltrosBandejaSeguimientoDto f, long idUsuario, CancellationToken ct = default)
    {
        var estado = f.Estado?.Trim().ToLowerInvariant() ?? "";
        if (!Estados.Contains(estado))
            return Task.FromResult(new RespuestaDto<BandejaSeguimientoDto>(1,
                "Estado no válido. Use abiertas, en_seguimiento, sin_respuesta, requiere_ajuste, vencidos, " +
                "aceptada, rechazada, oc_pendientes, aceptadas_mes, rechazadas_mes o todas."));

        var filtros = f with
        {
            IdResponsable = f.IdResponsable is > 0 ? f.IdResponsable : null,
            Estado        = estado,
            Busqueda      = string.IsNullOrWhiteSpace(f.Busqueda) ? null : f.Busqueda.Trim(),
            Pagina        = Math.Max(f.Pagina, 1),
            PorPagina     = Math.Clamp(f.PorPagina, 1, 100),
        };
        return repositorio.ObtenerBandejaAsync(filtros, idUsuario, ct);
    }
}

// ══════════════════════ HU-18 — Vista Detalle del Seguimiento ══════════════════════

public class ObtenerDetalleSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public Task<RespuestaDto<DetalleSeguimientoDto>> EjecutarAsync(long idPropuesta, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return Task.FromResult(new RespuestaDto<DetalleSeguimientoDto>(1, "Propuesta no válida."));
        return repositorio.ObtenerDetalleAsync(idPropuesta, idUsuario, ct);
    }
}

// ══════════════════════ HU-19 — Registro de acciones de seguimiento ══════════════════════

/// <summary>Catálogos, contactos, responsables, plantillas y borrador para los modales de registro.</summary>
public class PrepararRegistroSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public Task<RespuestaDto<PreparacionRegistroSeguimientoDto>> EjecutarAsync(long idPropuesta, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return Task.FromResult(new RespuestaDto<PreparacionRegistroSeguimientoDto>(1, "Propuesta no válida."));
        return repositorio.PrepararRegistroAsync(idPropuesta, idUsuario, ct);
    }
}

/// <summary>Validaciones de forma comunes (el SP vuelve a validar todo contra la BD).</summary>
internal static class ValidacionSeguimiento
{
    /// <summary>Opciones del aviso anticipado (observación del cliente 2026-10-15). null = 15 minutos.</summary>
    public static readonly int[] MinutosAvisoPermitidos = [5, 10, 15, 20, 30, 60];

    public static string? MinutosAviso(int? minutos) =>
        minutos is null || MinutosAvisoPermitidos.Contains(minutos.Value)
            ? null
            : "Seleccione con cuántos minutos de anticipación desea la notificación (5, 10, 15, 20, 30 o 60).";

    public static string? ProximaAccion(bool programar, ProximaAccionEntradaDto? a)
    {
        if (!programar) return null;
        if (a is null)                                 return "Complete los datos de la próxima acción.";
        if (a.IdTipoAccion is null or <= 0)            return "Seleccione el tipo de tarea de la próxima acción.";
        if (a.Fecha is null)                           return "Indique la fecha y hora de la próxima acción.";
        if (a.IdResponsable is null or <= 0)           return "Seleccione el responsable de la próxima acción.";
        if (a.IdPrioridad is null or <= 0)             return "Seleccione la prioridad de la próxima acción.";
        if ((a.Detalle?.Trim().Length ?? 0) > 200)     return "El detalle de la próxima acción admite hasta 200 caracteres.";
        return MinutosAviso(a.MinutosAntesNotificar);
    }

    public static string? Notas(string? notas) =>
        (notas?.Trim().Length ?? 0) > 4000 ? "Las notas admiten hasta 4000 caracteres." : null;
}

/// <summary>Registro general: tipo de seguimiento, resultado, contacto, notas y próxima acción opcional.</summary>
public class RegistrarSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public async Task<RespuestaDto<ResultadoRegistroSeguimientoDto>> EjecutarAsync(
        long idPropuesta, RegistrarSeguimientoDto dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)              return new(1, "Propuesta no válida.");
        if (dto.IdCanal is null or <= 0)   return new(1, "Seleccione el tipo de seguimiento.");
        if (dto.IdResultado is null or <= 0) return new(1, "Seleccione el resultado del seguimiento.");
        if (ValidacionSeguimiento.Notas(dto.Notas) is { } e1) return new(1, e1);
        if (ValidacionSeguimiento.ProximaAccion(dto.ProgramarProximaAccion, dto.ProximaAccion) is { } e2) return new(1, e2);

        var comando = new ComandoRegistroSeguimiento(
            dto.IdCanal, null, dto.IdResultado, null, dto.IdContacto, dto.FechaInteraccion, null,
            dto.Notas?.Trim(), null, dto.ProgramarProximaAccion, dto.ProximaAccion, dto.EjecutaAccionPendiente);

        var r = await repositorio.RegistrarAsync(idPropuesta, comando, idUsuario, false, ct);
        return r.IdTipoMensaje == 2
            ? new(2, r.Mensaje, new ResultadoRegistroSeguimientoDto(r.Datos))
            : new(r.IdTipoMensaje, r.Mensaje);
    }
}

/// <summary>
/// Registro específico de llamada: fecha y hora, resultado y, si el resultado implica conversación
/// efectiva (flag requiere_duracion del catálogo), duración y notas obligatorias. Esa regla la aplica
/// SP_RegistrarSeguimiento porque depende del catálogo.
/// </summary>
public class RegistrarLlamadaSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public async Task<RespuestaDto<ResultadoRegistroSeguimientoDto>> EjecutarAsync(
        long idPropuesta, RegistrarLlamadaDto dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)                  return new(1, "Propuesta no válida.");
        if (dto.FechaInteraccion is null)      return new(1, "Indique la fecha y hora de la llamada.");
        if (dto.IdResultado is null or <= 0)   return new(1, "Seleccione el resultado de la llamada.");
        if (dto.DuracionMinutos is < 0 or > 600)
                                               return new(1, "La duración de la llamada debe estar entre 0 y 600 minutos.");
        if (ValidacionSeguimiento.Notas(dto.Notas) is { } e1) return new(1, e1);
        if (ValidacionSeguimiento.ProximaAccion(dto.ProgramarProximaAccion, dto.ProximaAccion) is { } e2) return new(1, e2);

        var comando = new ComandoRegistroSeguimiento(
            null, "LLAMADA", dto.IdResultado, null, dto.IdContacto, dto.FechaInteraccion, dto.DuracionMinutos,
            dto.Notas?.Trim(), null, dto.ProgramarProximaAccion, dto.ProximaAccion, dto.EjecutaAccionPendiente);

        var r = await repositorio.RegistrarAsync(idPropuesta, comando, idUsuario, false, ct);
        return r.IdTipoMensaje == 2
            ? new(2, r.Mensaje, new ResultadoRegistroSeguimientoDto(r.Datos))
            : new(r.IdTipoMensaje, r.Mensaje);
    }
}

/// <summary>Validación y normalización del correo (destinatarios, asunto y HTML seguro).</summary>
internal static class ValidacionCorreoSeguimiento
{
    public const int MaximoDestinatarios = 20;

    public static (ComandoCorreoSeguimiento? Comando, string? Error) Normalizar(CorreoSeguimientoDto dto, bool exigirCompleto)
    {
        var para = Limpiar(dto.Para);
        var cc   = Limpiar(dto.Cc).Where(c => !para.Any(p => p.Correo.Equals(c.Correo, StringComparison.OrdinalIgnoreCase))).ToList();

        var invalido = para.Concat(cc).FirstOrDefault(d => !EsCorreo(d.Correo));
        if (invalido is not null)
            return (null, $"El correo \"{invalido.Correo}\" no es válido.");
        if (para.Count + cc.Count > MaximoDestinatarios)
            return (null, $"Máximo {MaximoDestinatarios} destinatarios entre Para y CC.");

        var asunto = dto.Asunto?.Trim() ?? "";
        var cuerpo = Servicios.HtmlCorreoSeguro.Limpiar(dto.CuerpoHtml);

        if (asunto.Length > 300)    return (null, "El asunto admite hasta 300 caracteres.");
        if (cuerpo.Length > 200_000) return (null, "El contenido del correo es demasiado grande.");

        if (exigirCompleto)
        {
            if (para.Count == 0)        return (null, "Agregue al menos un destinatario.");
            if (asunto.Length == 0)     return (null, "Indique el asunto del correo.");
            if (Servicios.HtmlCorreoSeguro.ATexto(cuerpo).Length == 0)
                                        return (null, "Escriba el contenido del correo.");
        }

        return (new ComandoCorreoSeguimiento(dto.IdCorreo is > 0 ? dto.IdCorreo : null,
                                             dto.IdPlantilla is > 0 ? dto.IdPlantilla : null,
                                             para, cc, asunto, cuerpo), null);
    }

    private static List<DestinatarioSeguimientoDto> Limpiar(List<DestinatarioSeguimientoDto>? lista) =>
        (lista ?? [])
            .Where(d => !string.IsNullOrWhiteSpace(d.Correo))
            .Select(d => d with { Correo = d.Correo.Trim(), Nombre = string.IsNullOrWhiteSpace(d.Nombre) ? null : d.Nombre.Trim() })
            .DistinctBy(d => d.Correo.ToLowerInvariant())
            .ToList();

    private static bool EsCorreo(string correo) =>
        correo.Length <= 200 && System.Net.Mail.MailAddress.TryCreate(correo, out var m) && m.Address == correo;
}

/// <summary>"Guardar borrador" del modal de correo.</summary>
public class GuardarBorradorCorreoSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public async Task<RespuestaDto<CorreoSeguimientoGuardadoDto>> EjecutarAsync(
        long idPropuesta, CorreoSeguimientoDto dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0) return new(1, "Propuesta no válida.");
        var (comando, error) = ValidacionCorreoSeguimiento.Normalizar(dto, exigirCompleto: false);
        if (comando is null) return new(1, error!);
        return await repositorio.GuardarCorreoAsync(idPropuesta, comando, "borrador", null, null, idUsuario, ct);
    }
}

/// <summary>
/// "Enviar y registrar seguimiento": valida el seguimiento, guarda el correo, lo envía (Brevo) y,
/// si salió, registra el seguimiento con canal CORREO enlazado al correo. Si el envío falla,
/// el correo queda como borrador con el error y no se registra el seguimiento.
/// </summary>
public class EnviarCorreoSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio, NotificadorCorreo notificador)
{
    public async Task<RespuestaDto<ResultadoRegistroSeguimientoDto>> EjecutarAsync(
        long idPropuesta, CorreoSeguimientoDto dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0) return new(1, "Propuesta no válida.");
        var (correo, error) = ValidacionCorreoSeguimiento.Normalizar(dto, exigirCompleto: true);
        if (correo is null) return new(1, error!);
        if (ValidacionSeguimiento.ProximaAccion(dto.ProgramarProximaAccion, dto.ProximaAccion) is { } e) return new(1, e);

        var texto = Servicios.HtmlCorreoSeguro.ATexto(correo.CuerpoHtml);
        var notas = texto.Length > 4000 ? texto[..3997] + "..." : texto;
        var idContacto = dto.IdContacto ?? correo.Para.FirstOrDefault(p => p.IdContacto is > 0)?.IdContacto;

        ComandoRegistroSeguimiento Comando(long? idCorreo = null, string? proveedor = null, string? idMensaje = null) =>
            new(null, "CORREO", dto.IdResultado is > 0 ? dto.IdResultado : null,
                dto.IdResultado is > 0 ? null : "CORREO_ENVIADO",
                idContacto, null, null, notas, correo.Asunto,
                dto.ProgramarProximaAccion, dto.ProximaAccion, dto.EjecutaAccionPendiente,
                idCorreo, proveedor, idMensaje);

        // 1. Validar el seguimiento antes de enviar nada
        var validacion = await repositorio.RegistrarAsync(idPropuesta, Comando(), idUsuario, true, ct);
        if (validacion.IdTipoMensaje != 2) return new(validacion.IdTipoMensaje, validacion.Mensaje);

        // 2. Guardar el correo (queda como borrador hasta confirmar el envío)
        var guardado = await repositorio.GuardarCorreoAsync(idPropuesta, correo, "borrador", null, null, idUsuario, ct);
        if (guardado.IdTipoMensaje != 2 || guardado.Datos is null) return new(guardado.IdTipoMensaje, guardado.Mensaje);
        var g = guardado.Datos;

        // 3. Enviar: desde el remitente del sistema, con el nombre del usuario y "responder a" su correo
        var primero = correo.Para[0];
        var mensaje = new MensajeCorreoDto(
            primero.Correo, primero.Nombre, correo.Asunto, correo.CuerpoHtml, texto,
            ParaAdicionales:  correo.Para.Skip(1).Select(d => new DestinatarioCorreoDto(d.Correo, d.Nombre)).ToList(),
            Cc:               correo.Cc.Select(d => new DestinatarioCorreoDto(d.Correo, d.Nombre)).ToList(),
            ResponderA:       g.CorreoUsuario,
            NombreResponderA: g.Usuario,
            NombreRemitente:  $"{g.Usuario} | Total Weight");

        var envio = await notificador.EnviarAsync("seguimiento_propuesta", mensaje, "propuesta", idPropuesta, idUsuario, ct);
        if (!envio.Enviado)
        {
            await repositorio.GuardarCorreoAsync(idPropuesta, correo with { IdCorreo = g.IdCorreo },
                                                 "error", envio.Proveedor, envio.Error, idUsuario, CancellationToken.None);
            return new(1, $"No se pudo enviar el correo: {envio.Error}. Quedó guardado como borrador.");
        }

        // 4. Registrar el seguimiento enlazado al correo
        var registro = await repositorio.RegistrarAsync(idPropuesta, Comando(g.IdCorreo, envio.Proveedor, envio.IdMensaje),
                                                        idUsuario, false, CancellationToken.None);
        return registro.IdTipoMensaje == 2
            ? new(2, "Correo enviado y seguimiento registrado.", new ResultadoRegistroSeguimientoDto(registro.Datos, g.IdCorreo))
            : new(3, $"El correo se envió, pero no se pudo registrar el seguimiento: {registro.Mensaje}");
    }
}

/// <summary>Documentos adjuntos (opcionales) de un seguimiento: hasta 5 archivos de 10 MB.</summary>
public class SubirAdjuntosSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio, IAlmacenArchivos almacen)
{
    public const long TamanoMaximoBytes = 10 * 1024 * 1024;
    public const int  MaximoArchivos    = 5;

    private static readonly Dictionary<string, string> Tipos = new(StringComparer.OrdinalIgnoreCase)
    {
        [".pdf"]  = "application/pdf",
        [".png"]  = "image/png",
        [".jpg"]  = "image/jpeg",
        [".jpeg"] = "image/jpeg",
        [".webp"] = "image/webp",
        [".doc"]  = "application/msword",
        [".docx"] = "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        [".xls"]  = "application/vnd.ms-excel",
        [".xlsx"] = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        [".msg"]  = "application/vnd.ms-outlook",
        [".eml"]  = "message/rfc822",
        [".txt"]  = "text/plain",
    };

    public record ArchivoEntrada(Stream Contenido, string? NombreArchivo, long TamanoBytes);

    public async Task<RespuestaDto<List<AdjuntoSeguimientoDto>>> EjecutarAsync(
        long idSeguimiento, IReadOnlyList<ArchivoEntrada> archivos, long idUsuario, CancellationToken ct = default)
    {
        if (idSeguimiento <= 0)        return new(1, "Seguimiento no válido.");
        if (archivos.Count == 0)       return new(1, "Seleccione al menos un archivo.");
        if (archivos.Count > MaximoArchivos) return new(1, $"Máximo {MaximoArchivos} archivos por seguimiento.");

        if (ValidarArchivos(archivos) is { } error) return new(1, error);

        var resultado = new List<AdjuntoSeguimientoDto>();
        foreach (var a in archivos)
        {
            var validacion = await repositorio.RegistrarAdjuntoAsync(idSeguimiento, "", "", "", 0, idUsuario, true, ct);
            if (validacion.IdTipoMensaje != 2)
                return resultado.Count == 0
                    ? new(validacion.IdTipoMensaje, validacion.Mensaje)
                    : new(1, $"Se guardaron {resultado.Count} archivo(s). {validacion.Mensaje}", resultado);

            var ext    = Path.GetExtension(a.NombreArchivo!).ToLowerInvariant();
            var nombre = NormalizarNombre(a.NombreArchivo!, ext);
            var ruta   = $"seguimientos/{idSeguimiento}/{DateTime.UtcNow:yyyyMMddHHmmss}_{Guid.NewGuid():N}{ext}";

            await almacen.GuardarAsync(ruta, a.Contenido, ct);
            var registro = await repositorio.RegistrarAdjuntoAsync(idSeguimiento, nombre, ruta, Tipos[ext], a.TamanoBytes, idUsuario, false, ct);
            if (registro.IdTipoMensaje != 2)
            {
                await almacen.EliminarAsync(ruta, CancellationToken.None);
                return new(registro.IdTipoMensaje, registro.Mensaje, resultado);
            }
            resultado.Add(new AdjuntoSeguimientoDto(registro.Datos, nombre, a.TamanoBytes, $"/api/crm/seguimiento/adjuntos/{registro.Datos}"));
        }
        return new(2, resultado.Count == 1 ? "Adjunto guardado." : $"{resultado.Count} adjuntos guardados.", resultado);
    }

    /// <summary>Cantidad, tipo y tamaño de los archivos. null = válidos.</summary>
    public static string? ValidarArchivos(IReadOnlyList<ArchivoEntrada> archivos)
    {
        if (archivos.Count > MaximoArchivos) return $"Máximo {MaximoArchivos} archivos.";
        foreach (var a in archivos)
        {
            var ext = Path.GetExtension(a.NombreArchivo ?? "");
            if (!Tipos.ContainsKey(ext))
                return $"\"{a.NombreArchivo}\": tipo de archivo no permitido (PDF, imágenes, Word, Excel, correo o texto).";
            if (a.TamanoBytes <= 0 || a.TamanoBytes > TamanoMaximoBytes)
                return $"\"{a.NombreArchivo}\": el archivo debe pesar entre 1 byte y 10 MB.";
        }
        return null;
    }

    public static string TipoContenido(string ext) => Tipos[ext];

    public static string NormalizarNombre(string nombreArchivo, string ext)
    {
        var nombre = Path.GetFileName(nombreArchivo).Trim();
        foreach (var c in Path.GetInvalidFileNameChars())
            nombre = nombre.Replace(c, '_');
        if (nombre.Length == 0) nombre = "adjunto" + ext;
        if (nombre.Length > 255) nombre = nombre[..(255 - ext.Length)] + ext;
        return nombre;
    }
}

/// <summary>Abre un adjunto de seguimiento para verlo o descargarlo.</summary>
public class ObtenerAdjuntoSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio, IAlmacenArchivos almacen)
{
    public async Task<RespuestaDto<ArchivoDescargaDto>> EjecutarAsync(long idAdjunto, long idUsuario, CancellationToken ct = default)
    {
        if (idAdjunto <= 0) return new(1, "Adjunto no válido.");
        var ruta = await repositorio.ObtenerAdjuntoAsync(idAdjunto, idUsuario, ct);
        if (ruta.IdTipoMensaje != 2 || ruta.Datos is null)
            return new(ruta.IdTipoMensaje, ruta.Mensaje);

        var contenido = await almacen.AbrirLecturaAsync(ruta.Datos.Ruta, ct);
        if (contenido is null)
            return new(1, "El adjunto está registrado pero no se encontró en el almacenamiento.");

        return new(2, ruta.Mensaje, new ArchivoDescargaDto(contenido, ruta.Datos.NombreArchivo, ruta.Datos.TipoContenido));
    }
}

// ══════════════════════ HU-20 — Reprogramación de acciones ══════════════════════

/// <summary>Acción actual, catálogos, responsables, motivos e historial para el modal de reprogramación.</summary>
public class PrepararReprogramacionSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public Task<RespuestaDto<PreparacionReprogramacionDto>> EjecutarAsync(long idPropuesta, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return Task.FromResult(new RespuestaDto<PreparacionReprogramacionDto>(1, "Propuesta no válida."));
        return repositorio.PrepararReprogramacionAsync(idPropuesta, idUsuario, ct);
    }
}

/// <summary>
/// Reprograma la próxima acción pendiente: tipo, nueva fecha y hora, prioridad, responsable,
/// motivo (radio buttons) y detalle obligatorio. Guarda el historial con la acción anterior.
/// </summary>
public class ReprogramarAccionSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public async Task<RespuestaDto<ResultadoReprogramacionDto>> EjecutarAsync(
        long idPropuesta, ReprogramarAccionDto dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)                    return new(1, "Propuesta no válida.");
        if (dto.IdTipoAccion is null or <= 0)    return new(1, "Seleccione el tipo de acción.");
        if (dto.Fecha is null)                   return new(1, "Indique la nueva fecha y hora.");
        if (dto.IdPrioridad is null or <= 0)     return new(1, "Seleccione la prioridad.");
        if (dto.IdResponsable is null or <= 0)   return new(1, "Seleccione el responsable.");
        if (dto.IdMotivo is null or <= 0)        return new(1, "Seleccione el motivo de la reprogramación.");

        var detalle = dto.Detalle?.Trim() ?? "";
        if (detalle.Length < 10)  return new(1, "Explique el motivo de la reprogramación (mínimo 10 caracteres).");
        if (detalle.Length > 500) return new(1, "El detalle admite hasta 500 caracteres.");
        if (ValidacionSeguimiento.MinutosAviso(dto.MinutosAntesNotificar) is { } e) return new(1, e);

        var r = await repositorio.ReprogramarAccionAsync(idPropuesta, dto with { Detalle = detalle }, idUsuario, ct);
        return r.IdTipoMensaje == 2
            ? new(2, r.Mensaje, new ResultadoReprogramacionDto(r.Datos))
            : new(r.IdTipoMensaje, r.Mensaje);
    }
}

/// <summary>
/// #4515 extra — "Programar acción": agenda una acción manual adicional a las llamadas automáticas semanales, sin registrar una
/// interacción. Sale en proximasAcciones[] del detalle (origen manual, id negativo); el aviso anticipado lo manda el worker de
/// recordatorios y el de acciones automáticas la marca realizada o vencida.
/// </summary>
public class ProgramarAccionSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public async Task<RespuestaDto<ResultadoProgramarAccionSeguimientoDto>> EjecutarAsync(
        long idPropuesta, ProgramarAccionSeguimientoDto? dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)                    return new(1, "Propuesta no válida.");
        if (dto is null)                         return new(1, "Complete los datos de la acción.");
        if (dto.IdTipoAccion is null or <= 0)    return new(1, "Seleccione el tipo de tarea de la acción.");
        if (dto.Fecha is null)                   return new(1, "Indique la fecha y hora de la acción.");
        if (dto.IdResponsable is null or <= 0)   return new(1, "Seleccione el responsable de la acción.");
        if (dto.IdPrioridad is null or <= 0)     return new(1, "Seleccione la prioridad de la acción.");

        var detalle = dto.Detalle?.Trim();
        if (detalle?.Length > 200) return new(1, "El detalle de la acción admite hasta 200 caracteres.");
        if (ValidacionSeguimiento.MinutosAviso(dto.MinutosAntesNotificar) is { } e) return new(1, e);

        var r = await repositorio.ProgramarAccionAsync(idPropuesta,
            dto with { Detalle = string.IsNullOrEmpty(detalle) ? null : detalle }, idUsuario, ct);
        return r.IdTipoMensaje == 2
            ? new(2, r.Mensaje, new ResultadoProgramarAccionSeguimientoDto(r.Datos))
            : new(r.IdTipoMensaje, r.Mensaje);
    }
}

// ══════════════════════ HU-21 — Cierre del seguimiento ══════════════════════

/// <summary>Cabecera, tipos de aceptación, motivos (tal cual) y contactos para los modales de cierre.</summary>
public class PrepararCierreSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public Task<RespuestaDto<PreparacionCierreSeguimientoDto>> EjecutarAsync(long idPropuesta, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return Task.FromResult(new RespuestaDto<PreparacionCierreSeguimientoDto>(1, "Propuesta no válida."));
        return repositorio.PrepararCierreAsync(idPropuesta, idUsuario, ct);
    }
}

/// <summary>
/// Aceptación: tipo, contacto que confirma y fecha/hora. La propuesta pasa a Órdenes de Compra.
/// Evidencia obligatoria (observación del cliente 2026-10-15), dos formas:
///   - Con archivos (multipart): valida los archivos, valida en el SP sin guardar, guarda los archivos y
///     registra el cierre con los adjuntos en una sola transacción (si falla, borra los archivos).
///   - Sin archivos (JSON, flujo actual del front): registra el cierre y el front sube la evidencia
///     enseguida con POST registros/{idSeguimiento}/adjuntos. El modal no deja guardar sin archivos.
/// </summary>
public class RegistrarAceptacionSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio, IAlmacenArchivos almacen,
                                                     IValidadorAceptacionIa ia)
{
    public async Task<RespuestaDto<ResultadoCierreSeguimientoDto>> EjecutarAsync(
        long idPropuesta, RegistrarAceptacionDto dto, IReadOnlyList<SubirAdjuntosSeguimientoCasoDeUso.ArchivoEntrada> archivos,
        long idUsuario, CancellationToken ct = default)
    {
        string? error = idPropuesta <= 0                 ? "Propuesta no válida."
                      : dto.IdTipoAceptacion is null or <= 0 ? "Seleccione el tipo de aceptación."
                      : dto.IdContacto is null or <= 0   ? "Seleccione el contacto que confirma la aceptación."
                      : (dto.Comentario?.Trim().Length ?? 0) > 2000 ? "El comentario admite hasta 2000 caracteres."
                      : SubirAdjuntosSeguimientoCasoDeUso.ValidarArchivos(archivos);
        if (error is not null) return new(1, error);

        var comando = new ComandoCierreSeguimiento(
            "aceptacion", dto.IdTipoAceptacion, null, dto.IdContacto, dto.Fecha, dto.Comentario?.Trim(), []);

        // Flujo actual del front: la evidencia llega después por el endpoint de adjuntos (el front debe validarla antes con
        // POST .../aceptacion/validar; para que el bloqueo lo garantice el back, usar la variante multipart).
        if (archivos.Count == 0)
            return await repositorio.CerrarAsync(idPropuesta, comando, idUsuario, false, ct);

        // 1. Validar el cierre antes de guardar archivos
        var validacion = await repositorio.CerrarAsync(idPropuesta, comando, idUsuario, true, ct);
        if (validacion.IdTipoMensaje != 2) return validacion;

        // 2. #4480 / #4516: la IA valida la evidencia. Bloqueo duro: solo "aprobada" registra; rechazada u omitida (IA caída o sin
        //    poder leerla) no registran nada.
        var contenidos = await ValidacionAceptacionIa.LeerAsync(archivos, ct);
        if (ValidacionAceptacionIa.VerificarFirmas(contenidos) is { } firma) return new(1, firma);
        var dictamen = await ValidacionAceptacionIa.ValidarAsync(repositorio, ia, idPropuesta, dto.IdContacto, contenidos, idUsuario, ct);
        if (dictamen.IdTipoMensaje != 2) return new(dictamen.IdTipoMensaje, dictamen.Mensaje);
        if (dictamen.Datos!.Estado == "rechazada")
            return new(1, $"La IA no validó la evidencia: {dictamen.Datos.Motivo}");
        if (dictamen.Datos.Estado != "aprobada")
            return new(1, $"La IA no pudo validar la evidencia, así que no se registra la aceptación: {dictamen.Datos.Motivo} Vuelva a intentarlo en unos minutos o adjunte una evidencia más clara.");

        // 3. Guardar la evidencia
        var guardados = new List<EvidenciaCierreDto>();
        try
        {
            foreach (var a in contenidos)
            {
                var ruta = $"seguimientos/aceptaciones/{idPropuesta}/{DateTime.UtcNow:yyyyMMddHHmmss}_{Guid.NewGuid():N}{a.Extension}";
                await using (var s = new MemoryStream(a.Contenido, writable: false))
                    await almacen.GuardarAsync(ruta, s, ct);
                guardados.Add(new EvidenciaCierreDto(
                    SubirAdjuntosSeguimientoCasoDeUso.NormalizarNombre(a.Nombre, a.Extension), ruta,
                    SubirAdjuntosSeguimientoCasoDeUso.TipoContenido(a.Extension), a.Contenido.LongLength));
            }

            // 4. Registrar el cierre con los adjuntos (misma transacción en el SP)
            var r = await repositorio.CerrarAsync(idPropuesta, comando with { Adjuntos = guardados }, idUsuario, false, ct);
            if (r.IdTipoMensaje != 2)
            {
                await EliminarAsync(guardados);
                return r;
            }

            // 5. Auditoría: el dictamen queda en la aceptación (si falla, la aceptación ya está registrada)
            try
            {
                await repositorio.GuardarDictamenIaAceptacionAsync(r.Datos!.IdSeguimiento,
                    System.Text.Json.JsonSerializer.Serialize(dictamen.Datos, new System.Text.Json.JsonSerializerOptions(System.Text.Json.JsonSerializerDefaults.Web)),
                    idUsuario, CancellationToken.None);
            }
            catch { /* la auditoría no revierte la aceptación */ }

            return new(2, r.Mensaje, r.Datos! with { DictamenIa = dictamen.Datos });
        }
        catch
        {
            await EliminarAsync(guardados);
            throw;
        }
    }

    private async Task EliminarAsync(IEnumerable<EvidenciaCierreDto> archivos)
    {
        foreach (var a in archivos)
        {
            try { await almacen.EliminarAsync(a.Ruta, CancellationToken.None); }
            catch { /* el archivo huérfano no impide responder */ }
        }
    }
}

/// <summary>
/// #4480 — Solo validación (no guarda nada): la IA lee la evidencia y dictamina si muestra la aceptación del cliente.
/// El front lo llama al adjuntar la evidencia en el modal de aceptación; con "rechazada" no deja registrar.
/// La misma consulta se repite al registrar (la respuesta de la IA queda en caché 30 min, no gasta cuota de nuevo).
/// </summary>
public class ValidarAceptacionSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio, IValidadorAceptacionIa ia)
{
    public async Task<RespuestaDto<DictamenAceptacionDto>> EjecutarAsync(
        long idPropuesta, long? idContacto, IReadOnlyList<SubirAdjuntosSeguimientoCasoDeUso.ArchivoEntrada> archivos,
        long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)     return new(1, "Propuesta no válida.");
        if (archivos.Count == 0)  return new(1, "Adjunte al menos un archivo de evidencia de la aceptación.");
        if (SubirAdjuntosSeguimientoCasoDeUso.ValidarArchivos(archivos) is { } error) return new(1, error);

        var contenidos = await ValidacionAceptacionIa.LeerAsync(archivos, ct);
        if (ValidacionAceptacionIa.VerificarFirmas(contenidos) is { } firma) return new(1, firma);
        return await ValidacionAceptacionIa.ValidarAsync(repositorio, ia, idPropuesta, idContacto, contenidos, idUsuario, ct);
    }
}

/// <summary>#4480 — Pasos comunes de la validación con IA de la evidencia de aceptación.</summary>
public static class ValidacionAceptacionIa
{
    public static async Task<List<ArchivoAceptacionIa>> LeerAsync(IReadOnlyList<SubirAdjuntosSeguimientoCasoDeUso.ArchivoEntrada> archivos,
                                                                  CancellationToken ct)
    {
        var lista = new List<ArchivoAceptacionIa>(archivos.Count);
        foreach (var a in archivos)
        {
            using var ms = new MemoryStream();
            await a.Contenido.CopyToAsync(ms, ct);
            lista.Add(new ArchivoAceptacionIa(a.NombreArchivo ?? "archivo", Path.GetExtension(a.NombreArchivo ?? "").ToLowerInvariant(), ms.ToArray()));
        }
        return lista;
    }

    /// <summary>
    /// #4516: el contenido debe coincidir con la extensión (firma del archivo), para que no pase, por ejemplo, un ejecutable renombrado a .png.
    /// .eml y .txt son texto y no tienen firma. null = todos válidos.
    /// </summary>
    public static string? VerificarFirmas(IReadOnlyList<ArchivoAceptacionIa> archivos)
    {
        foreach (var a in archivos)
        {
            var b = a.Contenido;
            bool Empieza(params byte[] f) => b.Length >= f.Length && b.AsSpan(0, f.Length).SequenceEqual(f);
            var valida = a.Extension switch
            {
                ".jpg" or ".jpeg" => Empieza(0xFF, 0xD8, 0xFF),
                ".png"            => Empieza(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A),
                ".webp"           => b.Length >= 12 && Empieza(0x52, 0x49, 0x46, 0x46) && b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50,
                ".pdf"            => Empieza(0x25, 0x50, 0x44, 0x46, 0x2D),
                ".msg" or ".doc" or ".xls" => Empieza(0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1),
                ".docx" or ".xlsx" => Empieza(0x50, 0x4B, 0x03, 0x04),
                _                 => true,
            };
            if (!valida) return $"\"{a.Nombre}\": el contenido no corresponde a un archivo {a.Extension.TrimStart('.').ToUpperInvariant()} válido.";
        }
        return null;
    }

    /// <summary>Contexto de la propuesta (y permiso del usuario) desde la preparación del cierre; luego la IA.</summary>
    public static async Task<RespuestaDto<DictamenAceptacionDto>> ValidarAsync(
        ISeguimientoComercialRepositorio repositorio, IValidadorAceptacionIa ia, long idPropuesta, long? idContacto,
        IReadOnlyList<ArchivoAceptacionIa> archivos, long idUsuario, CancellationToken ct)
    {
        var prep = await repositorio.PrepararCierreAsync(idPropuesta, idUsuario, ct);
        if (prep.IdTipoMensaje != 2 || prep.Datos is null) return new(prep.IdTipoMensaje, prep.Mensaje);

        var c = prep.Datos.Cabecera;
        var contacto = idContacto is > 0
            ? prep.Datos.Contactos.FirstOrDefault(x => x.IdContacto == idContacto)?.Nombres
            : c.Contacto;
        var monto = $"{c.MonedaSimbolo ?? c.Moneda} {c.Total:N2}".Trim();

        var dictamen = await ia.ValidarAsync(new SolicitudValidacionAceptacionIa(archivos, c.RazonSocial, c.Ruc, c.Numero, monto, contacto), ct);
        var mensaje = dictamen.Estado switch
        {
            "aprobada"  => "La IA validó la evidencia de aceptación.",
            "rechazada" => "La IA no validó la evidencia de aceptación.",
            _           => "La IA no pudo validar la evidencia: no se puede registrar la aceptación hasta que la valide.",
        };
        return new(2, mensaje, dictamen);
    }
}

/// <summary>Rechazo: motivo tipificado y comentario justificativo (mínimo 20 caracteres).</summary>
public class RegistrarRechazoSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public Task<RespuestaDto<ResultadoCierreSeguimientoDto>> EjecutarAsync(
        long idPropuesta, RegistrarRechazoDto dto, long idUsuario, CancellationToken ct = default)
    {
        var comentario = dto.Comentario?.Trim() ?? "";
        string? error = idPropuesta <= 0           ? "Propuesta no válida."
                      : dto.IdMotivo is null or <= 0 ? "Seleccione el motivo del rechazo."
                      : comentario.Length < 20      ? "Escriba la justificación del rechazo (mínimo 20 caracteres)."
                      : comentario.Length > 2000    ? "El comentario admite hasta 2000 caracteres."
                      : null;
        if (error is not null) return Task.FromResult(new RespuestaDto<ResultadoCierreSeguimientoDto>(1, error));

        return repositorio.CerrarAsync(idPropuesta, new ComandoCierreSeguimiento(
            "rechazo", null, dto.IdMotivo, null, dto.Fecha, comentario, []), idUsuario, false, ct);
    }
}

// ══════════════════════ Observaciones 2026-10-15 — Notificación anticipada ══════════════════════

/// <summary>
/// Una pasada del worker: notifica en la plataforma las acciones de seguimiento cuyo aviso anticipado
/// ya venció y limpia los recordatorios que dejaron de aplicar.
/// </summary>
public class ProcesarRecordatoriosSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public const int LimitePorPasada = 200;

    public Task<RespuestaDto<ResultadoRecordatoriosSeguimientoDto>> EjecutarAsync(CancellationToken ct = default)
        => repositorio.ProcesarRecordatoriosAsync(LimitePorPasada, ct);
}

// ══════════════════════ Observación 4515 — Llamadas automáticas semanales ══════════════════════

/// <summary>
/// Una pasada del worker: marca realizadas las llamadas semanales que ya tienen seguimiento registrado, avisa al comercial
/// cuando la semana está por culminar sin registro y deja vencidas (con aviso) las que pasaron su fecha.
/// </summary>
public class ProcesarAccionesAutomaticasSeguimientoCasoDeUso(ISeguimientoComercialRepositorio repositorio)
{
    public const int LimitePorPasada = 200;

    public Task<RespuestaDto<ResultadoAccionesAutomaticasSeguimientoDto>> EjecutarAsync(CancellationToken ct = default)
        => repositorio.ProcesarAccionesAutomaticasAsync(LimitePorPasada, ct);
}
