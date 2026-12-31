-- ============================================================
-- SP_AsegurarInformeEvaluacionEquipoMovil  (App Mobile M18 — apoyo, NO es un endpoint)
-- Devuelve la fila vigente del Informe de Evaluación de un equipo (la crea en borrador si todavía no existe) y la bloquea. Llamarlo DENTRO de la transacción
-- del SP que escribe. p_generado = 1 si el informe ya fue generado (entonces ya no se modifica nada).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AsegurarInformeEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_AsegurarInformeEvaluacionEquipoMovil(
    IN  p_id_usuario    BIGINT,
    IN  p_id_evaluacion BIGINT,
    IN  p_id_equipo     BIGINT,
    OUT p_id_informe    BIGINT,
    OUT p_generado      TINYINT
)
BEGIN
    SET p_id_informe = NULL, p_generado = 0;

    SELECT i.id_informe_eval, IF(i.numero IS NULL, 0, 1) INTO p_id_informe, p_generado
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL
    ORDER BY i.id_informe_eval DESC LIMIT 1
    FOR UPDATE;

    IF p_id_informe IS NULL THEN
        INSERT INTO evaluacion_equipo_informe (id_evaluacion, id_equipo, id_tecnico, creado_por)
        VALUES (p_id_evaluacion, p_id_equipo, p_id_usuario, p_id_usuario);
        SET p_id_informe = LAST_INSERT_ID();
        SET p_generado = 0;
    END IF;
END$$

DELIMITER ;
