-- ============================================================
-- SP_ObtenerArchivoFotoEvaluacionEquipoMovil  (App Mobile M18 — solo lectura)
-- Ruta del archivo de una foto del registro fotográfico de la evaluación. Solo el responsable o el apoyo de la evaluación (en cualquier estado, para poder
-- repasar lo tomado). Resultados: 1 mensaje; 2 (ruta_archivo).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerArchivoFotoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerArchivoFotoEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_id_foto       BIGINT
)
proc: BEGIN
    DECLARE v_ruta VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_foto, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT f.ruta_archivo INTO v_ruta
    FROM   evaluacion_equipo_foto f
    JOIN   evaluacion e ON e.id_evaluacion = f.id_evaluacion AND e.eliminado_en IS NULL
    WHERE  f.id_foto = p_id_foto AND f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.eliminado_en IS NULL
      AND  (e.id_tecnico_responsable = p_id_usuario OR e.id_tecnico_apoyo = p_id_usuario);

    IF v_ruta IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_ruta AS ruta_archivo;
END$$

DELIMITER ;
