using MySqlConnector;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>M10 SSOMA (refactor 01/12/2026). Cada SP valida el permiso con FN_PermisoAccion.</summary>
public class SsomaRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), ISsomaRepositorio
{
    // ══════════════════════ HU-46 Catálogo de requisitos ══════════════════════

    public Task<RespuestaDto<IReadOnlyList<RequisitoSsomaDto>>> ListarRequisitosAsync(FiltrosRequisitosSsomaDto f, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<RequisitoSsomaDto>>("SP_ListarRequisitosSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_tipo",       Valor(f.Tipo));
                p.AddWithValue("p_area",       Valor(f.Area));
                p.AddWithValue("p_estado",     Valor(f.Estado));
                p.AddWithValue("p_busqueda",   Valor(f.Busqueda));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<RequisitoSsomaDto>();
                while (await r.ReadAsync(ct)) lista.Add(LeerRequisito(r));
                return new RespuestaDto<IReadOnlyList<RequisitoSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<RequisitoSsomaDto>> GuardarRequisitoAsync(long idRequisito, string? nombre, string? tipo, string? area, bool? tieneVigencia,
                                                                       int? vigenciaMeses, string? descripcion, string? estado, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RequisitoSsomaDto>("SP_GuardarRequisitoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",     idUsuario);
                p.AddWithValue("p_id_requisito",   idRequisito);
                p.AddWithValue("p_nombre",         Valor(nombre));
                p.AddWithValue("p_tipo",           Valor(tipo));
                p.AddWithValue("p_area",           Valor(area));
                p.AddWithValue("p_tiene_vigencia", tieneVigencia is null ? DBNull.Value : Bit(tieneVigencia.Value));
                p.AddWithValue("p_vigencia_meses", Valor(vigenciaMeses));
                // null = no cambia; "" = borrar (no pasa por Valor, que convertiría "" en NULL)
                p.AddWithValue("p_descripcion",    descripcion is null ? DBNull.Value : descripcion);
                p.AddWithValue("p_estado",         Valor(estado));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RequisitoSsomaDto>(2, mensaje, LeerRequisito(r))
                    : new RespuestaDto<RequisitoSsomaDto>(3, "No se pudo leer el requisito guardado.");
            }, ct);

