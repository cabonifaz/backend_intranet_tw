using System.Text.Json.Nodes;
using TW.Intranet.Infraestructura.Adaptadores;
using Xunit;

namespace TW.Intranet.Pruebas;

/// <summary>IA de respaldo (Groq): traducción del esquema de Gemini a JSON Schema estricto, partes admitidas y lectura del JSON de respuesta.</summary>
public class IaRespaldoPruebas
{
    [Fact]
    public void Estricto_EsquemaGemini_GeneraEsquemaEstricto()
    {
        var gemini = JsonNode.Parse("""
            {
              "type": "OBJECT",
              "properties": {
                "numero":    { "type": "STRING", "nullable": true },
                "moneda":    { "type": "STRING", "enum": ["PEN", "USD"] },
                "total":     { "type": "NUMBER" },
                "conceptos": { "type": "ARRAY", "items": { "type": "OBJECT", "properties": { "cantidad": { "type": "INTEGER" } }, "required": ["cantidad"] } }
              },
              "required": ["numero", "moneda"],
              "propertyOrdering": ["numero", "moneda", "total", "conceptos"]
            }
            """)!.AsObject();

        var r = EsquemaJson.Estricto(gemini);

        Assert.Equal("object", r["type"]!.GetValue<string>());
        Assert.False(r["additionalProperties"]!.GetValue<bool>());
        Assert.Null(r["propertyOrdering"]);
        Assert.Equal(["numero", "moneda", "total", "conceptos"], r["required"]!.AsArray().Select(x => x!.GetValue<string>()));

        var p = r["properties"]!;
        Assert.Equal(["string", "null"], p["numero"]!["type"]!.AsArray().Select(x => x!.GetValue<string>()));
        Assert.Equal("string", p["moneda"]!["type"]!.GetValue<string>());                                     // requerido: no acepta null
        Assert.Equal(["number", "null"], p["total"]!["type"]!.AsArray().Select(x => x!.GetValue<string>()));  // opcional en Gemini → null
        Assert.Equal(["array", "null"], p["conceptos"]!["type"]!.AsArray().Select(x => x!.GetValue<string>()));
        Assert.Equal("integer", p["conceptos"]!["items"]!["properties"]!["cantidad"]!["type"]!.GetValue<string>());
        Assert.False(p["conceptos"]!["items"]!["additionalProperties"]!.GetValue<bool>());
    }

    [Fact]
    public void Estricto_EnumNulable_IncluyeNull()
    {
        var gemini = JsonNode.Parse("""{ "type": "STRING", "enum": ["ok", "error"], "nullable": true }""")!.AsObject();
        Assert.Contains(EsquemaJson.Estricto(gemini)["enum"]!.AsArray(), v => v is null);
    }

    [Fact]
    public void Admite_TextoPdfEImagen_PeroNoAudio()
    {
        JsonObject Archivo(string mime) => new() { ["inlineData"] = new JsonObject { ["mimeType"] = mime, ["data"] = "AA==" } };

        Assert.True(ProveedorIaRespaldo.SoloTextoPdfImagen([new JsonObject { ["text"] = "hola" }, Archivo("application/pdf"), Archivo("image/jpeg")]));
        Assert.False(ProveedorIaRespaldo.SoloTextoPdfImagen([Archivo("audio/mp4")]));
    }

    [Fact]
    public void Groq_AdmiteHasta5Imagenes()
    {
        JsonObject Imagen() => new() { ["inlineData"] = new JsonObject { ["mimeType"] = "image/jpeg", ["data"] = "AA==" } };
        JsonArray Imagenes(int n) => new(Enumerable.Range(0, n).Select(_ => (JsonNode)Imagen()).ToArray());

        Assert.True(ClienteGroq.AdmitePartes(Imagenes(ClienteGroq.MaxImagenes)));
        Assert.False(ClienteGroq.AdmitePartes(Imagenes(ClienteGroq.MaxImagenes + 1)));
    }

    [Fact]
    public void Groq_RechazaImagenesDeMasDe4MB()
    {
        var grande = new JsonObject { ["inlineData"] = new JsonObject { ["mimeType"] = "image/jpeg", ["data"] = new string('A', (int)ClienteGroq.MaxBase64Imagenes + 4) } };
        Assert.False(ClienteGroq.AdmitePartes([grande]));
    }

    [Fact]
    public void Groq_TextoPdf_PdfInvalidoDevuelveNull() =>
        Assert.Null(ClienteGroq.TextoPdf([1, 2, 3]));

    [Theory]
    [InlineData("{\"a\":1}", "{\"a\":1}")]
    [InlineData("```json\n{\"a\":1}\n```", "{\"a\":1}")]
    [InlineData("Aquí está: {\"a\":{\"b\":2}} listo", "{\"a\":{\"b\":2}}")]
    [InlineData("sin json", null)]
    [InlineData("{roto", null)]
    public void ExtraerObjetoJson_QuitaTextoAlrededor(string entrada, string? esperado) =>
        Assert.Equal(esperado, ProveedorIaRespaldo.ExtraerObjetoJson(entrada));
}
