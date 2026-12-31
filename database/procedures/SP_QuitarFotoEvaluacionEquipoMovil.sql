-- ============================================================
-- SP_QuitarFotoEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · escritura)
-- El técnico quita una de sus fotos ADICIONALES (falla encontrada). Las 4 tomas obligatorias no se quitan: se reemplazan tomando otra. Borrado lógico.
-- Acceso: SP_ContextoEvaluacionEquipoMovil; con el informe del equipo ya generado no se modifica nada. Repetir la acción responde éxito.
-- Resultados: 1 mensaje; 2 (id_foto).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_QuitarFotoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_QuitarFotoEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_id_foto       BIGINT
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
    DECLARE v_codigo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_borrada  DATETIME DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 OR IFNULL(p_id_foto, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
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

    SELECT f.codigo, f.eliminado_en INTO v_codigo, v_borrada
    FROM   evaluacion_equipo_foto f
    WHERE  f.id_foto = p_id_foto AND f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo
    FOR UPDATE;
    IF v_codigo IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_codigo <> 'adicional' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Solo se pueden quitar las fotos adicionales: para cambiar una toma obligatoria, vuelve a tomarla.' AS Mensaje; LEAVE proc;
    END IF;

    IF v_borrada IS NULL THEN
        UPDATE evaluacion_equipo_foto SET eliminado_en = NOW(), eliminado_por = p_id_usuario
        WHERE  id_foto = p_id_foto AND id_evaluacion = p_id_evaluacion AND id_equipo = p_id_equipo;
    END IF;

    COMMIT;
    SELECT 2 AS IdTipoMensaje, 'Foto quitada.' AS Mensaje;
    SELECT p_id_foto AS id_foto;
END$$

DELIMITER ;
