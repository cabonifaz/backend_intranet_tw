using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>Categorías de textos base (tabla_maestra 70) que el cliente externo lee en correos y PDF (#4512 etapa 3).</summary>
public static class CategoriasTextoBaseCliente
{
    public const string PropuestaSaludo        = "propuesta_saludo";
    public const string PropuestaCorreoEnvio   = "propuesta_correo_envio";
    public const string PropuestaCorreoReenvio = "propuesta_correo_reenvio";
    public const string CertificadoCorreoEnvio = "certificado_correo_envio";
    public const string SsomaCorreoEnvio       = "ssoma_correo_envio";
    /// <summary>Fase D (app móvil): correo con la constancia de servicio firmada.</summary>
    public const string ConstanciaCorreoEnvio  = "constancia_correo_envio";
    /// <summary>Fase D (app móvil): párrafo de apertura del PDF de la constancia de servicio.</summary>
    public const string ConstanciaPdfCuerpo    = "constancia_pdf_cuerpo";
    /// <summary>Fase D (app móvil): correo con la constancia de recepción de instrumentos (OM).</summary>
    public const string RecepcionOmCorreo      = "recepcion_om_correo";
    /// <summary>Recordatorio diario al cliente de documentos SSOMA por vencer (RecordatorioVencimientoClienteSsomaCasoDeUso).</summary>
    public const string SsomaCorreoVencimiento = "ssoma_correo_vencimiento";
}

/// <summary>
/// #4512 — Resuelve el texto base activo y predeterminado de una categoría y reemplaza sus variables ({Cliente}, {RUC}, ...).
/// Convención para correos: el NOMBRE del texto base es el asunto y el TEXTO es el cuerpo. El cuerpo puede venir en texto
/// plano (cada salto de línea se respeta) o en HTML. Devuelve null si no hay texto configurado o si falla la lectura:
/// el llamador usa su texto por defecto (nunca impide el envío ni el PDF).
/// </summary>
public class ResolverTextoBaseCliente(ITextosBaseRepositorio repositorio)
{
    private static readonly Regex Variable = new(@"\{\s*([A-Za-zÁÉÍÓÚáéíóúÑñ0-9_]+)\s*\}", RegexOptions.Compiled);
    private static readonly Regex EtiquetaHtml = new(@"<\s*/?\s*(p|br|div|strong|b|i|em|u|ul|ol|li|span|a|table|h[1-6])\b",
                                                     RegexOptions.Compiled | RegexOptions.IgnoreCase);

    public async Task<TextoBaseResueltoDto?> ObtenerAsync(string categoria, IReadOnlyDictionary<string, string?> variables,
                                                          CancellationToken ct = default)
    {
        RespuestaDto<TextoBasePredeterminadoDto?> r;
        try { r = await repositorio.ObtenerTextoBasePredeterminadoAsync(categoria, ct); }
        catch { return null; }
        if (r.IdTipoMensaje != 2 || r.Datos is not { } t || string.IsNullOrWhiteSpace(t.TextoClausula)) return null;

        var dic = new Dictionary<string, string?>(variables, StringComparer.OrdinalIgnoreCase);
        var asunto = Reemplazar(t.Nombre, dic, html: false).Trim();
        var cuerpo = t.TextoClausula.Trim();
        var esHtml = EtiquetaHtml.IsMatch(cuerpo);

        var cuerpoHtml = esHtml ? Reemplazar(cuerpo, dic, html: true) : AHtml(Reemplazar(cuerpo, dic, html: false));
        var cuerpoPlano = esHtml ? SinHtml(Reemplazar(cuerpo, dic, html: true)) : Reemplazar(cuerpo, dic, html: false);
        return new TextoBaseResueltoDto(t.IdTextoBase, asunto, cuerpoPlano, cuerpoHtml);
    }

    /// <summary>Reemplaza {Variable} (sin distinguir mayúsculas). Las variables desconocidas quedan como están.</summary>
    public static string Reemplazar(string texto, IReadOnlyDictionary<string, string?> variables, bool html)
        => Variable.Replace(texto ?? "", m =>
        {
            if (!variables.TryGetValue(m.Groups[1].Value, out var v)) return m.Value;
            v ??= "";
            return html ? WebUtility.HtmlEncode(v) : v;
        });

    /// <summary>Texto plano → HTML: párrafos por línea en blanco y &lt;br&gt; por salto de línea.</summary>
    public static string AHtml(string texto)
    {
        var parrafos = Regex.Split((texto ?? "").Replace("\r\n", "\n").Trim(), @"\n\s*\n");
        var sb = new StringBuilder();
        foreach (var p in parrafos.Where(x => x.Trim().Length > 0))
            sb.Append("<p>").Append(WebUtility.HtmlEncode(p.Trim()).Replace("\n", "<br>")).Append("</p>");
        return sb.ToString();
    }

    public static string SinHtml(string html)
    {
        var limpio = Regex.Replace(html ?? "", "<br\\s*/?>", "\n", RegexOptions.IgnoreCase);
        limpio = Regex.Replace(limpio, "</p>", "\n\n", RegexOptions.IgnoreCase);
        limpio = Regex.Replace(limpio, "<[^>]+>", string.Empty);
        return WebUtility.HtmlDecode(limpio).Trim();
    }
}
