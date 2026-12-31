-- ============================================================
-- SP_GuardarEspecificacionesEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · el técnico ajusta Cap. máx, d y e · escritura)
-- El técnico puede corregir la capacidad máxima, la división de escala (d) y la de verificación (e) del equipo evaluado. A diferencia de los servicios, el cambio
-- se guarda SOLO en la evaluación (evaluacion_equipo_informe): NO modifica equipo_cliente; la intranet corrige la ficha del equipo cuando lo decida.
--   - Acceso: SP_ContextoEvaluacionEquipoMovil (responsable o apoyo, evaluación EN EJECUCIÓN) y el informe del equipo sin generar.
--   - p_capacidad, p_d y p_e llegan en kg, mayores que 0, con hasta 4 decimales; d <= e <= capacidad.
--   - Si los valores nuevos son iguales a los vigentes: no hace nada (idempotente: la app puede reenviarlo sin señal). Si vuelven a los del equipo, se quita el ajuste.
--     Si difieren de los del equipo, el motivo es obligatorio (3 a 200 caracteres).
--   - Con ensayos ya guardados, la etapa de Ensayos se REABRE (ensayos_por_recalcular = 1): el técnico debe volver a guardarlos, y ahí el servidor recalcula error y EMP
--     con los valores nuevos (SP_GuardarEnsayosEvaluacionEquipoMovil). Así nunca queda un informe con E/EMP calculados con otra capacidad.
--   - Deja constancia en evaluacion_historial (ajuste_especificaciones), en auditoria_evento y AVISA (notificación del sistema) a quien emitió la evaluación y a Jefatura
--     de Servicio Técnico (SP_ArmarAprobadoresMovil), con el valor anterior, el nuevo y el motivo.
--   - p_capturado_utc: hora del teléfono (UTC) cuando se guardó sin señal; solo se respeta si no es futura ni de más de 24 h.
-- Resultados: 1 mensaje; 2 (cambios, notificados, reabre_ensayos).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarEspecificacionesEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarEspecificacionesEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_capacidad     DECIMAL(14,4),
    IN p_d             DECIMAL(14,4),
    IN p_e             DECIMAL(14,4),
    IN p_motivo        VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_capturado_utc DATETIME
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_unidad   VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_m_cap    DECIMAL(14,4);
    DECLARE v_m_d      DECIMAL(14,4);
    DECLARE v_m_e      DECIMAL(14,4);
    DECLARE v_o_cap    DECIMAL(14,4);
    DECLARE v_o_d      DECIMAL(14,4);
    DECLARE v_o_e      DECIMAL(14,4);
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_motivo   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cambia_c TINYINT DEFAULT 0;
    DECLARE v_cambia_d TINYINT DEFAULT 0;
    DECLARE v_cambia_e TINYINT DEFAULT 0;
    DECLARE v_vuelve   TINYINT DEFAULT 0;
    DECLARE v_con_ens  TINYINT DEFAULT 0;
    DECLARE v_emisor   BIGINT DEFAULT NULL;
    DECLARE v_codigo   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nom_tec  VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_t_cap    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_t_d      VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_t_e      VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_detalle  VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT '';
    DECLARE v_texto    VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ahora_utc DATETIME;
    DECLARE v_capt_utc  DATETIME;
    DECLARE v_fecha_lima DATETIME;
    DECLARE v_notif    INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        DROP TEMPORARY TABLE IF EXISTS tmp_destino_specs_eval;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_capacidad IS NULL OR p_d IS NULL OR p_e IS NULL OR p_capacidad <= 0 OR p_d <= 0 OR p_e <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La capacidad, d y e deben ser mayores que 0.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_capacidad > 100000000 OR p_d > 100000000 OR p_e > 100000000 THEN
        SELECT 1 AS IdTipoMensaje, 'Revisa los valores: son demasiado grandes.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_d > p_e THEN
        SELECT 1 AS IdTipoMensaje, 'La división de verificación (e) no puede ser menor que d.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_e > p_capacidad THEN
        SELECT 1 AS IdTipoMensaje, 'La división de verificación (e) no puede ser mayor que la capacidad.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_motivo = NULLIF(TRIM(IFNULL(p_motivo, '')), '');
    IF v_motivo IS NOT NULL AND CHAR_LENGTH(v_motivo) > 200 THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo puede tener hasta 200 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    -- Valores VIGENTES (ya con el ajuste de la evaluación, si lo hay)
    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;

    -- Valores ORIGINALES: los guardados al primer ajuste o, si nunca se ajustó, los del equipo
    CALL SP_EspecEquipoMovil(p_id_equipo, v_clase, v_unidad, v_m_cap, v_m_d, v_m_e);
    SELECT IFNULL(i.cap_max_original, v_m_cap), IFNULL(i.d_original, v_m_d), IFNULL(i.e_original, v_m_e)
    INTO   v_o_cap, v_o_d, v_o_e
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_informe_eval = v_informe;

    SET v_cambia_c = IF(v_cap IS NULL OR ABS(p_capacidad - v_cap) >= 0.00005, 1, 0),
        v_cambia_d = IF(v_d   IS NULL OR ABS(p_d - v_d)           >= 0.00005, 1, 0),
        v_cambia_e = IF(v_e   IS NULL OR ABS(p_e - v_e)           >= 0.00005, 1, 0);
    IF v_cambia_c + v_cambia_d + v_cambia_e = 0 THEN
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, 'Sin cambios en la capacidad, d ni e.' AS Mensaje;
        SELECT 0 AS cambios, 0 AS notificados, 0 AS reabre_ensayos;
        LEAVE proc;
    END IF;

    SET v_vuelve = IF(v_o_cap IS NOT NULL AND v_o_d IS NOT NULL AND v_o_e IS NOT NULL
                      AND ABS(p_capacidad - v_o_cap) < 0.00005 AND ABS(p_d - v_o_d) < 0.00005 AND ABS(p_e - v_o_e) < 0.00005, 1, 0);
    IF v_vuelve = 0 AND (v_motivo IS NULL OR CHAR_LENGTH(v_motivo) < 3) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo del cambio (mínimo 3 caracteres).' AS Mensaje; LEAVE proc;
    END IF;

    -- Hora del cambio: la del servidor, salvo una guardada sin señal (la del teléfono, sin futuro ni más de 24 h)
    SET v_ahora_utc = UTC_TIMESTAMP();
    SET v_capt_utc  = v_ahora_utc;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora_utc - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora_utc + INTERVAL 5 MINUTE THEN
        SET v_capt_utc = LEAST(p_capturado_utc, v_ahora_utc);
    END IF;
    SET v_fecha_lima = v_capt_utc - INTERVAL 5 HOUR;

    SELECT IF(COUNT(*) > 0, 1, 0) INTO v_con_ens
    FROM   evaluacion_equipo_ensayo n
    WHERE  n.id_informe_eval = v_informe AND n.eliminado_en IS NULL;

    IF v_vuelve = 1 THEN
        UPDATE evaluacion_equipo_informe
        SET    cap_max_ajustada = NULL, d_ajustada = NULL, e_ajustada = NULL, cap_max_original = NULL, d_original = NULL, e_original = NULL,
               ajuste_motivo = NULL, ajuste_specs_por = NULL, ajuste_specs_en = NULL,
               ensayos_por_recalcular = IF(v_con_ens = 1, 1, ensayos_por_recalcular),
               ensayos_finalizado_en = IF(v_con_ens = 1, NULL, ensayos_finalizado_en),
               modificado_por = p_id_usuario
        WHERE  id_informe_eval = v_informe;
    ELSE
        UPDATE evaluacion_equipo_informe
        SET    cap_max_original = v_o_cap, d_original = v_o_d, e_original = v_o_e,
               cap_max_ajustada = p_capacidad, d_ajustada = p_d, e_ajustada = p_e,
               ajuste_motivo = v_motivo, ajuste_specs_por = p_id_usuario, ajuste_specs_en = v_fecha_lima,
               ensayos_por_recalcular = IF(v_con_ens = 1, 1, ensayos_por_recalcular),
               ensayos_finalizado_en = IF(v_con_ens = 1, NULL, ensayos_finalizado_en),
               id_tecnico = p_id_usuario, modificado_por = p_id_usuario
        WHERE  id_informe_eval = v_informe;
    END IF;
    CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

    -- Textos en kg sin ceros sobrantes ("20", "0.1")
    SET v_t_cap = CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(p_capacidad AS CHAR))), ' kg'),
        v_t_d   = CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(p_d AS CHAR))), ' kg'),
        v_t_e   = CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(p_e AS CHAR))), ' kg');
    SET v_detalle = CONCAT_WS('; ',
        IF(v_cambia_c = 1, CONCAT('Cap. máx ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_cap AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_cap), NULL),
        IF(v_cambia_d = 1, CONCAT('d ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_d AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_d), NULL),
        IF(v_cambia_e = 1, CONCAT('e ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_e AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_e), NULL));

    SELECT TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_nom_tec FROM usuario WHERE id_usuario = p_id_usuario LIMIT 1;
    SELECT ec.codigo_tw INTO v_codigo FROM equipo_cliente ec WHERE ec.id_equipo = p_id_equipo LIMIT 1;
    SELECT ev.emitido_por INTO v_emisor FROM evaluacion ev WHERE ev.id_evaluacion = p_id_evaluacion LIMIT 1;

    INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, id_usuario, fecha)
    VALUES (p_id_evaluacion, 'ajuste_especificaciones',
            LEFT(CONCAT(IF(v_vuelve = 1, 'Especificaciones restablecidas: ', 'Especificaciones ajustadas: '), IFNULL(v_codigo, v_nombre)), 150),
            LEFT(CONCAT(v_detalle, IF(v_vuelve = 1, '. Vuelven a los datos del equipo.', CONCAT('. Motivo: ', v_motivo))), 1000),
            p_id_usuario, v_fecha_lima);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('evaluacion_equipo', v_informe, 'ajustar_especificaciones', NULL, NULL,
            LEFT(CONCAT(v_nom_tec, IF(v_vuelve = 1, ' restableció', ' ajustó'), ' en la evaluación ', v_numero, ' los datos de ', IFNULL(v_codigo, v_nombre), ': ', v_detalle,
                        IF(v_vuelve = 1, '', CONCAT('. Motivo: ', v_motivo))), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo,
                        'capacidad_kg', IF(v_cambia_c = 1, JSON_ARRAY(v_cap, p_capacidad), NULL),
                        'd_kg',         IF(v_cambia_d = 1, JSON_ARRAY(v_d, p_d), NULL),
                        'e_kg',         IF(v_cambia_e = 1, JSON_ARRAY(v_e, p_e), NULL)));

    -- Aviso: quien emitió la evaluación + Jefatura de Servicio Técnico (misma regla que las alertas de campo)
    SET v_texto = LEFT(CONCAT(v_nom_tec, IF(v_vuelve = 1, ' restableció las especificaciones de ', ' ajustó las especificaciones de '), IFNULL(v_codigo, v_nombre),
                              ' (', v_numero, '): ', v_detalle, IF(v_vuelve = 1, '.', CONCAT('. Motivo: ', v_motivo, '.')),
                              ' El cambio solo vale para esta evaluación; corrige la ficha del equipo si hace falta.'), 1000);
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    CALL SP_ArmarAprobadoresMovil('servicio_tecnico');
    DROP TEMPORARY TABLE IF EXISTS tmp_destino_specs_eval;
    CREATE TEMPORARY TABLE tmp_destino_specs_eval (id_usuario BIGINT NOT NULL, PRIMARY KEY (id_usuario));
    INSERT IGNORE INTO tmp_destino_specs_eval (id_usuario) SELECT a.id_usuario FROM tmp_aprobadores a;
    IF v_emisor IS NOT NULL THEN
        INSERT IGNORE INTO tmp_destino_specs_eval (id_usuario) VALUES (v_emisor);
    END IF;
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                              modulo_origen, tipo_origen, prioridad_origen)
    SELECT d.id_usuario, 5, CONCAT('Especificaciones ajustadas en la evaluación ', v_numero), v_texto,
           'evaluacion', p_id_evaluacion, NOW(), p_id_usuario, 'evaluaciones', 'ajuste_especificaciones', 'normal'
    FROM   tmp_destino_specs_eval d
    WHERE  d.id_usuario <> p_id_usuario;
    SET v_notif = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_destino_specs_eval;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           CONCAT(IF(v_vuelve = 1, 'Especificaciones restablecidas.', 'Especificaciones ajustadas.'),
                  IF(v_con_ens = 1, ' Vuelve a guardar los ensayos para recalcular el error y el EMP.', ''),
                  IF(v_notif > 0, ' Se avisó a Jefatura.', '')) AS Mensaje;
    SELECT v_cambia_c + v_cambia_d + v_cambia_e AS cambios, v_notif AS notificados, v_con_ens AS reabre_ensayos;
END$$

DELIMITER ;
