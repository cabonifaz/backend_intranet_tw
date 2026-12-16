namespace TW.Intranet.Aplicacion.Dtos;

// ── Firma del cliente por enlace y QR ─────────────────────────────────────────

/// <summary>Enlace vigente de una OS, tal como lo devuelve la BD.</summary>
public record EnlaceFirmaDto(string Token, DateTime? VenceEn, string NumeroOs);

/// <summary>Lo que ve el técnico para entregar el enlace: la URL, su QR (PNG en base64) y hasta cuándo sirve.</summary>
public record EnlaceFirmaMovilDto(string Url, string QrPng, DateTime? VenceEn, string NumeroOs);

public record InformeFirmaPublicaDto(long IdOsEquipo, string? NumeroInforme, string? Equipo, string? Codigo);

/// <summary>Lo único que recibe el navegador del cliente.</summary>
public record FirmaPublicaDto(string Tipo, string NumeroOs, string? Cliente, string? ContactoNombre, List<InformeFirmaPublicaDto> Informes);

/// <summary>Interno: incluye la OS y el técnico del enlace, que no salen al navegador.</summary>
public record ContextoFirmaPublicaDto(long IdOs, long IdUsuario, string? Clave, FirmaPublicaDto Datos, long? IdProgramacion = null);

/// <summary>IdProgramacion: la visita del enlace (programación parcial); NULL = enlace por OS.</summary>
public record FirmanteEnlaceDto(long IdOs, long IdUsuario, long? IdProgramacion = null);

public record PeticionFirmaEnlaceDto(string? Nombre, System.Text.Json.JsonElement? Trazos);
