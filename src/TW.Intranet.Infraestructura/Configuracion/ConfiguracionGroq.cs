namespace TW.Intranet.Infraestructura.Configuracion;

/// <summary>
/// IA de respaldo (Groq, API compatible con OpenAI): se usa solo cuando Gemini responde con error (caído, saturado, sin cuota, tiempo agotado).
/// Variables: Groq__ApiKey, Groq__Modelo (meta-llama/llama-4-scout-17b-16e-instruct: texto + imágenes), Groq__UrlBase (https://api.groq.com/openai/),
/// Groq__TimeoutSegundos (60). Sin ApiKey no hay respaldo: el sistema usa solo Gemini, igual que antes.
/// </summary>
public record ConfiguracionGroq(string ApiKey, string Modelo, string UrlBase, int TimeoutSegundos)
{
    public bool Configurado => !string.IsNullOrWhiteSpace(ApiKey);
}
