using System.IO.Compression;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// #4480 — Validación con IA (Google Gemini, respaldo Groq) de la evidencia de aceptación del cliente en el Seguimiento Comercial.
/// Cómo llega cada archivo a la IA:
///   PDF, PNG, JPG → archivo en línea · .eml → texto del correo (cabeceras + partes de texto decodificadas) ·
///   .msg (Outlook) → texto legible extraído del archivo · .txt → texto · .docx → texto del documento.
///   .doc, .xls y .xlsx no se pueden leer: van a ArchivosNoLeidos.
/// Sin ningún archivo legible el dictamen es "rechazada" (pedir PDF, captura o correo). Si la IA falla: "omitida".
/// </summary>
public partial class GeminiValidadorAceptacion(HttpClient http, ConfiguracionGemini configuracion, ClienteGroq respaldo)
    : GeminiClienteBase(http, configuracion, respaldo), IValidadorAceptacionIa
{
    /// <summary>Tope de lo que se envía en línea en una consulta (Gemini admite ~20 MB por solicitud y el base64 crece un tercio).</summary>
    private const int MaximoBytesEnLinea = 12 * 1024 * 1024;
    private const int MaximoCaracteresTexto = 60_000;

    private const string Instruccion = """
        Eres el validador de evidencias comerciales de Total Weight (Perú), empresa de calibración y mantenimiento de balanzas.
        Un vendedor registra que el cliente ACEPTÓ una propuesta comercial y adjunta la evidencia (correo, captura de pantalla de correo o
        WhatsApp, PDF firmado u orden del cliente). Debes decidir si la evidencia muestra que el cliente aceptó la propuesta.
        Reglas:
        - aceptacionDetectada = true solo si hay una manifestación clara del CLIENTE aceptando, aprobando o confirmando la propuesta o el servicio
          cotizado (por ejemplo "aprobamos la propuesta", "procedan con el servicio", "conforme, pueden programar", una orden de compra emitida por
          el cliente, o la propuesta firmada o sellada por el cliente).
        - NO es aceptación: un pedido de cotización, preguntas, una negociación de precio sin cierre, un "lo revisamos", un rechazo, un mensaje
          enviado por Total Weight (no por el cliente), ni un documento sin relación con la propuesta o con otro cliente.
        - Si la evidencia menciona otro cliente u otra propuesta distinta de la indicada, aceptacionDetectada = false y explícalo en el motivo.
          Diferencias menores de redacción del nombre del cliente (abreviaturas, S.A./S.A.C.) no importan.
        - nivelConfianza: alta (aceptación explícita y del cliente correcto), media (aceptación probable pero indirecta o sin identificar bien la
          propuesta), baja (dudosa o ilegible).
        - motivo: una o dos oraciones cortas en español para mostrarle al vendedor (qué se encontró o qué falta).
        - fechaAceptacion: AAAA-MM-DD si la evidencia muestra la fecha del mensaje o documento de aceptación; si no, null.
        - citaTextual: copia literal del fragmento que fundamenta la decisión (máximo 300 caracteres); null si no hay texto.
        - No inventes datos: si algo no se lee, dilo en el motivo.
        """;

    private static JsonObject Esquema() => Objeto(new()
    {
        ["aceptacionDetectada"] = Tipo("BOOLEAN", false),
        ["nivelConfianza"]      = Enumeracion("alta", "media", "baja"),
        ["motivo"]              = Tipo("STRING", false),
        ["fechaAceptacion"]     = Tipo("STRING", true),
        ["citaTextual"]         = Tipo("STRING", true),
    }, ["aceptacionDetectada", "nivelConfianza", "motivo"]);

    public async Task<DictamenAceptacionDto> ValidarAsync(SolicitudValidacionAceptacionIa s, CancellationToken ct)
    {
        // 1. Cada archivo a una parte que la IA pueda leer
        var partes = new JsonArray();
        var noLeidos = new List<string>();
        var bytesEnLinea = 0;
        foreach (var a in s.Archivos)
        {
            var parte = Parte(a);
            if (parte is null) { noLeidos.Add(a.Nombre); continue; }

            var peso = parte["inlineData"] is not null ? a.Contenido.Length : Encoding.UTF8.GetByteCount(parte["text"]!.GetValue<string>());
            if (bytesEnLinea + peso > MaximoBytesEnLinea) { noLeidos.Add(a.Nombre); continue; }
            bytesEnLinea += peso;
            partes.Add(new JsonObject { ["text"] = $"Archivo de evidencia: «{a.Nombre}»" });
            partes.Add(parte);
        }

        if (partes.Count == 0)
            return new("rechazada", false, null,
                "La IA no puede leer los archivos adjuntos. Adjunte la evidencia como captura (JPG, PNG o WEBP) o como el correo del cliente (.eml o .msg).",
                null, null, null, noLeidos);

        if (!Disponible)
            return new("omitida", false, null, "La IA no está configurada.", null, null, null, noLeidos);

        partes.Add(new JsonObject { ["text"] = Contexto(s) });

        // 2. Consulta
        var (salida, error) = await GenerarAsync(Instruccion, partes, Esquema(), ct);
        if (error is not null)
            return new("omitida", false, null, error, null, null, Motor, noLeidos);

        try
        {
            var j = JsonNode.Parse(salida!)!.AsObject();
            var detectada = Logico(j, "aceptacionDetectada") == true;
            var confianza = Cadena(j, "nivelConfianza")?.ToLowerInvariant() ?? "baja";
            if (confianza is not ("alta" or "media")) confianza = "baja";
            var motivo = Recortar(Cadena(j, "motivo"), 500)
                         ?? (detectada ? "La evidencia muestra la aceptación del cliente." : "La evidencia no muestra la aceptación del cliente.");
            var fecha = FechaIso(Cadena(j, "fechaAceptacion"))?.ToString("yyyy-MM-dd");
            var cita = Recortar(Cadena(j, "citaTextual"), 300);

            // Confianza baja no basta para registrar: el vendedor debe subir una evidencia más clara
            var aprobada = detectada && confianza != "baja";
            if (detectada && !aprobada)
                motivo = $"{motivo} La evidencia no es lo bastante clara: suba el correo o documento donde el cliente acepta la propuesta.";
            return new(aprobada ? "aprobada" : "rechazada", detectada, confianza, motivo, fecha, cita, Motor, noLeidos);
        }
        catch (Exception ex) when (ex is System.Text.Json.JsonException or InvalidOperationException or FormatException)
        {
            return new("omitida", false, null, "La IA devolvió una respuesta que no se pudo interpretar.", null, null, Motor, noLeidos);
        }
    }

    private static string Contexto(SolicitudValidacionAceptacionIa s)
    {
        var sb = new StringBuilder("Propuesta que el vendedor dice que fue aceptada:\n");
        sb.Append("- Número: ").Append(s.NumeroPropuesta).Append('\n');
        sb.Append("- Cliente: ").Append(s.Cliente);
        if (!string.IsNullOrWhiteSpace(s.Ruc)) sb.Append(" (RUC ").Append(s.Ruc).Append(')');
        sb.Append('\n');
        if (!string.IsNullOrWhiteSpace(s.Monto))    sb.Append("- Monto total: ").Append(s.Monto).Append('\n');
        if (!string.IsNullOrWhiteSpace(s.Contacto)) sb.Append("- Contacto del cliente que confirma, según el vendedor: ").Append(s.Contacto).Append('\n');
        sb.Append("Decide si los archivos anteriores muestran que este cliente aceptó esta propuesta.");
        return sb.ToString();
    }

    // ══════════════════════ Archivo → parte de la consulta ══════════════════════

    private static JsonObject? Parte(ArchivoAceptacionIa a)
    {
        switch (a.Extension)
        {
            case ".pdf":  return EnLinea("application/pdf", a.Contenido);
            case ".png":  return EnLinea("image/png", a.Contenido);
            case ".webp": return EnLinea("image/webp", a.Contenido);
            case ".jpg":
            case ".jpeg": return EnLinea("image/jpeg", a.Contenido);
            case ".txt":  return Texto(DecodificarTexto(a.Contenido));
            case ".eml":  return Texto(TextoDeEml(a.Contenido));
            case ".msg":  return Texto(TextoDeMsg(a.Contenido));
            case ".docx": return Texto(TextoDeDocx(a.Contenido));
            default:      return null;
        }
    }

    private static JsonObject EnLinea(string mime, byte[] datos) =>
        new() { ["inlineData"] = new JsonObject { ["mimeType"] = mime, ["data"] = Convert.ToBase64String(datos) } };

    private static JsonObject? Texto(string? texto)
    {
        if (string.IsNullOrWhiteSpace(texto)) return null;
        texto = texto.Trim();
        if (texto.Length > MaximoCaracteresTexto) texto = texto[..MaximoCaracteresTexto];
        return new JsonObject { ["text"] = texto };
    }

    private static string DecodificarTexto(byte[] datos)
    {
        try { return new UTF8Encoding(false, true).GetString(datos); }
        catch (DecoderFallbackException) { return Encoding.Latin1.GetString(datos); }
    }

    /// <summary>
    /// Correo .eml: cabeceras principales (De, Para, Fecha, Asunto) y las partes text/* decodificadas (base64 o quoted-printable).
    /// Los adjuntos binarios del correo se omiten.
    /// </summary>
    internal static string? TextoDeEml(byte[] datos)
    {
        var lineas = DecodificarTexto(datos).Replace("\r\n", "\n").Split('\n');
        var sb = new StringBuilder();

        // Cabeceras del mensaje (hasta la primera línea en blanco)
        // (las largas vienen partidas en varias líneas y el asunto puede venir codificado: =?UTF-8?B?...?=)
        var i = 0;
        while (i < lineas.Length && lineas[i].Length > 0) i++;
        foreach (var c in Desplegar(lineas, 0, i))
            if (CabeceraPrincipal().IsMatch(c)) sb.Append(DecodificarPalabras(c)).Append('\n');
        sb.Append('\n');

        // Cuerpo: se recorre por partes; cada parte empieza con cabeceras (Content-Type / Content-Transfer-Encoding)
        var tipo = TipoDeCabeceras(lineas, 0, i, out var codificacion, out var juego);
        var cuerpo = new List<string>();
        for (i++; i < lineas.Length; i++)
        {
            var l = lineas[i];
            if (l.StartsWith("--", StringComparison.Ordinal) && l.Length > 2 && !l.Contains(' '))
            {
                AgregarParte(sb, tipo, codificacion, juego, cuerpo);
                cuerpo.Clear();
                // Cabeceras de la parte siguiente
                var inicio = i + 1;
                var fin = inicio;
                while (fin < lineas.Length && lineas[fin].Length > 0) fin++;
                tipo = TipoDeCabeceras(lineas, inicio, fin, out codificacion, out juego);
                i = fin;
                continue;
            }
            cuerpo.Add(l);
        }
        AgregarParte(sb, tipo, codificacion, juego, cuerpo);
        return sb.ToString();
    }

    /// <summary>Une las cabeceras partidas en varias líneas (las que siguen empiezan con espacio o tabulación).</summary>
    private static List<string> Desplegar(string[] lineas, int inicio, int fin)
    {
        var lista = new List<string>();
        for (var k = inicio; k < fin && k < lineas.Length; k++)
        {
            var l = lineas[k];
            if (lista.Count > 0 && l.Length > 0 && (l[0] == ' ' || l[0] == '\t')) lista[^1] += " " + l.Trim();
            else lista.Add(l);
        }
        return lista;
    }

    private static string TipoDeCabeceras(string[] lineas, int inicio, int fin, out string codificacion, out string? juego)
    {
        var tipo = "text/plain";
        codificacion = "";
        juego = null;
        foreach (var l in Desplegar(lineas, inicio, fin))
        {
            if (l.StartsWith("Content-Type:", StringComparison.OrdinalIgnoreCase))
            {
                tipo = l["Content-Type:".Length..].Split(';')[0].Trim().ToLowerInvariant();
                var m = JuegoCaracteres().Match(l);
                if (m.Success) juego = m.Groups[1].Value.Trim('"', '\'', ' ');
            }
            else if (l.StartsWith("Content-Transfer-Encoding:", StringComparison.OrdinalIgnoreCase))
                codificacion = l["Content-Transfer-Encoding:".Length..].Trim().ToLowerInvariant();
        }
        return tipo;
    }

    private static void AgregarParte(StringBuilder sb, string tipo, string codificacion, string? juego, List<string> cuerpo)
    {
        if (cuerpo.Count == 0 || !tipo.StartsWith("text/", StringComparison.Ordinal)) return;
        string texto;
        if (codificacion == "base64")
        {
            try { texto = Decodificar(Convert.FromBase64String(string.Concat(cuerpo.Select(c => c.Trim()))), juego); }
            catch (FormatException) { return; }
        }
        else if (codificacion == "quoted-printable")
            texto = QuotedPrintable(string.Join("\n", cuerpo), juego);
        else
            texto = string.Join("\n", cuerpo);

        if (tipo == "text/html") texto = SinHtml(texto);
        if (!string.IsNullOrWhiteSpace(texto)) sb.Append(texto.Trim()).Append("\n\n");
    }

    /// <summary>Bytes a texto según el charset de la parte (UTF-8, ISO-8859-1, Windows-1252...); si no se conoce, UTF-8 o Latin-1.</summary>
    private static string Decodificar(byte[] datos, string? juego)
    {
        var j = juego?.Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(j) || j is "utf-8" or "utf8") return DecodificarTexto(datos);
        // Windows-1252 coincide con Latin-1 en las letras con tilde del español (la BCL no trae la página 1252 sin el paquete de códigos)
        if (j is "iso-8859-1" or "latin1" or "windows-1252" or "cp1252" or "iso-8859-15" or "us-ascii" or "ascii") return Encoding.Latin1.GetString(datos);
        try { return Encoding.GetEncoding(j).GetString(datos); }
        catch (ArgumentException) { return DecodificarTexto(datos); }
    }

    /// <summary>Cabeceras con palabras codificadas (RFC 2047): =?charset?B?base64?= o =?charset?Q?texto?=.</summary>
    private static string DecodificarPalabras(string cabecera) => PalabraCodificada().Replace(cabecera, m =>
    {
        try
        {
            return m.Groups[2].Value.Equals("B", StringComparison.OrdinalIgnoreCase)
                ? Decodificar(Convert.FromBase64String(m.Groups[3].Value), m.Groups[1].Value)
                : QuotedPrintable(m.Groups[3].Value.Replace('_', ' '), m.Groups[1].Value);
        }
        catch (FormatException) { return m.Value; }
    });

    private static string QuotedPrintable(string s, string? juego = null)
    {
        s = s.Replace("=\n", "");
        var bytes = new List<byte>(s.Length);
        for (var k = 0; k < s.Length; k++)
        {
            if (s[k] == '=' && k + 2 < s.Length && Uri.IsHexDigit(s[k + 1]) && Uri.IsHexDigit(s[k + 2]))
            {
                bytes.Add(Convert.ToByte(s.Substring(k + 1, 2), 16));
                k += 2;
            }
            else bytes.AddRange(Encoding.UTF8.GetBytes(s[k].ToString()));
        }
        return Decodificar(bytes.ToArray(), juego);
    }

    private static string SinHtml(string html)
    {
        var t = EtiquetasScriptEstilo().Replace(html, " ");
        t = SaltosHtml().Replace(t, "\n");
        t = Etiquetas().Replace(t, " ");
        t = System.Net.WebUtility.HtmlDecode(t);
        return EspaciosRepetidos().Replace(t, " ");
    }

    /// <summary>
    /// Correo de Outlook (.msg): #4516 lee las propiedades del mensaje (remitente, destinatarios, asunto y cuerpo de texto o HTML) con
    /// LectorCorreoMsg. Si el archivo no tiene la estructura esperada, se extraen las cadenas legibles (aproximado).
    /// </summary>
    internal static string? TextoDeMsg(byte[] datos)
    {
        var correo = LectorCorreoMsg.Leer(datos);
        if (correo is null) return TextoLegibleDeMsg(datos);
        var sb = new StringBuilder();
        if (correo.De is not null || correo.CorreoDe is not null)
            sb.Append("De: ").Append(correo.De).Append(correo.CorreoDe is null ? "" : $" <{correo.CorreoDe}>").Append('\n');
        if (correo.Para is not null)   sb.Append("Para: ").Append(correo.Para).Append('\n');
        if (correo.Asunto is not null) sb.Append("Asunto: ").Append(correo.Asunto).Append('\n');
        sb.Append('\n');
        var cuerpo = correo.Cuerpo ?? (correo.CuerpoHtml is null ? null : SinHtml(correo.CuerpoHtml));
        if (cuerpo is not null) sb.Append(cuerpo.Trim());
        return sb.ToString();
    }

    /// <summary>Respaldo para .msg: cadenas legibles (UTF-16 y ASCII de 4 o más caracteres), donde están el remitente, el asunto y el cuerpo.</summary>
    private static string? TextoLegibleDeMsg(byte[] datos)
    {
        var sb = new StringBuilder();
        var actual = new StringBuilder();

        void Cerrar()
        {
            if (actual.Length >= 4) sb.Append(actual).Append('\n');
            actual.Clear();
        }

        // UTF-16 LE: solo caracteres latinos (con tildes) y puntuación común; lo demás es ruido binario
        for (var k = 0; k + 1 < datos.Length; k += 2)
        {
            var c = (char)(datos[k] | (datos[k + 1] << 8));
            if (c is (>= ' ' and < 'ɐ') or '\n' or '\r' or '\t' or (>= '‐' and <= '‧')) actual.Append(c);
            else Cerrar();
        }
        Cerrar();
        // ASCII / Latin-1 (cuerpos en 8 bits)
        for (var k = 0; k < datos.Length; k++)
        {
            var b = datos[k];
            if (b is >= 0x20 and < 0x7F or 0x0A or 0x0D or 0x09 or >= 0xC0) actual.Append((char)b);
            else Cerrar();
        }
        Cerrar();

        // Solo las cadenas con letras (descarta ruido binario)
        var lineas = sb.ToString().Split('\n').Where(l => l.Count(char.IsLetter) >= 3).Distinct();
        return string.Join("\n", lineas);
    }

    /// <summary>Word .docx (zip): texto de word/document.xml.</summary>
    internal static string? TextoDeDocx(byte[] datos)
    {
        try
        {
            using var zip = new ZipArchive(new MemoryStream(datos), ZipArchiveMode.Read);
            var doc = zip.GetEntry("word/document.xml");
            if (doc is null) return null;
            using var lector = new StreamReader(doc.Open(), Encoding.UTF8);
            var xml = lector.ReadToEnd();
            xml = ParrafosWord().Replace(xml, "\n");
            return System.Net.WebUtility.HtmlDecode(Etiquetas().Replace(xml, ""));
        }
        catch (InvalidDataException) { return null; }
    }

    [GeneratedRegex(@"^(From|To|Cc|Date|Subject|De|Para|Fecha|Asunto):", RegexOptions.IgnoreCase)]
    private static partial Regex CabeceraPrincipal();
    [GeneratedRegex(@"<(script|style)[^>]*>.*?</\1>", RegexOptions.IgnoreCase | RegexOptions.Singleline)]
    private static partial Regex EtiquetasScriptEstilo();
    [GeneratedRegex(@"<(br|/p|/div|/tr|/li)[^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex SaltosHtml();
    [GeneratedRegex(@"<[^>]+>")]
    private static partial Regex Etiquetas();
    [GeneratedRegex(@"[ \t]{2,}")]
    private static partial Regex EspaciosRepetidos();
    [GeneratedRegex(@"</w:p>")]
    private static partial Regex ParrafosWord();
    [GeneratedRegex(@"charset\s*=\s*(""[^""]*""|[^;\s]+)", RegexOptions.IgnoreCase)]
    private static partial Regex JuegoCaracteres();
    [GeneratedRegex(@"=\?([^?]+)\?([BbQq])\?([^?]*)\?=")]
    private static partial Regex PalabraCodificada();
}

/// <summary>Sin API key de Gemini: la aceptación se registra sin validar ("omitida"), igual que los demás asistentes de IA.</summary>
public class ValidadorAceptacionIaNoConfigurado : IValidadorAceptacionIa
{
    public Task<DictamenAceptacionDto> ValidarAsync(SolicitudValidacionAceptacionIa solicitud, CancellationToken ct) =>
        Task.FromResult(new DictamenAceptacionDto("omitida", false, null, "La IA no está configurada.", null, null, null, []));
}
