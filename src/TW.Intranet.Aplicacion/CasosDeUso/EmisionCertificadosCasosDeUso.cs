using System.Text.RegularExpressions;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ── M17 Emisión de Certificados (HU-98 a HU-101, Sprint 6) · Jefe de Metrología ─────────────────────────────────────

/// <summary>HU-98 a HU-101, lecturas: bandeja, resumen de la OM, equipos, proceso de calibración y certificados.</summary>
public class ConsultarEmisionCertificadosCasoDeUso(IEmisionCertificadosRepositorio repositorio)
{
    private static readonly string[] EstadosBandeja = ["", "todos", "todas", "en_recepcion", "en_calibracion", "sin_certificado", "emitidas",
                                                       "con_certificados_pendientes", "todos_subidos"];
    private static readonly string[] Lugares        = ["", "todos", "laboratorio", "in_situ"];
    private static readonly string[] EstadosEquipo  = ["", "todos", "creado", "asignado", "finalizado"];
    private static readonly string[] Situaciones    = ["", "todos", "subidos", "subido", "enviado", "listo_para_subir", "en_calibracion", "pendiente"];

    private static string Codigo(string? v) => v?.Trim().ToLowerInvariant() ?? "";
    private static string? Texto(string? v, int max) => string.IsNullOrWhiteSpace(v) ? null : v.Trim().Length > max ? v.Trim()[..max] : v.Trim();

    public Task<RespuestaDto<BandejaCertificadosDto>> BandejaAsync(FiltrosBandejaCertificadosDto f, long idUsuario, CancellationToken ct = default)
    {
        var estado = Codigo(f.Estado);
        var lugar  = Codigo(f.Lugar);
        if (!EstadosBandeja.Contains(estado))
            return Task.FromResult(new RespuestaDto<BandejaCertificadosDto>(1, "Estado no válido. Use en_recepcion, en_calibracion, sin_certificado o emitidas."));
        if (!Lugares.Contains(lugar))
            return Task.FromResult(new RespuestaDto<BandejaCertificadosDto>(1, "Lugar no válido. Use laboratorio o in_situ."));
        if (f.Desde is { } d && f.Hasta is { } h && d > h)
            return Task.FromResult(new RespuestaDto<BandejaCertificadosDto>(1, "La fecha desde no puede ser posterior a la fecha hasta."));
        return repositorio.ListarBandejaAsync(f with
        {
            Q = Texto(f.Q, 200), Estado = estado == "todas" ? "" : estado, Lugar = lugar == "todos" ? "" : lugar, IdMetrologo = f.IdMetrologo is > 0 ? f.IdMetrologo : null,
            Pagina = Math.Max(1, f.Pagina), Limite = f.Limite is < 1 or > 100 ? 20 : f.Limite,
        }, idUsuario, ct);
    }

    public Task<RespuestaDto<ResumenOmCertificadosDto>> ResumenAsync(long idOm, long idUsuario, CancellationToken ct = default) =>
        idOm <= 0 ? Task.FromResult(new RespuestaDto<ResumenOmCertificadosDto>(1, "Orden de metrología no encontrada."))
                  : repositorio.ObtenerResumenAsync(idOm, idUsuario, ct);

    public Task<RespuestaDto<IReadOnlyList<EquipoOmCertificadoDto>>> EquiposAsync(long idOm, string? estado, string? q, long idUsuario, CancellationToken ct = default)
    {
        var e = Codigo(estado);
        if (idOm <= 0) return Task.FromResult(new RespuestaDto<IReadOnlyList<EquipoOmCertificadoDto>>(1, "Orden de metrología no encontrada."));
        if (!EstadosEquipo.Contains(e))
            return Task.FromResult(new RespuestaDto<IReadOnlyList<EquipoOmCertificadoDto>>(1, "Estado no válido. Use creado, asignado o finalizado."));
        return repositorio.ListarEquiposAsync(idOm, e, Texto(q, 200), idUsuario, ct);
    }

