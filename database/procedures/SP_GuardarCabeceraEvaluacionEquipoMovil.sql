-- ============================================================
-- SP_GuardarCabeceraEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 4 · escritura)
-- Cabecera del Informe de Evaluación: condiciones iniciales (CIE, fecha, fuente / enciende / pesa, detalle de la condición), estado de los componentes del
-- indicador y la plataforma (B = bueno, R = regular, M = malo, NA = no aplica), celdas, tiempo de ejecución, detalle del resultado, resumen del resultado
-- (visible en el presupuesto) y recomendaciones para la próxima intervención.
--   - Acceso: SP_ContextoEvaluacionEquipoMovil. Con el informe del equipo ya generado no se modifica nada.
--   - Obligatorios: detalle del resultado (10 a 3000 caracteres) y resumen del resultado (1 a 1000). Guardar de nuevo REEMPLAZA lo anterior.
--   - p_componentes = JSON {"indicador":{…},"plataforma":{…}} y p_celdas = JSON [{"celda":..,"senalEnVacio":..,"balanceo":..,"aislamiento":..}]: la app y el caso
--     de uso ya validaron los valores permitidos; aquí solo se exige JSON válido y un tamaño razonable.
--   - Repetir exactamente el mismo envío responde éxito sin tocar nada (reenvío de la cola sin señal).
-- Resultados: 1 mensaje; 2 (id_informe_eval, cabecera_en, repetida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarCabeceraEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarCabeceraEvaluacionEquipoMovil(
    IN p_id_usuario        BIGINT,
    IN p_id_evaluacion     BIGINT,
    IN p_id_equipo         BIGINT,
    IN p_cie               VARCHAR(40)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_fecha_evaluacion  DATE,
    IN p_fuente            TINYINT,
    IN p_enciende          TINYINT,
    IN p_pesa              TINYINT,
    IN p_detalle_condicion VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_componentes       LONGTEXT      CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_celdas            LONGTEXT      CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tiempo_min        INT,
    IN p_detalle_resultado VARCHAR(3000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_resumen_resultado VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_recomendaciones   VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_equipo       VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_cantidad_celdas   INT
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
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_cie      VARCHAR(40)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cond     VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_detalle  VARCHAR(3000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_resumen  VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_recom    VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_comp     LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cel      LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_repetida TINYINT DEFAULT 0;
    DECLARE v_cabecera_en DATETIME DEFAULT NULL;
    DECLARE v_tipo     VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_cie     = NULLIF(TRIM(IFNULL(p_cie, '')), '');
    SET v_cond    = NULLIF(TRIM(IFNULL(p_detalle_condicion, '')), '');
    SET v_detalle = NULLIF(TRIM(IFNULL(p_detalle_resultado, '')), '');
    SET v_resumen = NULLIF(TRIM(IFNULL(p_resumen_resultado, '')), '');
    SET v_recom   = NULLIF(TRIM(IFNULL(p_recomendaciones, '')), '');
    IF CHAR_LENGTH(IFNULL(v_cie, '')) > 40 THEN
        SELECT 1 AS IdTipoMensaje, 'El CIE puede tener hasta 40 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_cond, '')) > 1000 THEN
        SELECT 1 AS IdTipoMensaje, 'El detalle de la condición puede tener hasta 1000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_detalle, '')) < 10 THEN
        SELECT 1 AS IdTipoMensaje, 'Escribe el detalle del resultado de la evaluación (mínimo 10 caracteres).' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_detalle) > 3000 THEN
        SELECT 1 AS IdTipoMensaje, 'El detalle del resultado puede tener hasta 3000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_resumen IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Escribe el resumen del resultado (es el que ve Comercial en el presupuesto).' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_resumen) > 1000 THEN
        SELECT 1 AS IdTipoMensaje, 'El resumen del resultado puede tener hasta 1000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_recom, '')) > 2000 THEN
        SELECT 1 AS IdTipoMensaje, 'Las recomendaciones pueden tener hasta 2000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_tiempo_min IS NOT NULL AND (p_tiempo_min < 0 OR p_tiempo_min > 9999) THEN
        SELECT 1 AS IdTipoMensaje, 'El tiempo de ejecución no es válido.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_comp = NULLIF(TRIM(IFNULL(p_componentes, '')), '');
    SET v_cel  = NULLIF(TRIM(IFNULL(p_celdas, '')), '');
    SET v_tipo = NULLIF(LOWER(TRIM(IFNULL(p_tipo_equipo, ''))), '');
    IF v_tipo IS NOT NULL AND v_tipo NOT IN ('laboratorio', 'sobremesa', 'unicelda', 'plataforma', 'camiones', 'determinadora', 'otros') THEN
        SELECT 1 AS IdTipoMensaje, 'El tipo de equipo no es válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_cantidad_celdas IS NOT NULL AND (p_cantidad_celdas < 1 OR p_cantidad_celdas > 12) THEN
        SELECT 1 AS IdTipoMensaje, 'La cantidad de celdas debe estar entre 1 y 12.' AS Mensaje; LEAVE proc;
    END IF;
    IF (v_comp IS NOT NULL AND IF(JSON_VALID(v_comp), CHAR_LENGTH(v_comp) > 4000 OR JSON_TYPE(v_comp) <> 'OBJECT', 1))
       OR (v_cel IS NOT NULL AND IF(JSON_VALID(v_cel), CHAR_LENGTH(v_cel) > 6000 OR JSON_TYPE(v_cel) <> 'ARRAY', 1)) THEN
        SELECT 1 AS IdTipoMensaje, 'El estado de los componentes o las celdas no son válidos.' AS Mensaje; LEAVE proc;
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

    IF EXISTS (SELECT 1 FROM evaluacion_equipo_informe i
               WHERE i.id_informe_eval = v_informe AND i.cabecera_en IS NOT NULL
                 AND i.cie <=> v_cie AND i.fecha_evaluacion <=> p_fecha_evaluacion AND i.fuente <=> p_fuente AND i.enciende <=> p_enciende AND i.pesa <=> p_pesa
                 AND i.detalle_condicion <=> v_cond AND i.estado_componentes <=> v_comp AND i.celdas <=> v_cel AND i.tiempo_ejecucion_min <=> p_tiempo_min
                 AND i.detalle_resultado <=> v_detalle AND i.resumen_resultado <=> v_resumen AND i.recomendaciones <=> v_recom
                 AND i.tipo_equipo <=> IFNULL(v_tipo, i.tipo_equipo)
                 AND i.cantidad_celdas <=> IF(v_tipo IS NULL, i.cantidad_celdas, IF(v_tipo = 'camiones', p_cantidad_celdas, NULL))) THEN
        SET v_repetida = 1;
        SELECT i.cabecera_en INTO v_cabecera_en FROM evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;
    ELSE
        SET v_cabecera_en = NOW();
        UPDATE evaluacion_equipo_informe
        SET    cie = v_cie, fecha_evaluacion = p_fecha_evaluacion, fuente = p_fuente, enciende = p_enciende, pesa = p_pesa, detalle_condicion = v_cond,
               estado_componentes = v_comp, celdas = v_cel, tiempo_ejecucion_min = p_tiempo_min, detalle_resultado = v_detalle, resumen_resultado = v_resumen,
               recomendaciones = v_recom, cabecera_en = v_cabecera_en,
               tipo_equipo = IFNULL(v_tipo, tipo_equipo),
               cantidad_celdas = IF(v_tipo IS NULL, cantidad_celdas, IF(v_tipo = 'camiones', p_cantidad_celdas, NULL)), id_tecnico = p_id_usuario, modificado_por = p_id_usuario
        WHERE  id_informe_eval = v_informe;
        CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('evaluacion_equipo', v_informe, 'guardar_cabecera_evaluacion', NULL, 'borrador',
                LEFT(CONCAT('Cabecera del Informe de Evaluación de ', v_nombre, ' (', v_numero, ') guardada.'), 300),
                p_id_usuario, NOW(), JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_repetida = 1, 'La cabecera ya estaba guardada.', 'Cabecera del informe guardada.') AS Mensaje;
    SELECT v_informe AS id_informe_eval, v_cabecera_en AS cabecera_en, v_repetida AS repetida;
END$$

DELIMITER ;
