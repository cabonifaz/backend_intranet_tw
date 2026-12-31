-- ============================================================
-- SP_GuardarVariablesEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 1 · escritura)
-- Variables ambientales del equipo evaluado. Mismas reglas que SP_GuardarVariablesAmbientalesMovil (servicios): temperatura de -20 a 60 °C, humedad de 0 a
-- 100 %, procedencia opcional (vacía = «N.I»).
--   - Acceso: SP_ContextoEvaluacionEquipoMovil (técnico responsable o apoyo, evaluación EN EJECUCIÓN, equipo de la evaluación).
--   - Una fila vigente por evaluación + equipo; guardar otra vez la actualiza. Repetir exactamente el mismo envío responde éxito sin cambiar nada.
--   - Sin señal la app envía p_capturado_utc (solo se respeta si no es futura —tolerancia 5 min— ni tiene más de 24 h); se guarda en hora de Lima.
--   - Con el informe del equipo ya generado no se modifica nada. Habilita «Ensayos y Calibración».
-- Resultados: 1 mensaje; 2 (temperatura_c, humedad_pct, procedencia, registrado_en, actualizada, repetida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarVariablesEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarVariablesEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_temperatura   DECIMAL(6,2),
    IN p_humedad       DECIMAL(5,2),
    IN p_procedencia   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_capturado_utc DATETIME
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_proc     VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_t_ant    DECIMAL(6,2) DEFAULT NULL;
    DECLARE v_h_ant    DECIMAL(5,2) DEFAULT NULL;
    DECLARE v_p_ant    VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_var_en   DATETIME DEFAULT NULL;
    DECLARE v_ahora    DATETIME;
    DECLARE v_capt     DATETIME;
    DECLARE v_repetida TINYINT DEFAULT 0;
    DECLARE v_actualiza TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_temperatura IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Ingresa la temperatura (°C).' AS Mensaje; LEAVE proc;
    END IF;
    IF p_humedad IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Ingresa la humedad relativa (%).' AS Mensaje; LEAVE proc;
    END IF;
    IF p_temperatura < -20 OR p_temperatura > 60 THEN
        SELECT 1 AS IdTipoMensaje, 'La temperatura debe estar entre -20 y 60 °C.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_humedad < 0 OR p_humedad > 100 THEN
        SELECT 1 AS IdTipoMensaje, 'La humedad relativa debe estar entre 0 y 100 %.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(TRIM(IFNULL(p_procedencia, ''))) > 100 THEN
        SELECT 1 AS IdTipoMensaje, 'La procedencia puede tener hasta 100 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_proc = IFNULL(NULLIF(TRIM(IFNULL(p_procedencia, '')), ''), 'N.I');

    SET v_ahora = UTC_TIMESTAMP();
    SET v_capt  = v_ahora;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora + INTERVAL 5 MINUTE THEN
        SET v_capt = LEAST(p_capturado_utc, v_ahora);
    END IF;

    START TRANSACTION;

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

    SELECT i.temperatura_c, i.humedad_pct, i.procedencia, i.variables_en INTO v_t_ant, v_h_ant, v_p_ant, v_var_en
    FROM   evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;

    IF v_t_ant IS NOT NULL AND v_h_ant IS NOT NULL AND v_t_ant = p_temperatura AND v_h_ant = p_humedad AND IFNULL(v_p_ant, 'N.I') = v_proc THEN
        SET v_repetida = 1;
    ELSE
        SET v_actualiza = IF(v_t_ant IS NOT NULL, 1, 0);
        SET v_var_en = v_capt - INTERVAL 5 HOUR;
        UPDATE evaluacion_equipo_informe
        SET    temperatura_c = p_temperatura, humedad_pct = p_humedad, procedencia = v_proc, variables_en = v_var_en,
               id_tecnico = p_id_usuario, modificado_por = p_id_usuario
        WHERE  id_informe_eval = v_informe;
        CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('evaluacion_equipo', v_informe, IF(v_actualiza = 1, 'actualizar_variables_ambientales', 'registrar_variables_ambientales'),
                IF(v_actualiza = 1, CONCAT(v_t_ant, ' °C · ', v_h_ant, ' % · ', IFNULL(v_p_ant, 'N.I')), NULL),
                CONCAT(p_temperatura, ' °C · ', p_humedad, ' % · ', v_proc),
                LEFT(CONCAT('Variables ambientales de ', v_nombre, ' (', v_numero, '): ', p_temperatura, ' °C, ', p_humedad, ' %, procedencia ', v_proc), 300),
                p_id_usuario, NOW(),
                JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_repetida = 1, 'Las variables ambientales ya estaban registradas.', 'Variables ambientales guardadas. Ya puedes continuar con Ensayos y Calibración.') AS Mensaje;
    SELECT p_temperatura AS temperatura_c, p_humedad AS humedad_pct, v_proc AS procedencia,
           v_var_en AS registrado_en, v_actualiza AS actualizada, v_repetida AS repetida;
END$$

DELIMITER ;
