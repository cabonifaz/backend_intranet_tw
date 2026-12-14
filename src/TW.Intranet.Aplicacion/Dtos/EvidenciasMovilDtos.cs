using System.Text.Json;

namespace TW.Intranet.Aplicacion.Dtos;

// ── App Mobile HU-11 / HU-12 / HU-13 — Registro fotográfico, evidencia forzada y microvideo de encendido ──────────

/// <summary>
/// Cabecera del registro fotográfico. Completas = evidencias aprobadas por la IA, forzadas u "omitidas" (sin IA); PuedeGuardar = las 9 completas
/// ("Guardar y volver"). ObligatoriasFaltan = cuántas de las marcadas con (*) —placa e inicial— faltan. InformeFisico = false cuando el cliente respondió que el servicio
/// NO tendrá informe físico: la evidencia «informe» no forma parte del panel (8 evidencias en vez de 9).
/// </summary>
public record CabeceraEvidenciasMovilDto(
    long    IdOs,
    long    IdOsEquipo,
    string  NumeroOs,
    string  Nombre,
    int     Numero,
    string? ServicioSigla,
    string? NumeroSerie,
    string? CodigoCliente,
    string? CodigoTw,
    string? Marca,
    string? Modelo,
    string  Estado,
    bool    PuedeRegistrar,
    string? NumeroRq,
    int     Total,
    int     Completas,
    int     Forzadas,
    int     Rechazadas,
    int     ObligatoriasFaltan,
    bool    PuedeGuardar,
    bool    InformeFisico = true);

/// <summary>
/// Una de las 9 evidencias. Codigo: placa | inicial | encendido | desmontaje | abierto | prueba | final | informe | qr. Medio: foto | video | qr.
/// Estado: pendiente | aprobada | rechazada | forzada | omitida. Los datos de "Ver detalles" (motivo del técnico, rechazo de la IA, quién y cuándo,
/// intentos previos) vienen en las forzadas. ResultadoIa = lo que leyó la IA (JSON). Horas de Lima.
/// </summary>
public record EvidenciaMovilDto(
    int          Orden,
    string       Codigo,
    string       Nombre,
    string       Descripcion,
    bool         Obligatoria,
    string       Medio,
    string       Estado,
    long?        IdEvidencia,
    int?         Intento,
    bool         EsVideo,
    decimal?     DuracionSeg,
    int          Paginas,
    string?      MotivoRechazoIa,
    string?      MotivoForzado,
    string?      ForzadaPor,
    DateTime?    ForzadaEn,
    int          IntentosPrevios,
    DateTime?    CapturadaEn,
    JsonElement? ResultadoIa,
    bool         TieneCuadro,
    // La toma se hizo sin señal y la app la envió después (HU-18). CapturadaEn = cuándo se tomó; RecibidaEn = cuándo llegó al servidor (hora de Lima); RetrasoSeg = la diferencia.
    bool         EnviadaTarde = false,
    DateTime?    RecibidaEn = null,
    int          RetrasoSeg = 0,
    // Comentario opcional que el técnico escribió en la foto (hasta 200 caracteres).
    string?      Comentario = null,
    // La toma tiene un archivo que mostrar (una lectura de QR sin foto no lo tiene).
    bool         TieneFoto = false);

/// <summary>Una foto adicional (extra opcional del servicio): no cuenta en las 9 ni pasa por la IA. Numero = 1, 2, 3… Hora de Lima.</summary>
public record AdicionalEvidenciaMovilDto(long IdEvidencia, int Numero, DateTime? CapturadaEn, string? Comentario = null, decimal? DuracionSeg = null);

/// <summary>El panel: la cabecera, las 9 evidencias y las fotos y videos adicionales (sin tope, aparte del avance).</summary>
public record EvidenciasMovilDto(
    CabeceraEvidenciasMovilDto Cabecera, List<EvidenciaMovilDto> Evidencias, List<AdicionalEvidenciaMovilDto> Adicionales, List<AdicionalEvidenciaMovilDto>? Videos = null);

/// <summary>Resultado de una captura. Estado: aprobada | rechazada | omitida. Coincide = la placa o el QR corresponden al equipo (null si no se pudo comparar).</summary>
public record ResultadoEvidenciaMovilDto(
    long         IdEvidencia,
    string       Estado,
    string?      MotivoRechazo,
    int          Intento,
    bool?        Coincide,
    string?      NumeroRq,
    JsonElement? DatosIa,
    string       Mensaje);

/// <summary>Motivo escrito con el que el técnico acepta una foto rechazada por la IA (HU-12).</summary>
public class PeticionForzarEvidenciaMovilDto
{
    public string? Motivo { get; set; }
}

/// <summary>Comentario opcional de una foto; vacío lo borra.</summary>
public class PeticionComentarEvidenciaMovilDto
{
    public string? Comentario { get; set; }
}

public record ResultadoForzarEvidenciaMovilDto(long IdEvidencia, DateTime? ForzadaEn, int IntentosPrevios, int Notificados);

/// <summary>Dónde está guardado el archivo de una evidencia.</summary>
public record ArchivoEvidenciaMovilDto(string Ruta, string? RutaCuadro, bool EsVideo);

/// <summary>Lo que la IA necesita para validar una captura (la imagen ya es JPEG; para un video es un cuadro de la grabación).</summary>
public record SolicitudValidacionEvidenciaIa(string Codigo, byte[] Imagen, string? Marca, string? Modelo, string? NumeroSerie,
    /// <summary>Foto Inicial del equipo: si viene, la IA verifica además que la toma sea de la misma balanza.</summary>
    byte[]? Referencia = null);

/// <summary>Estado: aprobada | rechazada | omitida (la IA no estuvo disponible: no bloquea al técnico). DatosJson = lo que leyó, o null.</summary>
public record ResultadoValidacionEvidenciaIa(string Estado, string? Motivo, string? DatosJson);
