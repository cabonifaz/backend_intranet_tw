namespace TW.Intranet.Aplicacion.Dtos;

// ── HU-90 parte 2 — Tiempo real (SignalR, hub /hubs/notificaciones) ──────────────────────────────────────────────

/// <summary>Nombres de los eventos (contrato con el front: connection.on("notificacion.creada", e => …)).</summary>
public static class EventosTiempoReal
{
    public const string NotificacionCreada      = "notificacion.creada";
    public const string NotificacionActualizada = "notificacion.actualizada";
    public const string OcRegistrada            = "oc.registrada";
    public const string OcAnulada               = "oc.anulada";
    public const string VbAsignado              = "vb.asignado";
    public const string VbResuelto              = "vb.resuelto";
    public const string OsEmitida               = "os.emitida";
    public const string OsEstadoCambiado        = "os.estado_cambiado";
    public const string PrecotizacionRecibida   = "precotizacion.recibida";

    // M10 SSOMA (refactor 01/12/2026) — nombres pedidos por el front (§7 del pedido de Jazir)
    public const string SsomaOsCambioEstado       = "ssoma.os_cambio_estado";
    public const string SsomaRequisitoActualizado = "ssoma.requisito_actualizado";
    public const string SsomaMatrizModificada     = "ssoma.matriz_modificada";
    public const string SsomaDocVencido           = "ssoma.doc_vencido";
    public const string SsomaEnvioCliente         = "ssoma.envio_cliente";
    public const string SsomaRespuestaCliente     = "ssoma.respuesta_cliente";

    // #4348 (10/12/2026) Mód 12 Revisión Técnica → permiso_rt_bandeja + informe_{idInforme} (+ os_{idOs})
    public const string InformeRecibido           = "informe.recibido";
    public const string InformeRevisado           = "informe.revisado";
    public const string ComplementarioCreado      = "complementario.creado";
    public const string ComplementarioGuardado    = "complementario.guardado";
    public const string ComplementarioDescartado  = "complementario.descartado";

    // #4348 (10/12/2026) Mód 8 Programación Operativa → permiso_prog_bandeja + programacion_{idProgramacion} (+ os_{idOs})
    public const string ProgramacionCreada        = "programacion.creada";
    public const string ProgramacionActualizada   = "programacion.actualizada";
    public const string ProgramacionReprogramada  = "programacion.reprogramada";
    public const string ViaticoAprobado           = "viatico.aprobado";
    public const string ViaticoRechazado          = "viatico.rechazado";

    // #4348 (11/12/2026) Mód 4 Requerimientos → permiso_rq_ver + rq_{idRq}
    public const string RqCreado                  = "rq.creado";
    public const string RqActualizado             = "rq.actualizado";
    public const string RqCerrado                 = "rq.cerrado";

    // #4348 (11/12/2026) Mód 7 Expedientes Digitales → permiso_expediente_bandeja + expediente_{idExpediente}
    public const string ExpedienteDocumentoAgregado  = "expediente.documento_agregado";
    public const string ExpedienteDocumentoEliminado = "expediente.documento_eliminado";

    // M17 Emisión de Certificados (16/12/2026, ampliado 21/12/2026) → om_{idOm} (detalle) + permiso_emision_certificados (bandeja)
    public const string CertificadoSubido            = "certificado.subido";
    public const string CertificadoReemplazado       = "certificado.reemplazado";
    public const string CertificadoEnviado           = "certificado.enviado";
    public const string EquipoFinalizado             = "equipo.finalizado";
    public const string OmAvance                     = "om.avance";

    // M18 Evaluaciones de Servicio Técnico (28/12/2026) → permiso_evaluacion_bandeja (+ evaluacion_{idEvaluacion})
    public const string EvaluacionCreada             = "evaluacion.creada";
    public const string EvaluacionReprogramada       = "evaluacion.reprogramada";
    public const string EvaluacionAnulada            = "evaluacion.anulada";
}

/// <summary>
/// Grupos de SignalR. Al conectarse, cada usuario entra a user_{id}, rol_{rol} y permiso_{accion} por cada acción de
/// <see cref="AccionesConGrupo"/> que tenga permitida. Los grupos de entidad (oc_{id}, os_{id}, propuesta_{id}) los pide el
/// front con SuscribirEntidad y el hub valida el permiso de ver ese módulo.
/// </summary>
public static class GruposTiempoReal
{
    /// <summary>Acciones (tabla_maestra 88) que dan un grupo permiso_{accion}: las bandejas que se refrescan con eventos de dominio.</summary>
    public static readonly IReadOnlyList<string> AccionesConGrupo =
        ["oc_bandeja", "propuesta_vb_bandeja", "os_bandeja", "os_bandeja_operaciones", "precot_ver", "ssoma_os_ver", "ssoma_catalogo_ver",
         "rt_bandeja", "prog_bandeja", "rq_ver", "expediente_bandeja", "emision_certificados", "evaluacion_bandeja"];

