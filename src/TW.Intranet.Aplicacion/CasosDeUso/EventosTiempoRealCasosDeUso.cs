using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// HU-90 parte 2 — Eventos de dominio en tiempo real, emitidos por los casos de uso DESPUÉS de que el SP respondió éxito (2).
/// Se envían con CancellationToken.None: si el usuario cerró la pestaña después del commit, el evento igual sale para los demás.
/// No cambian el envelope: el adaptador nunca lanza excepciones.
/// </summary>
public static class EventosTiempoRealCasosDeUso
{
    public static Task OcRegistradaAsync(this INotificadorTiempoReal n, long idOc, string numeroOc, string estado,
                                         IEnumerable<long> idsPropuesta, bool autogenerada)
    {
        var ids = idsPropuesta.Where(i => i > 0).Distinct().ToList();
        return n.EnviarAGruposAsync(GruposOc(idOc, ids), EventosTiempoReal.OcRegistrada,
                                    new OcEventoDto(idOc, numeroOc, estado, ids, autogenerada), CancellationToken.None);
    }

    public static Task OcAnuladaAsync(this INotificadorTiempoReal n, AnulacionOrdenCompraDto d)
    {
        var ids = d.Propuestas.Select(p => p.IdPropuesta).Where(i => i > 0).Distinct().ToList();
        return n.EnviarAGruposAsync(GruposOc(d.IdOc, ids), EventosTiempoReal.OcAnulada,
                                    new OcEventoDto(d.IdOc, d.NumeroOc, d.Estado, ids, false), CancellationToken.None);
    }

    public static Task VbAsignadoAsync(this INotificadorTiempoReal n, VistoBuenoPropuestaDto d)
        => n.EnviarAGruposAsync(GruposVb(d.IdPropuesta), EventosTiempoReal.VbAsignado,
                                new VbEventoDto(d.IdPropuesta, d.Numero, d.Estado, "pendiente", null), CancellationToken.None);

    public static Task VbResueltoAsync(this INotificadorTiempoReal n, ResultadoResolverVistoBuenoDto d, string accion)
        => n.EnviarAGruposAsync(GruposVb(d.IdPropuesta), EventosTiempoReal.VbResuelto,
                                new VbEventoDto(d.IdPropuesta, null, d.Estado, d.EstadoVb, accion), CancellationToken.None);

    // ── M10 SSOMA ──

    private static readonly string[] GruposSsomaBase =
        [GruposTiempoReal.Permiso("ssoma_os_ver"), GruposTiempoReal.Permiso("os_bandeja_operaciones")];

    private static IEnumerable<string> GruposSsomaOs(long idOs) => [.. GruposSsomaBase, GruposTiempoReal.Entidad("os", idOs)];

    public static Task SsomaOsCambioEstadoAsync(this INotificadorTiempoReal n, CambioEstadoSsomaDto c, string causa)
        => n.EnviarAGruposAsync(GruposSsomaOs(c.IdOs), EventosTiempoReal.SsomaOsCambioEstado,
                                new SsomaOsCambioEstadoEventoDto(c.IdOs, c.Numero, c.EstadoAnterior, c.EstadoNuevo, causa, c.Alerta), CancellationToken.None);

    public static Task SsomaRequisitoActualizadoAsync(this INotificadorTiempoReal n, long idOs)
        => n.EnviarAGruposAsync(GruposSsomaOs(idOs), EventosTiempoReal.SsomaRequisitoActualizado,
                                new SsomaRequisitoActualizadoEventoDto(idOs), CancellationToken.None);

    public static Task SsomaMatrizModificadaAsync(this INotificadorTiempoReal n, long idCliente, long? idTipoServicio, List<long> osAfectadas)
        => n.EnviarAGruposAsync([.. GruposSsomaBase, GruposTiempoReal.Permiso("ssoma_catalogo_ver")], EventosTiempoReal.SsomaMatrizModificada,
                                new SsomaMatrizModificadaEventoDto(idCliente, idTipoServicio, osAfectadas), CancellationToken.None);

    public static Task SsomaDocVencidoAsync(this INotificadorTiempoReal n, long idDoc, string tipo, List<long> osAfectadas)
        => n.EnviarAGruposAsync(GruposSsomaBase, EventosTiempoReal.SsomaDocVencido,
                                new SsomaDocVencidoEventoDto(idDoc, tipo, osAfectadas), CancellationToken.None);

    public static Task SsomaEnvioClienteAsync(this INotificadorTiempoReal n, long idOs, long idEnvio)
        => n.EnviarAGruposAsync(GruposSsomaOs(idOs), EventosTiempoReal.SsomaEnvioCliente,
                                new SsomaEnvioClienteEventoDto(idOs, idEnvio), CancellationToken.None);

    public static Task SsomaRespuestaClienteAsync(this INotificadorTiempoReal n, long idOs, string tipo)
        => n.EnviarAGruposAsync(GruposSsomaOs(idOs), EventosTiempoReal.SsomaRespuestaCliente,
                                new SsomaRespuestaClienteEventoDto(idOs, tipo), CancellationToken.None);

