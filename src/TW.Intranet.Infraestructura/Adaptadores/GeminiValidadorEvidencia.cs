using System.Text.Json.Nodes;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// Validación con IA (Google Gemini) de las capturas del registro fotográfico (HU-11 / HU-13): decide si la toma sirve como evidencia
/// (nítida, completa, legible) y lee lo que corresponda (datos de la placa, legibilidad y firma del informe, display encendido).
/// Si la IA falla o no responde devuelve "omitida": la captura se guarda igual y no se bloquea al técnico en planta.
/// </summary>
public class GeminiValidadorEvidencia(HttpClient http, ConfiguracionGemini configuracion, ClienteGroq respaldo)
    : GeminiClienteBase(http, configuracion, respaldo), IValidadorEvidenciaIa
{
    private const string Instruccion = """
        Eres el validador de evidencias fotográficas de Total Weight (Perú), empresa de calibración y mantenimiento de balanzas, básculas
        e instrumentos de pesaje. Un técnico de campo tomó una foto con la cámara de su celular y debes decidir si sirve como evidencia.
        Reglas generales:
        - aprobada = true solo si la imagen cumple lo que se pide para esa evidencia y se ve con nitidez e iluminación suficientes.
        - Si rechazas: motivo = una oración corta en español que diga qué falla (por ejemplo "placa ilegible por reflejo y falta de nitidez. No se pudo leer la serie");
          sugerencia = una indicación corta para repetir la toma (por ejemplo "evita la luz directa y acércate a unos 30 cm"). Si apruebas, ambos null.
        - En "datos" llena solo lo que corresponda a la evidencia y deja null lo demás. No inventes: si un dato no se lee, null.
        - descripcion = SIEMPRE, aprobada o no: una o dos oraciones cortas en español que describan lo que se ve en la foto (qué equipo o pieza, en qué estado, qué se alcanza a leer). Sin juzgar el trabajo.
        - No juzgues la calidad del trabajo técnico, solo si la foto es válida como evidencia.
        Referencia de lo aceptable (fotos reales de servicios anteriores aprobados por la empresa):
        - Son tomas de campo con el celular, en talleres y plantas: iluminación variable, fondo desordenado, algo de ruido. Eso NO es motivo de rechazo.
          Rechaza solo si la imagen está movida o desenfocada al punto de no reconocer lo pedido, si está casi a oscuras, tapada, cortada o si muestra otra cosa.
        - Cada evidencia debe poder distinguirse de las demás: si la foto corresponde claramente a otro tipo de evidencia (por ejemplo, pides el interior abierto y se ve el equipo cerrado
          de frente), rechaza y di qué se ve y qué falta.
        - El equipo puede ser balanza de laboratorio, báscula de plataforma con indicador, plataforma de piso, balanza analítica o incluso una centrífuga u otro instrumento del taller:
          no exijas que sea una balanza si es un instrumento del servicio.
        - Ignora la fecha y hora impresas en la esquina de la foto; no son parte de lo que juzgas.
        """;

    private static JsonObject Esquema() => Objeto(new()
    {
        ["aprobada"]   = Tipo("BOOLEAN", false),
        ["motivo"]     = Tipo("STRING", true),
        ["sugerencia"] = Tipo("STRING", true),
        ["descripcion"] = Tipo("STRING", true),
        ["datos"]      = Objeto(new()
        {
            ["marca"]            = Tipo("STRING", true),
            ["modelo"]           = Tipo("STRING", true),
            ["serie"]            = Tipo("STRING", true),
            ["capacidad"]        = Tipo("STRING", true),
            ["legibilidad"]      = Enumeracion("BUENA", "REGULAR", "MALA"),
            ["hojaCompleta"]     = Tipo("BOOLEAN", true),
            ["firmaVisible"]     = Tipo("BOOLEAN", true),
            ["displayDetectado"] = Tipo("BOOLEAN", true),
            ["lectura"]          = Tipo("STRING", true),
            ["codigo"]           = Tipo("STRING", true),
            ["mismaBalanza"]     = Enumeracion("SI", "NO", "NO_SE"),
            ["diferencia"]       = Tipo("STRING", true),
        }),
    }, ["aprobada"]);

    private static string Pedido(SolicitudValidacionEvidenciaIa s) => s.Codigo switch
    {
        "placa" => $"Evidencia: PLACA DE IDENTIFICACIÓN del equipo. Referencia aprobada: acercamiento a la etiqueta o placa con marca, modelo, serie y a veces código de barras; "
                 + "en indicadores puede ser la etiqueta pegada junto al teclado o en el costado. Aprueba solo si la placa se ve completa en el encuadre y se pueden leer la marca, el modelo y el número de serie (sin reflejos que oculten datos). "
                 + "Llena datos.marca, datos.modelo, datos.serie y datos.capacidad con lo que lees en la placa."
                 + (s.NumeroSerie is null ? "" : $" (El equipo registrado tiene serie «{s.NumeroSerie}»; solo para que sepas qué buscar, no la copies si no la lees.)"),
        "inicial" => "Evidencia: ESTADO INICIAL del equipo, tal como llegó, antes de intervenirlo. Referencia aprobada: vista general del equipo COMPLETO y CERRADO, en su lugar de uso "
                   + "(por ejemplo la báscula con su indicador y la plataforma, o la balanza sobre la mesa), con la pantalla o el indicador a la vista. "
                   + "Aprueba si se ve el equipo entero, enfocado y reconocible. Rechaza si es un acercamiento a una pieza, la placa, un interior o si el equipo sale cortado.",
        "desmontaje" => "Evidencia: DESMONTAJE del equipo. Referencia aprobada: el equipo intervenido con partes retiradas o levantadas a la vista (tapa, plato, cubierta o plataforma levantada dejando ver "
                      + "celdas o estructura), idealmente con esas partes apoyadas junto al equipo. Aprueba si se nota que el equipo está siendo desarmado y se ven las partes retiradas. "
                      + "Rechaza si el equipo se ve completo y cerrado (eso es el estado inicial o final) o si solo se ve el interior en detalle (eso es el equipo abierto).",
        "abierto" => "Evidencia: INTERIOR DEL EQUIPO ABIERTO. Referencia aprobada: acercamiento al interior ya expuesto, con los componentes internos reconocibles "
                   + "(tarjeta electrónica o placa madre, celdas de carga, cableado, cámara y rotor, mecanismo). "
                   + "Aprueba si se ve el interior con claridad y los componentes se distinguen. Rechaza si el equipo está cerrado o el interior no se distingue por oscuridad o falta de enfoque.",
        "prueba" => "Evidencia: PRUEBA CON PESAS PATRÓN. Referencia aprobada: el equipo ARMADO en funcionamiento con las pesas patrón puestas sobre el plato o plataforma, "
                  + "y el indicador o display a la vista cuando es posible (en otros instrumentos, el montaje con el instrumento patrón de medición conectado). "
                  + "Aprueba si se ven las pesas o el instrumento patrón junto al equipo en prueba. Rechaza si no hay pesas ni instrumento patrón, o si el equipo está desarmado.",
        "final" => "Evidencia: ESTADO FINAL del equipo, terminado el trabajo. Referencia aprobada: la misma vista general de la foto inicial pero con el equipo ARMADO, CERRADO y en su lugar, ordenado y sin partes sueltas. "
                 + "Aprueba si se ve el equipo entero, cerrado y ordenado. Rechaza si sigue abierto o desarmado, si hay partes o herramientas sueltas sobre él o si es un acercamiento que no muestra el equipo completo.",
        "informe" => "Evidencia: FOTO DEL INFORME A MANO. Referencia aprobada: una hoja de informe de servicio llenada a mano por el técnico (el formato de campo u otro; el diseño puede variar), tomada de frente y completa, apoyada en una superficie o sobre una tablilla. "
                   + "Aprueba solo si el texto es legible, la hoja completa está en el encuadre y se ve la firma del técnico. "
                   + "Llena datos.legibilidad (BUENA, REGULAR o MALA), datos.hojaCompleta y datos.firmaVisible.",
        "encendido" => "Evidencia: CUADRO DE UN MICROVIDEO DEL ENCENDIDO del equipo. Aprueba si se ve el display o indicador de la balanza encendido. "
                     + "Llena datos.displayDetectado (true/false) y datos.lectura con lo que muestra el display (por ejemplo \"0 kg\") si se lee.",
        "qr" => "Evidencia: ETIQUETA QR del equipo. Referencia aprobada: acercamiento a la etiqueta adhesiva con su código QR completo, pegada en el equipo. "
              + "Aprueba si se ve la etiqueta con el código QR, nítida y sin cortes. Rechaza si no hay ningún código QR, si está tapado, cortado o desenfocado. "
              + "No intentes decodificar el QR. Llena datos.codigo solo con el código de identificación del EQUIPO que esté impreso en texto en la etiqueta, y datos.serie solo si el número de serie está impreso; "
              + "ignora direcciones web, teléfonos y el nombre de la empresa. Si no hay un código o una serie escritos, déjalos en null.",
        _ => "Evidencia fotográfica del equipo: aprueba si es nítida y muestra el equipo.",
    };

    private const string PedidoMismaBalanza =
        "VERIFICACIÓN DE LA MISMA BALANZA. La PRIMERA imagen es la foto INICIAL del equipo con el que empezó el trabajo; la SEGUNDA es la toma que debes validar. "
        + "Además de validar la segunda, compara el equipo de ambas y llena datos.mismaBalanza: "
        + "NO solo si se ve con claridad que es otro equipo (distinta forma o tamaño del plato o plataforma, otro color o material de la carcasa, otro indicador o display, otra marca o modelo); "
        + "SI si es la misma; NO_SE si la toma no permite compararlo (acercamiento al interior, equipo desarmado o encuadre parcial). "
        + "Cambios propios del trabajo NO son diferencias: tapa o plato retirados, limpieza, pesas encima, cambio de lugar, de ángulo, de fondo o de luz. "
        + "Si es NO, escribe en datos.diferencia en una oración corta en español qué se ve distinto.";

    public async Task<ResultadoValidacionEvidenciaIa> ValidarAsync(SolicitudValidacionEvidenciaIa s, CancellationToken ct)
    {
        if (!Disponible) return new("omitida", "La IA no está configurada.", null);

        static JsonObject Imagen(byte[] jpeg) => new() { ["inlineData"] = new JsonObject { ["mimeType"] = "image/jpeg", ["data"] = Convert.ToBase64String(jpeg) } };
        var partes = new JsonArray();
        if (s.Referencia is not null) partes.Add(Imagen(s.Referencia));
        partes.Add(Imagen(s.Imagen));
        partes.Add(new JsonObject { ["text"] = s.Referencia is null ? Pedido(s) : $"{PedidoMismaBalanza}\n\n{Pedido(s)}" });

        var (salida, error) = await GenerarAsync(Instruccion, partes, Esquema(), ct);
        if (error is not null) return new("omitida", error, null);

        try
        {
            var j = JsonNode.Parse(salida!)!.AsObject();
            var datos = j["datos"] as JsonObject;
            var aprobada = Logico(j, "aprobada") == true;
            // Encendido: además de la toma válida, el display tiene que haberse detectado
            if (s.Codigo == "encendido" && aprobada && datos is not null && Logico(datos, "displayDetectado") == false) aprobada = false;

            var motivo = Recortar(Cadena(j, "motivo"), 280);
            if (!aprobada && motivo is null)
                motivo = s.Codigo == "encendido" ? "No se detectó el display. Acércate y enfoca la pantalla del equipo." : "La IA no pudo validar la toma.";

            // Otra balanza: la toma se rechaza (se puede repetir o forzar). El texto inicial lo reconoce SP_ForzarEvidenciaMovil
            if (s.Referencia is not null && datos is not null && Cadena(datos, "mismaBalanza") == "NO")
            {
                aprobada = false;
                var diferencia = Cadena(datos, "diferencia");
                motivo = Recortar($"No parece la misma balanza de la foto Inicial{(string.IsNullOrWhiteSpace(diferencia) ? "." : $": {diferencia}")}", 280);
            }

            var extra = new JsonObject { ["sugerencia"] = Recortar(Cadena(j, "sugerencia"), 200), ["descripcion"] = Recortar(Cadena(j, "descripcion"), 300) };
            if (datos is not null) foreach (var (k, v) in datos.ToList()) { datos.Remove(k); extra[k] = v; }
            return new(aprobada ? "aprobada" : "rechazada", aprobada ? null : motivo, extra.ToJsonString());
        }
        catch (Exception ex) when (ex is System.Text.Json.JsonException or InvalidOperationException or FormatException)
        {
            return new("omitida", "La IA devolvió una respuesta que no se pudo interpretar.", null);
        }
    }
}

/// <summary>Sin API key de Gemini: la captura se guarda sin validar ("omitida"), igual que los demás asistentes de IA.</summary>
public class ValidadorEvidenciaIaNoConfigurado : IValidadorEvidenciaIa
{
    public Task<ResultadoValidacionEvidenciaIa> ValidarAsync(SolicitudValidacionEvidenciaIa solicitud, CancellationToken ct) =>
        Task.FromResult(new ResultadoValidacionEvidenciaIa("omitida", "La IA no está configurada.", null));
}
