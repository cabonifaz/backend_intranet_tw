using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ─────────────────────────────────────────────────────────────────────────────
// HU-12 — Envío a Visto Bueno y Anulación de Propuesta. Validaciones de forma
// aquí. Las de negocio (estado, última versión, requisitos, aprobador, SLA,
// permisos, OC vinculada) están en SP_EnviarVistoBuenoPropuesta y SP_AnularPropuesta.
// ─────────────────────────────────────────────────────────────────────────────

public class PrepararVistoBuenoPropuestaCasoDeUso(IPropuestasRepositorio repositorio)
{
    public Task<RespuestaDto<VistoBuenoPropuestaDto>> EjecutarAsync(long idPropuesta, long idUsuario, CancellationToken ct = default)
        => idPropuesta <= 0
            ? Task.FromResult(new RespuestaDto<VistoBuenoPropuestaDto>(1, "Indique la propuesta."))
            : repositorio.EnviarVistoBuenoAsync(idPropuesta, null, soloPreparar: true, idUsuario, ct);
}

public class EnviarVistoBuenoPropuestaCasoDeUso(IPropuestasRepositorio repositorio, INotificadorTiempoReal notificador)
{
    private const int MaxComentario = 2000;

    public async Task<RespuestaDto<VistoBuenoPropuestaDto>> EjecutarAsync(
        long idPropuesta, EnviarVistoBuenoPropuestaDto? dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return new RespuestaDto<VistoBuenoPropuestaDto>(1, "Indique la propuesta.");

        var comentario = dto?.Comentario?.Trim();
        if (comentario is { Length: > MaxComentario })
            return new RespuestaDto<VistoBuenoPropuestaDto>(1, $"El comentario no puede superar los {MaxComentario} caracteres.");

        var r = await repositorio.EnviarVistoBuenoAsync(idPropuesta, comentario, soloPreparar: false, idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { } d)
            await notificador.VbAsignadoAsync(d);
        return r;
    }
}

public class PrepararAnulacionPropuestaCasoDeUso(IPropuestasRepositorio repositorio)
{
    public Task<RespuestaDto<AnulacionPropuestaDto>> EjecutarAsync(long idPropuesta, long idUsuario, CancellationToken ct = default)
        => idPropuesta <= 0
            ? Task.FromResult(new RespuestaDto<AnulacionPropuestaDto>(1, "Indique la propuesta."))
            : repositorio.AnularPropuestaAsync(idPropuesta, null, null, false, soloPreparar: true, idUsuario, ct);
}

public class AnularPropuestaCasoDeUso(IPropuestasRepositorio repositorio)
{
    private const int MinJustificacion = 20;
    private const int MaxJustificacion = 2000;