    public static Task OsEmitidaAsync(this INotificadorTiempoReal n, OrdenServicioGuardadaDto d, bool reemitida)
        => n.EnviarAGruposAsync(GruposOs(d.IdOs), EventosTiempoReal.OsEmitida,
                                new OsEventoDto(d.IdOs, d.Numero, d.Tipo, d.Estado, reemitida), CancellationToken.None);

    public static Task OsEstadoCambiadoAsync(this INotificadorTiempoReal n, long idOs, string numero, string? tipo, string estado)
        => n.EnviarAGruposAsync(GruposOs(idOs), EventosTiempoReal.OsEstadoCambiado,
                                new OsEventoDto(idOs, numero, tipo, estado, false), CancellationToken.None);

    public static Task PrecotizacionRecibidaAsync(this INotificadorTiempoReal n, PrecotizacionGuardadaDto d, long idInforme)
        => n.EnviarAGruposAsync([GruposTiempoReal.Permiso("precot_ver")], EventosTiempoReal.PrecotizacionRecibida,
                                new PrecotizacionEventoDto(d.IdPrecotizacion, d.Numero, d.Estado, idInforme), CancellationToken.None);

    // ── #4348 Mód 12 Revisión Técnica ──

    public static Task InformeRecibidoAsync(this INotificadorTiempoReal n, long idInforme, long idOs, string? numeroInforme)
        => n.EnviarAGruposAsync(GruposInforme(idInforme, idOs), EventosTiempoReal.InformeRecibido,
                                new InformeRecibidoEventoDto(idInforme, idOs, numeroInforme, "pendiente_revision"), CancellationToken.None);

    public static Task InformeRevisadoAsync(this INotificadorTiempoReal n, long idInforme, long? idOs, bool conComplementario)
        => n.EnviarAGruposAsync(GruposInforme(idInforme, idOs), EventosTiempoReal.InformeRevisado,
                                new InformeRevisadoEventoDto(idInforme, idOs, conComplementario ? "con_complementario" : "sin_complementario"),
                                CancellationToken.None);

    public static Task ComplementarioAsync(this INotificadorTiempoReal n, string evento, long? idInforme, long idComplementario, long? idOs = null)
        => n.EnviarAGruposAsync(GruposInforme(idInforme, idOs), evento,
                                new ComplementarioEventoDto(idInforme, idComplementario), CancellationToken.None);

    // ── #4348 Mód 8 Programación Operativa ──

    public static Task ProgramacionCreadaAsync(this INotificadorTiempoReal n, long idProgramacion, long idOs, string estado)
        => n.EnviarAGruposAsync(GruposProgramacion(idProgramacion, idOs), EventosTiempoReal.ProgramacionCreada,
                                new ProgramacionCreadaEventoDto(idProgramacion, idOs, estado), CancellationToken.None);

    public static Task ProgramacionActualizadaAsync(this INotificadorTiempoReal n, long idProgramacion, long? idOs, string cambio, string? estado)
        => n.EnviarAGruposAsync(GruposProgramacion(idProgramacion, idOs), EventosTiempoReal.ProgramacionActualizada,
                                new ProgramacionActualizadaEventoDto(idProgramacion, idOs, cambio, estado), CancellationToken.None);

    public static Task ProgramacionReprogramadaAsync(this INotificadorTiempoReal n, long idProgramacion, long? idOs, string? motivo, string? estado)
        => n.EnviarAGruposAsync(GruposProgramacion(idProgramacion, idOs), EventosTiempoReal.ProgramacionReprogramada,
                                new ProgramacionReprogramadaEventoDto(idProgramacion, idOs, motivo, estado), CancellationToken.None);

    public static Task ViaticoRevisadoAsync(this INotificadorTiempoReal n, bool aprobado, long idProgramacion, long? idOs, long idGasto,
                                            decimal? monto, string? motivo)
        => n.EnviarAGruposAsync(GruposProgramacion(idProgramacion, idOs), aprobado ? EventosTiempoReal.ViaticoAprobado : EventosTiempoReal.ViaticoRechazado,
                                new ViaticoEventoDto(idProgramacion, idOs, idGasto, monto, aprobado ? null : motivo), CancellationToken.None);

    // ── #4348 Mód 4 Requerimientos ──

    public static Task RqCreadoAsync(this INotificadorTiempoReal n, long idRq, long idCliente)
        => n.EnviarAGruposAsync(GruposRq(idRq), EventosTiempoReal.RqCreado,
                                new RqEventoDto(idRq, idCliente, "nuevo", null), CancellationToken.None);

    public static Task RqActualizadoAsync(this INotificadorTiempoReal n, long idRq, string cambio, string? estado = null)
        => n.EnviarAGruposAsync(GruposRq(idRq), EventosTiempoReal.RqActualizado,
                                new RqEventoDto(idRq, null, estado, cambio), CancellationToken.None);

    public static Task RqCerradoAsync(this INotificadorTiempoReal n, long idRq, string estado)
        => n.EnviarAGruposAsync(GruposRq(idRq), EventosTiempoReal.RqCerrado,
                                new RqEventoDto(idRq, null, estado, null), CancellationToken.None);