    public Task<RespuestaDto<RequisitoSsomaEliminadoDto>> EliminarRequisitoAsync(long idRequisito, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RequisitoSsomaEliminadoDto>("SP_EliminarRequisitoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_requisito", idRequisito);
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<RequisitoSsomaEliminadoDto>(2, mensaje, new RequisitoSsomaEliminadoDto(idRequisito))), ct);

    public Task<RespuestaDto<IReadOnlyList<HistorialRequisitoSsomaDto>>> ObtenerHistorialRequisitoAsync(long idRequisito, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<HistorialRequisitoSsomaDto>>("SP_ObtenerHistorialRequisitoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_requisito", idRequisito);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<HistorialRequisitoSsomaDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new HistorialRequisitoSsomaDto(
                        EnteroLargo(r, "id_historial"), Texto(r, "campo") ?? "", Texto(r, "valor_anterior"), Texto(r, "valor_nuevo"),
                        EnteroLargo(r, "id_usuario"), Texto(r, "usuario"), FechaHora(r, "fecha") ?? DateTime.MinValue));
                return new RespuestaDto<IReadOnlyList<HistorialRequisitoSsomaDto>>(2, mensaje, lista);
            }, ct);

    // ══════════════════════ HU-47 Matriz Cliente × Servicio ══════════════════════

    public Task<RespuestaDto<MatrizSsomaDto>> ObtenerMatrizAsync(string? busqueda, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<MatrizSsomaDto>("SP_ObtenerMatrizSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_busqueda",   Valor(busqueda));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var tipos = new List<TipoServicioMatrizDto>();
                while (await r.ReadAsync(ct)) tipos.Add(new TipoServicioMatrizDto(EnteroLargo(r, "id_tipo_servicio"), Texto(r, "nombre") ?? ""));

                await r.NextResultAsync(ct);
                var clientes = new List<(long Id, string Razon, string? Comercial, string? Ruc, int NConf)>();
                while (await r.ReadAsync(ct))
                    clientes.Add((EnteroLargo(r, "id_cliente"), Texto(r, "razon_social") ?? "", Texto(r, "nombre_comercial"), Texto(r, "ruc"),
                                  Entero(r, "n_celdas_configuradas")));

                await r.NextResultAsync(ct);
                var celdas = new Dictionary<long, List<CeldaMatrizResumenDto>>();
                while (await r.ReadAsync(ct))
                {
                    var idCliente = EnteroLargo(r, "id_cliente");
                    if (!celdas.TryGetValue(idCliente, out var lista)) celdas[idCliente] = lista = [];
                    lista.Add(new CeldaMatrizResumenDto(EnteroLargo(r, "id_celda"), EnteroLargo(r, "id_tipo_servicio"), Booleano(r, "configurada"),
                        Entero(r, "n_requisitos"), Entero(r, "n_personal"), Entero(r, "n_proyecto"), Entero(r, "n_empresa"), FechaHora(r, "modificado_en")));
                }

                var filas = clientes.Select(c => new ClienteMatrizDto(c.Id, c.Razon, c.Comercial, c.Ruc, c.NConf,
                                                                      celdas.TryGetValue(c.Id, out var l) ? l : [])).ToList();
                return new RespuestaDto<MatrizSsomaDto>(2, mensaje, new MatrizSsomaDto(tipos, filas));
            }, ct);

    public Task<RespuestaDto<CeldaMatrizDto>> ObtenerCeldaAsync(long idCliente, long idTipoServicio, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<CeldaMatrizDto>("SP_ObtenerCeldaMatrizSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",       idUsuario);
                p.AddWithValue("p_id_cliente",       idCliente);
                p.AddWithValue("p_id_tipo_servicio", idTipoServicio);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<CeldaMatrizDto>(3, "No se pudo leer la celda.");
                var idCelda    = EnteroLargoNulo(r, "id_celda");
                var razon      = Texto(r, "razon_social") ?? "";
                var tipo       = Texto(r, "tipo_servicio") ?? "";
                var config     = Booleano(r, "configurada");
                var modPor     = Texto(r, "modificado_por");
                var modEn      = FechaHora(r, "modificado_en");

                await r.NextResultAsync(ct);
                var reqs = new List<RequisitoCeldaDto>();
                while (await r.ReadAsync(ct))
                    reqs.Add(new RequisitoCeldaDto(EnteroLargo(r, "id_requisito"), Texto(r, "nombre") ?? "", Texto(r, "tipo") ?? "",
                        Texto(r, "area_responsable") ?? "", Booleano(r, "tiene_vigencia"), EnteroNulo(r, "vigencia_meses"),
                        Texto(r, "estado") ?? "", Booleano(r, "marcado")));

                return new RespuestaDto<CeldaMatrizDto>(2, mensaje,
                    new CeldaMatrizDto(idCelda, idCliente, razon, idTipoServicio, tipo, config, modPor, modEn, reqs));
            }, ct);

    public Task<RespuestaDto<CeldaMatrizGuardadaDto>> GuardarCeldaAsync(long idCliente, long idTipoServicio, IReadOnlyList<long> requisitos,
                                                                       long idUsuario, CancellationToken ct) =>
        EjecutarAsync<CeldaMatrizGuardadaDto>("SP_GuardarCeldaMatrizSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",       idUsuario);
                p.AddWithValue("p_id_cliente",       idCliente);
                p.AddWithValue("p_id_tipo_servicio", idTipoServicio);
                p.AddWithValue("p_requisitos",       System.Text.Json.JsonSerializer.Serialize(requisitos));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<CeldaMatrizGuardadaDto>(2, mensaje, new CeldaMatrizGuardadaDto(
                        EnteroLargo(r, "id_celda"), Entero(r, "agregados"), Entero(r, "quitados"), Entero(r, "n_os_activas"), null))
                    : new RespuestaDto<CeldaMatrizGuardadaDto>(3, "No se pudo leer la celda guardada.");
            }, ct);

    public Task<RespuestaDto<MatrizCopiadaDto>> CopiarMatrizAsync(long idClienteOrigen, long idClienteDestino, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<MatrizCopiadaDto>("SP_CopiarMatrizSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",         idUsuario);
                p.AddWithValue("p_id_cliente_origen",  idClienteOrigen);
                p.AddWithValue("p_id_cliente_destino", idClienteDestino);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<MatrizCopiadaDto>(2, mensaje, new MatrizCopiadaDto(Entero(r, "celdas_copiadas"), Entero(r, "celdas_vaciadas")))
                    : new RespuestaDto<MatrizCopiadaDto>(3, "No se pudo leer el resultado de la copia.");
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<ClienteSinMatrizDto>>> ListarClientesSinMatrizAsync(long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<ClienteSinMatrizDto>>("SP_ListarClientesSinMatrizSsoma",
            p => p.AddWithValue("p_id_usuario", idUsuario),
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<ClienteSinMatrizDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new ClienteSinMatrizDto(EnteroLargo(r, "id_cliente"), Texto(r, "razon_social") ?? "", Texto(r, "nombre_comercial"),
                                                      Texto(r, "ruc"), Entero(r, "n_os_activas")));
                return new RespuestaDto<IReadOnlyList<ClienteSinMatrizDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<HistorialCeldaMatrizDto>>> ObtenerHistorialCeldaAsync(long idCelda, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<HistorialCeldaMatrizDto>>("SP_ObtenerHistorialCeldaMatrizSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_celda",   idCelda);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<HistorialCeldaMatrizDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new HistorialCeldaMatrizDto(EnteroLargo(r, "id_historial"), Texto(r, "accion") ?? "", EnteroLargoNulo(r, "id_requisito"),
                        Texto(r, "requisito"), Texto(r, "tipo_requisito"), Texto(r, "detalle"), EnteroLargo(r, "id_usuario"), Texto(r, "usuario"),
                        FechaHora(r, "fecha") ?? DateTime.MinValue));
                return new RespuestaDto<IReadOnlyList<HistorialCeldaMatrizDto>>(2, mensaje, lista);
            }, ct);

    // ══════════════════════ HU-50 Expediente del Técnico · HU-66 Expediente TW ══════════════════════

    public Task<RespuestaDto<IReadOnlyList<TecnicoSsomaDto>>> ListarTecnicosAsync(string? estado, string? busqueda, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<TecnicoSsomaDto>>("SP_ListarTecnicosSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_estado",     Valor(estado));
                p.AddWithValue("p_busqueda",   Valor(busqueda));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<TecnicoSsomaDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new TecnicoSsomaDto(EnteroLargo(r, "id_tecnico"), Texto(r, "nombre") ?? "", Texto(r, "numero_documento"),
                        Texto(r, "correo"), Texto(r, "area"), Texto(r, "cargo"), Entero(r, "n_requeridos"), Entero(r, "n_vigentes"),
                        Entero(r, "n_por_vencer"), Entero(r, "n_vencidos"), Entero(r, "n_faltantes"), Fecha(r, "proximo_vencimiento"),
                        Texto(r, "estado_global") ?? ""));
                return new RespuestaDto<IReadOnlyList<TecnicoSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<(PerfilTecnicoSsomaDto Perfil, IReadOnlyList<DocExpedienteSsomaDto> Docs)>> ObtenerExpedienteTecnicoAsync(
        long idTecnico, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<(PerfilTecnicoSsomaDto, IReadOnlyList<DocExpedienteSsomaDto>)>("SP_ObtenerExpedienteTecnicoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_tecnico", idTecnico);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct))
                    return new RespuestaDto<(PerfilTecnicoSsomaDto, IReadOnlyList<DocExpedienteSsomaDto>)>(3, "No se pudo leer el técnico.");
                var perfil = new PerfilTecnicoSsomaDto(EnteroLargo(r, "id_tecnico"), Texto(r, "nombre") ?? "", Texto(r, "numero_documento"),
                    Texto(r, "correo"), Texto(r, "area"), Texto(r, "cargo"), Texto(r, "estado"));

                await r.NextResultAsync(ct);
                var docs = new List<DocExpedienteSsomaDto>();
                while (await r.ReadAsync(ct)) docs.Add(LeerDocExpediente(r, tw: false));
                return new RespuestaDto<(PerfilTecnicoSsomaDto, IReadOnlyList<DocExpedienteSsomaDto>)>(2, mensaje, (perfil, docs));
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<ClienteHabilitadoTecnicoDto>>> ListarClientesHabilitadosTecnicoAsync(long idTecnico, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<ClienteHabilitadoTecnicoDto>>("SP_ListarClientesHabilitadosTecnicoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_tecnico", idTecnico);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<ClienteHabilitadoTecnicoDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new ClienteHabilitadoTecnicoDto(EnteroLargo(r, "id_cliente"), Texto(r, "razon_social") ?? "",
                        EnteroLargo(r, "id_tipo_servicio"), Texto(r, "tipo_servicio"), Entero(r, "n_requisitos_personal")));
                return new RespuestaDto<IReadOnlyList<ClienteHabilitadoTecnicoDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<DocExpedienteSsomaDto>>> ListarDocsTwAsync(long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<DocExpedienteSsomaDto>>("SP_ListarDocsTwSsoma",
            p => p.AddWithValue("p_id_usuario", idUsuario),
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<DocExpedienteSsomaDto>();
                while (await r.ReadAsync(ct)) lista.Add(LeerDocExpediente(r, tw: true));
                return new RespuestaDto<IReadOnlyList<DocExpedienteSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<ImpactoDocTwDto>> ObtenerImpactoDocTwAsync(long idDoc, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<ImpactoDocTwDto>("SP_ObtenerImpactoDocTwSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_doc",     idDoc);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                int nClientes = 0, nCeldas = 0, nOs = 0;
                if (await r.ReadAsync(ct)) { nClientes = Entero(r, "n_clientes"); nCeldas = Entero(r, "n_celdas"); nOs = Entero(r, "n_os_activas"); }

                await r.NextResultAsync(ct);
                var detalle = new List<ImpactoCeldaDocTwDto>();
                while (await r.ReadAsync(ct))
                    detalle.Add(new ImpactoCeldaDocTwDto(EnteroLargo(r, "id_cliente"), Texto(r, "razon_social") ?? "",
                        EnteroLargo(r, "id_tipo_servicio"), Texto(r, "tipo_servicio"), Entero(r, "n_os_activas")));
                return new RespuestaDto<ImpactoDocTwDto>(2, mensaje, new ImpactoDocTwDto(nClientes, nCeldas, nOs, detalle));
            }, ct);

    public Task<RespuestaDto<DocSsomaGuardadoDto>> GuardarDocExpedienteAsync(string origen, long? idTecnico, long idRequisito, string? ruta, string? nombreArchivo,
                                                                            string? tipoContenido, long tamanoBytes, DateOnly? fechaEmision, DateOnly? fechaVencimiento,
                                                                            string? motivo, bool soloValidar, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<DocSsomaGuardadoDto>("SP_GuardarDocExpedienteSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",     idUsuario);
                p.AddWithValue("p_origen",         origen);
                p.AddWithValue("p_id_tecnico",     Valor(idTecnico));
                p.AddWithValue("p_id_requisito",   idRequisito);
                p.AddWithValue("p_ruta",           Valor(ruta));
                p.AddWithValue("p_nombre_archivo", Valor(nombreArchivo));
                p.AddWithValue("p_tipo_contenido", Valor(tipoContenido));
                p.AddWithValue("p_tamano_bytes",   tamanoBytes);
                p.AddWithValue("p_fecha_emision",  fechaEmision is null ? DBNull.Value : fechaEmision.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_fecha_venc",     fechaVencimiento is null ? DBNull.Value : fechaVencimiento.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_motivo",         Valor(motivo));
                p.AddWithValue("p_solo_validar",   Bit(soloValidar));
            },
            async (r, mensaje) =>
            {
                if (soloValidar) return new RespuestaDto<DocSsomaGuardadoDto>(2, mensaje);
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<DocSsomaGuardadoDto>(2, mensaje, new DocSsomaGuardadoDto(EnteroLargo(r, "id_doc"), Entero(r, "version"),
                        EnteroLargo(r, "id_version"), Fecha(r, "fecha_vencimiento"), Texto(r, "estado") ?? ""))
                    : new RespuestaDto<DocSsomaGuardadoDto>(3, "No se pudo leer el documento guardado.");
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>> ObtenerHistorialDocExpedienteAsync(string origen, long? idTecnico, long idDoc, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<VersionDocSsomaDto>>("SP_ObtenerHistorialDocExpedienteSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_origen",     origen);
                p.AddWithValue("p_id_tecnico", Valor(idTecnico));
                p.AddWithValue("p_id_doc",     idDoc);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<VersionDocSsomaDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new VersionDocSsomaDto(EnteroLargo(r, "id_version"), Entero(r, "version"), Texto(r, "nombre_archivo") ?? "",
                        Texto(r, "tipo_contenido"), EnteroLargo(r, "tamano_bytes"), Fecha(r, "fecha_emision"), Fecha(r, "fecha_vencimiento"),
                        Texto(r, "motivo"), EnteroLargo(r, "id_usuario"), Texto(r, "usuario"), FechaHora(r, "subido_en") ?? DateTime.MinValue));
                return new RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<EventoExpedienteTecnicoDto>>> ListarHistorialTecnicoAsync(long idTecnico, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<EventoExpedienteTecnicoDto>>("SP_ListarHistorialTecnicoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_tecnico", idTecnico);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<EventoExpedienteTecnicoDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new EventoExpedienteTecnicoDto(EnteroLargo(r, "id_evento"), Texto(r, "tipo") ?? "",
                        FechaHora(r, "fecha") ?? DateTime.MinValue, Texto(r, "usuario"), Texto(r, "descripcion") ?? "",
                        EnteroLargoNulo(r, "id_requisito"), EnteroLargoNulo(r, "id_doc")));
                return new RespuestaDto<IReadOnlyList<EventoExpedienteTecnicoDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<RutaDocSsomaDto>> ObtenerArchivoDocExpedienteAsync(string origen, long? idTecnico, long idDoc, long? idVersion, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RutaDocSsomaDto>("SP_ObtenerArchivoDocExpedienteSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_origen",     origen);
                p.AddWithValue("p_id_tecnico", Valor(idTecnico));
                p.AddWithValue("p_id_doc",     idDoc);
                p.AddWithValue("p_id_version", Valor(idVersion));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RutaDocSsomaDto>(2, mensaje, new RutaDocSsomaDto(Texto(r, "ruta_archivo") ?? "", Texto(r, "nombre_archivo") ?? "archivo",
                        Texto(r, "tipo_contenido") ?? "application/octet-stream"))
                    : new RespuestaDto<RutaDocSsomaDto>(1, "Documento no encontrado.");
            }, ct);

    // ══════════════════════ HU-67 Homologaciones ══════════════════════

    public Task<RespuestaDto<IReadOnlyList<HomologacionSsomaDto>>> ListarHomologacionesAsync(string? estado, long? idCliente, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<HomologacionSsomaDto>>("SP_ListarHomologacionesSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_estado",     Valor(estado));
                p.AddWithValue("p_id_cliente", Valor(idCliente));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<HomologacionSsomaDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new HomologacionSsomaDto(EnteroLargo(r, "id_homologacion"), EnteroLargo(r, "id_cliente"), Texto(r, "razon_social") ?? "",
                        EnteroLargo(r, "id_tipo_servicio"), Texto(r, "tipo_servicio"), Entero(r, "version"), Texto(r, "nombre_archivo") ?? "",
                        Texto(r, "tipo_contenido"), EnteroLargo(r, "tamano_bytes"), Fecha(r, "fecha_emision"), Fecha(r, "fecha_vencimiento"),
                        Texto(r, "nota"), Texto(r, "estado") ?? "", Entero(r, "dias_para_vencer"), Entero(r, "n_os_activas"),
                        Texto(r, "actualizado_por"), FechaHora(r, "actualizado_en")));
                return new RespuestaDto<IReadOnlyList<HomologacionSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<HomologacionGuardadaDto>> GuardarHomologacionAsync(long idHomologacion, long idCliente, long idTipoServicio, string? ruta,
                                                                               string? nombreArchivo, string? tipoContenido, long tamanoBytes,
                                                                               DateOnly? fechaEmision, DateOnly? fechaVencimiento, string? nota,
                                                                               bool soloValidar, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<HomologacionGuardadaDto>("SP_GuardarHomologacionSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",       idUsuario);
                p.AddWithValue("p_id_homologacion",  idHomologacion);
                p.AddWithValue("p_id_cliente",       idCliente);
                p.AddWithValue("p_id_tipo_servicio", idTipoServicio);
                p.AddWithValue("p_ruta",             Valor(ruta));
                p.AddWithValue("p_nombre_archivo",   Valor(nombreArchivo));
                p.AddWithValue("p_tipo_contenido",   Valor(tipoContenido));
                p.AddWithValue("p_tamano_bytes",     tamanoBytes);
                p.AddWithValue("p_fecha_emision",    fechaEmision is null ? DBNull.Value : fechaEmision.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_fecha_venc",       fechaVencimiento is null ? DBNull.Value : fechaVencimiento.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_nota",             Valor(nota));
                p.AddWithValue("p_solo_validar",     Bit(soloValidar));
            },
            async (r, mensaje) =>
            {
                if (soloValidar) return new RespuestaDto<HomologacionGuardadaDto>(2, mensaje);
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<HomologacionGuardadaDto>(2, mensaje, new HomologacionGuardadaDto(EnteroLargo(r, "id_homologacion"),
                        Entero(r, "version"), EnteroLargo(r, "id_version"), EnteroLargo(r, "id_cliente"), EnteroLargo(r, "id_tipo_servicio"),
                        Texto(r, "estado") ?? ""))
                    : new RespuestaDto<HomologacionGuardadaDto>(3, "No se pudo leer la homologación guardada.");
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>> ObtenerHistorialHomologacionAsync(long idHomologacion, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<VersionDocSsomaDto>>("SP_ObtenerHistorialHomologacionSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",      idUsuario);
                p.AddWithValue("p_id_homologacion", idHomologacion);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<VersionDocSsomaDto>();
                while (await r.ReadAsync(ct)) lista.Add(LeerVersion(r));
                return new RespuestaDto<IReadOnlyList<VersionDocSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<RutaDocSsomaDto>> ObtenerArchivoHomologacionAsync(long idHomologacion, long? idVersion, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RutaDocSsomaDto>("SP_ObtenerArchivoHomologacionSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",      idUsuario);
                p.AddWithValue("p_id_homologacion", idHomologacion);
                p.AddWithValue("p_id_version",      Valor(idVersion));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RutaDocSsomaDto>(2, mensaje, new RutaDocSsomaDto(Texto(r, "ruta_archivo") ?? "", Texto(r, "nombre_archivo") ?? "archivo",
                        Texto(r, "tipo_contenido") ?? "application/octet-stream"))
                    : new RespuestaDto<RutaDocSsomaDto>(1, "Homologación no encontrada.");
            }, ct);

    /// <summary>Columna opcional (SPs que la agregaron después, p. ej. la pre-asignación del flujo 14/12/2026).</summary>
    private static bool Tiene(MySqlDataReader r, string col)
    {
        for (var i = 0; i < r.FieldCount; i++)
            if (string.Equals(r.GetName(i), col, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    private static string? TextoSi(MySqlDataReader r, string col) => Tiene(r, col) ? Texto(r, col) : null;

    /// <summary>docs_enviados del envío (#4488) sin la ruta interna del almacenamiento.</summary>
    private static IReadOnlyList<DocEnviadoSsomaDto>? DocsEnviados(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != System.Text.Json.JsonValueKind.Array) return null;
            static string? S(System.Text.Json.JsonElement e, string p) =>
                e.TryGetProperty(p, out var v) && v.ValueKind == System.Text.Json.JsonValueKind.String ? v.GetString() : null;
            static long N(System.Text.Json.JsonElement e, string p) =>
                e.TryGetProperty(p, out var v) && v.ValueKind == System.Text.Json.JsonValueKind.Number && v.TryGetInt64(out var n) ? n : 0;
            return doc.RootElement.EnumerateArray()
                .Where(e => e.ValueKind == System.Text.Json.JsonValueKind.Object)
                .Select(e => new DocEnviadoSsomaDto(S(e, "tipo") ?? "proyecto", N(e, "id"), S(e, "requisito"), S(e, "tecnico"), S(e, "nombre"), N(e, "tamano")))
                .ToList();
        }
        catch (System.Text.Json.JsonException) { return null; }
    }

    // ══════════════════════ Motor de validación ══════════════════════

    public Task<RespuestaDto<CambioEstadoSsomaDto>> IniciarValidacionOsAsync(long idOs, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<CambioEstadoSsomaDto>("SP_IniciarSsomaOs",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<CambioEstadoSsomaDto>(2, mensaje, new CambioEstadoSsomaDto(EnteroLargo(r, "id_os"), null, null,
                        Texto(r, "estado_anterior"), Texto(r, "estado_nuevo"), Booleano(r, "alerta")))
                    : new RespuestaDto<CambioEstadoSsomaDto>(2, mensaje);
            }, ct);

    public Task<RespuestaDto<DevolucionOperacionesSsomaDto>> DevolverOperacionesAsync(long idOs, string motivo, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<DevolucionOperacionesSsomaDto>("SP_DevolverPreasignacionSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
                p.AddWithValue("p_motivo",     motivo);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<DevolucionOperacionesSsomaDto>(2, mensaje,
                        new DevolucionOperacionesSsomaDto(EnteroLargo(r, "id_os"), Texto(r, "numero"), Texto(r, "motivo")))
                    : new RespuestaDto<DevolucionOperacionesSsomaDto>(2, mensaje);
            }, ct);

    public Task<RespuestaDto<RevalidacionSsomaDto>> RevalidarAsync(string alcance, long? id, long? id2, string causa, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RevalidacionSsomaDto>("SP_RevalidarSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_alcance",    alcance);
                p.AddWithValue("p_id",         Valor(id));
                p.AddWithValue("p_id2",        Valor(id2));
                p.AddWithValue("p_causa",      causa);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var cambios = new List<CambioEstadoSsomaDto>();
                while (await r.ReadAsync(ct))
                    cambios.Add(new CambioEstadoSsomaDto(EnteroLargo(r, "id_os"), Texto(r, "numero"), Texto(r, "tipo"),
                        Texto(r, "estado_anterior"), Texto(r, "estado_nuevo"), Booleano(r, "alerta")));
                await r.NextResultAsync(ct);
                int n = 0, nc = 0, na = 0;
                if (await r.ReadAsync(ct)) { n = Entero(r, "n_evaluadas"); nc = Entero(r, "n_cambios"); na = Entero(r, "n_alertas"); }
                return new RespuestaDto<RevalidacionSsomaDto>(2, mensaje, new RevalidacionSsomaDto(n, nc, na, cambios));
            }, ct);

    public Task<RespuestaDto<ValidacionSsomaOsDto>> ObtenerValidacionOsAsync(long idOs, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<ValidacionSsomaOsDto>("SP_ObtenerValidacionSsomaOs",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<ValidacionSsomaOsDto>(2, mensaje, new ValidacionSsomaOsDto(
                        EnteroLargo(r, "id_os"), Texto(r, "numero"), Texto(r, "tipo"), EnteroLargo(r, "id_cliente"), EnteroLargoNulo(r, "id_tipo_servicio"),
                        Booleano(r, "tiene_validacion"), Texto(r, "estado_ssoma"), Booleano(r, "sin_matriz"), Booleano(r, "personal_ok"),
                        Booleano(r, "proyecto_ok"), Booleano(r, "empresa_ok"), Entero(r, "n_tecnicos_habilitados"), EnteroLargoNulo(r, "id_homologacion"),
                        Fecha(r, "homologacion_vence"), EnteroLargoNulo(r, "id_usuario_asignado"), Texto(r, "usuario_asignado"),
                        FechaHora(r, "validado_en"), FechaHora(r, "estado_desde")))
                    : new RespuestaDto<ValidacionSsomaOsDto>(1, "Orden no encontrada.");
            }, ct);

    // ══════════════════════ HU-48 Bandeja · HU-49 Ficha ══════════════════════

    public Task<RespuestaDto<BandejaSsomaDto>> ListarBandejaAsync(FiltrosBandejaSsomaDto f, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<BandejaSsomaDto>("SP_ListarBandejaSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",       idUsuario);
                p.AddWithValue("p_estado",           Valor(f.Estado));
                p.AddWithValue("p_id_cliente",       Valor(f.IdCliente));
                p.AddWithValue("p_id_tipo_servicio", Valor(f.IdTipoServicio));
                p.AddWithValue("p_solo_mias",        Bit(f.SoloMias));
                p.AddWithValue("p_alerta",           Valor(f.Alerta));
                p.AddWithValue("p_busqueda",         Valor(f.Busqueda));
                p.AddWithValue("p_pagina",           f.Pagina);
                p.AddWithValue("p_tamano",           f.Tamano);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var k = new KpisBandejaSsomaDto(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
                if (await r.ReadAsync(ct))
                    k = new KpisBandejaSsomaDto(Entero(r, "total"), Entero(r, "pendiente_ssoma"), Entero(r, "habilitada_ssoma"),
                        Entero(r, "habilitada_con_excepcion"), Entero(r, "enviada_cliente"), Entero(r, "aceptada_cliente"),
                        Entero(r, "sin_matriz"), Entero(r, "sin_tipo_servicio"), Entero(r, "sin_asignar"), Entero(r, "mias"),
                        Entero(r, "habilitadas_hoy"));

                var total = await LeerTotalAsync(r, ct);

                await r.NextResultAsync(ct);
                var filas = new List<FilaBandejaSsomaDto>();
                while (await r.ReadAsync(ct))
                    filas.Add(new FilaBandejaSsomaDto(EnteroLargo(r, "id_os"), Texto(r, "numero"), Texto(r, "tipo"), Texto(r, "estado_os"),
                        FechaHora(r, "fecha_emision"), Fecha(r, "fecha_programada_desde"), Fecha(r, "fecha_programada_hasta"),
                        EnteroLargo(r, "id_cliente"), Texto(r, "razon_social"), EnteroLargoNulo(r, "id_tipo_servicio"), Texto(r, "tipo_servicio"),
                        Texto(r, "estado_ssoma") ?? "", Booleano(r, "sin_matriz"), Booleano(r, "personal_ok"), Booleano(r, "proyecto_ok"),
                        Booleano(r, "empresa_ok"), Entero(r, "n_tecnicos_habilitados"), Booleano(r, "con_homologacion"),
                        EnteroLargoNulo(r, "id_usuario_asignado"), Texto(r, "usuario_asignado"), FechaHora(r, "estado_desde"),
                        Entero(r, "dias_en_estado"), Entero(r, "requisitos_faltantes"),
                        Tiene(r, "fecha_tentativa") ? Fecha(r, "fecha_tentativa") : null,
                        Tiene(r, "tecnicos_tentativos") ? Texto(r, "tecnicos_tentativos") : null));
                return new RespuestaDto<BandejaSsomaDto>(2, mensaje, new BandejaSsomaDto(k, total, f.Pagina, f.Tamano, filas));
            }, ct);

    public Task<RespuestaDto<FichaSsomaOsDto>> ObtenerFichaOsAsync(long idOs, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<FichaSsomaOsDto>("SP_ObtenerFichaSsomaOs",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<FichaSsomaOsDto>(1, "Orden no encontrada.");
                var cab = new CabeceraFichaSsomaDto(EnteroLargo(r, "id_os"), Texto(r, "numero"), Texto(r, "tipo"), Texto(r, "estado_os"),
                    FechaHora(r, "fecha_emision"), Fecha(r, "fecha_programada_desde"), Fecha(r, "fecha_programada_hasta"),
                    EnteroLargo(r, "id_cliente"), Texto(r, "razon_social"), Texto(r, "ruc"), EnteroLargoNulo(r, "id_sede"), Texto(r, "sede"),
                    EnteroLargoNulo(r, "id_tipo_servicio"), Texto(r, "tipo_servicio"), Booleano(r, "tiene_validacion"), Texto(r, "estado_ssoma"),
                    Booleano(r, "sin_matriz"), Booleano(r, "personal_ok"), Booleano(r, "proyecto_ok"), Booleano(r, "empresa_ok"),
                    Entero(r, "n_tecnicos_habilitados"), EnteroLargoNulo(r, "id_homologacion"), Fecha(r, "homologacion_vence"),
                    Texto(r, "homologacion_archivo"), EnteroLargoNulo(r, "id_usuario_asignado"), Texto(r, "usuario_asignado"),
                    FechaHora(r, "validado_en"), FechaHora(r, "estado_desde"),
                    Tiene(r, "id_preasignacion") ? EnteroLargoNulo(r, "id_preasignacion") : null,
                    Tiene(r, "fecha_tentativa") ? Fecha(r, "fecha_tentativa") : null,
                    TextoSi(r, "hora_inicio_tentativa"), TextoSi(r, "hora_fin_tentativa"),
                    TextoSi(r, "observaciones_preasignacion"), TextoSi(r, "preasignado_por"));

                await r.NextResultAsync(ct);
                var reqs = new List<RequisitoFichaSsomaDto>();
                while (await r.ReadAsync(ct))
                    reqs.Add(new RequisitoFichaSsomaDto(EnteroLargo(r, "id_requisito"), Texto(r, "nombre") ?? "", Texto(r, "tipo") ?? "",
                        Texto(r, "area_responsable"), Booleano(r, "tiene_vigencia"), Booleano(r, "cumple"), Texto(r, "estado") ?? "",
                        EnteroNulo(r, "n_tecnicos"), EnteroLargoNulo(r, "id_doc"), Texto(r, "nombre_archivo"), Fecha(r, "fecha_vencimiento"),
                        FechaHora(r, "subido_en"), Texto(r, "comentario_observacion"), Fecha(r, "fecha_observacion")));

                await r.NextResultAsync(ct);
                var tecnicos = new List<TecnicoHabilitadoSsomaDto>();
                while (await r.ReadAsync(ct))
                    tecnicos.Add(new TecnicoHabilitadoSsomaDto(EnteroLargo(r, "id_tecnico"), Texto(r, "nombre") ?? "", Texto(r, "cargo"), Texto(r, "area"),
                        TextoSi(r, "rol"), Tiene(r, "tentativo") && Booleano(r, "tentativo"), !Tiene(r, "cumple") || Booleano(r, "cumple"),
                        TextoSi(r, "motivo")));
                var tentativos = tecnicos.Where(t => t.Tentativo)
                    .Select(t => new TecnicoTentativoSsomaDto(t.IdTecnico, t.Nombre, t.Cargo, t.Rol, t.Cumple, t.Cumple ? null : t.Motivo))
                    .ToList();

                await r.NextResultAsync(ct);
                var historial = new List<EventoSsomaDto>();
                while (await r.ReadAsync(ct))
                    historial.Add(new EventoSsomaDto(EnteroLargo(r, "id_evento"), Texto(r, "tipo") ?? "", EnteroLargoNulo(r, "id_usuario"),
                        Texto(r, "usuario"), FechaHora(r, "registrado_en") ?? DateTime.MinValue, Texto(r, "payload")));

                ExcepcionSsomaDto? excepcion = null;
                if (await r.NextResultAsync(ct) && await r.ReadAsync(ct))
                    excepcion = new ExcepcionSsomaDto(EnteroLargo(r, "id_excepcion"), Texto(r, "motivo") ?? "", Texto(r, "sustento") ?? "",
                        Texto(r, "requisitos_incumplidos"), FechaHora(r, "registrado_en") ?? DateTime.MinValue, Texto(r, "autorizado_por"));

                EnvioActivoSsomaDto? envio = null;
                if (await r.NextResultAsync(ct) && await r.ReadAsync(ct))
                    envio = new EnvioActivoSsomaDto(EnteroLargo(r, "id_envio"), FechaHora(r, "fecha_envio") ?? DateTime.MinValue,
                        Arreglo(Texto(r, "destinatarios")), Arreglo(Texto(r, "docs_adjuntos")), Texto(r, "estado_previo"), Texto(r, "enviado_por"));

                return new RespuestaDto<FichaSsomaOsDto>(2, mensaje, new FichaSsomaOsDto(cab, reqs, tecnicos, historial, excepcion, envio, tentativos));
            }, ct);

    public Task<RespuestaDto<DocProyectoGuardadoDto>> GuardarDocProyectoAsync(long idOs, long idRequisito, string? ruta, string? nombreArchivo, string? tipoContenido,
                                                                             long tamanoBytes, DateOnly? fechaEmision, DateOnly? fechaVencimiento, bool soloValidar,
                                                                             long idUsuario, CancellationToken ct) =>
        EjecutarAsync<DocProyectoGuardadoDto>("SP_GuardarDocProyectoSsomaOs",
            p =>
            {
                p.AddWithValue("p_id_usuario",     idUsuario);
                p.AddWithValue("p_id_os",          idOs);
                p.AddWithValue("p_id_requisito",   idRequisito);
                p.AddWithValue("p_ruta",           Valor(ruta));
                p.AddWithValue("p_nombre_archivo", Valor(nombreArchivo));
                p.AddWithValue("p_tipo_contenido", Valor(tipoContenido));
                p.AddWithValue("p_tamano_bytes",   tamanoBytes);
                p.AddWithValue("p_fecha_emision",  fechaEmision is null ? DBNull.Value : fechaEmision.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_fecha_venc",     fechaVencimiento is null ? DBNull.Value : fechaVencimiento.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_solo_validar",   Bit(soloValidar));
            },
            async (r, mensaje) =>
            {
                if (soloValidar) return new RespuestaDto<DocProyectoGuardadoDto>(2, mensaje);
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<DocProyectoGuardadoDto>(2, mensaje, new DocProyectoGuardadoDto(EnteroLargo(r, "id_doc_proyecto"), Booleano(r, "reemplazo")))
                    : new RespuestaDto<DocProyectoGuardadoDto>(3, "No se pudo leer el documento guardado.");
            }, ct);

    public Task<RespuestaDto<RutaDocSsomaDto>> ObtenerArchivoDocProyectoAsync(long idOs, long idDocProyecto, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RutaDocSsomaDto>("SP_ObtenerArchivoDocProyectoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",      idUsuario);
                p.AddWithValue("p_id_os",           idOs);
                p.AddWithValue("p_id_doc_proyecto", idDocProyecto);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RutaDocSsomaDto>(2, mensaje, new RutaDocSsomaDto(Texto(r, "ruta_archivo") ?? "", Texto(r, "nombre_archivo") ?? "archivo",
                        Texto(r, "tipo_contenido") ?? "application/octet-stream"))
                    : new RespuestaDto<RutaDocSsomaDto>(1, "Documento no encontrado.");
            }, ct);

    public Task<RespuestaDto<UsuarioAsignadoSsomaDto>> AsignarUsuarioOsAsync(long idOs, long? idAsignado, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<UsuarioAsignadoSsomaDto>("SP_AsignarUsuarioSsomaOs",
            p =>
            {
                p.AddWithValue("p_id_usuario",  idUsuario);
                p.AddWithValue("p_id_os",       idOs);
                p.AddWithValue("p_id_asignado", Valor(idAsignado));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<UsuarioAsignadoSsomaDto>(2, mensaje, new UsuarioAsignadoSsomaDto(EnteroLargoNulo(r, "id_usuario_asignado"), Texto(r, "usuario_asignado")))
                    : new RespuestaDto<UsuarioAsignadoSsomaDto>(2, mensaje);
            }, ct);

    public Task<RespuestaDto<TipoServicioAsignadoSsomaDto>> AsignarTipoServicioOsAsync(long idOs, long idTipoServicio, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<TipoServicioAsignadoSsomaDto>("SP_AsignarTipoServicioSsomaOs",
            p =>
            {
                p.AddWithValue("p_id_usuario",       idUsuario);
                p.AddWithValue("p_id_os",            idOs);
                p.AddWithValue("p_id_tipo_servicio", idTipoServicio);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<TipoServicioAsignadoSsomaDto>(2, mensaje, new TipoServicioAsignadoSsomaDto(EnteroLargo(r, "id_tipo_servicio"), Texto(r, "tipo_servicio")))
                    : new RespuestaDto<TipoServicioAsignadoSsomaDto>(2, mensaje);
            }, ct);

    // ══════════════════════ HU-68 Excepción · HU-69 Contabilidad · HU-73 Envío al cliente ══════════════════════

    public Task<RespuestaDto<IReadOnlyList<MotivoExcepcionSsomaDto>>> ListarMotivosExcepcionAsync(long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<MotivoExcepcionSsomaDto>>("SP_ListarMotivosExcepcionSsoma",
            p => p.AddWithValue("p_id_usuario", idUsuario),
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<MotivoExcepcionSsomaDto>();
                while (await r.ReadAsync(ct)) lista.Add(new MotivoExcepcionSsomaDto(Texto(r, "codigo") ?? "", Texto(r, "nombre") ?? ""));
                return new RespuestaDto<IReadOnlyList<MotivoExcepcionSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<ExcepcionAutorizadaDto>> AutorizarExcepcionAsync(long idOs, string? motivo, string? sustento, string? requisitosJson,
                                                                             long idUsuario, CancellationToken ct) =>
        EjecutarAsync<ExcepcionAutorizadaDto>("SP_AutorizarExcepcionSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
                p.AddWithValue("p_motivo",     Valor(motivo));
                p.AddWithValue("p_sustento",   Valor(sustento));
                p.AddWithValue("p_requisitos", Valor(requisitosJson));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<ExcepcionAutorizadaDto>(2, mensaje, new ExcepcionAutorizadaDto(EnteroLargo(r, "id_excepcion"), Texto(r, "estado_ssoma") ?? ""))
                    : new RespuestaDto<ExcepcionAutorizadaDto>(2, mensaje);
            }, ct);

    public Task<RespuestaDto<PreparacionEnvioSsomaDto>> PrepararEnvioClienteAsync(long idOs, string docsJson, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<PreparacionEnvioSsomaDto>("SP_PrepararEnvioClienteSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
                p.AddWithValue("p_docs",       docsJson);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<PreparacionEnvioSsomaDto>(1, "Orden no encontrada.");
                string? numero = Texto(r, "numero"), tipo = Texto(r, "tipo"), razon = Texto(r, "razon_social"),
                        usuario = Texto(r, "usuario"), correo = Texto(r, "correo_usuario");
                await r.NextResultAsync(ct);
                var docs = new List<DocAdjuntoEnvioSsomaDto>();
                while (await r.ReadAsync(ct))
                    docs.Add(new DocAdjuntoEnvioSsomaDto(Texto(r, "tipo") ?? "proyecto", EnteroLargo(r, "id_doc"), Texto(r, "ruta_archivo") ?? "",
                        Texto(r, "nombre_archivo") ?? "documento", Texto(r, "tipo_contenido"), EnteroLargo(r, "tamano_bytes"), Texto(r, "requisito"),
                        Texto(r, "tecnico")));
                return new RespuestaDto<PreparacionEnvioSsomaDto>(2, mensaje, new PreparacionEnvioSsomaDto(numero, tipo, razon, usuario, correo, docs));
            }, ct);

    public Task<RespuestaDto<EnvioClienteRegistradoDto>> RegistrarEnvioClienteAsync(long idOs, string destinatariosJson, string docsJson, string? mensajeCorreo,
                                                                                   string? idMensaje, string docsEnviadosJson, string? token, long idUsuario,
                                                                                   CancellationToken ct) =>
        EjecutarAsync<EnvioClienteRegistradoDto>("SP_RegistrarEnvioClienteSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",    idUsuario);
                p.AddWithValue("p_id_os",         idOs);
                p.AddWithValue("p_destinatarios", destinatariosJson);
                p.AddWithValue("p_docs",          docsJson);
                p.AddWithValue("p_mensaje",       Valor(mensajeCorreo));
                p.AddWithValue("p_id_mensaje",    Valor(idMensaje));
                p.AddWithValue("p_docs_enviados", docsEnviadosJson);
                p.AddWithValue("p_token",         Valor(token));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<EnvioClienteRegistradoDto>(2, mensaje, new EnvioClienteRegistradoDto(EnteroLargo(r, "id_envio"), Texto(r, "estado_ssoma") ?? "",
                        null, Tiene(r, "enlace_vence_en") ? FechaHora(r, "enlace_vence_en") : null))
                    : new RespuestaDto<EnvioClienteRegistradoDto>(2, mensaje);
            }, ct);

    public Task<RespuestaDto<DescargaEnvioSsomaDto>> ObtenerDescargaEnvioAsync(string token, CancellationToken ct) =>
        EjecutarAsync<DescargaEnvioSsomaDto>("SP_ObtenerDescargaEnvioSsoma",
            p => p.AddWithValue("p_token", token),
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<DescargaEnvioSsomaDto>(1, "Este enlace ya no está disponible.");
                string? numero = Texto(r, "numero"), razon = Texto(r, "razon_social");
                await r.NextResultAsync(ct);
                var archivos = new List<ArchivoEnvioSsomaDto>();
                while (await r.ReadAsync(ct))
                    archivos.Add(new ArchivoEnvioSsomaDto(Texto(r, "tipo") ?? "proyecto", Texto(r, "requisito"), Texto(r, "tecnico"),
                        Texto(r, "nombre") ?? "documento", Texto(r, "ruta") ?? ""));
                return new RespuestaDto<DescargaEnvioSsomaDto>(2, mensaje, new DescargaEnvioSsomaDto(numero, razon, archivos));
            }, ct);

    public Task<RespuestaDto<RegeneracionEnlaceSsomaDto>> RegenerarEnlaceEnvioAsync(long idOs, long idEnvio, string token, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RegeneracionEnlaceSsomaDto>("SP_RegenerarEnlaceEnvioSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
                p.AddWithValue("p_id_envio",   idEnvio);
                p.AddWithValue("p_token",      token);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RegeneracionEnlaceSsomaDto>(2, mensaje, new RegeneracionEnlaceSsomaDto(EnteroLargo(r, "id_envio"),
                        Texto(r, "destinatarios"), Texto(r, "numero"), Texto(r, "tipo"), Texto(r, "razon_social"), Texto(r, "usuario"),
                        Texto(r, "correo_usuario"), FechaHora(r, "enlace_vence_en"), Entero(r, "n_documentos")))
                    : new RespuestaDto<RegeneracionEnlaceSsomaDto>(3, "El procedimiento no devolvió el envío.");
            }, ct);

    public Task<RespuestaDto<RespuestaClienteSsomaRegistradaDto>> RegistrarRespuestaClienteAsync(long idOs, string accion, DateOnly? fecha, string? texto, string? docsJson,
                                                                                           long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RespuestaClienteSsomaRegistradaDto>("SP_RegistrarRespuestaClienteSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
                p.AddWithValue("p_accion",     accion);
                p.AddWithValue("p_fecha",      fecha is null ? DBNull.Value : fecha.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_texto",      Valor(texto));
                p.AddWithValue("p_docs",       Valor(docsJson));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RespuestaClienteSsomaRegistradaDto>(2, mensaje, new RespuestaClienteSsomaRegistradaDto(EnteroLargo(r, "id_envio"),
                        Texto(r, "estado_anterior") ?? "", Texto(r, "estado_ssoma") ?? ""))
                    : new RespuestaDto<RespuestaClienteSsomaRegistradaDto>(2, mensaje);
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<EnvioClienteSsomaDto>>> ListarEnviosClienteAsync(long idOs, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<EnvioClienteSsomaDto>>("SP_ListarEnviosClienteSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<EnvioClienteSsomaDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new EnvioClienteSsomaDto(EnteroLargo(r, "id_envio"), FechaHora(r, "fecha_envio") ?? DateTime.MinValue,
                        Arreglo(Texto(r, "destinatarios")), Arreglo(Texto(r, "docs_adjuntos")), Texto(r, "mensaje"), Texto(r, "estado_previo"),
                        Texto(r, "estado_respuesta") ?? "", Fecha(r, "fecha_respuesta"), Texto(r, "nota_respuesta"), Texto(r, "motivo_cancelacion"),
                        FechaHora(r, "respondido_en"), Texto(r, "enviado_por"), Texto(r, "respondido_por"), Texto(r, "docs_observados"),
                        Texto(r, "comentario_observacion"),
                        TextoSi(r, "modo_envio") ?? "adjuntos", null,
                        Tiene(r, "enlace_vence_en") ? FechaHora(r, "enlace_vence_en") : null,
                        Tiene(r, "enlace_vencido") && Booleano(r, "enlace_vencido"),
                        Tiene(r, "enlace_regenerado_en") ? FechaHora(r, "enlace_regenerado_en") : null,
                        Tiene(r, "descargas") ? Entero(r, "descargas") : 0,
                        Tiene(r, "ultima_descarga_en") ? FechaHora(r, "ultima_descarga_en") : null,
                        DocsEnviados(TextoSi(r, "docs_enviados")),
                        TextoSi(r, "token_enlace")));
                return new RespuestaDto<IReadOnlyList<EnvioClienteSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<PreparacionSolicitudContabilidadDto>> PrepararSolicitudContabilidadAsync(long idSolicitud, string? tecnicosJson, long idRequisito,
                                                                                                     long? idOs, string? nota, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<PreparacionSolicitudContabilidadDto>("SP_PrepararSolicitudContabilidadSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_solicitud", idSolicitud);
                p.AddWithValue("p_tecnicos",     Valor(tecnicosJson));
                p.AddWithValue("p_id_requisito", idRequisito);
                p.AddWithValue("p_id_os",        Valor(idOs));
                p.AddWithValue("p_nota",         Valor(nota));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<PreparacionSolicitudContabilidadDto>(1, "Requisito no encontrado.");
                string correo = Texto(r, "correo_destino") ?? "";
                string? requisito = Texto(r, "requisito"), numeroOs = Texto(r, "numero_os"), notaR = Texto(r, "nota"),
                        usuario = Texto(r, "usuario"), correoUsuario = Texto(r, "correo_usuario");
                long idReq = EnteroLargo(r, "id_requisito");
                long? idOsR = EnteroLargoNulo(r, "id_os");
                await r.NextResultAsync(ct);
                var tecnicos = new List<(long, string, string?)>();
                while (await r.ReadAsync(ct)) tecnicos.Add((EnteroLargo(r, "id_tecnico"), Texto(r, "nombre") ?? "", Texto(r, "numero_documento")));
                return new RespuestaDto<PreparacionSolicitudContabilidadDto>(2, mensaje,
                    new PreparacionSolicitudContabilidadDto(correo, requisito, idReq, numeroOs, idOsR, notaR, usuario, correoUsuario, tecnicos));
            }, ct);

    public Task<RespuestaDto<SolicitudContabilidadRegistradaDto>> RegistrarSolicitudContabilidadAsync(long idSolicitud, string? tecnicosJson, long idRequisito,
                                                                                                     long? idOs, string? nota, string correoDestino, string? idMensaje,
                                                                                                     long idUsuario, CancellationToken ct) =>
        EjecutarAsync<SolicitudContabilidadRegistradaDto>("SP_RegistrarSolicitudContabilidadSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",     idUsuario);
                p.AddWithValue("p_id_solicitud",   idSolicitud);
                p.AddWithValue("p_tecnicos",       Valor(tecnicosJson));
                p.AddWithValue("p_id_requisito",   idRequisito);
                p.AddWithValue("p_id_os",          Valor(idOs));
                p.AddWithValue("p_nota",           Valor(nota));
                p.AddWithValue("p_correo_destino", correoDestino);
                p.AddWithValue("p_id_mensaje",     Valor(idMensaje));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<SolicitudContabilidadRegistradaDto>(2, mensaje, new SolicitudContabilidadRegistradaDto(EnteroLargo(r, "id_solicitud"), Entero(r, "n_envios")))
                    : new RespuestaDto<SolicitudContabilidadRegistradaDto>(2, mensaje);
            }, ct);

    // ══════════════════════ HU-70 Vencimientos · HU-71 Línea de tiempo ══════════════════════

    public Task<RespuestaDto<VencimientosSsomaDto>> ListarVencimientosAsync(string? origen, string? criticidad, string? busqueda, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<VencimientosSsomaDto>("SP_ListarVencimientosSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_origen",     Valor(origen));
                p.AddWithValue("p_criticidad", Valor(criticidad));
                p.AddWithValue("p_busqueda",   Valor(busqueda));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var resumen = new ResumenVencimientosSsomaDto(0, 0, 0, 0, 0, 30);
                if (await r.ReadAsync(ct))
                    resumen = new ResumenVencimientosSsomaDto(Entero(r, "total"), Entero(r, "vencidos"), Entero(r, "vencen_hoy"),
                        Entero(r, "esta_semana"), Entero(r, "proximos_dias"), Entero(r, "umbral_dias"));
                await r.NextResultAsync(ct);
                var filas = new List<VencimientoSsomaDto>();
                while (await r.ReadAsync(ct))
                    filas.Add(new VencimientoSsomaDto(Texto(r, "origen") ?? "", EnteroLargo(r, "id_doc"), EnteroLargoNulo(r, "id_requisito"),
                        Texto(r, "documento") ?? "", EnteroLargoNulo(r, "id_titular"), Texto(r, "titular") ?? "", Fecha(r, "fecha_vencimiento"),
                        Entero(r, "dias"), Texto(r, "criticidad") ?? "", Entero(r, "impacto_os")));
                return new RespuestaDto<VencimientosSsomaDto>(2, mensaje, new VencimientosSsomaDto(resumen, filas));
            }, ct);

    public Task<RespuestaDto<TimelineSsomaDto>> ListarTimelineAsync(long idOs, string? tipo, int pagina, int tamano, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<TimelineSsomaDto>("SP_ListarTimelineSsomaOs",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
                p.AddWithValue("p_tipo",       Valor(tipo));
                p.AddWithValue("p_pagina",     pagina);
                p.AddWithValue("p_tamano",     tamano);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var cab = new CabeceraTimelineSsomaDto(null, null, null, null);
                if (await r.ReadAsync(ct))
                    cab = new CabeceraTimelineSsomaDto(Texto(r, "numero"), Texto(r, "tipo"), Texto(r, "razon_social"), Texto(r, "estado_ssoma"));
                var total = await LeerTotalAsync(r, ct);
                await r.NextResultAsync(ct);
                var eventos = new List<EventoSsomaDto>();
                while (await r.ReadAsync(ct))
                    eventos.Add(new EventoSsomaDto(EnteroLargo(r, "id_evento"), Texto(r, "tipo") ?? "", EnteroLargoNulo(r, "id_usuario"),
                        Texto(r, "usuario"), FechaHora(r, "registrado_en") ?? DateTime.MinValue, Texto(r, "payload")));
                return new RespuestaDto<TimelineSsomaDto>(2, mensaje, new TimelineSsomaDto(cab, total, pagina, tamano, eventos));
            }, ct);

    // ══════════════════════ Job diario de vencimientos ══════════════════════

    public Task<RespuestaDto<JobVencimientosSsomaDto>> ProcesarVencimientosAsync(bool forzar, CancellationToken ct) =>
        EjecutarAsync<JobVencimientosSsomaDto>("SP_ProcesarVencimientosSsoma",
            p => p.AddWithValue("p_forzar", Bit(forzar)),
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                bool ya = true; int npv = 0, nv = 0, nn = 0;
                if (await r.ReadAsync(ct)) { ya = Booleano(r, "ya_ejecutado"); npv = Entero(r, "n_por_vencer"); nv = Entero(r, "n_vencidos"); nn = Entero(r, "n_notificaciones"); }
                var vencidos = new List<(string, long)>();
                if (await r.NextResultAsync(ct))
                    while (await r.ReadAsync(ct))
                        if (!EsNulo(r, "id_doc")) vencidos.Add((Texto(r, "origen") ?? "", EnteroLargo(r, "id_doc")));
                return new RespuestaDto<JobVencimientosSsomaDto>(2, mensaje, new JobVencimientosSsomaDto(ya, npv, nv, nn, vencidos));
            }, ct);

    // ══════════════════════ #4512 fase C · Recordatorio de vencimiento al cliente ══════════════════════

    public Task<RespuestaDto<IReadOnlyList<EnvioPorVencerClienteSsomaDto>>> PrepararRecordatoriosVencimientoClienteAsync(CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<EnvioPorVencerClienteSsomaDto>>("SP_PrepararRecordatoriosVencimientoSsoma",
            _ => { },
            async (r, mensaje) =>
            {
                var cabeceras = new List<EnvioPorVencerClienteSsomaDto>();
                if (await r.NextResultAsync(ct))
                    while (await r.ReadAsync(ct))
                        cabeceras.Add(new EnvioPorVencerClienteSsomaDto(EnteroLargo(r, "id_envio"), EnteroLargo(r, "id_os"), EnteroLargo(r, "id_usuario"), Texto(r, "numero"),
                            Texto(r, "tipo_orden"), Texto(r, "razon_social"), Texto(r, "destinatarios"), Texto(r, "token_enlace"),
                            Booleano(r, "enlace_vigente"), FechaHora(r, "enlace_vence_en"), Texto(r, "usuario"), Texto(r, "correo_usuario"),
                            Entero(r, "dias_parametro"), []));
                var docs = new List<DocPorVencerClienteSsomaDto>();
                if (await r.NextResultAsync(ct))
                    while (await r.ReadAsync(ct))
                    {
                        if (EsNulo(r, "fecha_vencimiento")) continue;
                        docs.Add(new DocPorVencerClienteSsomaDto(EnteroLargo(r, "id_recordatorio"), EnteroLargo(r, "id_envio"), Texto(r, "tipo_doc") ?? "",
                            Texto(r, "requisito"), Texto(r, "tecnico"), DateOnly.FromDateTime(Convert.ToDateTime(r["fecha_vencimiento"])), Entero(r, "dias")));
                    }
                IReadOnlyList<EnvioPorVencerClienteSsomaDto> envios = cabeceras
                    .Select(c => c with { Documentos = docs.Where(d => d.IdEnvio == c.IdEnvio).ToList() })
                    .Where(c => c.Documentos.Count > 0).ToList();
                return new RespuestaDto<IReadOnlyList<EnvioPorVencerClienteSsomaDto>>(2, mensaje, envios);
            }, ct);

    public Task<RespuestaDto<int>> RegistrarRecordatorioVencimientoClienteAsync(long idEnvio, string idsJson, bool enviado, string? idMensaje, string? error,
                                                                              CancellationToken ct) =>
        EjecutarAsync<int>("SP_RegistrarRecordatorioVencimientoSsoma",
            p =>
            {
                p.AddWithValue("p_id_envio",   idEnvio);
                p.AddWithValue("p_ids",        idsJson);
                p.AddWithValue("p_enviado",    Bit(enviado));
                p.AddWithValue("p_id_mensaje", Valor(idMensaje));
                p.AddWithValue("p_error",      Valor(error is { Length: > 500 } ? error[..500] : error));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return new RespuestaDto<int>(2, mensaje, await r.ReadAsync(ct) ? Entero(r, "n_actualizados") : 0);
            }, ct);

    private static VersionDocSsomaDto LeerVersion(MySqlDataReader r) => new(
        EnteroLargo(r, "id_version"), Entero(r, "version"), Texto(r, "nombre_archivo") ?? "", Texto(r, "tipo_contenido"),
        EnteroLargo(r, "tamano_bytes"), Fecha(r, "fecha_emision"), Fecha(r, "fecha_vencimiento"), Texto(r, "motivo"),
        EnteroLargo(r, "id_usuario"), Texto(r, "usuario"), FechaHora(r, "subido_en") ?? DateTime.MinValue);

    private static DocExpedienteSsomaDto LeerDocExpediente(MySqlDataReader r, bool tw) => new(
        EnteroLargo(r, "id_requisito"), Texto(r, "requisito") ?? "", tw ? null : Texto(r, "area_responsable"),
        Booleano(r, "tiene_vigencia"), EnteroNulo(r, "vigencia_meses"), Texto(r, "estado_requisito") ?? "",
        EnteroLargoNulo(r, "id_doc"), EnteroNulo(r, "version"), Texto(r, "nombre_archivo"), Texto(r, "tipo_contenido"),
        EsNulo(r, "tamano_bytes") ? null : EnteroLargo(r, "tamano_bytes"), Fecha(r, "fecha_emision"), Fecha(r, "fecha_vencimiento"),
        Texto(r, "estado") ?? "", EnteroNulo(r, "dias_para_vencer"), tw ? Entero(r, "n_clientes") : null,
        Texto(r, "actualizado_por"), FechaHora(r, "actualizado_en"))
        { EsSctr = TieneColumna(r, "es_sctr") && Booleano(r, "es_sctr") };

    private static RequisitoSsomaDto LeerRequisito(MySqlDataReader r) => new(
        EnteroLargo(r, "id_requisito"), Texto(r, "nombre") ?? "", Texto(r, "tipo") ?? "", Texto(r, "area_responsable") ?? "",
        Booleano(r, "tiene_vigencia"), EnteroNulo(r, "vigencia_meses"), Texto(r, "descripcion"), Texto(r, "estado") ?? "",
        Entero(r, "n_celdas"), Booleano(r, "en_uso"),
        Texto(r, "creado_por"), FechaHora(r, "creado_en"), Texto(r, "modificado_por"), FechaHora(r, "modificado_en"))
        { EsSctr = TieneColumna(r, "es_sctr") && Booleano(r, "es_sctr") };

    /// <summary>Columna opcional (agregada después): un SP anterior no la trae.</summary>
    private static bool TieneColumna(MySqlDataReader r, string col)
    {
        for (var i = 0; i < r.FieldCount; i++)
            if (string.Equals(r.GetName(i), col, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    /// <summary>Columna JSON de la BD → arreglo JSON real en la respuesta (no texto). Vacío o inválido → arreglo vacío.</summary>
    private static System.Text.Json.JsonElement Arreglo(string? json)
    {
        if (!string.IsNullOrWhiteSpace(json))
        {
            try
            {
                using var d = System.Text.Json.JsonDocument.Parse(json);
                if (d.RootElement.ValueKind == System.Text.Json.JsonValueKind.Array) return d.RootElement.Clone();
            }
            catch (System.Text.Json.JsonException) { }
        }
        using var vacio = System.Text.Json.JsonDocument.Parse("[]");
        return vacio.RootElement.Clone();
    }
}