    /// <summary>Entidades a las que el front se puede suscribir y las acciones que permiten verlas (basta una).</summary>
    public static readonly IReadOnlyDictionary<string, string[]> EntidadesSuscribibles = new Dictionary<string, string[]>
    {
        ["oc"]        = ["oc_bandeja"],
        ["os"]        = ["os_bandeja", "os_bandeja_operaciones", "ssoma_os_ver"],
        ["propuesta"] = ["propuesta_ver", "propuesta_vb_bandeja"],
        ["informe"]      = ["rt_bandeja"],
        ["programacion"] = ["prog_bandeja"],
        ["rq"]           = ["rq_ver"],
        ["expediente"]   = ["expediente_bandeja"],
        ["om"]           = ["emision_certificados"],   // M17: detalle de la OM en Emisión de Certificados
        ["evaluacion"]   = ["evaluacion_bandeja", "evaluacion_gestionar"],   // M18: detalle de la evaluación
    };

    public static string Usuario(long idUsuario)            => $"user_{idUsuario}";
    public static string Rol(string rol)                    => $"rol_{Normalizar(rol)}";
    public static string Permiso(string accion)             => $"permiso_{accion}";
    public static string Entidad(string tipo, long id)      => $"{tipo}_{id}";

    /// <summary>"Jefe Comercial" → "jefe_comercial" (solo a-z, 0-9 y _).</summary>
    public static string Normalizar(string texto)
    {
        var limpio = new string(texto.Trim().ToLowerInvariant().Select(c => char.IsAsciiLetterOrDigit(c) ? c : '_').ToArray());
        return limpio.Length > 40 ? limpio[..40] : limpio;
    }
}

/// <summary>Sobre común de todos los eventos: { evento, fecha (hora de Lima), datos }.</summary>
public record EventoTiempoRealDto(string Evento, DateTime Fecha, object Datos);

/// <summary>notificacion.creada → user_{destinatario}. Misma fila que la bandeja + contador absoluto del badge.</summary>
public record NotificacionCreadaEventoDto(FilaNotificacionDto Notificacion, int NoLeidas);

/// <summary>notificacion.actualizada → user_{id}: sincroniza otras pestañas. estado: leida | archivada. Todas = "marcar todas".</summary>
public record NotificacionActualizadaEventoDto(List<long> Ids, bool Todas, string Estado, int NoLeidas);

/// <summary>oc.registrada / oc.anulada → permiso_oc_bandeja + oc_{idOc} + propuesta_{id} de cada propuesta vinculada.</summary>
public record OcEventoDto(long IdOc, string NumeroOc, string Estado, List<long> IdsPropuesta, bool Autogenerada);

/// <summary>vb.asignado / vb.resuelto → permiso_propuesta_vb_bandeja + propuesta_{idPropuesta}. accion: aprobar | corregir (solo en vb.resuelto).</summary>
public record VbEventoDto(long IdPropuesta, string? Numero, string Estado, string? EstadoVb, string? Accion);

/// <summary>os.emitida / os.estado_cambiado → permiso_os_bandeja + permiso_os_bandeja_operaciones + os_{idOs}.</summary>
public record OsEventoDto(long IdOs, string Numero, string? Tipo, string Estado, bool Reemitida);

/// <summary>precotizacion.recibida → permiso_precot_ver.</summary>
public record PrecotizacionEventoDto(long IdPrecotizacion, string Numero, string Estado, long IdInforme);

// ── M10 SSOMA → permiso_ssoma_os_ver + permiso_os_bandeja_operaciones + os_{idOs} ──

/// <summary>ssoma.os_cambio_estado: transición del estado SSOMA (automática o manual). Alerta = enviada al cliente y dejó de cumplir.</summary>
public record SsomaOsCambioEstadoEventoDto(long IdOs, string? Numero, string? EstadoAnterior, string? EstadoNuevo, string Causa, bool Alerta);

/// <summary>ssoma.requisito_actualizado: se subió o reemplazó un documento de proyecto de la OS.</summary>
public record SsomaRequisitoActualizadoEventoDto(long IdOs);

