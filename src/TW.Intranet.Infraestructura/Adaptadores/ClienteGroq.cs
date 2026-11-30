using System.Text;
using System.Text.Json.Nodes;
using TW.Intranet.Infraestructura.Configuracion;
using UglyToad.PdfPig;
using UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// IA de respaldo con Groq (API compatible con OpenAI: POST v1/chat/completions con Bearer). Groq no lee PDF: el back extrae el texto con PdfPig y lo
/// manda como texto (un PDF escaneado, sin texto, no se puede leer y queda el error de Gemini). Las imágenes van en base64 (image_url) al modelo de visión.
/// La respuesta se pide en modo JSON (response_format json_object) y el esquema va en la instrucción.
/// Límites de Groq con imágenes: hasta 5 por consulta y 4 MB en base64 por consulta; si se pasan, no se usa el respaldo.
/// </summary>
public class ClienteGroq(HttpClient http, ConfiguracionGroq configuracion) : ProveedorIaRespaldo
{
    public const int MaxImagenes = 5;
    public const long MaxBase64Imagenes = 4L * 1024 * 1024;

    public override string Nombre      => "Groq";
    public override string Modelo      => configuracion.Modelo;
    public override bool   Configurado => configuracion.Configurado;

    public override bool Admite(JsonArray partes) => AdmitePartes(partes);

    /// <summary>Texto, PDF e imágenes (sin audio), con a lo más 5 imágenes y 4 MB de imágenes en base64.</summary>
    public static bool AdmitePartes(JsonArray partes)
    {
        if (!SoloTextoPdfImagen(partes)) return false;
        var imagenes = Leer(partes).Where(p => p.Mime is not null && !p.EsPdf).ToList();
        return imagenes.Count <= MaxImagenes && imagenes.Sum(p => (long)(p.Base64?.Length ?? 0)) <= MaxBase64Imagenes;
    }

    public override async Task<(string? Texto, string? Error)> GenerarAsync(string instruccion, JsonArray partes, JsonObject esquema, CancellationToken ct)
    {
        var contenido = new JsonArray();
        var nPdf      = 0;
        foreach (var p in Leer(partes))
        {
            if (p.Texto is not null)
            {
                contenido.Add(new JsonObject { ["type"] = "text", ["text"] = p.Texto });
            }
            else if (p.EsPdf)
            {
                var texto = TextoPdf(Convert.FromBase64String(p.Base64!));
                if (texto is null) return (null, "Groq no puede leer este PDF (está escaneado o protegido).");
                contenido.Add(new JsonObject { ["type"] = "text", ["text"] = $"DOCUMENTO PDF {++nPdf} (texto extraído, con el número de página):\n{texto}" });
            }
            else
            {
                contenido.Add(new JsonObject { ["type"] = "image_url", ["image_url"] = new JsonObject { ["url"] = p.DataUrl } });
            }
        }

        var cuerpo = new JsonObject
        {
            ["model"]    = configuracion.Modelo,
            ["messages"] = new JsonArray
            {
                new JsonObject { ["role"] = "system", ["content"] = InstruccionConEsquema(instruccion, EsquemaJson.Estricto(esquema)) },
                new JsonObject { ["role"] = "user",   ["content"] = contenido },
            },
            ["response_format"] = new JsonObject { ["type"] = "json_object" },
            ["temperature"]     = 0,
        };

        var (respuesta, error) = await PostAsync(http, "v1/chat/completions", configuracion.ApiKey, cuerpo, ct);
        return error is not null ? (null, error) : LeerChat(respuesta!);
    }

    /// <summary>Texto del PDF por página; null si no tiene texto (escaneado) o no se puede abrir.</summary>
    public static string? TextoPdf(byte[] pdf)
    {
        try
        {
            using var doc = PdfDocument.Open(pdf);
            var sb = new StringBuilder();
            var conTexto = false;
            foreach (var pagina in doc.GetPages())
            {
                var texto = ContentOrderTextExtractor.GetText(pagina);
                conTexto |= !string.IsNullOrWhiteSpace(texto);
                sb.Append($"\n--- Página {pagina.Number} ---\n").Append(texto);
            }
            return conTexto ? sb.ToString() : null;
        }
        catch (Exception)
        {
            return null;
        }
    }
}
