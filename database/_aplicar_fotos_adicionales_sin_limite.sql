-- Fotos adicionales: sin tope por equipo y con nombre claro en las evidencias del informe. Ejecutar con Alt+X (No al aviso) y redesplegar la API.
-- Reemplaza 3 procedimientos (no crea tablas ni toca datos):
--   1) SP_RegistrarEvidenciaMovil: quita el tope de 20 fotos adicionales por equipo (el resto no cambia).
--   2) SP_ObtenerInformeRevisionMovil: en la revisión del informe (app del Jefe) la foto adicional sale como "Foto adicional N".
--   3) SP_ObtenerDetalleInformeTecnico: en el detalle del informe (intranet) etapa_nombre = "Foto adicional N" y etapa_descripcion = "Foto extra del servicio (opcional)".
-- Las fotos adicionales ya se listaban entre las evidencias del informe (el filtro es por tipo, no por código); solo faltaba su nombre.
-- Generado de database/procedures/*.sql.

-- ============================================================
-- SP_RegistrarEvidenciaMovil  (App Mobile HU-11 / HU-13 — guarda una captura del panel de evidencias · escritura)
-- Guarda UN intento de captura (foto, microvideo de encendido o lectura del QR) con el resultado de la validación IA que ya hizo el back.
--   - Acceso: SP_ContextoEquipoMovil (OS del técnico, Hard Stop) y el equipo EN EJECUCIÓN.
--   - p_codigo: una de las 9 evidencias (SP_CatalogoEvidenciasMovil). p_pagina: solo el informe a mano admite varias hojas (1 a 10).
--   - Encendido (HU-13): el microvideo dura de 3 a 5 s (se tolera 0,5 s). p_ruta_cuadro = cuadro de la imagen que analizó la IA.
--   - QR: p_qr_texto es lo que leyó la cámara; debe corresponder a ESTE equipo (N/S, código del cliente o COD TW, igual que la búsqueda por QR de la HU-07) o ser una
--     etiqueta QR de TW (enlace q.me-qr.com/… o tw.com.pe/e/…, SP_NormalizarQrMovil) vinculada a este equipo en equipo_qr: la primera lectura de una etiqueta que no
--     pertenece a nadie la vincula a este equipo; una etiqueta de OTRO equipo se rechaza.
--   - p_ia_estado = aprobada | rechazada | omitida (la IA no estuvo disponible: no bloquea) con p_ia_motivo y p_ia_json (lo que leyó).
--     Placa: si la IA leyó la serie y no coincide con la del equipo, la toma se RECHAZA aquí (la regla vive solo en este SP).
--   - Cada captura es un intento nuevo (intento = 1, 2, 3…); la última queda vigente y reemplaza a la anterior. Una toma rechazada se puede
--     aceptar a la fuerza con SP_ForzarEvidenciaMovil (HU-12).
--   - p_codigo = 'adicional' (fotos adicionales, opcionales): foto extra del servicio, sin tope por equipo; el SP le asigna el número; NO pasa por la IA
--     (queda 'omitida'), no forma parte de las 9 ni cuenta para "Guardar y volver".
--   - Deja el registro en auditoria_evento.
-- Resultados: 1 mensaje; 2 (id_evidencia, estado, motivo_rechazo, intento, coincide, numero_rq).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarEvidenciaMovil;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarEvidenciaMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_os         BIGINT,
    IN p_id_os_equipo  BIGINT,
    IN p_codigo        VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_pagina        INT,
    IN p_ruta_archivo  VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ruta_cuadro   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_duracion      DECIMAL(5,1),
    IN p_latitud       DECIMAL(10,7),
    IN p_longitud      DECIMAL(10,7),
    IN p_precision     DECIMAL(8,1),
    IN p_capturado_utc DATETIME,
    IN p_qr_texto      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ia_estado     VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ia_motivo     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ia_json       LONGTEXT     CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_eq    BIGINT;
    DECLARE v_est_eq   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_hab      TINYINT;
    DECLARE v_numero   INT;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_servicio VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_tipo  INT DEFAULT NULL;
    DECLARE v_medio    VARCHAR(6) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_pagina   INT;
    DECLARE v_serie    VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cod_tw   VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cod_cli  VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_qr       VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_motivo   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_json     LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_serie_ia VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_coincide TINYINT DEFAULT NULL;
    DECLARE v_rq       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_intento  INT DEFAULT 1;
    DECLARE v_id_evid  BIGINT;
    DECLARE v_ahora    DATETIME;
    DECLARE v_capt     DATETIME;
    DECLARE v_clave    VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_vinc_eq  BIGINT DEFAULT NULL;
    DECLARE v_vinc_cod VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_filas    INT DEFAULT 0;
    DECLARE v_vinculado TINYINT DEFAULT 0;
    DECLARE v_motivo_qr VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_estado = LOWER(TRIM(IFNULL(p_ia_estado, 'omitida')));
    IF v_estado NOT IN ('aprobada', 'rechazada', 'omitida') THEN
        SELECT 1 AS IdTipoMensaje, 'El resultado de la validación no es válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_latitud IS NOT NULL AND (p_latitud NOT BETWEEN -90 AND 90 OR p_longitud IS NULL OR p_longitud NOT BETWEEN -180 AND 180) THEN
        SELECT 1 AS IdTipoMensaje, 'La ubicación GPS no es válida.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_json = IF(p_ia_json IS NOT NULL AND JSON_VALID(p_ia_json) AND CHAR_LENGTH(p_ia_json) <= 8000, p_ia_json, NULL);
    SET v_motivo = LEFT(NULLIF(TRIM(IFNULL(p_ia_motivo, '')), ''), 300);

    SET p_codigo = LOWER(TRIM(IFNULL(p_codigo, '')));
    IF p_codigo = 'adicional' THEN
        -- Fotos adicionales: extras opcionales del servicio. No forman parte de las 9 del panel, no pasan por la IA y no cuentan para "Guardar y volver"
        SET v_id_tipo = 2, v_medio = 'foto', v_estado = 'omitida', v_json = NULL, v_motivo = NULL;
    ELSE
        CALL SP_CatalogoEvidenciasMovil();
        SELECT c.id_tipo, c.medio INTO v_id_tipo, v_medio FROM tmp_cat_evid c WHERE c.codigo = p_codigo;
        DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;
    END IF;
    IF v_id_tipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La evidencia no existe en el panel.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_pagina = IF(p_codigo = 'informe', IFNULL(p_pagina, 1), 1);
    IF v_pagina < 1 OR v_pagina > 10 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe admite hasta 10 hojas.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_medio = 'video' AND (p_duracion IS NULL OR p_duracion < 2.5 OR p_duracion > 5.5) THEN
        SELECT 1 AS IdTipoMensaje, 'El microvideo debe durar de 3 a 5 segundos.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_medio = 'qr' THEN
        SET v_qr = UPPER(TRIM(IFNULL(p_qr_texto, '')));
        IF v_qr = '' OR CHAR_LENGTH(v_qr) > 300 THEN
            SELECT 1 AS IdTipoMensaje, 'El código leído no es válido.' AS Mensaje; LEAVE proc;
        END IF;
    ELSEIF NULLIF(TRIM(IFNULL(p_ruta_archivo, '')), '') IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Falta el archivo de la captura.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_ahora = UTC_TIMESTAMP();
    SET v_capt  = v_ahora;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora + INTERVAL 5 MINUTE THEN
        SET v_capt = LEAST(p_capturado_utc, v_ahora);
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_est_eq, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    IF v_msg IS NULL AND (v_hab = 0 OR v_est_eq <> 'en_ejecucion') THEN
        SET v_msg = IF(v_est_eq = 'pausado', 'El equipo está pausado: reanúdalo para registrar evidencias.',
                       IF(v_est_eq = 'completado', 'Este equipo ya está completado.', 'El servicio ya no está en curso: no se pueden registrar evidencias.'));
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    -- Sin informe físico (la respuesta del cliente a la programación) no se toma la foto del informe a mano
    IF p_codigo = 'informe' AND EXISTS (SELECT 1 FROM orden_servicio os WHERE os.id_os = p_id_os AND os.informe_fisico = 0) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Este servicio no tiene informe físico: no se toma la foto del informe.' AS Mensaje; LEAVE proc;
    END IF;

    -- Foto adicional: el SP asigna el número (1, 2, 3…). Son opcionales y NO tienen tope por equipo
    IF p_codigo = 'adicional' THEN
        SELECT IFNULL(MAX(f.pagina), 0) + 1 INTO v_pagina
        FROM   evidencia_fotografica f
        WHERE  f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'adicional' AND f.eliminado_en IS NULL;
    END IF;

    SELECT NULLIF(TRIM(ec.num_serie), ''), ec.codigo_tw, NULLIF(ec.codigo_cliente, '') INTO v_serie, v_cod_tw, v_cod_cli
    FROM   equipo_cliente ec WHERE ec.id_equipo = v_id_eq;
    SELECT rq.numero INTO v_rq
    FROM   orden_servicio os
    JOIN   expediente_digital ed ON ed.id_expediente = os.id_expediente
    JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
    WHERE  os.id_os = p_id_os LIMIT 1;

    -- Reglas propias de cada evidencia
    IF v_medio = 'qr' THEN
        SET v_coincide = IF(UPPER(IFNULL(v_serie, '')) = v_qr OR UPPER(IFNULL(v_cod_cli, '')) = v_qr OR UPPER(IFNULL(v_cod_tw, '')) = v_qr
                            OR (CHAR_LENGTH(IFNULL(v_cod_tw, '')) >= 5 AND LOCATE(UPPER(v_cod_tw), v_qr) > 0)
                            OR (CHAR_LENGTH(IFNULL(v_cod_cli, '')) >= 5 AND LOCATE(UPPER(v_cod_cli), v_qr) > 0), 1, 0);
        -- Etiqueta QR de TW (enlace corto q.me-qr.com/… o tw.com.pe/e/…): no trae el código del equipo, así que se reconoce por su clave (SP_NormalizarQrMovil).
        -- Si ya está vinculada a ESTE equipo, coincide; si no pertenece a nadie, queda vinculada a este equipo (primera lectura); si es de otro, se rechaza.
        IF v_coincide = 0 THEN
            CALL SP_NormalizarQrMovil(p_qr_texto, v_clave);
            IF v_clave IS NOT NULL THEN
                SELECT q.id_equipo INTO v_vinc_eq FROM equipo_qr q WHERE q.clave = v_clave AND q.eliminado_en IS NULL LIMIT 1;
                IF v_vinc_eq IS NULL THEN
                    INSERT IGNORE INTO equipo_qr (id_equipo, clave, texto, creado_por) VALUES (v_id_eq, v_clave, LEFT(TRIM(p_qr_texto), 300), p_id_usuario);
                    SET v_filas = ROW_COUNT();
                    SELECT q.id_equipo INTO v_vinc_eq FROM equipo_qr q WHERE q.clave = v_clave AND q.eliminado_en IS NULL LIMIT 1;
                    SET v_vinculado = IF(v_filas = 1, 1, 0);
                END IF;
                IF v_vinc_eq = v_id_eq THEN
                    SET v_coincide = 1;
                ELSE
                    SELECT COALESCE(NULLIF(ec.codigo_cliente, ''), NULLIF(ec.codigo_tw, ''), ec.num_serie) INTO v_vinc_cod FROM equipo_cliente ec WHERE ec.id_equipo = v_vinc_eq;
                    SET v_motivo_qr = LEFT(CONCAT('Este QR ya pertenece a otro equipo (', IFNULL(v_vinc_cod, 'sin código'), '). Escanea la etiqueta del equipo que estás trabajando.'), 300);
                END IF;
            END IF;
        END IF;
        SET v_estado = IF(v_coincide = 1, 'aprobada', 'rechazada');
        SET v_motivo = IF(v_coincide = 1, NULL, COALESCE(v_motivo_qr, 'El QR leído no corresponde a este equipo. Escanea la etiqueta del equipo que estás trabajando.'));
        SET v_json = JSON_OBJECT('qr', LEFT(TRIM(p_qr_texto), 300), 'vinculado', v_vinculado = 1);
        SET p_ruta_archivo = 'qr://leido';
    ELSEIF p_codigo = 'placa' AND v_estado = 'aprobada' AND v_json IS NOT NULL THEN
        SET v_serie_ia = NULLIF(UPPER(REGEXP_REPLACE(IFNULL(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.serie')), ''), '[^A-Za-z0-9]', '')), '');
        IF v_serie_ia IS NOT NULL AND v_serie IS NOT NULL THEN
            SET v_coincide = IF(v_serie_ia = UPPER(REGEXP_REPLACE(v_serie, '[^A-Za-z0-9]', '')), 1, 0);
            IF v_coincide = 0 THEN
                SET v_estado = 'rechazada';
                SET v_motivo = LEFT(CONCAT('La serie de la placa (', JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.serie')), ') no coincide con la del equipo (', v_serie, ').'), 300);
            END IF;
        END IF;
    END IF;
    IF v_estado = 'rechazada' AND v_motivo IS NULL THEN SET v_motivo = 'La IA no pudo validar la toma. Repite la foto con mejor luz y enfoque.'; END IF;
    IF v_estado <> 'rechazada' THEN SET v_motivo = NULL; END IF;

    -- Intento nuevo: el último queda vigente y reemplaza al anterior de esa evidencia (y página)
    SELECT IFNULL(MAX(f.intento), 0) + 1 INTO v_intento
    FROM   evidencia_fotografica f
    WHERE  f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = p_codigo AND f.pagina = v_pagina AND f.eliminado_en IS NULL;
    UPDATE evidencia_fotografica SET vigente = 0
    WHERE  id_os = p_id_os AND id_equipo = v_id_eq AND codigo = p_codigo AND pagina = v_pagina AND vigente = 1 AND eliminado_en IS NULL;

    INSERT INTO evidencia_fotografica (id_os, id_equipo, id_usuario, id_tipo_evidencia, url_archivo, latitud, longitud, timestamp_captura, validacion_ia,
                                       override_aprobado, codigo, pagina, es_video, duracion_seg, precision_m, intento, vigente, motivo_rechazo_ia, resultado_ia,
                                       ruta_cuadro, creado_por)
    VALUES (p_id_os, v_id_eq, p_id_usuario, v_id_tipo, IFNULL(NULLIF(TRIM(p_ruta_archivo), ''), 'qr://leido'), p_latitud, p_longitud, v_capt, v_estado,
            0, p_codigo, v_pagina, IF(v_medio = 'video', 1, 0), IF(v_medio = 'video', p_duracion, NULL), p_precision, v_intento, 1, v_motivo, v_json,
            NULLIF(TRIM(IFNULL(p_ruta_cuadro, '')), ''), p_id_usuario);
    SET v_id_evid = LAST_INSERT_ID();

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('os_equipo', p_id_os_equipo, 'registrar_evidencia', NULL, v_estado,
            LEFT(CONCAT('Evidencia ', p_codigo, IF(v_pagina > 1, CONCAT(' (hoja ', v_pagina, ')'), ''), ' de ', v_num_os, ' · intento ', v_intento, ': ', v_estado,
                        IF(v_motivo IS NULL, '', CONCAT('. ', v_motivo))), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('id_evidencia', v_id_evid, 'codigo', p_codigo, 'intento', v_intento, 'resultado', v_estado));

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           CASE WHEN v_medio = 'qr' AND v_estado = 'aprobada' THEN IF(v_vinculado = 1, 'QR leído y vinculado a este equipo.', 'QR del equipo leído.')
                WHEN v_medio = 'qr' THEN 'El QR no corresponde a este equipo.'
                WHEN p_codigo = 'adicional' THEN 'Foto adicional guardada.'
                ELSE CASE v_estado WHEN 'aprobada' THEN 'Evidencia guardada y validada por la IA.'
                         WHEN 'omitida'  THEN 'Evidencia guardada (la IA no estuvo disponible para validarla).'
                         ELSE 'La IA rechazó la toma.' END END AS Mensaje;
    SELECT v_id_evid AS id_evidencia, v_estado AS estado, v_motivo AS motivo_rechazo, v_intento AS intento, v_coincide AS coincide, v_rq AS numero_rq;
END$$

DELIMITER ;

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
--   estado: por_revisar | en_correccion | aprobado (la misma pestaña de la lista).
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 validaciones · 4 evidencias · 5 corrección pendiente (0 o 1 fila) · 6 motivos · 7 secciones · 8 plazos ·
--   9 datos del informe (1 fila) · 10 ensayos · 11 procedimiento ejecutado · 12 observaciones · 13 recomendaciones. Los resultados 9 a 13 salen de las MISMAS fuentes del detalle de la intranet
--   (SP_ObtenerDetalleInformeTecnico: tmp_rt_base, informe_tecnico, informe_ensayo, informe_procedimiento, informe_observacion, informe_recomendacion). La tolerancia de pesaje no es un dato del informe:
--   es la mayor tolerancia de sus puntos de pesaje. Fechas: ISO sin zona (hora de Lima).
-- Requiere las migraciones 93, 101, 113 y 121.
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

    -- Firmas del informe (HU-17): el estado exacto lo arma SP_ArmarFirmasOsMovil, una sola vez
    CALL SP_ArmarFirmasOsMovil(v_id_os, v_f_horas, v_f_vence, v_f_seg, v_f_ninf, v_f_ncomp, v_f_nfirm, v_f_nresp, v_f_nok, v_f_listo);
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
           IF(f.es_video = 1, 'Video de encendido', IF(f.codigo = 'adicional', CONCAT('Foto adicional ', f.pagina), IFNULL(tf.String1, 'Evidencia'))) AS etiqueta,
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

-- HU-57 (Sprint 5) Revisión Técnica: modal "Detalle del Servicio Técnico" y pantalla de edición (HU-58).
-- Acceso: rt_bandeja (y el informe debe estar en el alcance del usuario, ver SP_ArmarBaseInformes).
-- Resultados:
--   1 mensaje
--   2 cabecera: Resumen (tarjetas, información general, validaciones —incluida la rendición de viáticos de la OS: rendicion_estado
--     abierta | cerrada | sin_programacion, rendicion_saldo, rendicion_tipo reembolso | devolucion | cuadrado, gastos_por_revisar—,
--     diagnóstico, trazabilidad), resultado global de los
--     ensayos, descripción complementaria, precotización (cabecera) y acciones permitidas
--   3 procedimiento ejecutado · 4 ensayos · 5 observaciones · 6 recomendaciones · 7 fotos · 8 ítems de la precotización
--   9 historial reciente (5 últimos eventos; el completo está en SP_ObtenerHistorialInforme)
-- Informe Complementario (23/11/2026): el informe del técnico es INMUTABLE (puede_editar y puede_registrar_precotizacion quedan siempre en 0).
--   La cabecera trae id_informe_complementario / tiene_complementario / estado_complementario y puede_generar_complementario.
--   Los ítems de precotización (resultado 8) son los de la precotización vigente: la del complementario o, si es anterior al cambio, la del original.
-- PDF del informe del técnico (24/11/2026): también lo usa GET /informes/{id}/pdf. Acceso con SP_ArmarBaseInformeAcceso: rt_bandeja con el informe en su
--   alcance, o precot_ver (Comercial) si una precotización del informe o de su complementario está en su alcance (solo lectura, sin acciones).
--   url_pdf: el que dejó la app o, si no hay, el endpoint del PDF. La cabecera trae además lo que el técnico cargó en la app: N° de informe, quién
--   atendió en planta, detalle del servicio (JSON), comentario de las pruebas y diagnóstico final.
-- HU-55 (24/11/2026, requiere la migración 127): via (app · intranet) y, solo con via = 'intranet', id_registrado_por, registrado_por (nombre de quien lo
--   registró en nombre del técnico) y fecha_registro (primera vez, hora de Lima).
DROP PROCEDURE IF EXISTS SP_ObtenerDetalleInformeTecnico;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDetalleInformeTecnico(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT
)
proc: BEGIN
    DECLARE v_editar  TINYINT DEFAULT 0;
    DECLARE v_revisar TINYINT DEFAULT 0;
    DECLARE v_existe  INT DEFAULT 0;
    DECLARE v_id_os       BIGINT;
    DECLARE v_prog        BIGINT;
    DECLARE v_id_rend     BIGINT;
    DECLARE v_rend_estado VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_rend_saldo  DECIMAL(12,2);
    DECLARE v_rend_tipo   VARCHAR(12)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_gastos_rev  INT DEFAULT 0;
    DECLARE v_acceso      VARCHAR(10)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 AND FN_PermisoAccion(p_id_usuario, 'precot_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformeAcceso(p_id_usuario, p_id_informe, v_acceso);
    -- Comercial solo lee: sin acciones
    SET v_editar  = IF(v_acceso = 'rt', FN_PermisoAccion(p_id_usuario, 'rt_editar'), 0);
    SET v_revisar = IF(v_acceso = 'rt', FN_PermisoAccion(p_id_usuario, 'rt_revisar'), 0);
    SELECT COUNT(*) INTO v_existe FROM tmp_rt_base;
    IF v_existe = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Rendición de viáticos de la OS (Resumen de Validaciones): abierta | cerrada | sin_programacion, saldo, tipo y gastos por revisar
    SELECT MAX(id_os) INTO v_id_os FROM tmp_rt_base;
    SELECT MAX(id_programacion) INTO v_prog
    FROM programacion WHERE id_os = v_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;
    IF v_prog IS NULL THEN
        SET v_rend_estado = 'sin_programacion';
    ELSE
        SELECT MAX(id_rendicion) INTO v_id_rend FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL;
        IF v_id_rend IS NOT NULL THEN
            SELECT 'cerrada', saldo, tipo_saldo INTO v_rend_estado, v_rend_saldo, v_rend_tipo
            FROM programacion_rendicion WHERE id_rendicion = v_id_rend;
        ELSE
            SELECT IFNULL(SUM(IF(g.tipo = 'gasto_solicitado' AND g.estado <> 'rechazado', g.monto, 0)), 0)
                 - IFNULL(SUM(IF(g.tipo = 'viatico_asignado', g.monto, 0)), 0)
              INTO v_rend_saldo
            FROM gasto_viatico g
            WHERE g.eliminado_en IS NULL AND g.tipo IN ('viatico_asignado', 'gasto_solicitado')
              AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = v_id_os));
            SET v_rend_estado = 'abierta';
            SET v_rend_tipo = CASE WHEN v_rend_saldo > 0 THEN 'reembolso' WHEN v_rend_saldo < 0 THEN 'devolucion' ELSE 'cuadrado' END;
        END IF;
    END IF;
    SELECT COUNT(*) INTO v_gastos_rev
    FROM gasto_viatico
    WHERE id_os = v_id_os AND tipo = 'gasto_solicitado' AND estado IN ('pendiente', 'observado') AND eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Cabecera
    SELECT b.id_informe, b.numero_informe, b.version, b.estado, b.grupo_estado,
           CASE b.grupo_estado
               WHEN 'pendiente_revision'          THEN CASE b.estado WHEN 'en_revision' THEN 'En revisión' WHEN 'observado' THEN 'Observado'
                                                                     ELSE 'Pendiente de revisión' END
               WHEN 'revisado_sin_complementario' THEN 'Revisado'
               ELSE 'Revisado con complementario' END                  AS estado_label,
           COALESCE(b.url_pdf, CONCAT('/api/servicio-tecnico/informes/', b.id_informe, '/pdf')) AS url_pdf,
           b.id_os, b.numero_os, b.tipo_os,
           b.id_cliente, b.razon_social, b.ruc, b.id_sede, b.sede,
           b.id_equipo, b.equipo, b.codigo_tw, b.numero_serie, b.marca, b.modelo, b.tipo_equipo,
           b.id_tipo_servicio, b.tipo_servicio,
           b.id_tecnico, b.tecnico,
           b.fecha_ejecucion, b.hora_inicio, b.hora_fin, b.duracion_min,
           b.id_propuesta, b.numero_propuesta, b.version_propuesta,
           b.id_requerimiento, b.numero_rq, b.contacto,
           b.diagnostico,
           -- Validaciones
           b.n_fotos, b.n_fotos_validas, b.n_ensayos, b.n_ensayos_sin_resultado, b.n_ensayos_no_conformes,
           b.n_observaciones, b.n_recomendaciones, b.n_pasos, b.n_pasos_realizados,
           IF(b.n_pasos = 0, NULL, ROUND(100 * b.n_pasos_realizados / b.n_pasos, 0)) AS porcentaje_procedimiento,
           CASE WHEN b.n_ensayos = 0 THEN 'sin_registro'
                WHEN b.n_ensayos_sin_resultado > 0 THEN 'incompletos'
                ELSE 'completos' END                                   AS estado_ensayos,
           CASE WHEN b.id_propuesta_derivada IS NOT NULL THEN 'convertida'
                WHEN IFNULL(b.n_items_precot, 0) > 0 THEN 'precotizacion_enviada'
                ELSE 'no_aplica' END                                   AS oportunidad_comercial,
           v_rend_estado AS rendicion_estado, v_rend_saldo AS rendicion_saldo, v_rend_tipo AS rendicion_tipo, v_gastos_rev AS gastos_por_revisar,
           -- Resultado global de los ensayos
           it.normativa, it.patron_ensayo, it.tolerancia_excentricidad, it.resultado_global,
           it.error_maximo, it.error_maximo_detalle, it.incertidumbre, it.factor_k, it.decision_tecnica,
           it.descripcion_complementaria,
           -- Lo que cargó el técnico en la cabecera del informe de la app
           it.numero_informe                                            AS numero_informe_tecnico,
           it.generado_en                                               AS informe_generado_en,
           COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), ct.nombres) AS responsable_nombre,
           COALESCE(NULLIF(TRIM(it.responsable_cargo), ''), ct.cargo)    AS responsable_cargo,
           COALESCE(NULLIF(TRIM(it.responsable_telefono), ''), NULLIF(TRIM(ct.telefono_movil), '')) AS responsable_telefono,
           it.detalle_servicio, it.comentario_pruebas, it.severidad_general, it.estado_equipo_final,
           IFNULL(it.rev_jefatura, 0) AS rev_jefatura, IFNULL(it.requiere_precotizacion, 0) AS requiere_precotizacion,
           IFNULL(it.segunda_visita, 0) AS segunda_visita, IFNULL(it.aplica_garantia, 0) AS aplica_garantia,
           it.error_critico_motivo AS error_critico,
           -- HU-55 (migración 127): registrado desde la intranet en nombre del técnico. registrado_en está en UTC → hora de Lima
           it.via,
           IF(it.via = 'intranet', it.id_registrado_por, NULL)          AS id_registrado_por,
           IF(it.via = 'intranet', NULLIF(TRIM(CONCAT(IFNULL(urg.nombre, ''), ' ', IFNULL(urg.apellido, ''))), ''), NULL) AS registrado_por,
           IF(it.via = 'intranet' AND it.registrado_en IS NOT NULL, CONVERT_TZ(it.registrado_en, '+00:00', '-05:00'), NULL) AS fecha_registro,
           -- Trazabilidad
           b.fecha_envio_revision, b.fecha_inicio_revision, b.fecha_revision, b.id_revisor, b.revisor, b.nota_revision,
           b.horas_espera, b.sla_horas, b.sla_vencido,
           b.id_precotizacion, b.numero_precot, b.estado_precot, b.fecha_precot, b.autor_precot, b.n_items_precot,
           pc.nota_supervisor                                          AS nota_precotizacion,
           b.id_propuesta_derivada, b.numero_propuesta_derivada, b.version_propuesta_derivada, b.estado_propuesta_derivada,
           -- Informe complementario
           b.id_complementario                                          AS id_informe_complementario,
           b.numero_complementario                                      AS numero_complementario,
           b.estado_complementario,
           (b.estado_complementario = 'complementario')                 AS tiene_complementario,
           -- Acciones (el informe del técnico es inmutable: se corrige con un complementario)
           0                                                            AS puede_editar,
           0                                                            AS puede_registrar_precotizacion,
           (v_editar = 1 AND b.estado NOT IN ('revisado', 'aprobado') AND b.id_complementario IS NULL)  AS puede_generar_complementario,
           (v_revisar = 1 AND b.estado NOT IN ('revisado', 'aprobado')
            AND IFNULL(b.estado_complementario, '') <> 'borrador')                                        AS puede_registrar_revision,
           CASE WHEN b.estado IN ('revisado', 'aprobado') THEN NULL
                WHEN b.estado_complementario = 'borrador'
                    THEN 'Tienes un informe complementario sin guardar. Guárdalo o descártalo antes de marcar el informe como revisado.'
                ELSE NULL END                                          AS mensaje_bloqueo,
           CASE WHEN b.estado IN ('revisado', 'aprobado') THEN NULL
                WHEN b.estado_complementario = 'borrador' THEN 'continuar_complementario'
                ELSE 'registrar_revision' END                          AS accion_principal
    FROM tmp_rt_base b
    JOIN informe_tecnico it       ON it.id_informe = b.id_informe
    LEFT JOIN orden_servicio os   ON os.id_os = b.id_os
    LEFT JOIN contacto_cliente ct ON ct.id_contacto = os.id_contacto
    LEFT JOIN usuario urg         ON urg.id_usuario = it.id_registrado_por
    LEFT JOIN precotizacion pc    ON pc.id_precotizacion = b.id_precotizacion;

    -- 3. Procedimiento ejecutado
    SELECT ip.id_paso, ip.orden, ip.titulo, ip.detalle, ip.realizado, ip.nota, ip.origen
    FROM informe_procedimiento ip
    WHERE ip.id_informe = p_id_informe AND ip.eliminado_en IS NULL
    ORDER BY ip.orden, ip.id_paso;

    -- 4. Ensayos
    SELECT en.id_ensayo, en.tipo, en.orden, en.punto, en.nota_punto, en.carga, en.lectura, en.error, en.tolerancia,
           en.resultado,
           CASE en.resultado WHEN 'conforme'    THEN IF(en.tipo = 'pesaje', 'Dentro', 'Conforme')
                             WHEN 'no_conforme' THEN IF(en.tipo = 'pesaje', 'Fuera', 'No conforme') END AS resultado_label,
           en.origen
    FROM informe_ensayo en
    WHERE en.id_informe = p_id_informe AND en.eliminado_en IS NULL
    ORDER BY (en.tipo = 'excentricidad'), en.orden, en.id_ensayo;

    -- 5. Observaciones
    SELECT o.id_observacion, o.codigo, o.orden, o.titulo, o.descripcion, o.ubicacion, o.detalle_extra,
           o.nivel_afectacion, o.id_evidencia, f.url_archivo AS url_foto, o.origen
    FROM informe_observacion o
    LEFT JOIN evidencia_fotografica f ON f.id_evidencia = o.id_evidencia AND f.eliminado_en IS NULL
    WHERE o.id_informe = p_id_informe AND o.eliminado_en IS NULL
    ORDER BY o.orden, o.id_observacion;

    -- 6. Recomendaciones
    SELECT r.id_recomendacion, r.codigo, r.orden, r.titulo, r.descripcion, r.prioridad, r.plazo,
           r.id_observacion, o.codigo AS codigo_observacion, r.origen
    FROM informe_recomendacion r
    LEFT JOIN informe_observacion o ON o.id_observacion = r.id_observacion AND o.eliminado_en IS NULL
    WHERE r.id_informe = p_id_informe AND r.eliminado_en IS NULL
    ORDER BY r.orden, r.id_recomendacion;

    -- 7. Fotos (subidas desde la app; solo lectura)
    --    etapa / etapa_nombre / etapa_descripcion: la etapa del registro fotográfico de la app (placa, inicial, prueba…) con el mismo nombre y
    --    descripción que muestra el móvil (SP_CatalogoEvidenciasMovil). La app no guarda una descripción propia por foto.
    CALL SP_CatalogoEvidenciasMovil();
    SELECT f.id_evidencia, f.url_archivo, f.descripcion,
           f.codigo                                           AS etapa,
           COALESCE(ce.nombre, IF(f.codigo = 'falla', 'Falla', NULL), IF(f.codigo = 'adicional', CONCAT('Foto adicional ', f.pagina), NULL)) AS etapa_nombre,
           COALESCE(ce.descripcion, IF(f.codigo = 'adicional', 'Foto extra del servicio (opcional)', NULL)) AS etapa_descripcion,
           tf.String2                                         AS momento,
           IF(f.es_video = 1, 'Video de encendido', tf.String1) AS momento_label,
           CONVERT_TZ(f.timestamp_captura, '+00:00', '-05:00') AS fecha_captura,   -- hora de Lima
           f.latitud, f.longitud, (f.latitud IS NOT NULL AND f.longitud IS NOT NULL) AS georreferenciada,
           f.validacion_ia,
           f.es_video,
           IF(f.override_aprobado = 1, 1, 0)                  AS forzada,           -- HU-12: la IA la rechazó y el técnico la aceptó con un motivo
           f.motivo_forzado, f.motivo_rechazo_ia,
           NULLIF(TRIM(CONCAT(IFNULL(uf.nombre, ''), ' ', IFNULL(uf.apellido, ''))), '') AS forzada_por,
           IF(f.forzada_en IS NULL, NULL, CONVERT_TZ(f.forzada_en, '+00:00', '-05:00')) AS forzada_en,
           COALESCE(f.id_observacion, o.id_observacion)       AS id_observacion,
           COALESCE(ov.codigo, o.codigo)                      AS codigo_observacion
    FROM evidencia_fotografica f
    JOIN tmp_rt_base b ON b.id_informe = p_id_informe
    LEFT JOIN tabla_maestra tf ON tf.IdMaestro = 30 AND tf.IdEmpresa = 1 AND tf.Num1 = f.id_tipo_evidencia
    LEFT JOIN usuario uf ON uf.id_usuario = f.id_usuario_override
    LEFT JOIN informe_observacion ov ON ov.id_observacion = f.id_observacion AND ov.eliminado_en IS NULL
    LEFT JOIN informe_observacion o  ON o.id_evidencia = f.id_evidencia AND o.id_informe = p_id_informe AND o.eliminado_en IS NULL
    LEFT JOIN tmp_cat_evid ce        ON ce.codigo = f.codigo
    WHERE f.eliminado_en IS NULL AND f.id_tipo_evidencia NOT IN (6, 7)
      AND f.url_archivo NOT LIKE 'qr://%' AND IFNULL(f.vigente, 1) = 1   -- sin las lecturas del QR (no tienen archivo) ni los intentos descartados por retoma
      AND (f.id_informe = p_id_informe
           OR (f.id_informe IS NULL AND f.id_os = b.id_os AND (f.id_equipo = b.id_equipo OR f.id_equipo IS NULL)))
    ORDER BY f.timestamp_captura, f.id_evidencia;
    DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;

    -- 8. Ítems de la precotización
    SELECT pi.id_item, pi.orden, pi.concepto, pi.codigo, pi.id_suministro, pi.descripcion_tecnica, pi.cantidad, pi.unidad,
           pi.prioridad, pi.id_observacion, o.codigo AS codigo_observacion
    FROM precotizacion_item pi
    JOIN tmp_rt_base b ON b.id_precotizacion = pi.id_precotizacion
    LEFT JOIN informe_observacion o ON o.id_observacion = pi.id_observacion AND o.eliminado_en IS NULL
    WHERE pi.eliminado_en IS NULL
    ORDER BY pi.orden, pi.id_item;

    -- 9. Historial reciente
    SELECT a.id_auditoria, a.accion, a.descripcion, a.registrado_en AS fecha,
           IF(a.id_usuario IS NULL, 'Sistema', TRIM(CONCAT(u.nombre, ' ', u.apellido))) AS usuario
    FROM auditoria_evento a
    LEFT JOIN usuario u ON u.id_usuario = a.id_usuario
    WHERE a.entidad_tipo = 'informe_tecnico' AND a.id_entidad = p_id_informe
    ORDER BY a.registrado_en DESC, a.id_auditoria DESC
    LIMIT 5;

    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
END$$

DELIMITER ;


-- Verificación (solo lectura): debe devolver 3 filas con actualizado = 1
SELECT ROUTINE_NAME AS procedimiento,
       CASE ROUTINE_NAME
            WHEN 'SP_RegistrarEvidenciaMovil'       THEN ROUTINE_DEFINITION NOT LIKE '%hasta 20 fotos adicionales%'
            WHEN 'SP_ObtenerInformeRevisionMovil'   THEN ROUTINE_DEFINITION LIKE '%Foto adicional%'
            WHEN 'SP_ObtenerDetalleInformeTecnico'  THEN ROUTINE_DEFINITION LIKE '%Foto adicional%'
       END AS actualizado
FROM   information_schema.ROUTINES
WHERE  ROUTINE_SCHEMA = DATABASE()
  AND  ROUTINE_NAME IN ('SP_RegistrarEvidenciaMovil', 'SP_ObtenerInformeRevisionMovil', 'SP_ObtenerDetalleInformeTecnico');