    public async Task<RespuestaDto<ProcesoCalibracionDto>> ProcesoAsync(long idOm, long idOsEquipo, long idUsuario, CancellationToken ct = default)
    {
        if (idOm <= 0 || idOsEquipo <= 0) return new(1, "El equipo no pertenece a la orden de metrología.");
        var r = await repositorio.ObtenerProcesoAsync(idOm, idOsEquipo, idUsuario, ct);
        return r.IdTipoMensaje == 2 && r.Datos is { } p && p.Equipo.IdCertificadoOm is not null
            ? new(2, r.Mensaje, p with { UrlCertificado = $"/api/metrologia/om/{idOm}/equipo/{idOsEquipo}/certificado/descargar" })
            : r;
    }

    public Task<RespuestaDto<CertificadosOmDto>> CertificadosAsync(long idOm, string? situacion, int? idTipoCertificado, long idUsuario, CancellationToken ct = default)
    {
        var s = Codigo(situacion);
        if (idOm <= 0) return Task.FromResult(new RespuestaDto<CertificadosOmDto>(1, "Orden de metrología no encontrada."));
        if (!Situaciones.Contains(s))
            return Task.FromResult(new RespuestaDto<CertificadosOmDto>(1, "Situación no válida. Use subidos, enviado, listo_para_subir, en_calibracion o pendiente."));
        return repositorio.ListarCertificadosAsync(idOm, s, idTipoCertificado is > 0 ? idTipoCertificado : null, idUsuario, ct);
    }
}

