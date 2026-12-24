namespace TW.Intranet.Aplicacion.Dtos;

// ── App Mobile HU-14 (Técnico) y HU-34 (Jefe de Metrología) — Correlativos de certificación ───────────────────────
// Fechas con hora de Lima y sin zona (como el resto del móvil). Los números TK-MET-##### y CC-####-AAAA los arma el back; la app solo los muestra.

// ---------- Técnico: solicitud, tickets y certificado ----------

public record TipoCertificadoDto(int IdTipo, string Nombre);

/// <summary>El correlativo que Metrología asignó al equipo y que el técnico aún no usó (modal "Correlativo y certificado").</summary>
public record CorrelativoAsignadoDto(long IdTicket, string Ticket, string Correlativo, DateTime? AsignadoEn, string? AsignadoPor);

public record CabeceraSolicitudCorrelativoDto(
    long IdOs, string NumeroOs, long IdOsEquipo, string Equipo, int Numero, string? NumeroSerie, string? CodigoCliente, string? CodigoTw, string? Clase, string? Capacidad,
    // OS (servicio técnico) u OM (metrología) según la RQ.
    string TipoOrden, string? NumeroRq,
    // Conforme / No conforme (ensayos de la HU-10); null si aún no se finalizaron.
    string? Resultado,
    bool PuedeSolicitar, string? MotivoBloqueo,
    long? TicketAbiertoId, string? TicketAbiertoNumero, string? TicketAbiertoEstado,
    // El certificado que ya forma parte del informe del equipo (etapa 5 conforme).
    string? NumeroCertificado,
    // El técnico es de Metrología: recibe la reserva diaria de correlativos.
    bool TecnicoMetrologia);

public record SolicitudCorrelativoDto(
    CabeceraSolicitudCorrelativoDto Cabecera, IReadOnlyList<TipoCertificadoDto> Tipos, CorrelativoAsignadoDto? Asignado, IReadOnlyList<string> ReservaLibre);

/// <summary>Cuerpo de "Solicitar correlativo".</summary>
public class SolicitarCorrelativoDto
{
    public int? IdTipoCertificado { get; set; }
    public string? Observacion { get; set; }
    /// <summary>El tipo escrito a mano; solo se usa cuando el tipo elegido es "Otro" (lo valida el SP).</summary>
    public string? TipoOtro { get; set; }
}

public record TicketCreadoDto(long IdTicket, string Numero, string Estado, DateTime? SolicitadoEn, int Notificados);

public record TicketCorrelativoDto(
    long IdTicket, string Numero,
    // solicitado (Pendiente) · asignado · despachado (asignado y ya usado en el certificado).
    string Estado, bool Usado,
    long IdOs, string NumeroOs, long? IdOsEquipo, string? Equipo, string? CodigoEquipo, string? NumeroSerie,
    int? IdTipo, string? TipoCertificado, string? Observacion,
    DateTime? SolicitadoEn, string? Solicitante,
    string? Correlativo, DateTime? AsignadoEn, string? AsignadoPor,
    bool PuedeUsar);

/// <summary>Cuerpo de "Guardar" del modal Correlativo y certificado.</summary>
public class GuardarCertificadoDto
{
    public string? NumeroCertificado { get; set; }
}

public record CertificadoGuardadoDto(string NumeroCertificado, string? Origen, string? Ticket);

public record ReservaGeneradaDto(int Generados, int Tecnicos);

// ---------- Técnico: correlativo anticipado (Servicio Programado, en ruta a la planta) ----------

/// <summary>Cabecera de "Pedir correlativo anticipado": se puede pedir con la salida marcada y la OS en ruta, en ejecución o pausada.</summary>
public record CabeceraCorrelativoAnticipadoDto(long IdOs, string NumeroOs, string Estado, bool PuedeSolicitar, string? Motivo);

