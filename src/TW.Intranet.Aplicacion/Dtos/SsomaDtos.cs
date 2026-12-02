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

// Fase 2 — HU-47 Matriz Cliente × Servicio.

public record TipoServicioMatrizDto(long IdTipoServicio, string Nombre);

/// <summary>Celda de la grilla con su conteo. Las celdas que no vienen en la lista están sin configurar.</summary>
public record CeldaMatrizResumenDto(long IdCelda, long IdTipoServicio, bool Configurada, int NRequisitos, int NPersonal, int NProyecto, int NEmpresa, DateTime? ModificadoEn);

public record ClienteMatrizDto(long IdCliente, string RazonSocial, string? NombreComercial, string? Ruc, int NCeldasConfiguradas, IReadOnlyList<CeldaMatrizResumenDto> Celdas);

/// <summary>Grilla completa: columnas = tipos de servicio; filas = clientes activos.</summary>
public record MatrizSsomaDto(IReadOnlyList<TipoServicioMatrizDto> TiposServicio, IReadOnlyList<ClienteMatrizDto> Clientes);

/// <summary>Requisito del catálogo con la marca de si la celda lo exige.</summary>
public record RequisitoCeldaDto(long IdRequisito, string Nombre, string Tipo, string AreaResponsable, bool TieneVigencia, int? VigenciaMeses, string Estado, bool Marcado);

/// <summary>Detalle de una celda. IdCelda null = la celda aún no existe (sin configurar).</summary>
public record CeldaMatrizDto(long? IdCelda, long IdCliente, string RazonSocial, long IdTipoServicio, string TipoServicio, bool Configurada,
                             string? ModificadoPor, DateTime? ModificadoEn, IReadOnlyList<RequisitoCeldaDto> Requisitos);

/// <summary>Cuerpo de PUT celda: reemplaza los requisitos de la celda. Lista vacía = configurada sin requisitos.</summary>
public class GuardarCeldaMatrizDto
{
    public long        IdCliente      { get; set; }
    public long        IdTipoServicio { get; set; }
    public List<long>? Requisitos     { get; set; }
}

/// <summary>Resultado de guardar una celda. NOsActivas = OS emitidas o en curso del cliente + servicio (a re-validar).</summary>
public record CeldaMatrizGuardadaDto(long IdCelda, int Agregados, int Quitados, int NOsActivas, CeldaMatrizDto? Celda);

public class CopiarMatrizSsomaDto
{
    public long IdClienteOrigen  { get; set; }
    public long IdClienteDestino { get; set; }
}

public record MatrizCopiadaDto(int CeldasCopiadas, int CeldasVaciadas);

public record ClienteSinMatrizDto(long IdCliente, string RazonSocial, string? NombreComercial, string? Ruc, int NOsActivas);

/// <summary>Accion: agrego · quito · copio.</summary>
public record HistorialCeldaMatrizDto(long IdHistorial, string Accion, long? IdRequisito, string? Requisito, string? TipoRequisito, string? Detalle,
                                      long IdUsuario, string? Usuario, DateTime Fecha);