    public async Task<RespuestaDto<AnulacionPropuestaDto>> EjecutarAsync(
        long idPropuesta, AnularPropuestaDto? dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return new RespuestaDto<AnulacionPropuestaDto>(1, "Indique la propuesta.");
        if (dto is null)
            return new RespuestaDto<AnulacionPropuestaDto>(1, "Indique los datos de la anulación.");
        if (dto.IdMotivoAnulacion is null or <= 0)
            return new RespuestaDto<AnulacionPropuestaDto>(1, "Seleccione el motivo de anulación.");

        var justificacion = dto.Justificacion?.Trim() ?? "";
        if (justificacion.Length < MinJustificacion)
            return new RespuestaDto<AnulacionPropuestaDto>(1,
                $"La justificación detallada es obligatoria (mínimo {MinJustificacion} caracteres).");
        if (justificacion.Length > MaxJustificacion)
            return new RespuestaDto<AnulacionPropuestaDto>(1,
                $"La justificación no puede superar los {MaxJustificacion} caracteres.");
        if (!dto.ConfirmacionCritica)
            return new RespuestaDto<AnulacionPropuestaDto>(1, "Marque la Confirmación Crítica para anular la propuesta.");

        return await repositorio.AnularPropuestaAsync(
            idPropuesta, dto.IdMotivoAnulacion, justificacion, true, soloPreparar: false, idUsuario, ct);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// HU-10b — Envío de propuesta al cliente (post VB aprobado)
// ─────────────────────────────────────────────────────────────────────────────

/// <summary>
/// Datos del modal "Enviar al cliente". Estado aprobado = envío (HU-10b); estado enviado = reenvío (#4513), con el último correo
/// enviado en UltimoEnvio para precargar el formulario. #4512: si hay texto base activo y predeterminado de la categoría
/// (propuesta_correo_envio / propuesta_correo_reenvio) va como PRIMERA plantilla (IdPlantilla 0, código TEXTO_BASE):
/// nombre del texto base = asunto, texto = cuerpo, con {Cliente}, {RUC}, {Fecha}, {Propuesta} y {Contacto} reemplazados.
/// </summary>
public class PrepararEnvioClienteCasoDeUso(IPropuestasRepositorio repositorio, ResolverTextoBaseCliente textosBase)
{
    public const string CodigoPlantillaTextoBase = "TEXTO_BASE";

    public async Task<RespuestaDto<PreparacionEnvioClienteDto>> EjecutarAsync(long idPropuesta, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0) return new RespuestaDto<PreparacionEnvioClienteDto>(1, "Indique la propuesta.");

        var r = await repositorio.PrepararEnvioClienteAsync(idPropuesta, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return r;

        var d   = r.Datos;
        var cab = d.Cabecera;
        var categoria = d.EsReenvio ? CategoriasTextoBaseCliente.PropuestaCorreoReenvio : CategoriasTextoBaseCliente.PropuestaCorreoEnvio;
        var t = await textosBase.ObtenerAsync(categoria, new Dictionary<string, string?>(StringComparer.OrdinalIgnoreCase)
        {
            ["Cliente"]   = cab.RazonSocial,
            ["RUC"]       = cab.Ruc,
            ["Fecha"]     = (cab.FechaServidor ?? DateTime.Now).ToString("dd/MM/yyyy"),
            ["Propuesta"] = cab.Numero,
            ["Contacto"]  = string.IsNullOrWhiteSpace(cab.Contacto) ? cab.RazonSocial : cab.Contacto,
        }, ct);
        if (t is null) return r;

        var asunto = string.IsNullOrWhiteSpace(t.Asunto) ? $"Propuesta {cab.Numero} · Total Weight" : t.Asunto;
        var plantillas = new List<PlantillaEnvioClienteDto>
        {
            new(0, CodigoPlantillaTextoBase, d.EsReenvio ? "Texto base · Reenvío" : "Texto base · Envío", asunto, t.CuerpoHtml),
        };
        plantillas.AddRange(d.Plantillas);
        return new RespuestaDto<PreparacionEnvioClienteDto>(2, r.Mensaje, d with { Plantillas = plantillas });
    }
}

/// <summary>HU-10b — Envía la propuesta aprobada al cliente: pasa a 'enviado', manda el correo con el PDF y lo registra (#4513).</summary>
public class EnviarPropuestaClienteCasoDeUso(
    IPropuestasRepositorio       repositorio,
    NotificadorCorreo            notificador,
    GenerarPdfPropuestaCasoDeUso generarPdf)
{
    public async Task<RespuestaDto<EnvioPropuestaClienteDto>> EjecutarAsync(
        long idPropuesta, EnviarPropuestaClienteDto? dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return new RespuestaDto<EnvioPropuestaClienteDto>(1, "Indique la propuesta.");
        var correo = CorreoPropuestaCliente.Validar(dto, out var error);
        if (correo is null)
            return new RespuestaDto<EnvioPropuestaClienteDto>(1, error!);

        // 1. Marca la propuesta como 'enviado' (valida permisos + autoría + estado 'aprobado' en el SP).
        var r = await repositorio.EnviarPropuestaClienteAsync(idPropuesta, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null)
            return r;

        // 2. Envía el correo via Brevo (no revierte el estado si falla — se marca en el resultado) y lo registra.
        await CorreoPropuestaCliente.EnviarAsync(repositorio, notificador, generarPdf, idPropuesta, r.Datos, correo, dto!.IdPlantilla,
                                                 "envio", "envio_propuesta_cliente", idUsuario, ct);
        return r;
    }
}

/// <summary>
/// #4513 — Reenvía al cliente una propuesta ya enviada (seguimiento abierto), con el mismo body y respuesta que enviar-cliente.
/// No cambia el estado. El correo lleva el PDF vigente y queda en el timeline del seguimiento (correo_reenviado).
/// </summary>
public class ReenviarPropuestaClienteCasoDeUso(
    IPropuestasRepositorio       repositorio,
    NotificadorCorreo            notificador,
    GenerarPdfPropuestaCasoDeUso generarPdf)
{
    public async Task<RespuestaDto<EnvioPropuestaClienteDto>> EjecutarAsync(
        long idPropuesta, EnviarPropuestaClienteDto? dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return new RespuestaDto<EnvioPropuestaClienteDto>(1, "Indique la propuesta.");
        var correo = CorreoPropuestaCliente.Validar(dto, out var error);
        if (correo is null)
            return new RespuestaDto<EnvioPropuestaClienteDto>(1, error!);

        var r = await repositorio.ValidarReenvioPropuestaClienteAsync(idPropuesta, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null)
            return r;

        await CorreoPropuestaCliente.EnviarAsync(repositorio, notificador, generarPdf, idPropuesta, r.Datos, correo, dto!.IdPlantilla,
                                                 "reenvio", "reenvio_propuesta_cliente", idUsuario, ct);
        return new RespuestaDto<EnvioPropuestaClienteDto>(2,
            r.Datos.CorreoEnviado ? "Propuesta reenviada al cliente." : "No se pudo reenviar el correo al cliente.", r.Datos);
    }
}

/// <summary>Validación, envío por Brevo (con el PDF adjunto) y registro del correo de la propuesta al cliente (envío y reenvío).</summary>
internal static class CorreoPropuestaCliente
{
    private const int MaxAsunto = 300;
    private const int MaxCuerpo = 50_000;

    internal sealed record Datos(List<DestinatarioEnvioClienteDto> Para, List<DestinatarioEnvioClienteDto> Cc, string Asunto, string Cuerpo);

    internal static Datos? Validar(EnviarPropuestaClienteDto? dto, out string? error)
    {
        error = null;
        if (dto is null) { error = "Indique los datos del correo."; return null; }

        var para = (dto.Para ?? [])
            .Where(d => !string.IsNullOrWhiteSpace(d.Correo))
            .Select(d => new DestinatarioEnvioClienteDto(d.Correo.Trim(), d.Nombre?.Trim(), d.IdContacto))
            .ToList();
        if (para.Count == 0) { error = "Agregue al menos un destinatario (PARA)."; return null; }

        var asunto = dto.Asunto?.Trim() ?? "";
        if (asunto.Length == 0) { error = "El asunto es obligatorio."; return null; }
        if (asunto.Length > MaxAsunto) { error = $"El asunto no puede superar los {MaxAsunto} caracteres."; return null; }

        var cuerpo = dto.CuerpoHtml?.Trim() ?? "";
        if (cuerpo.Length == 0) { error = "El cuerpo del correo es obligatorio."; return null; }
        if (cuerpo.Length > MaxCuerpo) { error = $"El cuerpo del correo no puede superar los {MaxCuerpo} caracteres."; return null; }

        var cc = (dto.Cc ?? [])
            .Where(d => !string.IsNullOrWhiteSpace(d.Correo))
            .Select(d => new DestinatarioEnvioClienteDto(d.Correo.Trim(), d.Nombre?.Trim(), d.IdContacto))
            .ToList();
        return new Datos(para, cc, asunto, cuerpo);
    }

    /// <summary>Envía el correo y completa CorreoEnviado / CorreoError del resultado. El registro nunca impide la respuesta.</summary>
    internal static async Task EnviarAsync(IPropuestasRepositorio repositorio, NotificadorCorreo notificador, GenerarPdfPropuestaCasoDeUso generarPdf,
                                           long idPropuesta, EnvioPropuestaClienteDto resultado, Datos c, int? idPlantilla,
                                           string tipoRegistro, string tipoCorreo, long idUsuario, CancellationToken ct)
    {
        // PDF adjunto: si falla, el correo igual sale sin adjunto (se avisa en el error).
        var adjuntos = new List<AdjuntoCorreoDto>();
        var pdfResp = await generarPdf.EjecutarAsync(idPropuesta, ct);
        string? avisoPdf = null;
        if (pdfResp.IdTipoMensaje == 2 && pdfResp.Datos is { Length: > 0 })
            adjuntos.Add(new AdjuntoCorreoDto($"{resultado.Numero}.pdf", Convert.ToBase64String(pdfResp.Datos)));
        else
            avisoPdf = $"No se pudo adjuntar el PDF ({pdfResp.Mensaje}).";

        var adicionales = c.Para.Skip(1).Select(d => new DestinatarioCorreoDto(d.Correo, d.Nombre)).ToList();
        var cc          = c.Cc.Select(d => new DestinatarioCorreoDto(d.Correo, d.Nombre)).ToList();
        var mensaje = new MensajeCorreoDto(
            Para:            c.Para[0].Correo,
            NombrePara:      c.Para[0].Nombre,
            Asunto:          c.Asunto,
            Html:            c.Cuerpo,
            Texto:           ResolverTextoBaseCliente.SinHtml(c.Cuerpo),
            ParaAdicionales: adicionales.Count > 0 ? adicionales : null,
            Cc:              cc.Count > 0 ? cc : null,
            Adjuntos:        adjuntos.Count > 0 ? adjuntos : null);

        var envio = await notificador.EnviarAsync(tipoCorreo, mensaje, "propuesta", idPropuesta, idUsuario, ct);
        resultado.CorreoEnviado = envio.Enviado;
        resultado.CorreoError   = avisoPdf is null ? envio.Error : $"{envio.Error ?? ""} {avisoPdf}".Trim();

        try
        {
            await repositorio.RegistrarEnvioPropuestaClienteAsync(idPropuesta, tipoRegistro, c.Para, c.Cc, c.Asunto, c.Cuerpo, idPlantilla,
                                                                  envio.Enviado, resultado.CorreoError, idUsuario, ct);
        }
        catch
        {
            // El registro es solo para precargar el reenvío y el timeline: no cambia el resultado del envío.
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// HU-13b — Solicitar revocación de VB (comercial)
// ─────────────────────────────────────────────────────────────────────────────

public class SolicitarRevocacionVbCasoDeUso(IPropuestasRepositorio repositorio)
{
    private const int MinMotivo = 10;
    private const int MaxMotivo = 2000;

    public async Task<RespuestaDto<ResultadoSolicitarRevocacionVbDto>> EjecutarAsync(
        long idPropuesta, SolicitarRevocacionVbDto? dto, long idUsuario, CancellationToken ct = default)
    {
        if (idPropuesta <= 0)
            return new RespuestaDto<ResultadoSolicitarRevocacionVbDto>(1, "Indique la propuesta.");

        var motivo = dto?.Motivo?.Trim() ?? "";
        if (motivo.Length < MinMotivo)
            return new RespuestaDto<ResultadoSolicitarRevocacionVbDto>(1,
                $"Indique el motivo de la revocación (mínimo {MinMotivo} caracteres).");
        if (motivo.Length > MaxMotivo)
            return new RespuestaDto<ResultadoSolicitarRevocacionVbDto>(1,
                $"El motivo no puede superar los {MaxMotivo} caracteres.");

        return await repositorio.SolicitarRevocacionVbAsync(idPropuesta, motivo, idUsuario, ct);
    }
}
