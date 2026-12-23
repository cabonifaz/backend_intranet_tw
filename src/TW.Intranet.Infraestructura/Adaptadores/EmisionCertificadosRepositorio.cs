using MySqlConnector;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>M17 Emisión de Certificados (HU-98 a HU-101). Cada SP valida el permiso con FN_PermisoAccion.</summary>
public class EmisionCertificadosRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), IEmisionCertificadosRepositorio
{
    private static decimal? Dec(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToDecimal(r[col]);
    private static int? EntNulo(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToInt32(r[col]);
    private static long? LargoNulo(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToInt64(r[col]);
    private static int Ent(MySqlDataReader r, string col) => r[col] is DBNull ? 0 : Convert.ToInt32(r[col]);
    private static bool Si(MySqlDataReader r, string col) => r[col] is not DBNull && Convert.ToInt64(r[col]) != 0;
    private static DateTime? FH(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToDateTime(r[col]);
    private static string? Tx(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToString(r[col]);

    public Task<RespuestaDto<BandejaCertificadosDto>> ListarBandejaAsync(FiltrosBandejaCertificadosDto f, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<BandejaCertificadosDto>("SP_ListarBandejaEmisionCertificados",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_q",            Valor(f.Q));
                p.AddWithValue("p_estado",       Valor(f.Estado));
                p.AddWithValue("p_id_metrologo", Valor(f.IdMetrologo));
                p.AddWithValue("p_lugar",        Valor(f.Lugar));
                p.AddWithValue("p_desde",        f.Desde is { } d ? d.ToDateTime(TimeOnly.MinValue) : DBNull.Value);
                p.AddWithValue("p_hasta",        f.Hasta is { } h ? h.ToDateTime(TimeOnly.MinValue) : DBNull.Value);
                p.AddWithValue("p_pagina",       f.Pagina);
                p.AddWithValue("p_limite",       f.Limite);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var kpis = await r.ReadAsync(ct)
                    ? new KpisBandejaCertificadosDto(Ent(r, "om_emitidas"), Ent(r, "instrumentos"), Ent(r, "en_calibracion"), Ent(r, "sin_certificado"))
                    : new KpisBandejaCertificadosDto(0, 0, 0, 0);
                await r.NextResultAsync(ct);
                var filas = new List<FilaBandejaCertificadosDto>();
                while (await r.ReadAsync(ct))
                    filas.Add(new FilaBandejaCertificadosDto(Convert.ToInt64(r["id_om"]), Tx(r, "numero_om") ?? "", Tx(r, "estado_om"), FH(r, "fecha_emision"),
                        Convert.ToInt64(r["id_cliente"]), Tx(r, "cliente"), Tx(r, "ruc"), Tx(r, "psm_rq"), Tx(r, "lugar") ?? "in_situ",
                        LargoNulo(r, "id_metrologo"), Tx(r, "metrologo"), Ent(r, "n_equipos"), Ent(r, "n_equipos_calibrados"),
                        Ent(r, "n_en_calibracion"), Ent(r, "n_certificados_subidos"), Ent(r, "n_certificados_enviados"),
                        Tx(r, "etapa") ?? "en_recepcion"));
                var total = await LeerTotalAsync(r, ct);
                var conteo = await r.NextResultAsync(ct) && await r.ReadAsync(ct)
                    ? new ConteoEstadosBandejaCertificadosDto(Ent(r, "todas"), Ent(r, "en_recepcion"), Ent(r, "en_calibracion"), Ent(r, "sin_certificado"),
                                                              Ent(r, "emitidas"))
                    : new ConteoEstadosBandejaCertificadosDto(0, 0, 0, 0, 0);
                return new RespuestaDto<BandejaCertificadosDto>(2, mensaje, new BandejaCertificadosDto(kpis, filas, total, f.Pagina, f.Limite, conteo));
            }, ct);

    public Task<RespuestaDto<ResumenOmCertificadosDto>> ObtenerResumenAsync(long idOm, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<ResumenOmCertificadosDto>("SP_ObtenerResumenOmCertificados",
            p => { p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_om", idOm); },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<ResumenOmCertificadosDto>(1, "Orden de metrología no encontrada.");
                var cab = new CabeceraOmCertificadosDto(Convert.ToInt64(r["id_om"]), Tx(r, "numero_om") ?? "", Tx(r, "estado_om"), FH(r, "fecha_emision"),
                    Convert.ToInt64(r["id_cliente"]), Tx(r, "cliente"), Tx(r, "ruc"), Tx(r, "psm_rq"), Tx(r, "lugar") ?? "in_situ", LargoNulo(r, "id_metrologo"),
                    Tx(r, "metrologo"), LargoNulo(r, "id_contacto"), Tx(r, "contacto"), Tx(r, "contacto_correo"), Tx(r, "contacto_telefono"),
                    LargoNulo(r, "id_sede"), Tx(r, "sede"));

                await r.NextResultAsync(ct);
                var kpis = await r.ReadAsync(ct)
                    ? new KpisOmCertificadosDto(Ent(r, "instrumentos"), Ent(r, "asignados"), Ent(r, "finalizados"), Ent(r, "creados"),
                                                Ent(r, "en_estado_asignado"), Ent(r, "calibrados"), Ent(r, "en_calibracion"), Ent(r, "enviados"))
                    : new KpisOmCertificadosDto(0, 0, 0, 0, 0, 0, 0, 0);

                await r.NextResultAsync(ct);
                var porTipo = new List<CertificadosPorTipoDto>();
                while (await r.ReadAsync(ct))
                    porTipo.Add(new CertificadosPorTipoDto(EntNulo(r, "id_tipo_certificado"), Tx(r, "tipo_certificado"), Ent(r, "cantidad")));

                await r.NextResultAsync(ct);
                var actividad = new List<ActividadOmCertificadosDto>();
                while (await r.ReadAsync(ct))
                    actividad.Add(new ActividadOmCertificadosDto(FH(r, "fecha"), Tx(r, "tipo") ?? "", Tx(r, "descripcion"), LargoNulo(r, "id_os_equipo"),
                        Tx(r, "usuario")));

                return new RespuestaDto<ResumenOmCertificadosDto>(2, mensaje, new ResumenOmCertificadosDto(cab, kpis, porTipo, actividad));
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<EquipoOmCertificadoDto>>> ListarEquiposAsync(long idOm, string? estado, string? q, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<EquipoOmCertificadoDto>>("SP_ListarEquiposOmCertificados",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_om",      idOm);
                p.AddWithValue("p_estado",     Valor(estado));
                p.AddWithValue("p_q",          Valor(q));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<EquipoOmCertificadoDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new EquipoOmCertificadoDto(Convert.ToInt64(r["id_os_equipo"]), Convert.ToInt64(r["id_equipo"]), Tx(r, "numero"), Tx(r, "nombre"),
                        Tx(r, "tipo"), Tx(r, "marca"), Tx(r, "modelo"), Tx(r, "serie"), Tx(r, "alcance"), Tx(r, "escala"), Tx(r, "puntos_calibracion"),
                        LargoNulo(r, "id_metrologo"), Tx(r, "metrologo"), Tx(r, "estado") ?? "creado", Si(r, "calibrado"), Si(r, "en_calibracion"),
                        Si(r, "puede_subir_certificado"), Tx(r, "motivo_bloqueo"), Tx(r, "numero_certificado_app"), EntNulo(r, "id_tipo_certificado"),
                        Tx(r, "tipo_certificado"), LargoNulo(r, "id_certificado_om"), Tx(r, "numero_certificado"), Tx(r, "resultado"),
                        FH(r, "fecha_recepcion"), FH(r, "fecha_inicio_calibracion"), FH(r, "fecha_fin_calibracion"),
                        FH(r, "fecha_emision_certificado"), FH(r, "fecha_envio_cliente")));
                return new RespuestaDto<IReadOnlyList<EquipoOmCertificadoDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<ProcesoCalibracionDto>> ObtenerProcesoAsync(long idOm, long idOsEquipo, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<ProcesoCalibracionDto>("SP_ObtenerProcesoCalibracionEquipo",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_om",        idOm);
                p.AddWithValue("p_id_os_equipo", idOsEquipo);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<ProcesoCalibracionDto>(1, "El equipo no pertenece a la orden de metrología.");
                var eq = new EquipoProcesoCalibracionDto(Convert.ToInt64(r["id_os_equipo"]), Convert.ToInt64(r["id_equipo"]), Tx(r, "numero"), Tx(r, "nombre"),
                    Tx(r, "tipo"), Tx(r, "marca"), Tx(r, "modelo"), Tx(r, "serie"), Tx(r, "alcance"), Tx(r, "escala"), Tx(r, "puntos_calibracion"),
                    LargoNulo(r, "id_metrologo"), Tx(r, "metrologo"), Tx(r, "estado") ?? "creado", Si(r, "puede_subir_certificado"), Tx(r, "motivo_bloqueo"),
                    LargoNulo(r, "id_informe"), Tx(r, "numero_informe"), Tx(r, "patron"), Tx(r, "metodo"), Dec(r, "incertidumbre"), Dec(r, "factor_k"),
                    Dec(r, "error_maximo"), Tx(r, "error_maximo_detalle"), Tx(r, "resultado"), Tx(r, "error_critico_motivo"), Tx(r, "numero_certificado_app"),
                    EntNulo(r, "id_tipo_certificado"), Tx(r, "tipo_certificado"), LargoNulo(r, "id_certificado_om"), Tx(r, "numero_certificado"),
                    Tx(r, "archivo_certificado"));

                await r.NextResultAsync(ct);
                var etapas = new List<EtapaCalibracionDto>();
                while (await r.ReadAsync(ct))
                    etapas.Add(new EtapaCalibracionDto(Ent(r, "orden"), Tx(r, "codigo") ?? "", Tx(r, "nombre") ?? "", FH(r, "fecha"), Si(r, "completada")));

                await r.NextResultAsync(ct);
                CondicionesAmbientalesDto? amb = null;
                if (await r.ReadAsync(ct))
                    amb = new CondicionesAmbientalesDto(Dec(r, "temperatura_c"), Dec(r, "humedad_pct"), Dec(r, "presion_hpa"), Tx(r, "procedencia"),
                                                        FH(r, "registrado_en"));

                await r.NextResultAsync(ct);
                var lecturas = new List<LecturaCalibracionDto>();
                while (await r.ReadAsync(ct))
                    lecturas.Add(new LecturaCalibracionDto(Convert.ToInt64(r["id_ensayo"]), Tx(r, "tipo"), EntNulo(r, "orden"), Tx(r, "punto"),
                        Dec(r, "patron"), Dec(r, "indicacion"), Dec(r, "error"), Dec(r, "emp"), Tx(r, "resultado"), Si(r, "critico")));

                await r.NextResultAsync(ct);
                var fotos = new List<FotoCalibracionDto>();
                while (await r.ReadAsync(ct))
                    fotos.Add(new FotoCalibracionDto(Tx(r, "origen") ?? "", Convert.ToInt64(r["id"]), Tx(r, "codigo"), Si(r, "es_video")));

                return new RespuestaDto<ProcesoCalibracionDto>(2, mensaje, new ProcesoCalibracionDto(eq, etapas, amb, lecturas, fotos));
            }, ct);

    public Task<RespuestaDto<CertificadosOmDto>> ListarCertificadosAsync(long idOm, string? situacion, int? idTipoCertificado, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<CertificadosOmDto>("SP_ListarCertificadosOm",
            p =>
            {
                p.AddWithValue("p_id_usuario",          idUsuario);
                p.AddWithValue("p_id_om",               idOm);
                p.AddWithValue("p_situacion",           Valor(situacion));
                p.AddWithValue("p_id_tipo_certificado", Valor(idTipoCertificado));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var kpis = await r.ReadAsync(ct)
                    ? new KpisCertificadosOmDto(Ent(r, "subidos"), Ent(r, "listos_para_subir"), Ent(r, "en_calibracion"), Ent(r, "enviados_al_cliente"),
                                                Ent(r, "pendientes_envio"))
                    : new KpisCertificadosOmDto(0, 0, 0, 0, 0);
                await r.NextResultAsync(ct);
                var lista = new List<CertificadoOmDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new CertificadoOmDto(Convert.ToInt64(r["id_os_equipo"]), Ent(r, "item"), Tx(r, "equipo"), Tx(r, "nombre"), Tx(r, "serie"),
                        Tx(r, "estado") ?? "creado", Tx(r, "situacion") ?? "pendiente", EntNulo(r, "id_tipo_certificado"), Tx(r, "tipo_certificado"),
                        Tx(r, "numero_certificado"), LargoNulo(r, "id_certificado_om"), Tx(r, "nombre_archivo"), Tx(r, "subido_por"), FH(r, "subido_en"),
                        FH(r, "inicio_calibracion"), FH(r, "fin_calibracion"), FH(r, "enviado_al_cliente_en"), Si(r, "puede_subir_certificado"),
                        Tx(r, "motivo_bloqueo"), Tx(r, "metrologo")));
                return new RespuestaDto<CertificadosOmDto>(2, mensaje, new CertificadosOmDto(kpis, lista));
            }, ct);

    public Task<RespuestaDto<CertificadoSubidoDto>> GuardarCertificadoAsync(long idOm, long idOsEquipo, int? idTipoCertificado, string numeroCandidato,
                                                                            string? ruta, string? nombreArchivo, string? tipoContenido, long tamanoBytes,
                                                                            bool soloValidar, bool reemplazar, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<CertificadoSubidoDto>("SP_GuardarCertificadoOmEquipo",
            p =>
            {
                p.AddWithValue("p_id_usuario",          idUsuario);
                p.AddWithValue("p_id_om",               idOm);
                p.AddWithValue("p_id_os_equipo",        idOsEquipo);
                p.AddWithValue("p_id_tipo_certificado", Valor(idTipoCertificado));
                p.AddWithValue("p_numero_candidato",    numeroCandidato);
                p.AddWithValue("p_ruta",                Valor(ruta));
                p.AddWithValue("p_nombre_archivo",      Valor(nombreArchivo));
                p.AddWithValue("p_tipo_contenido",      Valor(tipoContenido));
                p.AddWithValue("p_tamano_bytes",        tamanoBytes);
                p.AddWithValue("p_solo_validar",        Bit(soloValidar));
                p.AddWithValue("p_reemplazar",          Bit(reemplazar));
            },
            async (r, mensaje) =>
            {
                if (!await r.NextResultAsync(ct) || !await r.ReadAsync(ct)) return new RespuestaDto<CertificadoSubidoDto>(2, mensaje);
                return new RespuestaDto<CertificadoSubidoDto>(2, mensaje, new CertificadoSubidoDto(Convert.ToInt64(r["id_certificado_om"]),
                    Convert.ToInt64(r["id_os_equipo"]), Tx(r, "numero_certificado") ?? "", EntNulo(r, "id_tipo_certificado"), Ent(r, "n_equipos"),
                    Ent(r, "n_subidos"), Si(r, "reemplazado"), Tx(r, "ruta_anterior")));
            }, ct);

    public Task<RespuestaDto<AvanceOmCertificadosDto>> ObtenerAvanceAsync(long idOs, long? idOsEquipo, CancellationToken ct) =>
        EjecutarAsync<AvanceOmCertificadosDto>("SP_ObtenerAvanceOmCertificados",
            p =>
            {
                p.AddWithValue("p_id_os",        idOs);
                p.AddWithValue("p_id_os_equipo", Valor(idOsEquipo));
            },
            async (r, mensaje) =>
            {
                if (!await r.NextResultAsync(ct) || !await r.ReadAsync(ct)) return new RespuestaDto<AvanceOmCertificadosDto>(1, "Orden no encontrada.");
                return new RespuestaDto<AvanceOmCertificadosDto>(2, mensaje, new AvanceOmCertificadosDto(Si(r, "es_om"), Tx(r, "numero_om"),
                    Ent(r, "n_equipos"), Ent(r, "n_calibrados"), Ent(r, "n_subidos"), Ent(r, "n_enviados"), Si(r, "listo_para_subir"),
                    Tx(r, "resultado")));
            }, ct);

    public Task<RespuestaDto<PreparacionEnvioCertificadosDto>> PrepararEnvioAsync(long idOm, long? idOsEquipo, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<PreparacionEnvioCertificadosDto>("SP_PrepararEnvioCertificadosOm",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_om",        idOm);
                p.AddWithValue("p_id_os_equipo", Valor(idOsEquipo));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<PreparacionEnvioCertificadosDto>(1, "Orden de metrología no encontrada.");
                string? numero = Tx(r, "numero_om"), cliente = Tx(r, "cliente"), contacto = Tx(r, "contacto"), correoContacto = Tx(r, "contacto_correo"),
                        usuario = Tx(r, "usuario"), correoUsuario = Tx(r, "correo_usuario");
                await r.NextResultAsync(ct);
                var certs = new List<ArchivoCertificadoEnvioDto>();
                while (await r.ReadAsync(ct))
                    certs.Add(new ArchivoCertificadoEnvioDto(Convert.ToInt64(r["id_certificado_om"]), Convert.ToInt64(r["id_os_equipo"]),
                        Tx(r, "numero_certificado") ?? "", Tx(r, "codigo_tw"), Tx(r, "ruta_archivo") ?? "", Tx(r, "nombre_archivo") ?? "certificado.xlsx",
                        Tx(r, "tipo_contenido"), r["tamano_bytes"] is DBNull ? 0 : Convert.ToInt64(r["tamano_bytes"])));
                return new RespuestaDto<PreparacionEnvioCertificadosDto>(2, mensaje,
                    new PreparacionEnvioCertificadosDto(numero, cliente, contacto, correoContacto, usuario, correoUsuario, certs));
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<CertificadoEnviadoDto>>> RegistrarEnvioAsync(long idOm, string idsJson, string enviadoA, string? idMensaje,
                                                                                        long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<CertificadoEnviadoDto>>("SP_RegistrarEnvioCertificadosOm",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_om",      idOm);
                p.AddWithValue("p_ids",        idsJson);
                p.AddWithValue("p_enviado_a",  enviadoA);
                p.AddWithValue("p_id_mensaje", Valor(idMensaje));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<CertificadoEnviadoDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new CertificadoEnviadoDto(Convert.ToInt64(r["id_certificado_om"]), Convert.ToInt64(r["id_os_equipo"]),
                        Tx(r, "numero_certificado") ?? "", FH(r, "enviado_al_cliente_en")));
                return new RespuestaDto<IReadOnlyList<CertificadoEnviadoDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<PlantillaCorreoCertificadoDto>> ObtenerPlantillaCorreoAsync(CancellationToken ct) =>
        EjecutarAsync<PlantillaCorreoCertificadoDto>("SP_ObtenerTextoBaseCorreoCertificado",
            _ => { },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct) && Tx(r, "cuerpo") is { } cuerpo
                    ? new RespuestaDto<PlantillaCorreoCertificadoDto>(2, mensaje, new PlantillaCorreoCertificadoDto(Tx(r, "asunto"), cuerpo))
                    : new RespuestaDto<PlantillaCorreoCertificadoDto>(2, mensaje);
            }, ct);

    public Task<RespuestaDto<RutaArchivoCertificadoDto>> ObtenerArchivoAsync(long idOm, long idOsEquipo, string origen, long? id, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RutaArchivoCertificadoDto>("SP_ObtenerArchivoCertificadoOm",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_om",        idOm);
                p.AddWithValue("p_id_os_equipo", idOsEquipo);
                p.AddWithValue("p_origen",       origen);
                p.AddWithValue("p_id",           Valor(id));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RutaArchivoCertificadoDto>(2, mensaje, new RutaArchivoCertificadoDto(Tx(r, "ruta") ?? "", Tx(r, "nombre_archivo") ?? "archivo",
                        Tx(r, "tipo_contenido")))
                    : new RespuestaDto<RutaArchivoCertificadoDto>(1, "Archivo no encontrado.");
            }, ct);
}
