using System.Text.Json.Nodes;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Traducción del esquema de respuesta de Gemini al JSON Schema que piden las IA alternas.</summary>
public static class EsquemaJson
{
    /// <summary>
    /// Esquema de Gemini (OBJECT/STRING…, nullable, required parcial, propertyOrdering) → JSON Schema estricto: tipos en minúscula, nulos como ["tipo","null"],
    /// todas las propiedades en "required" (las que Gemini tenía opcionales pasan a aceptar null, que los adaptadores ya leen como "sin dato")
    /// y additionalProperties = false.
    /// </summary>
    public static JsonObject Estricto(JsonObject gemini) => Convertir(gemini, false);

    private static JsonObject Convertir(JsonObject g, bool forzarNulo)
    {
        var tipo = (g["type"]?.GetValue<string>() ?? "STRING").ToLowerInvariant();
        var nulo = forzarNulo || (g["nullable"] is JsonValue n && n.TryGetValue<bool>(out var b) && b);

        var r = new JsonObject { ["type"] = nulo ? new JsonArray((JsonNode)tipo, (JsonNode)"null") : tipo };
        if (g["description"] is JsonValue d) r["description"] = d.GetValue<string>();
        if (g["enum"] is JsonArray valores)
        {
            var e = new JsonArray();
            foreach (var v in valores) e.Add(v?.GetValue<string>());
            if (nulo) e.Add((JsonNode?)null);
            r["enum"] = e;
        }

        if (tipo == "object")
        {
            var requeridos = (g["required"] as JsonArray ?? []).Select(x => x?.GetValue<string>()).ToHashSet();
            var props = new JsonObject();
            var todas = new JsonArray();
            if (g["properties"] is JsonObject ps)
                foreach (var (k, v) in ps)
                {
                    props[k] = Convertir(v!.AsObject(), !requeridos.Contains(k));
                    todas.Add(k);
                }
            r["properties"]           = props;
            r["required"]             = todas;
            r["additionalProperties"] = false;
        }
        else if (tipo == "array")
        {
            r["items"] = g["items"] is JsonObject it ? Convertir(it, false) : new JsonObject { ["type"] = "string" };
        }
        return r;
    }
}
