using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Revisión de informes técnicos del Jefe de Área en la app móvil (App Mobile HU-33). Todo sale de procedimientos almacenados.</summary>
public class InformesRevisionMovilRepositorio(CadenaConexionBd conexion)
    : RepositorioSpBase(conexion), IInformesRevisionMovilRepositorio
{
    public Task<RespuestaDto<InformesRevisionDto>> ObtenerAsync(long idUsuario, string grupo, string? busqueda, CancellationToken ct) =>
        EjecutarAsync<InformesRevisionDto>("SP_ObtenerInformesRevisionMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_grupo",      grupo);
                p.AddWithValue("p_busqueda",   Valor(busqueda));
            },
            async (r, mensaje) =>
            {
                // 2 KPIs
                await r.NextResultAsync(ct);
                var kpis = await r.ReadAsync(ct)
                    ? new InformesRevisionKpisDto(Entero(r, "pendientes"), Entero(r, "observados"), Entero(r, "sin_evidencias"), Entero(r, "sla_vencido"),
                                                  Texto(r, "actualizado"), Math.Max(Entero(r, "refresco_segundos"), 10))
                    : new InformesRevisionKpisDto(0, 0, 0, 0, null, 30);

                // 3 Informes
                await r.NextResultAsync(ct);
                var informes = new List<InformeRevisionItemDto>();
                while (await r.ReadAsync(ct))
                    informes.Add(new InformeRevisionItemDto(EnteroLargo(r, "id_informe"), Texto(r, "numero_informe") ?? string.Empty, Texto(r, "numero_os"), Texto(r, "cliente"),
                                                            Texto(r, "equipo"), Texto(r, "codigo_tw"), Texto(r, "tecnico"), Texto(r, "estado") ?? "por_revisar",
                                                            Entero(r, "evidencias"), Entero(r, "forzadas"), Booleano(r, "firmado_cliente"), Entero(r, "horas_espera"),
                                                            Booleano(r, "sla_vencido"), Texto(r, "plazo_en")));

                return new RespuestaDto<InformesRevisionDto>(2, mensaje, new InformesRevisionDto(kpis, informes));
            }, ct);

    public Task<RespuestaDto<InformeRevisionDetalleDto>> ObtenerDetalleAsync(long idUsuario, long idInforme, CancellationToken ct) =>
        EjecutarAsync<InformeRevisionDetalleDto>("SP_ObtenerInformeRevisionMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_informe", idInforme);
            },
            async (r, mensaje) =>
            {
                // 2 Cabecera
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct))
                    return new RespuestaDto<InformeRevisionDetalleDto>(1, "El informe no existe o no está en tu alcance.");
                var cabecera = new InformeRevisionCabeceraDto(
                    EnteroLargo(r, "id_informe"), Texto(r, "numero_informe") ?? string.Empty, Texto(r, "tipo_servicio"), Texto(r, "numero_os"), Texto(r, "cliente"), Texto(r, "sede"),
                    Texto(r, "equipo"), Texto(r, "codigo_tw"), Texto(r, "numero_serie"), Texto(r, "tecnico"), Texto(r, "fecha_ejecucion"), Texto(r, "diagnostico"),
                    Texto(r, "estado") ?? "por_revisar", Booleano(r, "sla_vencido"), Entero(r, "horas_espera"), Booleano(r, "puede_aprobar"), Booleano(r, "puede_observar"),
                    Texto(r, "motivo_bloqueo"), Texto(r, "revisor"), Texto(r, "fecha_revision"), Texto(r, "nota"));

                // 3 Validaciones
                await r.NextResultAsync(ct);
                var validaciones = new List<ValidacionInformeDto>();
                while (await r.ReadAsync(ct))
                    validaciones.Add(new ValidacionInformeDto(Texto(r, "codigo") ?? string.Empty, Texto(r, "titulo") ?? string.Empty, Texto(r, "detalle"), Texto(r, "estado") ?? "ok",
                                                              Booleano(r, "obligatoria")));

                // 4 Evidencias
                await r.NextResultAsync(ct);
                var evidencias = new List<EvidenciaInformeDto>();
                while (await r.ReadAsync(ct))
                    evidencias.Add(new EvidenciaInformeDto(EnteroLargo(r, "id_evidencia"), Texto(r, "etiqueta") ?? "Evidencia", Booleano(r, "forzada"), Texto(r, "motivo_forzada"),
                                                           Booleano(r, "es_video"), Texto(r, "validacion_ia"), Texto(r, "descripcion"), Texto(r, "tomada_en"), Texto(r, "etapa")));

                // 5 Corrección pendiente (0 o 1 fila)
                await r.NextResultAsync(ct);
                CorreccionInformeDto? correccion = null;
                if (await r.ReadAsync(ct))
                    correccion = new CorreccionInformeDto(EnteroLargo(r, "id_correccion"), Texto(r, "motivo") ?? string.Empty, Texto(r, "motivo_nombre") ?? string.Empty,
                                                          (Texto(r, "secciones") ?? string.Empty).Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList(),
                                                          Texto(r, "instruccion") ?? string.Empty, Texto(r, "plazo_en"), Texto(r, "estado") ?? "pendiente", Texto(r, "por"),
                                                          Texto(r, "creada_en"));

                // 6 Motivos · 7 Secciones · 8 Plazos
                await r.NextResultAsync(ct);
                var motivos = new List<OpcionRevisionInformeDto>();
                while (await r.ReadAsync(ct)) motivos.Add(new OpcionRevisionInformeDto(Texto(r, "codigo") ?? string.Empty, Texto(r, "nombre") ?? string.Empty));

                await r.NextResultAsync(ct);
                var secciones = new List<OpcionRevisionInformeDto>();
                while (await r.ReadAsync(ct)) secciones.Add(new OpcionRevisionInformeDto(Texto(r, "codigo") ?? string.Empty, Texto(r, "nombre") ?? string.Empty));

                await r.NextResultAsync(ct);
                var plazos = new List<PlazoInformeDto>();
                while (await r.ReadAsync(ct)) plazos.Add(new PlazoInformeDto(Entero(r, "horas"), Texto(r, "texto") ?? string.Empty));

                // 9 Datos del informe
                await r.NextResultAsync(ct);
                InformeDatosRevisionDto? datos = null;
                if (await r.ReadAsync(ct))
                    datos = new InformeDatosRevisionDto(Entero(r, "version"), Texto(r, "tipo_equipo"), Texto(r, "marca"), Texto(r, "modelo"), Texto(r, "hora_inicio"), Texto(r, "hora_fin"),
                                                        EnteroNulo(r, "duracion_min"), Texto(r, "contacto"), Texto(r, "numero_propuesta"), Texto(r, "enviado_en"),
                                                        Texto(r, "resultado_global"), DecimalNulo(r, "tolerancia_pesaje"), DecimalNulo(r, "tolerancia_excentricidad"),
                                                        Texto(r, "descripcion_complementaria"), Texto(r, "estado_equipo_final"));

                // 10 Ensayos
                await r.NextResultAsync(ct);
                var ensayos = new List<EnsayoRevisionDto>();
                while (await r.ReadAsync(ct))
                    ensayos.Add(new EnsayoRevisionDto(Texto(r, "tipo") ?? "pesaje", Entero(r, "orden"), Texto(r, "punto") ?? string.Empty, Texto(r, "nota_punto"), DecimalNulo(r, "carga"),
                                                      DecimalNulo(r, "lectura"), DecimalNulo(r, "error"), DecimalNulo(r, "tolerancia"), Texto(r, "resultado")));

                // 11 Procedimiento ejecutado
                await r.NextResultAsync(ct);
                var procedimiento = new List<PasoRevisionDto>();
                while (await r.ReadAsync(ct))
                    procedimiento.Add(new PasoRevisionDto(Entero(r, "orden"), Texto(r, "descripcion") ?? string.Empty, Booleano(r, "realizado")));

                // 12 Observaciones · 13 Recomendaciones
                await r.NextResultAsync(ct);
                var observaciones = new List<TextoRevisionDto>();
                while (await r.ReadAsync(ct)) observaciones.Add(new TextoRevisionDto(Texto(r, "texto") ?? string.Empty, Texto(r, "detalle")));

                await r.NextResultAsync(ct);
                var recomendaciones = new List<TextoRevisionDto>();
                while (await r.ReadAsync(ct)) recomendaciones.Add(new TextoRevisionDto(Texto(r, "texto") ?? string.Empty, Texto(r, "detalle")));

                return new RespuestaDto<InformeRevisionDetalleDto>(2, mensaje,
                    new InformeRevisionDetalleDto(cabecera, validaciones, evidencias, correccion, motivos, secciones, plazos, datos, ensayos, procedimiento, observaciones, recomendaciones));
            }, ct);

    public Task<RespuestaDto<OrdenRevisionDto>> ObtenerOrdenAsync(long idUsuario, long idInforme, CancellationToken ct) =>
        EjecutarAsync<OrdenRevisionDto>("SP_ObtenerOrdenRevisionMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_informe", idInforme);
            },
            async (r, mensaje) =>
            {
                // 2 La orden
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct))
                    return new RespuestaDto<OrdenRevisionDto>(1, "El informe no existe o no está en tu alcance.");
                var orden = new OrdenRevisionDto(
                    Texto(r, "numero_os") ?? string.Empty, Booleano(r, "es_metrologia"), Booleano(r, "finalizada"), Texto(r, "cliente"), Texto(r, "sede"), Texto(r, "tecnico"), Texto(r, "fecha_ejecucion"),
                    Texto(r, "hora_llegada"), Texto(r, "hora_fin"), Entero(r, "equipos"), Entero(r, "informes"), Entero(r, "firmados"),
                    Texto(r, "constancia_firmada_en"), Texto(r, "constancia_cerrada_en"), [], []);

                // 3 Sus equipos
                await r.NextResultAsync(ct);
                var equipos = new List<EquipoOrdenRevisionDto>();
                while (await r.ReadAsync(ct))
                    equipos.Add(new EquipoOrdenRevisionDto(EnteroNulo(r, "id_informe"), Texto(r, "numero_informe"), Texto(r, "equipo"), Texto(r, "codigo_equipo"), Texto(r, "trabajo"),
                                                           Texto(r, "estado_ejecucion"), Texto(r, "responsable"), Booleano(r, "firmado")));

                // 4 Certificados (solo en una OM)
                await r.NextResultAsync(ct);
                var certificados = new List<CertificadoOrdenRevisionDto>();
                while (await r.ReadAsync(ct))
                    certificados.Add(new CertificadoOrdenRevisionDto(EnteroNulo(r, "id_informe"), Texto(r, "codigo_equipo"), Texto(r, "equipo"), Texto(r, "serie"), Texto(r, "estado"),
                        Texto(r, "tipo_certificado"), Texto(r, "numero_certificado"), Texto(r, "nombre_archivo"), Texto(r, "subido_por"), Texto(r, "emitido_en"),
                        Texto(r, "inicio_calibracion"), Texto(r, "fin_calibracion"), Texto(r, "metrologo"), Texto(r, "enviado_en"),
                        Booleano(r, "subido"), Booleano(r, "en_calibracion"), Booleano(r, "puede_subir")));

                return new RespuestaDto<OrdenRevisionDto>(2, mensaje, orden with { Detalle = equipos, Certificados = certificados });
            }, ct);

    public Task<RespuestaDto<ArchivoAprobacionMovilDto>> ObtenerArchivoAsync(long idUsuario, long idInforme, long idEvidencia, CancellationToken ct) =>
        EjecutarAsync<ArchivoAprobacionMovilDto>("SP_ObtenerArchivoEvidenciaInformeMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_informe",   idInforme);
                p.AddWithValue("p_id_evidencia", idEvidencia);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct) && Texto(r, "ruta") is { } ruta
                    ? new RespuestaDto<ArchivoAprobacionMovilDto>(2, mensaje, new ArchivoAprobacionMovilDto(ruta, Texto(r, "ruta_cuadro"), Booleano(r, "es_video")))
                    : new RespuestaDto<ArchivoAprobacionMovilDto>(1, "Archivo no encontrado.");
            }, ct);

    public Task<RespuestaDto<ObservacionInformeResultadoDto>> ObservarAsync(long idUsuario, long idInforme, string motivo, string secciones, string instruccion, int plazoHoras, CancellationToken ct) =>
        EjecutarAsync<ObservacionInformeResultadoDto>("SP_ObservarInformeMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario",  idUsuario);
                p.AddWithValue("p_id_informe",  idInforme);
                p.AddWithValue("p_motivo",      motivo);
                p.AddWithValue("p_secciones",   secciones);
                p.AddWithValue("p_instruccion", instruccion);
                p.AddWithValue("p_plazo_horas", plazoHoras);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<ObservacionInformeResultadoDto>(2, mensaje, new ObservacionInformeResultadoDto(EnteroLargo(r, "id_correccion"), Texto(r, "plazo_en"), Entero(r, "notificados")))
                    : new RespuestaDto<ObservacionInformeResultadoDto>(2, mensaje, new ObservacionInformeResultadoDto(0, null, 0));
            }, ct);

    public Task<RespuestaDto<AprobacionInformeResultadoDto>> AprobarAsync(long idUsuario, long idInforme, string? nota, CancellationToken ct) =>
        EjecutarAsync<AprobacionInformeResultadoDto>("SP_AprobarInformeMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_informe", idInforme);
                p.AddWithValue("p_nota",       Valor(nota));
            },
            async (r, mensaje) =>
            {
                // Resultado de SP_RegistrarRevisionInforme: id_informe, estado (revisado), fecha_revision, id_precotizacion, numero_precotizacion
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<AprobacionInformeResultadoDto>(2, mensaje, new AprobacionInformeResultadoDto(EnteroLargo(r, "id_informe"), Texto(r, "estado") ?? "revisado"))
                    : new RespuestaDto<AprobacionInformeResultadoDto>(2, mensaje, new AprobacionInformeResultadoDto(idInforme, "revisado"));
            }, ct);
}