    private static List<string> GruposRq(long idRq)
        => [GruposTiempoReal.Permiso("rq_ver"), GruposTiempoReal.Entidad("rq", idRq)];

    // ── #4348 Mód 7 Expedientes Digitales ──

    public static Task ExpedienteDocumentoAsync(this INotificadorTiempoReal n, string evento, ExpedienteDocumentoEventoDto d)
        => n.EnviarAGruposAsync([GruposTiempoReal.Permiso("expediente_bandeja"), GruposTiempoReal.Entidad("expediente", d.IdExpediente)],
                                evento, d, CancellationToken.None);

    private static List<string> GruposInforme(long? idInforme, long? idOs)
    {
        var grupos = new List<string> { GruposTiempoReal.Permiso("rt_bandeja") };
        if (idInforme is > 0) grupos.Add(GruposTiempoReal.Entidad("informe", idInforme.Value));
        if (idOs is > 0) grupos.Add(GruposTiempoReal.Entidad("os", idOs.Value));
        return grupos;
    }

    private static List<string> GruposProgramacion(long idProgramacion, long? idOs)
    {
        var grupos = new List<string> { GruposTiempoReal.Permiso("prog_bandeja") };
        if (idProgramacion > 0) grupos.Add(GruposTiempoReal.Entidad("programacion", idProgramacion));
        if (idOs is > 0) grupos.Add(GruposTiempoReal.Entidad("os", idOs.Value));
        return grupos;
    }

    /// <summary>notificacion.actualizada al usuario (sincroniza sus otras pestañas: badge y lista).</summary>
    public static Task NotificacionActualizadaAsync(this INotificadorTiempoReal n, long idUsuario, IEnumerable<long> ids, bool todas,
                                                    string estado, int noLeidas)
        => n.EnviarAUsuariosAsync([idUsuario], EventosTiempoReal.NotificacionActualizada,
                                  new NotificacionActualizadaEventoDto(ids.ToList(), todas, estado, noLeidas), CancellationToken.None);

    private static List<string> GruposOc(long idOc, List<long> idsPropuesta)
    {
        var grupos = new List<string> { GruposTiempoReal.Permiso("oc_bandeja"), GruposTiempoReal.Entidad("oc", idOc) };
        grupos.AddRange(idsPropuesta.Select(id => GruposTiempoReal.Entidad("propuesta", id)));
        return grupos;
    }

    private static List<string> GruposVb(long idPropuesta)
        => [GruposTiempoReal.Permiso("propuesta_vb_bandeja"), GruposTiempoReal.Entidad("propuesta", idPropuesta)];

    private static List<string> GruposOs(long idOs)
        => [GruposTiempoReal.Permiso("os_bandeja"), GruposTiempoReal.Permiso("os_bandeja_operaciones"), GruposTiempoReal.Entidad("os", idOs)];

    // ── M17 Emisión de Certificados: detalle om_{idOm} y bandeja permiso_emision_certificados (om.avance) ──

    /// <summary>certificado.subido + equipo.finalizado (detalle de la OM) y om.avance (bandeja).</summary>
    public static async Task CertificadoSubidoAsync(this INotificadorTiempoReal n, long idOm, CertificadoSubidoDto c)
    {
        string[] detalle = [GruposTiempoReal.Entidad("om", idOm)];
        await n.EnviarAGruposAsync(detalle, EventosTiempoReal.CertificadoSubido,
                                   new CertificadoOmEventoDto(idOm, c.IdOsEquipo, c.NumeroCertificado, c.NEquipos, c.NSubidos), CancellationToken.None);
        await n.EnviarAGruposAsync(detalle, EventosTiempoReal.EquipoFinalizado,
                                   new CertificadoOmEventoDto(idOm, c.IdOsEquipo, c.NumeroCertificado), CancellationToken.None);
        await n.EnviarAGruposAsync([GruposTiempoReal.Permiso("emision_certificados")], EventosTiempoReal.OmAvance,
                                   new CertificadoOmEventoDto(idOm, c.IdOsEquipo, c.NumeroCertificado, c.NEquipos, c.NSubidos), CancellationToken.None);
    }

    /// <summary>certificado.enviado por cada certificado (detalle) y om.avance (bandeja).</summary>
    public static async Task CertificadosEnviadosAsync(this INotificadorTiempoReal n, long idOm, IEnumerable<CertificadoEnviadoDto> enviados)
    {
        foreach (var e in enviados)
            await n.EnviarAGruposAsync([GruposTiempoReal.Entidad("om", idOm)], EventosTiempoReal.CertificadoEnviado,
                                       new CertificadoOmEventoDto(idOm, e.IdOsEquipo, e.NumeroCertificado), CancellationToken.None);
        await n.EnviarAGruposAsync([GruposTiempoReal.Permiso("emision_certificados")], EventosTiempoReal.OmAvance,
                                   new CertificadoOmEventoDto(idOm, null, null), CancellationToken.None);
    }
}
