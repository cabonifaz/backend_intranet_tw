namespace TW.Intranet.Aplicacion.Dtos;

/// <summary>App Mobile HU-33 — Un equipo de la OS / OM con su informe (si ya se generó).</summary>
public record EquipoOrdenRevisionDto(
    long? IdInforme, string? NumeroInforme, string? Equipo, string? CodigoEquipo, string? Trabajo, string? EstadoEjecucion, string? Responsable, bool Firmado);

/// <summary>App Mobile HU-33 — El certificado de un equipo de una OM (solo lectura; se sube y se envía desde la intranet).</summary>
public record CertificadoOrdenRevisionDto(
    long? IdInforme, string? CodigoEquipo, string? Equipo, string? Serie, string? Estado, string? TipoCertificado, string? NumeroCertificado, string? NombreArchivo,
    string? SubidoPor, string? EmitidoEn, string? InicioCalibracion, string? FinCalibracion, string? Metrologo, string? EnviadoEn, bool Subido, bool EnCalibracion, bool ListoParaSubir);

/// <summary>App Mobile HU-33 — Todo lo trabajado en la OS / OM de un informe. Finalizada = en la app solo se ve.</summary>
public record OrdenRevisionDto(
    string NumeroOs, bool EsMetrologia, bool Finalizada, string? Cliente, string? Sede, string? Tecnico, string? FechaEjecucion, string? HoraLlegada, string? HoraFin,
    int Equipos, int Informes, int Firmados, string? ConstanciaFirmadaEn, string? ConstanciaCerradaEn, IReadOnlyList<EquipoOrdenRevisionDto> Detalle,
    IReadOnlyList<CertificadoOrdenRevisionDto> Certificados);
