-- ============================================================
-- SP_RegistrarFotoEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 2 · escritura)
-- Guarda UNA toma del registro fotográfico del equipo evaluado (la foto ya fue validada y guardada en disco por el back; aquí solo se registra).
--   - Tomas: equipo · indicador · plataforma · placa (las 4 obligatorias) y adicional = falla encontrada (opcional, varias, el SP asigna el número).
--     NO hay foto del informe. Sin IA: la evaluación no pasa por el validador de evidencias de servicios.
--   - Una toma obligatoria nueva REEMPLAZA a la anterior del mismo código (intento + 1); la anterior queda eliminada.
--   - Idempotente: si ya existe una toma con el mismo código y la misma hora de captura (reenvío de la cola sin señal) responde éxito con repetida = 1 y no
--     inserta nada (el back borra el archivo recién guardado).
--   - Acceso: SP_ContextoEvaluacionEquipoMovil. Con el informe del equipo ya generado no se modifica nada.
-- Resultados: 1 mensaje; 2 (id_foto, codigo, numero, intento, repetida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarFotoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarFotoEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_codigo        VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ruta_archivo  VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_latitud       DECIMAL(10,7),
    IN p_longitud      DECIMAL(10,7),
    IN p_precision     DECIMAL(8,1),
    IN p_capturado_utc DATETIME,
    IN p_comentario    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero_ev VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_codigo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_ahora    DATETIME;
    DECLARE v_capt     DATETIME;
    DECLARE v_capt_lima DATETIME;
    DECLARE v_num      INT DEFAULT 1;
    DECLARE v_intento  INT DEFAULT 1;
    DECLARE v_id_foto  BIGINT DEFAULT NULL;
    DECLARE v_repetida TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_codigo = LOWER(TRIM(IFNULL(p_codigo, '')));
    IF v_codigo NOT IN ('equipo', 'indicador', 'plataforma', 'placa', 'adicional') THEN
        SELECT 1 AS IdTipoMensaje, 'La toma no existe en el registro fotográfico de la evaluación.' AS Mensaje; LEAVE proc;
    END IF;
    IF NULLIF(TRIM(IFNULL(p_ruta_archivo, '')), '') IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Falta el archivo de la captura.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_latitud IS NOT NULL AND (p_latitud NOT BETWEEN -90 AND 90 OR p_longitud IS NULL OR p_longitud NOT BETWEEN -180 AND 180) THEN
        SELECT 1 AS IdTipoMensaje, 'La ubicación GPS no es válida.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(TRIM(IFNULL(p_comentario, ''))) > 200 THEN
        SELECT 1 AS IdTipoMensaje, 'El comentario puede tener hasta 200 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_ahora = UTC_TIMESTAMP();
    SET v_capt  = v_ahora;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora + INTERVAL 5 MINUTE THEN
        SET v_capt = LEAST(p_capturado_utc, v_ahora);
    END IF;
    SET v_capt_lima = v_capt - INTERVAL 5 HOUR;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero_ev, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;

    -- Reenvío de una toma ya registrada (misma toma, misma hora de captura)
    IF p_capturado_utc IS NOT NULL THEN
        SELECT f.id_foto, f.numero, f.intento INTO v_id_foto, v_num, v_intento
        FROM   evaluacion_equipo_foto f
        WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.codigo = v_codigo
          AND  f.capturado_en = v_capt_lima AND f.eliminado_en IS NULL
        ORDER BY f.id_foto DESC LIMIT 1;
    END IF;

    IF v_id_foto IS NOT NULL THEN
        SET v_repetida = 1;
    ELSE
        IF v_codigo = 'adicional' THEN
            SELECT IFNULL(MAX(f.numero), 0) + 1 INTO v_num
            FROM   evaluacion_equipo_foto f
            WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.codigo = 'adicional';
            SET v_intento = 1;
        ELSE
            SELECT IFNULL(MAX(f.intento), 0) + 1 INTO v_intento
            FROM   evaluacion_equipo_foto f
            WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.codigo = v_codigo;
            SET v_num = 1;
            UPDATE evaluacion_equipo_foto
            SET    eliminado_en = NOW(), eliminado_por = p_id_usuario
            WHERE  id_evaluacion = p_id_evaluacion AND id_equipo = p_id_equipo AND codigo = v_codigo AND eliminado_en IS NULL;
        END IF;

        INSERT INTO evaluacion_equipo_foto (id_evaluacion, id_equipo, codigo, numero, intento, ruta_archivo, latitud, longitud, precision_m, capturado_en, comentario, creado_por)
        VALUES (p_id_evaluacion, p_id_equipo, v_codigo, v_num, v_intento, TRIM(p_ruta_archivo), p_latitud, p_longitud, p_precision, v_capt_lima,
                NULLIF(TRIM(IFNULL(p_comentario, '')), ''), p_id_usuario);
        SET v_id_foto = LAST_INSERT_ID();

        CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('evaluacion_equipo', v_informe, 'registrar_foto_evaluacion', NULL, v_codigo,
                LEFT(CONCAT('Foto «', v_codigo, '» de ', v_nombre, ' (', v_numero_ev, ') registrada.'), 300),
                p_id_usuario, NOW(), JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo, 'id_foto', v_id_foto, 'intento', v_intento));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_repetida = 1, 'La foto ya estaba registrada.', 'Foto guardada.') AS Mensaje;
    SELECT v_id_foto AS id_foto, v_codigo AS codigo, v_num AS numero, v_intento AS intento, v_repetida AS repetida;
END$$

DELIMITER ;
