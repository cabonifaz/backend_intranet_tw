namespace TW.Intranet.Aplicacion.Dtos;

// ══════════════════════ M10 SSOMA (refactor 01/12/2026) ══════════════════════
// Fase 1 — HU-46 Catálogo de requisitos.

/// <summary>Requisito del catálogo SSOMA. Tipo: personal · proyecto · empresa. Área: ssoma · contabilidad.</summary>
public record RequisitoSsomaDto(
    long IdRequisito,
    string Nombre,
    string Tipo,
    string AreaResponsable,
    bool TieneVigencia,
    int? VigenciaMeses,
    string? Descripcion,
    string Estado,
    /// <summary>Celdas de la matriz Cliente × Servicio que lo exigen.</summary>
    int NCeldas,
    /// <summary>true = está en uso: no se puede eliminar ni cambiar el tipo o el área (solo inactivar).</summary>
    bool EnUso,
    string? CreadoPor,
    DateTime? CreadoEn,
    string? ModificadoPor,
    DateTime? ModificadoEn);

/// <summary>Cuerpo de POST (crear): nombre, tipo y área obligatorios.</summary>
public class CrearRequisitoSsomaDto
{
    public string? Nombre          { get; set; }
    public string? Tipo            { get; set; }
    public string? AreaResponsable { get; set; }
    public bool    TieneVigencia   { get; set; }
    public int?    VigenciaMeses   { get; set; }
    public string? Descripcion     { get; set; }
}

/// <summary>Cuerpo de PATCH (editar): solo se cambian los campos enviados (null = no cambia). Descripcion "" la borra.</summary>
public class EditarRequisitoSsomaDto
{
    public string? Nombre          { get; set; }
    public string? Tipo            { get; set; }
    public string? AreaResponsable { get; set; }
    public bool?   TieneVigencia   { get; set; }
    public int?    VigenciaMeses   { get; set; }
    public string? Descripcion     { get; set; }
    public string? Estado          { get; set; }
}

public record FiltrosRequisitosSsomaDto(string? Tipo, string? Area, string? Estado, string? Busqueda);

public record HistorialRequisitoSsomaDto(long IdHistorial, string Campo, string? ValorAnterior, string? ValorNuevo, long IdUsuario, string? Usuario, DateTime Fecha);

public record RequisitoSsomaEliminadoDto(long IdRequisito);
