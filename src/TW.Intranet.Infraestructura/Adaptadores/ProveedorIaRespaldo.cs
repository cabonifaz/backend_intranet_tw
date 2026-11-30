using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// IA de respaldo: recibe la MISMA consulta que se arma para Gemini (instrucción, partes con texto / PDF / imagen en inlineData y esquema de Gemini)
/// y devuelve el JSON con la misma forma, para que los adaptadores lo lean igual. GeminiClienteBase la usa cuando Gemini falla.
/// </summary>
public abstract class ProveedorIaRespaldo
{
    public abstract string Nombre      { get; }
    public abstract string Modelo      { get; }
    public abstract bool   Configurado { get; }

    public abstract Task<(string? Texto, string? Error)> GenerarAsync(string instruccion, JsonArray partes, JsonObject esquema, CancellationToken ct);

    /// <summary>Las alternas reciben texto, PDF e imágenes (el audio solo lo transcribe Gemini).</summary>
    public virtual bool Admite(JsonArray partes) => SoloTextoPdfImagen(partes);

    public static bool SoloTextoPdfImagen(JsonArray partes) =>
        partes.All(p => p is JsonObject o && (o["text"] is not null
            || (o["inlineData"]?["mimeType"]?.GetValue<string>() is { } mime
                && (mime == "application/pdf" || mime.StartsWith("image/", StringComparison.OrdinalIgnoreCase)))));

    /// <summary>Parte de la consulta: texto, o archivo (mime + base64).</summary>
    protected record Parte(string? Texto, string? Mime, string? Base64)
    {
        public bool   EsPdf   => Mime == "application/pdf";
        public string DataUrl => $"data:{Mime};base64,{Base64}";
    }

    protected static IEnumerable<Parte> Leer(JsonArray partes)
    {
        foreach (var o in partes.OfType<JsonObject>())
        {
            if (o["text"] is JsonValue t) yield return new Parte(t.GetValue<string>(), null, null);
            else if (o["inlineData"] is JsonObject d)
                yield return new Parte(null, d["mimeType"]!.GetValue<string>(), d["data"]!.GetValue<string>());
        }
    }

    /// <summary>Para las API tipo chat: el esquema también va en la instrucción (algunos modelos gratuitos ignoran response_format).</summary>
    protected static string InstruccionConEsquema(string instruccion, JsonObject esquemaEstricto) =>
        instruccion + "\n\nResponde SOLO con un objeto JSON válido (sin texto adicional ni bloques de código) que cumpla este JSON Schema:\n"
                    + esquemaEstricto.ToJsonString();

    /// <summary>POST con Bearer; reintenta una vez ante 429 / 5xx. Devuelve el cuerpo de la respuesta o un error legible.</summary>
    protected async Task<(string? Cuerpo, string? Error)> PostAsync(HttpClient http, string ruta, string apiKey, JsonObject cuerpo, CancellationToken ct)
    {
        var json = cuerpo.ToJsonString();
        try
        {
            HttpResponseMessage respuesta;
            string texto;
            var intento = 0;
            while (true)
            {
                using var solicitud = new HttpRequestMessage(HttpMethod.Post, ruta)
                {
                    Content = new StringContent(json, Encoding.UTF8, "application/json"),
                };
                solicitud.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey);

                respuesta = await http.SendAsync(solicitud, ct);
                texto = await respuesta.Content.ReadAsStringAsync(ct);

                var reintentable = respuesta.StatusCode == HttpStatusCode.TooManyRequests || (int)respuesta.StatusCode >= 500;
                if (!reintentable || intento++ >= 1) break;
                respuesta.Dispose();
                await Task.Delay(TimeSpan.FromSeconds(2), ct);
            }
            using var respuestaFinal = respuesta;

            if (respuesta.IsSuccessStatusCode) return (texto, null);
            return (null, respuesta.StatusCode switch
            {
                HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden => $"La API key de {Nombre} no es válida o no tiene permiso.",
                HttpStatusCode.TooManyRequests => $"{Nombre} rechazó la consulta por límite de uso.",
                HttpStatusCode.NotFound => $"El modelo \"{Modelo}\" no está disponible en {Nombre}.",
                _ => $"{Nombre} no respondió correctamente (HTTP {(int)respuesta.StatusCode}){Detalle(texto)}.",
            });
        }
        catch (TaskCanceledException) when (!ct.IsCancellationRequested)
        {
            return (null, $"{Nombre} tardó demasiado en responder.");
        }
        catch (HttpRequestException)
        {
            return (null, $"No se pudo conectar con {Nombre}.");
        }
    }

    private static string Detalle(string cuerpo)
    {
        try
        {
            var raiz = JsonNode.Parse(cuerpo);
            var msg  = raiz?["error"]?["message"]?.GetValue<string>() ?? raiz?["message"]?.ToString();
            return string.IsNullOrWhiteSpace(msg) ? "" : ": " + (msg.Length > 200 ? msg[..200] : msg);
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException)
        {
            return "";
        }
    }

    /// <summary>Lee choices[0].message.content (texto, o lista de fragmentos de texto) de una API tipo chat y deja solo el objeto JSON.</summary>
    protected (string? Texto, string? Error) LeerChat(string cuerpo)
    {
        try
        {
            var mensaje = JsonNode.Parse(cuerpo)?["choices"]?[0]?["message"];
            var contenido = mensaje?["content"] switch
            {
                JsonValue v => v.GetValue<string>(),
                JsonArray a => string.Concat(a.OfType<JsonObject>().Select(c => c["text"]?.GetValue<string>() ?? "")),
                _           => null,
            };
            var json = ExtraerObjetoJson(contenido);
            if (json is null)
                return (null, mensaje?["refusal"] is JsonValue ? $"{Nombre} no pudo procesar el documento." : $"{Nombre} no devolvió datos.");
            return (json, null);
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException)
        {
            return (null, $"{Nombre} devolvió una respuesta que no se pudo interpretar.");
        }
    }

    /// <summary>Quita bloques ```json y texto alrededor; devuelve el objeto JSON solo si es válido.</summary>
    public static string? ExtraerObjetoJson(string? texto)
    {
        if (string.IsNullOrWhiteSpace(texto)) return null;
        var inicio = texto.IndexOf('{');
        var fin    = texto.LastIndexOf('}');
        if (inicio < 0 || fin <= inicio) return null;
        var json = texto[inicio..(fin + 1)];
        try
        {
            return JsonNode.Parse(json) is JsonObject ? json : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }
}
