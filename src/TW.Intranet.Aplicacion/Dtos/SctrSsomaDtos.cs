namespace TW.Intranet.Aplicacion.Dtos;

// ══════════════════════ #4487 M10 SSOMA · Pólizas SCTR (modelo charla) ══════════════════════
// Estado calculado: vigente · por_vencer · vencida · anulada.

/// <summary>Filtros del listado. Tamano 0 = sin paginar.</summary>
public record FiltrosSctrSsomaDto(string? Estado, string? Proveedor, long? IdTecnico, string? Busqueda, int Pagina = 1, int Tamano = 20);

public record PolizaSctrDto(long IdSctr, string Proveedor, string? NumeroPoliza, string? FechaInicio, string? FechaFin, string Estado,
                            int? DiasParaVencer, int NTecnicos, string? NombreArchivo, string? TipoContenido, long TamanoBytes,
                            string? Observaciones, string? MotivoAnulacion, DateTime? AnuladoEn,
                            string? CreadoPor, DateTime? CreadoEn, string? ModificadoPor, DateTime? ModificadoEn);

public record ListadoSctrSsomaDto(IReadOnlyList<PolizaSctrDto> Polizas, int Total, IReadOnlyList<string> Proveedores);

/// <summary>Técnico de la póliza. Vigente = false: fue desvinculado (queda como histórico).</summary>
public record TecnicoSctrDto(long IdVinculo, long IdTecnico, string Nombre, string? NumeroDocumento, string? Area, string? Cargo,
                             string? EstadoUsuario, bool Vigente, DateTime? VinculadoEn, string? VinculadoPor,
                             DateTime? DesvinculadoEn, string? DesvinculadoPor);

public record FichaSctrSsomaDto(PolizaSctrDto Poliza, string? AnuladoPor, IReadOnlyList<TecnicoSctrDto> Tecnicos);

public record SctrGuardadaDto(long IdSctr, long? IdRequisitoSctr, int NTecnicos, int Vinculados, int Desvinculados, string Estado);

public record SctrAnuladaDto(long IdSctr, long? IdRequisitoSctr, int TecnicosAfectados);

/// <summary>Evento: alta · edicion · documento · tecnico_vinculado · tecnico_desvinculado · anulacion.</summary>
public record HistorialSctrDto(long IdHistorial, string Evento, long? IdTecnico, string? Detalle, long IdUsuario, string? Usuario, DateTime RegistradoEn);

/// <summary>Cuerpo de POST {id}/anular.</summary>
public class AnularSctrSsomaDto
{
    public string? Motivo { get; set; }
}
