-- Informes y Certificados (app): ver todo lo trabajado en una OS (informes) u OM (certificados), y con la orden finalizada no aprobar ni observar desde la app. Idempotente (solo procedimientos). Ejecutar completo con Alt+X en DBeaver.

-- ──────────── SP_ObtenerOrdenRevisionMovil ────────────
-- ============================================================
-- SP_ObtenerOrdenRevisionMovil  (App Mobile HU-33 — "Todo lo trabajado" en la OS / OM de un informe · solo lectura)
-- Se pide A PARTIR DE UN INFORME, para usar la misma comprobación de acceso del detalle (rt_bandeja + regla ÁREA + ROL: SP_FijarAlcanceInformesMovil → SP_ArmarBaseInformes).
-- finalizada = la orden está 'finalizada' o su constancia está cerrada (el mismo criterio del menú). Una orden finalizada solo se ve en la app: se modifica o aprueba en la intranet.
-- Resultados: 1 mensaje · 2 la orden (1 fila) · 3 sus equipos (uno por objetivo, con su informe si ya se generó y si está firmado: SP_ArmarFirmasOsMovil, HU-17)
--   · 4 solo en una OM: el certificado de cada equipo (SP_ArmarBaseCertificadosOm, los mismos datos de la pestaña Certificados de la intranet). En una OS sale vacío.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerOrdenRevisionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerOrdenRevisionMovil(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT
)
proc: BEGIN
    DECLARE v_tiene  TINYINT DEFAULT 0;
    DECLARE v_id_os  BIGINT DEFAULT NULL;
    DECLARE v_es_om  TINYINT DEFAULT 0;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_informe, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe indicado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_FijarAlcanceInformesMovil(p_id_usuario, v_tiene);
    IF v_tiene = 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformes(p_id_usuario, p_id_informe);
    SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
    SELECT MAX(b.id_os) INTO v_id_os FROM tmp_rt_base b;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT IF(os.tipo = 'OM', 1, 0) INTO v_es_om FROM orden_servicio os WHERE os.id_os = v_id_os;

    CALL SP_ArmarFirmasOsMovil(v_id_os, NULL, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    IF v_es_om = 1 THEN
        CALL SP_ArmarBaseCertificadosOm(v_id_os);
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 La orden
    SELECT os.numero AS numero_os, v_es_om AS es_metrologia,
           IF(os.estado = 'finalizada'
              OR EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = os.id_os AND k.clave_visita = 0 AND k.cerrada_en IS NOT NULL), 1, 0) AS finalizada,
           c.razon_social AS cliente, s.nombre AS sede,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS tecnico,
           DATE_FORMAT(os.fecha_ejecucion, '%Y-%m-%d') AS fecha_ejecucion,
           TIME_FORMAT(os.hora_llegada_real, '%H:%i')  AS hora_llegada,
           TIME_FORMAT(os.hora_fin_real, '%H:%i')      AS hora_fin,
           v_inf AS equipos, v_comp AS informes, v_firm AS firmados,
           (SELECT DATE_FORMAT(CONVERT_TZ(MAX(k.firmado_en), '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') FROM os_constancia k WHERE k.id_os = os.id_os) AS constancia_firmada_en,
           (SELECT DATE_FORMAT(CONVERT_TZ(MAX(k.cerrada_en), '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') FROM os_constancia k WHERE k.id_os = os.id_os) AS constancia_cerrada_en
    FROM   orden_servicio os
    LEFT JOIN cliente      c ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente s ON s.id_sede    = os.id_sede
    LEFT JOIN usuario      u ON u.id_usuario = os.id_tecnico_principal
    WHERE  os.id_os = v_id_os;

    -- 3 Sus equipos
    SELECT i.id_informe, i.numero_informe, i.equipo, i.codigo_equipo, ti.String1 AS trabajo, oe.estado_ejecucion, i.resp_nombre AS responsable, i.firmado
    FROM   tmp_fm_inf i
    JOIN   os_equipo oe ON oe.id = i.id_os_equipo
    LEFT JOIN tabla_maestra ti ON ti.Descripcion = 'TIPO_INTERVENCION_EQUIPO' AND ti.IdEmpresa = 1 AND ti.Num1 = oe.id_tipo_intervencion
    ORDER BY i.n;

    -- 4 Certificados (solo OM)
    IF v_es_om = 1 THEN
        SELECT t.id_informe, t.codigo_tw AS codigo_equipo, t.nombre AS equipo, t.serie, t.estado, tc.String1 AS tipo_certificado,
               COALESCE(t.numero_certificado, t.numero_certificado_app) AS numero_certificado, t.nombre_archivo,
               NULLIF(TRIM(CONCAT(IFNULL(us.nombre, ''), ' ', IFNULL(us.apellido, ''))), '') AS subido_por,
               DATE_FORMAT(CONVERT_TZ(t.subido_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s')             AS emitido_en,
               DATE_FORMAT(CONVERT_TZ(t.iniciado_utc, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s')          AS inicio_calibracion,
               DATE_FORMAT(CONVERT_TZ(t.ensayos_finalizado_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') AS fin_calibracion,
               t.metrologo,
               DATE_FORMAT(CONVERT_TZ(t.enviado_al_cliente_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') AS enviado_en,
               IF(t.id_certificado_om IS NULL, 0, 1) AS subido,
               t.en_calibracion, t.puede_subir
        FROM   tmp_cert_eq t
        LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
        LEFT JOIN usuario us ON us.id_usuario = t.id_subido_por
        ORDER BY t.orden, t.id_os_equipo;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
    ELSE
        SELECT NULL AS id_informe FROM DUAL WHERE FALSE;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
END$$

DELIMITER ;


-- ──────────── SP_ObtenerInformeRevisionMovil ────────────
-- ============================================================
-- SP_ObtenerInformeRevisionMovil  (App Mobile HU-33 — "Revisar informe" del Jefe de Área · solo lectura)
-- Detalle de un informe para revisarlo desde la app: diagnóstico, VALIDACIONES, EVIDENCIAS (con las forzadas resaltadas y su motivo) y la corrección pedida si está observado.
-- Acceso: rt_bandeja + alcance de la app (regla ÁREA + ROL: SP_FijarAlcanceInformesMovil → SP_ArmarBaseInformes, la misma bandeja de la intranet).
-- Validaciones {codigo, titulo, detalle, estado ok | atencion | error, obligatoria}; salen de las MISMAS columnas de SP_ArmarBaseInformes que usan SP_PrepararRevisionInforme y
--   SP_RegistrarRevisionInforme (fotos, ensayos sin resultado, observaciones / precotización, pasos realizados): no hay otra regla. Las obligatorias en error bloquean "Aprobar y liberar":
--     datos (informativa) · ensayos (obligatoria) · evidencias (obligatoria: ≥ 1 foto y ninguna evidencia FORZADA sin revisar del jefe en Aprobaciones) · procedimiento (obligatoria) ·
--     precotizacion (obligatoria solo si hay observaciones) · firmas (informativa: el estado exacto de SP_ArmarFirmasOsMovil, HU-17; no bloquea).
--   puede_aprobar  = rt_revisar + informe sin revisar ni observado + sin corrección pendiente + ninguna obligatoria en error (SP_AprobarInformeMovil lo vuelve a validar).
--   puede_observar = rt_revisar + informe sin revisar + sin corrección pendiente. motivo_bloqueo = por qué no se puede aprobar (NULL si se puede).
--   Con la OS / OM finalizada (estado o constancia cerrada) la app es solo de lectura: puede_aprobar = puede_observar = 0 (se hace desde la intranet).
--   estado: por_revisar | en_correccion | aprobado (la misma pestaña de la lista).
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 validaciones · 4 evidencias · 5 corrección pendiente (0 o 1 fila) · 6 motivos · 7 secciones · 8 plazos ·
--   9 datos del informe (1 fila) · 10 ensayos · 11 procedimiento ejecutado · 12 observaciones · 13 recomendaciones. Los resultados 9 a 13 salen de las MISMAS fuentes del detalle de la intranet
--   (SP_ObtenerDetalleInformeTecnico: tmp_rt_base, informe_tecnico, informe_ensayo, informe_procedimiento, informe_observacion, informe_recomendacion). La tolerancia de pesaje no es un dato del informe:
--   es la mayor tolerancia de sus puntos de pesaje. Fechas: ISO sin zona (hora de Lima).
-- Programación parcial: si la OS va por visitas (FN_OsPorVisitas), las firmas se miden en la visita que tiene el equipo del informe.
-- Requiere las migraciones 93, 101, 113, 121 y 153.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerInformeRevisionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerInformeRevisionMovil(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT
)
proc: BEGIN
    DECLARE v_tiene      TINYINT DEFAULT 0;
    DECLARE v_revisar    TINYINT DEFAULT 0;
    DECLARE v_existe     INT DEFAULT 0;
    DECLARE v_estado     VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_os      BIGINT DEFAULT NULL;
    DECLARE v_datos_ok   TINYINT DEFAULT 0;
    DECLARE v_n_fotos    INT DEFAULT 0;
    DECLARE v_n_forz     INT DEFAULT 0;
    DECLARE v_n_forz_sr  INT DEFAULT 0;
    DECLARE v_n_ens      INT DEFAULT 0;
    DECLARE v_n_ens_sr   INT DEFAULT 0;
    DECLARE v_n_ens_nc   INT DEFAULT 0;
    DECLARE v_n_obs      INT DEFAULT 0;
    DECLARE v_n_items    INT DEFAULT 0;
    DECLARE v_n_pasos    INT DEFAULT 0;
    DECLARE v_n_pasos_r  INT DEFAULT 0;
    DECLARE v_corr       BIGINT DEFAULT NULL;
    DECLARE v_f_horas    INT;
    DECLARE v_f_vence    DATETIME;
    DECLARE v_f_seg      INT;
    DECLARE v_f_ninf     INT;
    DECLARE v_f_ncomp    INT;
    DECLARE v_f_nfirm    INT;
    DECLARE v_f_nresp    INT;
    DECLARE v_f_nok      INT;
    DECLARE v_f_listo    TINYINT;
    DECLARE v_f_prog     BIGINT DEFAULT NULL;
    DECLARE v_firmado    TINYINT DEFAULT 0;
    DECLARE v_completo   TINYINT DEFAULT 0;
    DECLARE v_ausente    TINYINT DEFAULT 0;
    DECLARE v_resp       VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_motivo_inc VARCHAR(160) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_err_obl    INT DEFAULT 0;
    DECLARE v_primer_err VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aprobar    TINYINT DEFAULT 0;
    DECLARE v_observar   TINYINT DEFAULT 0;
    DECLARE v_bloqueo    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        DROP TEMPORARY TABLE IF EXISTS tmp_irv;
        DROP TEMPORARY TABLE IF EXISTS tmp_cat_rev;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_informe, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe indicado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_revisar = FN_PermisoAccion(p_id_usuario, 'rt_revisar');

    CALL SP_FijarAlcanceInformesMovil(p_id_usuario, v_tiene);
    IF v_tiene = 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformes(p_id_usuario, p_id_informe);
    SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;

    SELECT COUNT(*) INTO v_existe FROM tmp_rt_base;
    IF v_existe = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT b.estado, b.id_os,
           IF(NULLIF(TRIM(IFNULL(b.diagnostico, '')), '') IS NOT NULL AND b.equipo IS NOT NULL AND b.tecnico IS NOT NULL AND b.numero_os IS NOT NULL, 1, 0),
           b.n_fotos, b.n_forzadas, b.n_forzadas_sin_revision,
           b.n_ensayos, b.n_ensayos_sin_resultado, b.n_ensayos_no_conformes,
           b.n_observaciones, IFNULL(b.n_items_precot, 0), b.n_pasos, b.n_pasos_realizados
      INTO v_estado, v_id_os, v_datos_ok,
           v_n_fotos, v_n_forz, v_n_forz_sr,
           v_n_ens, v_n_ens_sr, v_n_ens_nc,
           v_n_obs, v_n_items, v_n_pasos, v_n_pasos_r
    FROM tmp_rt_base b LIMIT 1;

    SELECT MAX(c.id_correccion) INTO v_corr
    FROM   informe_correccion c WHERE c.id_informe = p_id_informe AND c.estado = 'pendiente' AND c.eliminado_en IS NULL;

    -- Firmas del informe (HU-17): el estado exacto lo arma SP_ArmarFirmasOsMovil, una sola vez.
    -- Programación parcial: si la OS va por visitas, la visita es la programación activa que tiene el equipo del informe
    IF FN_OsPorVisitas(v_id_os) = 1 THEN
        SET v_f_prog = (SELECT MAX(pe.id_programacion)
                        FROM   informe_tecnico it
                        JOIN   programacion_equipo pe ON pe.id_equipo = it.id_equipo AND pe.eliminado_en IS NULL
                        JOIN   programacion pr ON pr.id_programacion = pe.id_programacion AND pr.id_os = it.id_os
                                              AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                        WHERE  it.id_informe = p_id_informe);
    END IF;
    CALL SP_ArmarFirmasOsMovil(v_id_os, v_f_prog, v_f_horas, v_f_vence, v_f_seg, v_f_ninf, v_f_ncomp, v_f_nfirm, v_f_nresp, v_f_nok, v_f_listo);
    SELECT IFNULL(MAX(i.firmado), 0), IFNULL(MAX(i.completo), 0), MAX(i.resp_nombre), MAX(i.motivo)
      INTO v_firmado, v_completo, v_resp, v_motivo_inc
    FROM tmp_fm_inf i WHERE i.id_informe = p_id_informe;
    SELECT IFNULL(MAX(r.ausente), 0) INTO v_ausente
    FROM tmp_fm_resp r JOIN tmp_fm_inf i ON i.clave = r.clave WHERE i.id_informe = p_id_informe;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    CALL SP_ArmarCatalogoRevisionInformeMovil();

    -- Validaciones
    DROP TEMPORARY TABLE IF EXISTS tmp_irv;
    CREATE TEMPORARY TABLE tmp_irv (
        orden      INT,
        codigo     VARCHAR(20),
        titulo     VARCHAR(80),
        detalle    VARCHAR(300),
        estado     VARCHAR(10),
        obligatoria TINYINT
    ) DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

    INSERT INTO tmp_irv VALUES
        (1, 'datos', 'Datos del informe',
         IF(v_datos_ok = 1, 'Completo', 'Falta el diagnóstico o algún dato de la cabecera'),
         IF(v_datos_ok = 1, 'ok', 'atencion'), 0),
        (2, 'ensayos', 'Ensayos',
         CASE WHEN v_n_ens = 0     THEN 'No aplica: el informe no registra ensayos'
              WHEN v_n_ens_sr > 0  THEN CONCAT(v_n_ens_sr, IF(v_n_ens_sr = 1, ' lectura sin resultado', ' lecturas sin resultado'))
              WHEN v_n_ens_nc > 0  THEN CONCAT(v_n_ens_nc, IF(v_n_ens_nc = 1, ' lectura no conforme registrada', ' lecturas no conformes registradas'))
              ELSE 'Conformes' END,
         CASE WHEN v_n_ens_sr > 0 THEN 'error' WHEN v_n_ens_nc > 0 THEN 'atencion' ELSE 'ok' END, 1),
        (3, 'evidencias', 'Evidencias',
         CASE WHEN v_n_fotos = 0    THEN 'Faltan las fotos del servicio'
              WHEN v_n_forz_sr > 0  THEN CONCAT(v_n_forz_sr, IF(v_n_forz_sr = 1, ' forzada sin revisar', ' forzadas sin revisar'), ': resuelve primero la evidencia forzada en Aprobaciones')
              WHEN v_n_forz > 0     THEN CONCAT(v_n_fotos, IF(v_n_fotos = 1, ' evidencia · ', ' evidencias · '), v_n_forz, IF(v_n_forz = 1, ' forzada ya revisada', ' forzadas ya revisadas'), ' en Aprobaciones')
              ELSE CONCAT(v_n_fotos, IF(v_n_fotos = 1, ' evidencia', ' evidencias')) END,
         CASE WHEN v_n_fotos = 0 OR v_n_forz_sr > 0 THEN 'error' WHEN v_n_forz > 0 THEN 'atencion' ELSE 'ok' END, 1),
        (4, 'procedimiento', 'Procedimiento ejecutado',
         IF(v_n_pasos = 0, 'El informe no registra el procedimiento ejecutado', CONCAT(v_n_pasos_r, ' / ', v_n_pasos, ' pasos completados')),
         IF(v_n_pasos_r > 0, 'ok', 'error'), 1),
        (5, 'precotizacion', 'Precotización',
         CASE WHEN v_n_obs = 0   THEN 'No aplica: el servicio no tiene observaciones'
              WHEN v_n_items = 0 THEN 'Falta registrar la precotización (el servicio tiene observaciones)'
              ELSE CONCAT(v_n_items, IF(v_n_items = 1, ' concepto enviado', ' conceptos enviados')) END,
         IF(v_n_obs > 0 AND v_n_items = 0, 'error', 'ok'), IF(v_n_obs > 0, 1, 0)),
        (6, 'firmas', 'Firmas',
         CASE WHEN v_firmado = 1  THEN CONCAT('Firmado por ', IFNULL(v_resp, 'el responsable'))
              WHEN v_ausente = 1  THEN 'Cliente ausente'
              WHEN v_completo = 0 THEN IFNULL(v_motivo_inc, 'Aún sin responsable en planta')
              ELSE 'Pendiente de la firma del cliente' END,
         IF(v_firmado = 1 OR v_ausente = 1, 'ok', 'atencion'), 0);

    SELECT COUNT(*) INTO v_err_obl FROM tmp_irv WHERE obligatoria = 1 AND estado = 'error';
    SELECT v.detalle INTO v_primer_err FROM tmp_irv v WHERE v.obligatoria = 1 AND v.estado = 'error' ORDER BY v.orden LIMIT 1;

    SET v_observar = IF(v_revisar = 1 AND v_estado NOT IN ('revisado', 'aprobado') AND v_corr IS NULL, 1, 0);
    SET v_aprobar  = IF(v_revisar = 1 AND v_estado IN ('pendiente_revision', 'en_revision') AND v_corr IS NULL AND v_err_obl = 0, 1, 0);
    SET v_bloqueo  = CASE WHEN v_aprobar = 1 THEN NULL
                          WHEN v_revisar = 0 THEN 'No tienes permiso para aprobar informes.'
                          WHEN v_estado IN ('revisado', 'aprobado') THEN 'El informe ya fue revisado.'
                          WHEN v_corr IS NOT NULL OR v_estado = 'observado' THEN 'El informe está en corrección: el técnico debe atenderla antes de aprobarlo.'
                          ELSE v_primer_err END;

    IF EXISTS (SELECT 1 FROM informe_tecnico itf JOIN orden_servicio osf ON osf.id_os = itf.id_os
               WHERE itf.id_informe = p_id_informe
                 AND (osf.estado = 'finalizada'
                      OR EXISTS (SELECT 1 FROM os_constancia kf WHERE kf.id_os = osf.id_os AND kf.clave_visita = 0 AND kf.cerrada_en IS NOT NULL))) THEN
        SET v_aprobar = 0, v_observar = 0, v_bloqueo = 'La orden ya está finalizada: se modifica o se aprueba desde la intranet.';
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 Cabecera
    SELECT b.id_informe, b.numero_informe, b.tipo_servicio, b.numero_os, b.razon_social AS cliente, b.sede, b.equipo, b.codigo_tw, b.numero_serie, b.tecnico,
           DATE_FORMAT(b.fecha_ejecucion, '%Y-%m-%d')                                       AS fecha_ejecucion,
           b.diagnostico,
           CASE WHEN b.estado IN ('revisado', 'aprobado') THEN 'aprobado'
                WHEN b.estado = 'observado'               THEN 'en_correccion'
                ELSE 'por_revisar' END                                                      AS estado,
           b.sla_vencido, b.horas_espera,
           v_aprobar AS puede_aprobar, v_observar AS puede_observar, v_bloqueo AS motivo_bloqueo,
           b.revisor, DATE_FORMAT(b.fecha_revision, '%Y-%m-%dT%H:%i:%s')                    AS fecha_revision,
           b.nota_revision                                                                  AS nota
    FROM   tmp_rt_base b;

    -- 3 Validaciones
    SELECT v.codigo, v.titulo, v.detalle, v.estado, v.obligatoria FROM tmp_irv v ORDER BY v.orden;

    -- 4 Evidencias (las mismas del detalle de la intranet: sin lecturas del QR ni intentos descartados por retoma)
    SELECT f.id_evidencia,
           CASE WHEN f.codigo = 'video_adicional' THEN CONCAT('Video adicional ', f.pagina)
                WHEN f.es_video = 1 THEN 'Video de encendido'
                WHEN f.codigo = 'adicional' THEN CONCAT('Foto adicional ', f.pagina)
                ELSE IFNULL(tf.String1, 'Evidencia') END AS etiqueta,
           IF(f.override_aprobado = 1, 1, 0)                                         AS forzada,
           f.motivo_forzado                                                          AS motivo_forzada,
           f.es_video,
           f.validacion_ia,
           NULLIF(TRIM(IFNULL(f.descripcion, '')), '')                               AS descripcion,
           IF(f.timestamp_captura IS NULL, NULL, DATE_FORMAT(CONVERT_TZ(f.timestamp_captura, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s')) AS tomada_en,
           f.codigo                                                                  AS etapa
    FROM   evidencia_fotografica f
    JOIN   tmp_rt_base b ON b.id_informe = p_id_informe
    LEFT JOIN tabla_maestra tf ON tf.IdMaestro = 30 AND tf.IdEmpresa = 1 AND tf.Num1 = f.id_tipo_evidencia
    WHERE  f.eliminado_en IS NULL AND f.id_tipo_evidencia NOT IN (6, 7)
      AND  f.url_archivo NOT LIKE 'qr://%' AND IFNULL(f.vigente, 1) = 1
      AND  (f.id_informe = p_id_informe
            OR (f.id_informe IS NULL AND f.id_os = b.id_os AND (f.id_equipo = b.id_equipo OR f.id_equipo IS NULL)))
    ORDER BY f.timestamp_captura, f.id_evidencia;

    -- 5 Corrección pendiente (si el informe está observado)
    SELECT c.id_correccion, c.motivo, IFNULL(m.nombre, c.motivo) AS motivo_nombre, c.secciones, c.instruccion,
           DATE_FORMAT(c.plazo_en, '%Y-%m-%dT%H:%i:%s')    AS plazo_en,
           c.estado,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS por,
           DATE_FORMAT(c.creado_en, '%Y-%m-%dT%H:%i:%s')   AS creada_en
    FROM   informe_correccion c
    LEFT JOIN usuario u     ON u.id_usuario = c.id_jefe
    LEFT JOIN tmp_cat_rev m ON m.tipo = 'motivo' AND m.codigo = c.motivo
    WHERE  c.id_correccion = v_corr;

    -- 6 7 8 Catálogos del modal "Observar informe"
    SELECT k.codigo, k.nombre FROM tmp_cat_rev k WHERE k.tipo = 'motivo'  ORDER BY k.orden;
    SELECT k.codigo, k.nombre FROM tmp_cat_rev k WHERE k.tipo = 'seccion' ORDER BY k.orden;
    SELECT k.horas, k.nombre AS texto FROM tmp_cat_rev k WHERE k.tipo = 'plazo' ORDER BY k.orden;

    -- 9 Datos del informe
    SELECT b.version, b.tipo_equipo, b.marca, b.modelo, b.hora_inicio, b.hora_fin, b.duracion_min, b.contacto, b.numero_propuesta,
           DATE_FORMAT(b.fecha_envio_revision, '%Y-%m-%dT%H:%i:%s')                         AS enviado_en,
           it.resultado_global,
           (SELECT MAX(en.tolerancia) FROM informe_ensayo en WHERE en.id_informe = p_id_informe AND en.eliminado_en IS NULL AND en.tipo = 'pesaje') AS tolerancia_pesaje,
           it.tolerancia_excentricidad,
           NULLIF(TRIM(IFNULL(it.descripcion_complementaria, '')), '')                      AS descripcion_complementaria,
           it.estado_equipo_final
    FROM   tmp_rt_base b
    JOIN   informe_tecnico it ON it.id_informe = b.id_informe;

    -- 10 Ensayos (pesaje primero, luego excentricidad)
    SELECT en.tipo, en.orden, en.punto, en.nota_punto, en.carga, en.lectura, en.error, en.tolerancia, en.resultado
    FROM   informe_ensayo en
    WHERE  en.id_informe = p_id_informe AND en.eliminado_en IS NULL
    ORDER BY (en.tipo = 'excentricidad'), en.orden, en.id_ensayo;

    -- 11 Procedimiento ejecutado
    SELECT ip.orden, NULLIF(TRIM(CONCAT_WS(' — ', NULLIF(TRIM(ip.titulo), ''), NULLIF(TRIM(ip.detalle), ''))), '') AS descripcion, IF(ip.realizado = 1, 1, 0) AS realizado
    FROM   informe_procedimiento ip
    WHERE  ip.id_informe = p_id_informe AND ip.eliminado_en IS NULL
    ORDER BY ip.orden, ip.id_paso;

    -- 12 Observaciones del técnico (OBS-01…)
    SELECT NULLIF(TRIM(CONCAT_WS(' · ', NULLIF(TRIM(o.codigo), ''), NULLIF(TRIM(o.titulo), ''))), '') AS texto,
           NULLIF(TRIM(CONCAT_WS(' · ', NULLIF(TRIM(o.descripcion), ''), NULLIF(TRIM(o.ubicacion), ''), NULLIF(TRIM(o.detalle_extra), ''),
                                 IF(NULLIF(TRIM(o.nivel_afectacion), '') IS NULL, NULL, CONCAT('Afectación: ', o.nivel_afectacion)))), '') AS detalle
    FROM   informe_observacion o
    WHERE  o.id_informe = p_id_informe AND o.eliminado_en IS NULL
    ORDER BY o.orden, o.id_observacion;

    -- 13 Recomendaciones (REC-01…)
    SELECT NULLIF(TRIM(CONCAT_WS(' · ', NULLIF(TRIM(r.codigo), ''), NULLIF(TRIM(r.titulo), ''))), '') AS texto,
           NULLIF(TRIM(CONCAT_WS(' · ', NULLIF(TRIM(r.descripcion), ''), CONCAT('Prioridad ', r.prioridad), IF(NULLIF(TRIM(r.plazo), '') IS NULL, NULL, CONCAT('Plazo: ', r.plazo)))), '') AS detalle
    FROM   informe_recomendacion r
    WHERE  r.id_informe = p_id_informe AND r.eliminado_en IS NULL
    ORDER BY r.orden, r.id_recomendacion;

    DROP TEMPORARY TABLE IF EXISTS tmp_irv;
    DROP TEMPORARY TABLE IF EXISTS tmp_cat_rev;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
END$$

DELIMITER ;


-- ──────────── SP_AprobarInformeMovil ────────────
-- ============================================================
-- SP_AprobarInformeMovil  (App Mobile HU-33 — "Aprobar y liberar" el informe, Jefe de Área)
-- Es la MISMA revisión de la intranet (HU-59): delega en SP_RegistrarRevisionInforme, que vuelve a validar el checklist obligatorio (fotos, ensayos con resultado, precotización si
-- hay observaciones y procedimiento ejecutado), deja el informe REVISADO (cerrado e inmutable), envía la precotización a Comercial, registra el historial y avisa al técnico y al
-- responsable de la RQ. Aquí solo se agrega lo propio de la app:
--   · Acceso: rt_revisar + alcance de la app (regla ÁREA + ROL: SP_FijarAlcanceInformesMovil, que SP_RegistrarRevisionInforme respeta al armar su base).
--   · No se aprueba si la OS / OM ya está finalizada (estado o constancia cerrada): eso se hace desde la intranet.
--   · No se aprueba un informe OBSERVADO o con una corrección pendiente (el técnico debe atenderla).
--   · No se aprueba con una evidencia FORZADA sin revisar: primero se resuelve en Aprobaciones (HU-12).
--   p_nota: nota interna del jefe (opcional, hasta 500 caracteres).
-- Resultados (los de SP_RegistrarRevisionInforme): 1 mensaje · 2 (id_informe, estado = revisado, fecha_revision, id_precotizacion, numero_precotizacion).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AprobarInformeMovil;

DELIMITER $$

CREATE PROCEDURE SP_AprobarInformeMovil(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT,
    IN p_nota       VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_tiene    TINYINT DEFAULT 0;
    DECLARE v_existe   INT DEFAULT 0;
    DECLARE v_estado   VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_forz_sr  INT DEFAULT 0;
    DECLARE v_corr     INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_revisar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para registrar la revisión de informes.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_informe, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe indicado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_FijarAlcanceInformesMovil(p_id_usuario, v_tiene);
    IF v_tiene = 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformes(p_id_usuario, p_id_informe);
    SELECT COUNT(*), MAX(estado), IFNULL(MAX(n_forzadas_sin_revision), 0) INTO v_existe, v_estado, v_forz_sr FROM tmp_rt_base;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
    IF v_existe = 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF EXISTS (SELECT 1 FROM informe_tecnico itf JOIN orden_servicio osf ON osf.id_os = itf.id_os
               WHERE itf.id_informe = p_id_informe
                 AND (osf.estado = 'finalizada'
                      OR EXISTS (SELECT 1 FROM os_constancia kf WHERE kf.id_os = osf.id_os AND kf.clave_visita = 0 AND kf.cerrada_en IS NOT NULL))) THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'La orden ya está finalizada: se modifica o se aprueba desde la intranet.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_corr FROM informe_correccion WHERE id_informe = p_id_informe AND estado = 'pendiente' AND eliminado_en IS NULL;
    IF v_estado = 'observado' OR v_corr > 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'El informe está en corrección: el técnico debe atenderla antes de aprobarlo.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_forz_sr > 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'Tiene una evidencia forzada sin revisar: resuélvela primero en Aprobaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- La revisión de la intranet (valida el checklist, cierra el informe y avisa). Las variables del alcance siguen fijas: también arma su base con la regla de la app.
    CALL SP_RegistrarRevisionInforme(p_id_usuario, p_id_informe, p_nota);
    SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
END$$

DELIMITER ;


-- ──────────── SP_ObservarInformeMovil ────────────
-- ============================================================
-- SP_ObservarInformeMovil  (App Mobile HU-33 — "Observar informe": pedir la corrección al técnico)
-- El Jefe de Área observa un informe sin revisar: indica el motivo, las secciones afectadas, qué debe corregir y el plazo. El técnico recibe la solicitud (notificación + push) y el
-- informe queda 'observado' (pestaña "En corrección").
-- Acceso: rt_revisar + alcance de la app (regla ÁREA + ROL: SP_FijarAlcanceInformesMovil → SP_ArmarBaseInformes).
-- Validaciones (catálogo fijo: SP_ArmarCatalogoRevisionInformeMovil):
--   p_motivo ......... evidencia_insuficiente | datos_incorrectos | ensayos_inconsistentes | firma_faltante | otro
--   p_secciones ...... códigos separados por coma, al menos una y sin repetir: registro_fotografico | cabecera | ensayos | firmas
--   p_instruccion .... "Qué debe corregir": de 10 a 1000 caracteres
--   p_plazo_horas .... 4 | 24 | 48 | 72 (desde ahora, hora de Lima)
--   No se observa si la OS / OM ya está finalizada (estado o constancia cerrada): eso se hace desde la intranet.
--   El informe no puede estar revisado ni tener ya una corrección pendiente (informe bloqueado con FOR UPDATE: dos jefes a la vez, gana el primero).
-- Efectos (una transacción): informe_correccion pendiente · informe_tecnico.estado = 'observado' · evento 'observado' en el historial (auditoria_evento, categoría revisión, origen móvil)
--   · notificación al técnico "Informe observado: N°" (prioridad alta; el push sale solo).
-- Resultados: 1 mensaje · 2 (id_correccion, plazo_en ISO sin zona, notificados). Requiere la migración 121.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObservarInformeMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObservarInformeMovil(
    IN p_id_usuario  BIGINT,
    IN p_id_informe  BIGINT,
    IN p_motivo      VARCHAR(30)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_secciones   VARCHAR(200)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_instruccion VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_plazo_horas INT
)
proc: BEGIN
    DECLARE v_tiene      TINYINT DEFAULT 0;
    DECLARE v_existe     INT DEFAULT 0;
    DECLARE v_en_tx      TINYINT DEFAULT 0;
    DECLARE v_estado     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_tecnico BIGINT DEFAULT NULL;
    DECLARE v_numero_inf VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_numero_os  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_equipo     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_motivo     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_motivo_nom VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_instr      VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_secc       VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_secc_nom   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_resto      VARCHAR(260) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tok        VARCHAR(260) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_plazo_txt  VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_err        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_plazo      DATETIME;
    DECLARE v_id_corr    BIGINT DEFAULT NULL;
    DECLARE v_pend       INT DEFAULT 0;
    DECLARE v_notif      INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        IF v_en_tx = 1 THEN ROLLBACK; END IF;
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        DROP TEMPORARY TABLE IF EXISTS tmp_cat_rev;
        DROP TEMPORARY TABLE IF EXISTS tmp_sec_obs;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_revisar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para observar informes.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_informe, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe indicado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Validación de la entrada contra el catálogo fijo ──────────────────────────────────────
    CALL SP_ArmarCatalogoRevisionInformeMovil();
    DROP TEMPORARY TABLE IF EXISTS tmp_sec_obs;
    CREATE TEMPORARY TABLE tmp_sec_obs (codigo VARCHAR(30) NOT NULL) DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

    SET v_motivo = LOWER(TRIM(IFNULL(p_motivo, '')));
    SET v_instr  = TRIM(IFNULL(p_instruccion, ''));
    SET v_secc   = LOWER(REPLACE(TRIM(IFNULL(p_secciones, '')), ' ', ''));

    IF NOT EXISTS (SELECT 1 FROM tmp_cat_rev c WHERE c.tipo = 'motivo' AND c.codigo = v_motivo) THEN
        SET v_err = 'Elige el motivo de la observación.';
    ELSEIF v_secc = '' OR CHAR_LENGTH(v_secc) > 200 THEN
        SET v_err = 'Elige al menos una sección afectada.';
    ELSEIF CHAR_LENGTH(v_instr) < 10 OR CHAR_LENGTH(v_instr) > 1000 THEN
        SET v_err = 'Indica qué debe corregir el técnico (de 10 a 1000 caracteres).';
    ELSEIF NOT EXISTS (SELECT 1 FROM tmp_cat_rev c WHERE c.tipo = 'plazo' AND c.horas = IFNULL(p_plazo_horas, 0)) THEN
        SET v_err = 'Elige un plazo válido (4, 24, 48 o 72 horas).';
    END IF;

    IF v_err IS NULL THEN
        SET v_resto = CONCAT(v_secc, ',');
        WHILE v_err IS NULL AND CHAR_LENGTH(v_resto) > 0 DO
            SET v_tok   = SUBSTRING_INDEX(v_resto, ',', 1);
            SET v_resto = SUBSTRING(v_resto, CHAR_LENGTH(v_tok) + 2);
            IF NOT EXISTS (SELECT 1 FROM tmp_cat_rev c WHERE c.tipo = 'seccion' AND c.codigo = v_tok) THEN
                SET v_err = 'Alguna de las secciones indicadas no es válida.';
            ELSEIF EXISTS (SELECT 1 FROM tmp_sec_obs s WHERE s.codigo = v_tok) THEN
                SET v_err = 'Hay secciones repetidas.';
            ELSE
                INSERT INTO tmp_sec_obs (codigo) VALUES (v_tok);
            END IF;
        END WHILE;
    END IF;

    IF v_err IS NOT NULL THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_cat_rev;
        DROP TEMPORARY TABLE IF EXISTS tmp_sec_obs;
        SELECT 1 AS IdTipoMensaje, v_err AS Mensaje;
        LEAVE proc;
    END IF;

    -- Textos canónicos (en el orden del catálogo) para guardar y para el aviso al técnico
    SELECT GROUP_CONCAT(c.codigo ORDER BY c.orden SEPARATOR ','), GROUP_CONCAT(c.nombre ORDER BY c.orden SEPARATOR ', ')
      INTO v_secc, v_secc_nom
    FROM tmp_cat_rev c WHERE c.tipo = 'seccion' AND c.codigo IN (SELECT s.codigo FROM tmp_sec_obs s);
    SELECT c.nombre INTO v_motivo_nom FROM tmp_cat_rev c WHERE c.tipo = 'motivo' AND c.codigo = v_motivo LIMIT 1;
    SELECT c.nombre INTO v_plazo_txt  FROM tmp_cat_rev c WHERE c.tipo = 'plazo' AND c.horas = p_plazo_horas LIMIT 1;
    DROP TEMPORARY TABLE IF EXISTS tmp_cat_rev;
    DROP TEMPORARY TABLE IF EXISTS tmp_sec_obs;

    -- ── Alcance del jefe ─────────────────────────────────────────────────────────────────────
    CALL SP_FijarAlcanceInformesMovil(p_id_usuario, v_tiene);
    IF v_tiene = 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;
    CALL SP_ArmarBaseInformes(p_id_usuario, p_id_informe);
    SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;

    SELECT COUNT(*), MAX(estado), MAX(id_tecnico), MAX(numero_informe), MAX(numero_os), MAX(equipo)
      INTO v_existe, v_estado, v_id_tecnico, v_numero_inf, v_numero_os, v_equipo
    FROM tmp_rt_base;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_estado IN ('revisado', 'aprobado') THEN
        SELECT 1 AS IdTipoMensaje, 'El informe ya fue revisado: no se puede observar.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF EXISTS (SELECT 1 FROM informe_tecnico itf JOIN orden_servicio osf ON osf.id_os = itf.id_os
               WHERE itf.id_informe = p_id_informe
                 AND (osf.estado = 'finalizada'
                      OR EXISTS (SELECT 1 FROM os_constancia kf WHERE kf.id_os = osf.id_os AND kf.clave_visita = 0 AND kf.cerrada_en IS NOT NULL))) THEN
        SELECT 1 AS IdTipoMensaje, 'La orden ya está finalizada: se modifica o se aprueba desde la intranet.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Transacción ──────────────────────────────────────────────────────────────────────────
    START TRANSACTION;
    SET v_en_tx = 1;

    SELECT estado INTO v_estado FROM informe_tecnico WHERE id_informe = p_id_informe AND eliminado_en IS NULL FOR UPDATE;
    IF v_estado IN ('revisado', 'aprobado') THEN
        ROLLBACK;
        SET v_en_tx = 0;
        SELECT 1 AS IdTipoMensaje, 'El informe ya fue revisado: no se puede observar.' AS Mensaje;
        LEAVE proc;
    END IF;
    SELECT COUNT(*) INTO v_pend FROM informe_correccion WHERE id_informe = p_id_informe AND estado = 'pendiente' AND eliminado_en IS NULL;
    IF v_pend > 0 THEN
        ROLLBACK;
        SET v_en_tx = 0;
        SELECT 1 AS IdTipoMensaje, 'El informe ya tiene una corrección pendiente: espera a que el técnico la atienda.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_plazo = NOW() + INTERVAL p_plazo_horas HOUR;

    INSERT INTO informe_correccion (id_informe, id_jefe, motivo, secciones, instruccion, plazo_en, estado, creado_por)
    VALUES (p_id_informe, p_id_usuario, v_motivo, v_secc, v_instr, v_plazo, 'pendiente', p_id_usuario);
    SET v_id_corr = LAST_INSERT_ID();

    UPDATE informe_tecnico SET estado = 'observado', modificado_por = p_id_usuario WHERE id_informe = p_id_informe;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('informe_tecnico', p_id_informe, 'observado', v_estado, 'observado',
            LEFT(CONCAT('Observó el informe (', v_motivo_nom, ') desde la app'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('categoria', 'revision', 'origen', 'movil', 'detalle', CONCAT('Secciones: ', v_secc_nom, ' · Plazo: ', v_plazo_txt), 'nota', v_instr,
                        'idCorreccion', v_id_corr));

    IF v_id_tecnico IS NOT NULL AND v_id_tecnico <> p_id_usuario THEN
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por, prioridad_origen)
        VALUES (v_id_tecnico, 5,
                LEFT(CONCAT('Informe observado: ', IFNULL(v_numero_inf, IFNULL(v_numero_os, ''))), 150),
                LEFT(CONCAT('Tu informe de ', IFNULL(v_equipo, 'el equipo'), IF(v_numero_os IS NULL, '', CONCAT(' (', v_numero_os, ')')), ' fue observado. Motivo: ', v_motivo_nom,
                            '. Secciones: ', v_secc_nom, '. Qué corregir: ', v_instr, '. Plazo: ', DATE_FORMAT(v_plazo, '%d/%m/%Y %H:%i'), ' (', v_plazo_txt, ').'), 3000),
                'informe_tecnico', p_id_informe, NOW(), p_id_usuario, 'alta');
        SET v_notif = ROW_COUNT();
    END IF;

    COMMIT;
    SET v_en_tx = 0;

    SELECT 2 AS IdTipoMensaje, 'Informe observado. El técnico recibió la solicitud de corrección.' AS Mensaje;
    SELECT v_id_corr AS id_correccion, DATE_FORMAT(v_plazo, '%Y-%m-%dT%H:%i:%s') AS plazo_en, v_notif AS notificados;
END$$

DELIMITER ;

