-- ============================================================
-- SP_ObtenerFotosEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 2 · solo lectura)
-- Fotos vigentes del equipo evaluado. Exige la evaluación EN EJECUCIÓN y asignada al técnico (SP_ContextoEvaluacionEquipoMovil).
--   1. mensaje · 2. (puede_registrar: 0 si el informe ya fue generado) · 3. fotos vigentes (id_foto, codigo, numero, intento, capturado_en, comentario)
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerFotosEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerFotosEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase  VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap    DECIMAL(14,4);
    DECLARE v_d      DECIMAL(14,4);
    DECLARE v_e      DECIMAL(14,4);

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 0, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT IF(EXISTS (SELECT 1 FROM evaluacion_equipo_informe i
                      WHERE i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL AND i.numero IS NOT NULL), 0, 1) AS puede_registrar;

    SELECT f.id_foto, f.codigo, f.numero, f.intento, f.capturado_en, f.comentario
    FROM   evaluacion_equipo_foto f
    WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.eliminado_en IS NULL
    ORDER BY f.codigo, f.numero, f.id_foto;
END$$

DELIMITER ;