/// <summary>Un objetivo de la OS en la lista de "Pedir correlativo anticipado". Seleccionable = false trae el motivo (completado, bloqueado, con certificado o ticket abierto).</summary>
public record ObjetivoCorrelativoAnticipadoDto(
    long IdOsEquipo, int Numero, string Nombre, string? Marca, string? Modelo, string? NumeroSerie, string? CodigoTw, string? CodigoCliente, string Estado,
    bool Seleccionable, string? Motivo, string? Ticket, string? TicketEstado, string? Correlativo, string? NumeroCertificado);

public record CorrelativoAnticipadoDto(
    CabeceraCorrelativoAnticipadoDto Cabecera, IReadOnlyList<TipoCertificadoDto> Tipos, IReadOnlyList<ObjetivoCorrelativoAnticipadoDto> Objetivos);

// ---------- Jefe de Metrología ----------

public record KpisCorrelativosDto(int Pendientes, int AsignadosHoy, int Reservados, string? SiguienteSugerido, int ReservaDiaria);

public record TicketJefaturaDto(
    long IdTicket, string Numero, string Estado, string? Tecnico, string NumeroOs, string? Equipo, string? CodigoEquipo, string? Capacidad,
    string? TipoCertificado, string? Observacion, string? Patron, string? Resultado, DateTime? SolicitadoEn, int Minutos,
    string? Correlativo, DateTime? AsignadoEn, string? AsignadoPor,
    // El técnico lo pidió en ruta a la planta, antes de los ensayos ("Pedir correlativo anticipado").
    bool Anticipado = false,
    // El metrólogo que figura como responsable en los PDF del cliente (por defecto el técnico solicitante; Jefatura puede cambiarlo mientras no se use el correlativo).
    long? IdResponsable = null, string? Responsable = null,
    // El responsable se escribió a mano (texto libre): no es un usuario de la lista.
    bool ResponsableLibre = false);

public record ReservaTecnicoDto(long IdUsuario, string Tecnico, int Libres, string CodigosLibres, int Usados, string UsadosTexto);

/// <summary>Metrólogo que puede figurar como responsable del correlativo.</summary>
public record ResponsableCorrelativoDto(long IdUsuario, string Nombre);

public record CorrelativosJefaturaDto(KpisCorrelativosDto Kpis, IReadOnlyList<TicketJefaturaDto> Tickets, IReadOnlyList<ReservaTecnicoDto> Reserva,
                                      IReadOnlyList<ResponsableCorrelativoDto>? Responsables = null);

/// <summary>Cuerpo de "Asignar correlativo": obligatorio, lo escribe a mano el Jefe de Metrología.</summary>
public class AsignarCorrelativoDto
{
    public string? Correlativo { get; set; }
    /// <summary>Obligatorio: el metrólogo responsable (sale en los PDF). Lo elige el jefe; la app solo le sugiere al técnico solicitante.</summary>
    public long? IdResponsable { get; set; }
    /// <summary>Alternativa a IdResponsable: un nombre escrito a mano (texto libre, hasta 100 caracteres; no es un usuario). Si vienen los dos gana la persona elegida.</summary>
    public string? Responsable { get; set; }
}

public record AsignacionCorrelativoDto(
    long IdTicket, string Numero, string Estado, string Correlativo, DateTime? AsignadoEn, string? AsignadoPor, string? Tecnico, string? SiguienteSugerido);

/// <summary>Cuerpo de "Corregir correlativo": lo que no viene no se cambia. Solo con el correlativo asignado y sin usar.</summary>
public class EditarCorrelativoDto
{
    public string? Correlativo   { get; set; }
    public long?   IdResponsable { get; set; }
    /// <summary>Responsable escrito a mano (texto libre, hasta 100 caracteres); se ignora si viene IdResponsable.</summary>
    public string? Responsable   { get; set; }
}

public record CorrelativoEditadoDto(long IdTicket, string Numero, string Estado, string Correlativo, long? IdResponsable, string? Responsable, string? Tecnico);
