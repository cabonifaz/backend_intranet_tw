using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>M10 SSOMA (refactor 01/12/2026). Un error de regla llega como IdTipoMensaje 1; si el mensaje empieza con "[409] " la API responde 409.</summary>
public interface ISsomaRepositorio
{
    // HU-46 Catálogo de requisitos
    Task<RespuestaDto<IReadOnlyList<RequisitoSsomaDto>>> ListarRequisitosAsync(FiltrosRequisitosSsomaDto filtros, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RequisitoSsomaDto>> GuardarRequisitoAsync(long idRequisito, string? nombre, string? tipo, string? area, bool? tieneVigencia,
                                                                int? vigenciaMeses, string? descripcion, string? estado, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RequisitoSsomaEliminadoDto>> EliminarRequisitoAsync(long idRequisito, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<HistorialRequisitoSsomaDto>>> ObtenerHistorialRequisitoAsync(long idRequisito, long idUsuario, CancellationToken ct);

    // HU-47 Matriz Cliente × Servicio
    Task<RespuestaDto<MatrizSsomaDto>> ObtenerMatrizAsync(string? busqueda, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<CeldaMatrizDto>> ObtenerCeldaAsync(long idCliente, long idTipoServicio, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<CeldaMatrizGuardadaDto>> GuardarCeldaAsync(long idCliente, long idTipoServicio, IReadOnlyList<long> requisitos, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<MatrizCopiadaDto>> CopiarMatrizAsync(long idClienteOrigen, long idClienteDestino, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<ClienteSinMatrizDto>>> ListarClientesSinMatrizAsync(long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<HistorialCeldaMatrizDto>>> ObtenerHistorialCeldaAsync(long idCelda, long idUsuario, CancellationToken ct);

    // HU-50 Expediente del Técnico · HU-66 Expediente TW (origen: "tecnico" | "tw")
    Task<RespuestaDto<IReadOnlyList<TecnicoSsomaDto>>> ListarTecnicosAsync(string? estado, string? busqueda, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<(PerfilTecnicoSsomaDto Perfil, IReadOnlyList<DocExpedienteSsomaDto> Docs)>> ObtenerExpedienteTecnicoAsync(long idTecnico, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<ClienteHabilitadoTecnicoDto>>> ListarClientesHabilitadosTecnicoAsync(long idTecnico, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<DocExpedienteSsomaDto>>> ListarDocsTwAsync(long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ImpactoDocTwDto>> ObtenerImpactoDocTwAsync(long idDoc, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<DocSsomaGuardadoDto>> GuardarDocExpedienteAsync(string origen, long? idTecnico, long idRequisito, string? ruta, string? nombreArchivo,
                                                                     string? tipoContenido, long tamanoBytes, DateOnly? fechaEmision, DateOnly? fechaVencimiento,
                                                                     string? motivo, bool soloValidar, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>> ObtenerHistorialDocExpedienteAsync(string origen, long? idTecnico, long idDoc, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<EventoExpedienteTecnicoDto>>> ListarHistorialTecnicoAsync(long idTecnico, long idUsuario, CancellationToken ct);
    // HU-67 Homologaciones (idHomologacion 0 = registrar; > 0 = renovar)
    Task<RespuestaDto<IReadOnlyList<HomologacionSsomaDto>>> ListarHomologacionesAsync(string? estado, long? idCliente, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<HomologacionGuardadaDto>> GuardarHomologacionAsync(long idHomologacion, long idCliente, long idTipoServicio, string? ruta, string? nombreArchivo,
                                                                        string? tipoContenido, long tamanoBytes, DateOnly? fechaEmision, DateOnly? fechaVencimiento,
                                                                        string? nota, bool soloValidar, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>> ObtenerHistorialHomologacionAsync(long idHomologacion, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RutaDocSsomaDto>> ObtenerArchivoHomologacionAsync(long idHomologacion, long? idVersion, long idUsuario, CancellationToken ct);

    // Motor de validación (alcance: os · celda · cliente · requisito · todas)
    Task<RespuestaDto<CambioEstadoSsomaDto>> IniciarValidacionOsAsync(long idOs, long idUsuario, CancellationToken ct);

    /// <summary>Flujo 14/12/2026: SSOMA devuelve la OS a Operaciones para reasignar técnicos (vuelve al paso 1).</summary>
    Task<RespuestaDto<DevolucionOperacionesSsomaDto>> DevolverOperacionesAsync(long idOs, string motivo, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RevalidacionSsomaDto>> RevalidarAsync(string alcance, long? id, long? id2, string causa, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ValidacionSsomaOsDto>> ObtenerValidacionOsAsync(long idOs, long idUsuario, CancellationToken ct);

    // HU-48 Bandeja · HU-49 Ficha
    Task<RespuestaDto<BandejaSsomaDto>> ListarBandejaAsync(FiltrosBandejaSsomaDto filtros, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<FichaSsomaOsDto>> ObtenerFichaOsAsync(long idOs, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<DocProyectoGuardadoDto>> GuardarDocProyectoAsync(long idOs, long idRequisito, string? ruta, string? nombreArchivo, string? tipoContenido,
                                                                      long tamanoBytes, DateOnly? fechaEmision, DateOnly? fechaVencimiento, bool soloValidar,
                                                                      long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RutaDocSsomaDto>> ObtenerArchivoDocProyectoAsync(long idOs, long idDocProyecto, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<UsuarioAsignadoSsomaDto>> AsignarUsuarioOsAsync(long idOs, long? idAsignado, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<TipoServicioAsignadoSsomaDto>> AsignarTipoServicioOsAsync(long idOs, long idTipoServicio, long idUsuario, CancellationToken ct);

    // HU-68 Excepción · HU-69 Solicitud a Contabilidad · HU-73 Envío al cliente (accion: aceptacion · observacion · cancelacion)
    Task<RespuestaDto<IReadOnlyList<MotivoExcepcionSsomaDto>>> ListarMotivosExcepcionAsync(long idUsuario, CancellationToken ct);
    Task<RespuestaDto<ExcepcionAutorizadaDto>> AutorizarExcepcionAsync(long idOs, string? motivo, string? sustento, string? requisitosJson, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<PreparacionEnvioSsomaDto>> PrepararEnvioClienteAsync(long idOs, string docsJson, long idUsuario, CancellationToken ct);
    /// <param name="docsJson">[idDocProyecto] del bloque proyecto · <paramref name="docsEnviadosJson"/>: lo que viaja en el link · token: null si no hubo documentos.</param>
    Task<RespuestaDto<EnvioClienteRegistradoDto>> RegistrarEnvioClienteAsync(long idOs, string destinatariosJson, string docsJson, string? mensaje, string? idMensaje,
                                                                            string docsEnviadosJson, string? token, long idUsuario, CancellationToken ct);
    // #4488 link de descarga: público por token y regeneración (no cuenta como reenvío)
    Task<RespuestaDto<DescargaEnvioSsomaDto>> ObtenerDescargaEnvioAsync(string token, CancellationToken ct);
    Task<RespuestaDto<RegeneracionEnlaceSsomaDto>> RegenerarEnlaceEnvioAsync(long idOs, long idEnvio, string token, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<RespuestaClienteSsomaRegistradaDto>> RegistrarRespuestaClienteAsync(long idOs, string accion, DateOnly? fecha, string? texto, string? docsJson,
                                                                                    long idUsuario, CancellationToken ct);
    Task<RespuestaDto<IReadOnlyList<EnvioClienteSsomaDto>>> ListarEnviosClienteAsync(long idOs, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<PreparacionSolicitudContabilidadDto>> PrepararSolicitudContabilidadAsync(long idSolicitud, string? tecnicosJson, long idRequisito, long? idOs,
                                                                                              string? nota, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<SolicitudContabilidadRegistradaDto>> RegistrarSolicitudContabilidadAsync(long idSolicitud, string? tecnicosJson, long idRequisito, long? idOs,
                                                                                              string? nota, string correoDestino, string? idMensaje,
                                                                                              long idUsuario, CancellationToken ct);

    // HU-70 Vencimientos · HU-71 Línea de tiempo (tamano 0 = todos)
    Task<RespuestaDto<VencimientosSsomaDto>> ListarVencimientosAsync(string? origen, string? criticidad, string? busqueda, long idUsuario, CancellationToken ct);
    Task<RespuestaDto<TimelineSsomaDto>> ListarTimelineAsync(long idOs, string? tipo, int pagina, int tamano, long idUsuario, CancellationToken ct);

    // Job diario de vencimientos (forzar = ignora la marca del día)
    Task<RespuestaDto<JobVencimientosSsomaDto>> ProcesarVencimientosAsync(bool forzar, CancellationToken ct);

    // #4512 fase C: recordatorio al cliente de documentos por vencer (job diario)
    Task<RespuestaDto<IReadOnlyList<EnvioPorVencerClienteSsomaDto>>> PrepararRecordatoriosVencimientoClienteAsync(CancellationToken ct);
    Task<RespuestaDto<int>> RegistrarRecordatorioVencimientoClienteAsync(long idEnvio, string idsJson, bool enviado, string? idMensaje, string? error,
                                                                       CancellationToken ct);

    Task<RespuestaDto<RutaDocSsomaDto>> ObtenerArchivoDocExpedienteAsync(string origen, long? idTecnico, long idDoc, long? idVersion, long idUsuario, CancellationToken ct);
}