/// <summary>ssoma.matriz_modificada: se guardó una celda (o se copió la matriz). OsAfectadas: las que cambiaron de estado.</summary>
public record SsomaMatrizModificadaEventoDto(long IdCliente, long? IdTipoServicio, List<long> OsAfectadas);

/// <summary>ssoma.doc_vencido (job diario). Tipo: tecnico · tw · homologacion. OsAfectadas: las que cambiaron de estado ese día.</summary>
public record SsomaDocVencidoEventoDto(long IdDoc, string Tipo, List<long> OsAfectadas);

/// <summary>ssoma.envio_cliente: se envió la documentación al cliente.</summary>
public record SsomaEnvioClienteEventoDto(long IdOs, long IdEnvio);

/// <summary>ssoma.respuesta_cliente. Tipo: aceptacion · observacion · cancelacion.</summary>
public record SsomaRespuestaClienteEventoDto(long IdOs, string Tipo);

// ── #4348 Mód 12 Revisión Técnica ──

/// <summary>informe.recibido: el informe llegó a la bandeja (generado desde la app o registrado desde la intranet). Estado: pendiente_revision.</summary>
public record InformeRecibidoEventoDto(long IdInforme, long IdOs, string? NumeroInforme, string Estado);

/// <summary>informe.revisado. Resultado: sin_complementario · con_complementario.</summary>
public record InformeRevisadoEventoDto(long IdInforme, long? IdOs, string Resultado);

/// <summary>complementario.creado / guardado / descartado. IdInforme = el informe original.</summary>
public record ComplementarioEventoDto(long? IdInforme, long IdInformeComplementario);

// ── #4348 Mód 8 Programación Operativa ──

/// <summary>programacion.creada. IdOs siempre viene.</summary>
public record ProgramacionCreadaEventoDto(long IdProgramacion, long IdOs, string Estado);

/// <summary>
/// programacion.actualizada. Cambio: viaticos · respuesta_cliente · solicitud_reprogramacion · solicitud_rechazada · cancelada.
/// IdOs puede venir null (no todos los SP lo devuelven): el front refresca por IdProgramacion.
/// </summary>
public record ProgramacionActualizadaEventoDto(long IdProgramacion, long? IdOs, string Cambio, string? Estado);

/// <summary>programacion.reprogramada: reprogramación directa del Jefe o solicitud aprobada. Motivo: comentario o id del motivo.</summary>
public record ProgramacionReprogramadaEventoDto(long IdProgramacion, long? IdOs, string? Motivo, string? Estado);

/// <summary>viatico.aprobado / viatico.rechazado: el Jefe de Operaciones revisó un gasto rendido.</summary>
public record ViaticoEventoDto(long IdProgramacion, long? IdOs, long IdGasto, decimal? Monto, string? Motivo);

// ── #4348 Mód 4 Requerimientos ──

/// <summary>
/// rq.creado / rq.actualizado / rq.cerrado. Estado: nuevo · en_proceso · con_propuesta · anulado (null si la operación no lo
/// cambia: el front refresca por IdRq). Cambio (solo en actualizado): datos · adjuntos · propuesta. IdCliente solo en creado.
/// </summary>
public record RqEventoDto(long IdRq, long? IdCliente, string? Estado, string? Cambio);

// ── #4348 Mód 7 Expedientes Digitales ──

/// <summary>
/// expediente.documento_agregado / expediente.documento_eliminado. Origen: requerimiento (adjunto del RQ) · orden_compra (PDF de
/// la OC). IdDocumento y Clave (la del repositorio de documentos, p. ej. "doc-12") vienen cuando se conocen; si no, el front
/// recarga la lista de documentos del expediente.
/// </summary>
public record ExpedienteDocumentoEventoDto(long IdExpediente, long? IdDocumento, string? Clave, string Origen, long IdEntidad);

/// <summary>Expediente al que pertenece una entidad (SP_ObtenerExpedientesEntidad).</summary>
public record ExpedienteEntidadDto(long IdExpediente, long? IdRequerimiento);

/// <summary>Notificación nueva detectada por el worker de tiempo real (una fila por destinatario).</summary>
public record NotificacionNuevaDto(long IdUsuarioDestino, FilaNotificacionDto Fila, int NoLeidas);

/// <summary>UltimoId = MAX(id_notificacion) en el momento de la consulta.</summary>
public record NotificacionesNuevasDto(long UltimoId, List<NotificacionNuevaDto> Nuevas);