/// <summary>
/// HU-101 gestión: subir el Excel del certificado (opción A: el nombre del archivo debe ser el N° CC-####-AAAA que el técnico guardó en la
/// app), enviarlo al cliente (uno o todos los pendientes, por Brevo con los Excel adjuntos) y descargar los archivos del equipo.
/// </summary>
public class GestionarCertificadosOmCasoDeUso(IEmisionCertificadosRepositorio repositorio, IAlmacenArchivos almacen, NotificadorCorreo correo,
                                              INotificadorTiempoReal notificador)
{
    public const long TamanoMaximoBytes = 10L * 1024 * 1024;
    public const long MaxAdjuntosBytes  = 15L * 1024 * 1024;
    private const string Remitente = "Total Weight · Metrología";

    /// <summary>Formatos del certificado (pedido 22/12/2026): la plantilla Excel o el PDF firmado/escaneado.</summary>
    private static readonly Dictionary<string, string> TiposCertificado = new(StringComparer.OrdinalIgnoreCase)
    {
        [".xlsx"] = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        [".xls"]  = "application/vnd.ms-excel",
        [".pdf"]  = "application/pdf",
    };

    private static readonly Dictionary<string, string> TiposFoto = new(StringComparer.OrdinalIgnoreCase)
    {
        [".jpg"] = "image/jpeg", [".jpeg"] = "image/jpeg", [".png"] = "image/png", [".webp"] = "image/webp",
        [".mp4"] = "video/mp4", [".mov"] = "video/quicktime", [".pdf"] = "application/pdf",
    };

    private static readonly Regex Correo = new(@"^[^@\s]+@[^@\s]+\.[^@\s]+$", RegexOptions.Compiled);

    public record ArchivoEntrada(Stream Contenido, string? NombreArchivo, long TamanoBytes);

    /// <summary>N° candidato = nombre del archivo sin extensión (por ejemplo CC-0012-2026.xlsx → CC-0012-2026).</summary>
    public static string NumeroDelArchivo(string? nombreArchivo) => Path.GetFileNameWithoutExtension(Path.GetFileName(nombreArchivo ?? "")).Trim();

    /// <summary>Validación en vivo (antes de subir o reemplazar): solo revisa el N° contra el que guardó el técnico.</summary>
    public Task<RespuestaDto<CertificadoSubidoDto>> ValidarAsync(long idOm, long idOsEquipo, string? numero, long idUsuario, CancellationToken ct = default,
                                                                 bool reemplazar = false)
    {
        if (idOm <= 0 || idOsEquipo <= 0) return Task.FromResult(new RespuestaDto<CertificadoSubidoDto>(1, "El equipo no pertenece a la orden de metrología."));
        var n = NumeroDelArchivo(numero);
        if (n.Length == 0) return Task.FromResult(new RespuestaDto<CertificadoSubidoDto>(1, "Indica el N° de certificado o el nombre del archivo."));
        return repositorio.GuardarCertificadoAsync(idOm, idOsEquipo, null, n, null, null, null, 0, true, reemplazar, idUsuario, ct);
    }

    /// <summary>
    /// reemplazar = false: sube el certificado del equipo (no debe tener uno). reemplazar = true (pedido 18/12/2026): sobrescribe el ya subido,
    /// sin versionado, con las mismas validaciones; el envío al cliente queda en blanco para reenviarlo y se borra el archivo anterior.
    /// </summary>
    public async Task<RespuestaDto<CertificadoSubidoDto>> SubirAsync(long idOm, long idOsEquipo, int? idTipoCertificado, ArchivoEntrada? archivo, long idUsuario,
                                                                    CancellationToken ct = default, bool reemplazar = false)
    {
        if (idOm <= 0 || idOsEquipo <= 0) return new(1, "El equipo no pertenece a la orden de metrología.");
        if (archivo is null || archivo.TamanoBytes <= 0) return new(1, "Adjunta el archivo del certificado (.xlsx o .pdf).");
        var ext = Path.GetExtension(archivo.NombreArchivo ?? "");
        if (!TiposCertificado.TryGetValue(ext, out var tipoContenido)) return new(1, "El certificado debe ser un archivo Excel (.xlsx o .xls) o PDF (.pdf).");
        if (archivo.TamanoBytes > TamanoMaximoBytes) return new(1, "El archivo debe pesar hasta 10 MB.");

        // El contenido debe coincidir con la extensión (firma del archivo), no basta con el nombre
        using var ms = new MemoryStream();
        await archivo.Contenido.CopyToAsync(ms, ct);
        if (ms.Length == 0 || ms.Length > TamanoMaximoBytes) return new(1, "El archivo debe pesar hasta 10 MB.");
        var b = ms.GetBuffer();
        var firmaValida = ext.ToLowerInvariant() switch
        {
            ".xlsx" => ms.Length > 4 && b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x03 && b[3] == 0x04,
            ".xls"  => ms.Length > 8 && b[0] == 0xD0 && b[1] == 0xCF && b[2] == 0x11 && b[3] == 0xE0,
            _       => ms.Length > 5 && b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46 && b[4] == 0x2D, // %PDF-
        };
        if (!firmaValida)
            return new(1, ext.Equals(".pdf", StringComparison.OrdinalIgnoreCase) ? "El archivo no es un PDF válido." : "El archivo no es un Excel válido.");

        var numero = NumeroDelArchivo(archivo.NombreArchivo);
        var tipo   = idTipoCertificado is > 0 ? idTipoCertificado : null;

        var validacion = await repositorio.GuardarCertificadoAsync(idOm, idOsEquipo, tipo, numero, null, null, null, 0, true, reemplazar, idUsuario, ct);
        if (validacion.IdTipoMensaje != 2) return validacion;

        var nombre = $"{numero.ToUpperInvariant()}{ext.ToLowerInvariant()}";
        var ruta   = $"metrologia/certificados/{idOm}/{DateTime.UtcNow:yyyyMMddHHmmss}_{Guid.NewGuid():N}{ext.ToLowerInvariant()}";
        ms.Position = 0;
        await almacen.GuardarAsync(ruta, ms, ct);

        var r = await repositorio.GuardarCertificadoAsync(idOm, idOsEquipo, tipo, numero, ruta, nombre, tipoContenido, ms.Length, false, reemplazar, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null)
        {
            await almacen.EliminarAsync(ruta, CancellationToken.None);
            return r;
        }
        // Reemplazo sin versionado: el archivo anterior ya no lo usa ningún registro
        if (r.Datos.Reemplazado && !string.IsNullOrWhiteSpace(r.Datos.RutaAnterior) && r.Datos.RutaAnterior != ruta)
            await almacen.EliminarAsync(r.Datos.RutaAnterior, CancellationToken.None);
        await notificador.CertificadoSubidoAsync(repositorio, idOm, r.Datos);
        return r;
    }

    /// <summary>idOsEquipo null: todos los subidos pendientes de envío. Sin destinatarios: el contacto de la OM.</summary>
    public async Task<RespuestaDto<EnvioCertificadosOmDto>> EnviarAsync(long idOm, long? idOsEquipo, EnviarCertificadosOmDto? d, long idUsuario,
                                                                       CancellationToken ct = default)
    {
        if (idOm <= 0) return new(1, "Orden de metrología no encontrada.");
        var pedidos = (d?.Destinatarios ?? []).Select(x => x?.Trim() ?? "").Where(x => x.Length > 0)
                                              .Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        if (pedidos.Count > 10) return new(1, "Máximo 10 destinatarios.");
        if (pedidos.Any(x => x.Length > 200 || !Correo.IsMatch(x))) return new(1, "Hay un correo de destinatario no válido.");
        var mensaje = string.IsNullOrWhiteSpace(d?.Mensaje) ? null : d!.Mensaje!.Trim();
        if (mensaje?.Length > 2000) return new(1, "El mensaje puede tener hasta 2000 caracteres.");

        var prep = await repositorio.PrepararEnvioAsync(idOm, idOsEquipo is > 0 ? idOsEquipo : null, idUsuario, ct);
        if (prep.IdTipoMensaje != 2 || prep.Datos is null) return new(prep.IdTipoMensaje, prep.Mensaje);
        var p = prep.Datos;
        if (p.Certificados.Count == 0) return new(1, "No hay certificados para enviar.");

        var destinatarios = pedidos.Count > 0 ? pedidos
            : string.IsNullOrWhiteSpace(p.ContactoCorreo) || !Correo.IsMatch(p.ContactoCorreo.Trim()) ? [] : [p.ContactoCorreo.Trim()];
        if (destinatarios.Count == 0) return new(1, "El contacto de la OM no tiene correo: indica los destinatarios.");
        if (p.Certificados.Sum(c => c.TamanoBytes) > MaxAdjuntosBytes)
            return new(1, "Los certificados superan 15 MB juntos: envíalos de uno en uno.");

        var adjuntos = new List<AdjuntoCorreoDto>();
        foreach (var c in p.Certificados)
        {
            await using var s = await almacen.AbrirLecturaAsync(c.Ruta, ct);
            if (s is null) return new(1, $"No se encontró el archivo del certificado {c.NumeroCertificado} en el almacenamiento.");
            using var ms = new MemoryStream();
            await s.CopyToAsync(ms, ct);
            adjuntos.Add(new AdjuntoCorreoDto(c.NombreArchivo, Convert.ToBase64String(ms.ToArray())));
        }

        static string H(string? v) => System.Net.WebUtility.HtmlEncode(v ?? "");
        var asunto = p.Certificados.Count == 1
            ? $"Certificado {p.Certificados[0].NumeroCertificado} · {p.NumeroOm} · Total Weight"
            : $"Certificados de calibración · {p.NumeroOm} · Total Weight";
        var lista = string.Concat(p.Certificados.Select(c => $"<li>{H(c.NumeroCertificado)}{(c.CodigoTw is null ? "" : $" · equipo {H(c.CodigoTw)}")}</li>"));
        var listaTexto = string.Concat(p.Certificados.Select(c => $"- {c.NumeroCertificado}{(c.CodigoTw is null ? "" : $" · equipo {c.CodigoTw}")}\n"));
        string html, texto;

        // #4512 fase B: si hay texto base predeterminado (certificado_correo_envio), el asunto y el cuerpo salen de ahí; el mensaje escrito en el
        // modal sigue mandando sobre el cuerpo. Sin plantilla (o si falla la consulta), el texto fijo de siempre.
        var plantilla = (await repositorio.ObtenerPlantillaCorreoAsync(ct)).Datos;
        if (plantilla is not null)
        {
            string Variables(string s) => s
                .Replace("{Cliente}", p.Cliente ?? "", StringComparison.OrdinalIgnoreCase)
                .Replace("{Fecha}", DateTime.UtcNow.AddHours(-5).ToString("dd/MM/yyyy"), StringComparison.OrdinalIgnoreCase)
                .Replace("{OM}", p.NumeroOm ?? "", StringComparison.OrdinalIgnoreCase)
                .Replace("{CantidadCertificados}", p.Certificados.Count.ToString(), StringComparison.OrdinalIgnoreCase);
            if (!string.IsNullOrWhiteSpace(plantilla.Asunto))
            {
                var a = Variables(plantilla.Asunto).Replace("\r", " ").Replace("\n", " ").Trim();
                if (a.Length > 0) asunto = a.Length > 200 ? a[..200] : a;
            }
            var cuerpo = mensaje ?? Variables(plantilla.Cuerpo).Trim();
            html = $"<p>{H(cuerpo).Replace("\r", "").Replace("\n", "<br>")}</p><ul>{lista}</ul><p>{H(p.Usuario)}<br>Metrología · Total Weight</p>";
            texto = $"{cuerpo}\n\n{listaTexto}\n{p.Usuario}\nMetrología · Total Weight";
        }
        else
        {
            var intro = mensaje ?? $"Les hacemos llegar {(p.Certificados.Count == 1 ? "el certificado" : "los certificados")} de la orden de metrología {p.NumeroOm}.";
            html = $"<p>Estimados {H(p.Contacto ?? p.Cliente)}:</p><p>{H(intro).Replace("\n", "<br>")}</p><ul>{lista}" +
                   $"</ul><p>Quedamos atentos a cualquier consulta.</p><p>{H(p.Usuario)}<br>Metrología · Total Weight</p>";
            texto = $"Estimados {p.Contacto ?? p.Cliente}:\n\n{intro}\n\n{listaTexto}\n{p.Usuario}\nMetrología · Total Weight";
        }

        var envio = await correo.EnviarAsync("certificado_metrologia",
            new MensajeCorreoDto(destinatarios[0], p.Contacto, asunto, html, texto,
                ParaAdicionales: destinatarios.Skip(1).Select(x => new DestinatarioCorreoDto(x, null)).ToList(),
                ResponderA: !string.IsNullOrWhiteSpace(p.CorreoUsuario) && Correo.IsMatch(p.CorreoUsuario) ? p.CorreoUsuario : null,
                NombreResponderA: p.Usuario, NombreRemitente: Remitente, Adjuntos: adjuntos),
            "orden_servicio", idOm, idUsuario, ct);
        if (!envio.Enviado) return new(1, $"No se pudo enviar el correo al cliente: {envio.Error}. Los certificados no se marcaron como enviados.");

        var ids = System.Text.Json.JsonSerializer.Serialize(p.Certificados.Select(c => c.IdCertificadoOm));
        var r = await repositorio.RegistrarEnvioAsync(idOm, ids, string.Join(", ", destinatarios), envio.IdMensaje, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        await notificador.CertificadosEnviadosAsync(repositorio, idOm, r.Datos);
        return new(2, r.Mensaje, new EnvioCertificadosOmDto(r.Datos, destinatarios));
    }

    /// <summary>origen: certificado (el Excel) · recepcion · calibracion (fotos del equipo).</summary>
    public async Task<RespuestaDto<ArchivoDescargaDto>> AbrirArchivoAsync(long idOm, long idOsEquipo, string origen, long? id, long idUsuario,
                                                                         CancellationToken ct = default)
    {
        if (idOm <= 0 || idOsEquipo <= 0 || origen is not ("certificado" or "recepcion" or "calibracion")) return new(1, "Archivo no encontrado.");
        if (origen != "certificado" && id is not > 0) return new(1, "Archivo no encontrado.");
        var r = await repositorio.ObtenerArchivoAsync(idOm, idOsEquipo, origen, id, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);

        var contenido = await almacen.AbrirLecturaAsync(r.Datos.Ruta, ct);
        if (contenido is null) return new(1, "El archivo no se encontró en el almacenamiento.");
        var ext    = Path.GetExtension(r.Datos.Ruta);
        var tipo   = r.Datos.TipoContenido ?? (TiposFoto.TryGetValue(ext, out var t) ? t : "application/octet-stream");
        var nombre = Path.HasExtension(r.Datos.NombreArchivo) ? r.Datos.NombreArchivo : r.Datos.NombreArchivo + ext;
        return new(2, "OK", new ArchivoDescargaDto(contenido, nombre, tipo));
    }
}
