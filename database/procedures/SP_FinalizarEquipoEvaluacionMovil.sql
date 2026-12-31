-- ============================================================
-- SP_FinalizarEquipoEvaluacionMovil  (App Mobile M18 — Informe de Evaluación por equipo · cierre del equipo · escritura)
-- «Finalizar trabajo en equipo» de una evaluación: Hard Stop de las 4 etapas y generación del Informe de Evaluación del equipo.
--   - Acceso: SP_ContextoEvaluacionEquipoMovil (evaluación EN EJECUCIÓN, técnico responsable o apoyo, equipo de la evaluación).
--   - Con alguna etapa pendiente responde la regla 1 «No es posible finalizar el trabajo en el equipo» con las etapas que faltan (decide
--     SP_RecalcularEtapasEvaluacionEquipoMovil, la única fuente de verdad de las etapas).
--   - Con las 4 conformes genera el informe: número IE-####-AAAA (correlativo anual de evaluacion_informe_secuencia, año de Lima), resultado global
--     'fuera' si hay lecturas fuera del EMP y 'dentro' si no. Queda en auditoria_evento y en el historial de la evaluación.
--   - Idempotente: si el informe ya estaba generado responde éxito con el mismo número (repetida = 1).
-- Resultados: 1 mensaje; 2 (id_informe_eval, numero, generado_en, resultado_global, repetida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_FinalizarEquipoEvaluacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_FinalizarEquipoEvaluacionMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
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
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_var      TINYINT DEFAULT 0;
    DECLARE v_fot      TINYINT DEFAULT 0;
    DECLARE v_ens      TINYINT DEFAULT 0;
    DECLARE v_cab      TINYINT DEFAULT 0;
    DECLARE v_criticos INT DEFAULT 0;
    DECLARE v_pend     VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT '';
    DECLARE v_anio     INT;
    DECLARE v_ultimo   INT DEFAULT NULL;
    DECLARE v_numero   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_global   VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_gen_en   DATETIME;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero_ev, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);

    -- Reintento: el informe ya estaba generado
    IF v_generado = 1 THEN
        SELECT i.numero, i.generado_en, i.resultado_global INTO v_numero, v_gen_en, v_global FROM evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, CONCAT('Informe de Evaluación ', v_numero, ' ya generado.') AS Mensaje;
        SELECT v_informe AS id_informe_eval, v_numero AS numero, v_gen_en AS generado_en, v_global AS resultado_global, 1 AS repetida;
        LEAVE proc;
    END IF;

    CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);
    SELECT i.etapa_variables, i.etapa_fotos, i.etapa_ensayos, i.etapa_cabecera, i.criticos INTO v_var, v_fot, v_ens, v_cab, v_criticos
    FROM   evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;

    IF v_var = 0 THEN SET v_pend = CONCAT(v_pend, IF(v_pend = '', '', ', '), 'Variables ambientales'); END IF;
    IF v_fot = 0 THEN SET v_pend = CONCAT(v_pend, IF(v_pend = '', '', ', '), 'Registro fotográfico'); END IF;
    IF v_ens = 0 THEN SET v_pend = CONCAT(v_pend, IF(v_pend = '', '', ', '), 'Ensayos y Calibración'); END IF;
    IF v_cab = 0 THEN SET v_pend = CONCAT(v_pend, IF(v_pend = '', '', ', '), 'Cabecera del informe'); END IF;
    IF v_pend <> '' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('No es posible finalizar el trabajo en el equipo. Pendiente: ', v_pend, '.') AS Mensaje; LEAVE proc;
    END IF;

    -- Número IE-####-AAAA (año de Lima; la fila del año se bloquea: dos equipos a la vez esperan su turno)
    SET v_anio = YEAR(NOW());
    SELECT s.ultimo INTO v_ultimo FROM evaluacion_informe_secuencia s WHERE s.anio = v_anio ORDER BY s.id_secuencia LIMIT 1 FOR UPDATE;
    IF v_ultimo IS NULL THEN
        INSERT INTO evaluacion_informe_secuencia (anio, ultimo) VALUES (v_anio, 0);
        SET v_ultimo = 0;
    END IF;
    SET v_ultimo = v_ultimo + 1;
    UPDATE evaluacion_informe_secuencia SET ultimo = v_ultimo WHERE anio = v_anio;
    SET v_numero = CONCAT('IE-', LPAD(v_ultimo, 4, '0'), '-', v_anio);
    SET v_global = IF(v_criticos > 0, 'fuera', 'dentro');
    SET v_gen_en = NOW();

    UPDATE evaluacion_equipo_informe
    SET    numero = v_numero, resultado_global = v_global, generado_en = v_gen_en, generado_por = p_id_usuario, id_tecnico = p_id_usuario, modificado_por = p_id_usuario
    WHERE  id_informe_eval = v_informe;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('evaluacion_equipo', v_informe, 'generar_informe_evaluacion', 'borrador', 'generado',
            LEFT(CONCAT('Informe de Evaluación ', v_numero, ' de ', v_nombre, ' (', v_numero_ev, '): ', IF(v_criticos > 0, 'con lecturas fuera del EMP.', 'dentro del EMP.')), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo, 'numero', v_numero));

    INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario, fecha)
    VALUES (p_id_evaluacion, 'informe', 'Informe de Evaluación generado',
            LEFT(CONCAT(v_numero, ' · ', v_nombre, IF(v_criticos > 0, ' · con lecturas fuera del EMP', '')), 1000), v_estado, v_estado, p_id_usuario, v_gen_en);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Informe de Evaluación ', v_numero, ' generado.') AS Mensaje;
    SELECT v_informe AS id_informe_eval, v_numero AS numero, v_gen_en AS generado_en, v_global AS resultado_global, 0 AS repetida;
END$$

DELIMITER ;
