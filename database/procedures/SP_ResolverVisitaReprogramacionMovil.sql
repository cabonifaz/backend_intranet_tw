-- ============================================================
-- SP_ResolverVisitaReprogramacionMovil  (App Mobile — reprogramación de pendientes · apoyo, NO es un endpoint)
-- Resuelve la programación (visita) de la que salen los objetivos pendientes, SIN depender del parámetro PROGRAMACION_PARCIAL:
--   · OS por visitas (FN_OsPorVisitas = 1): la visita del técnico (SP_ResolverProgramacionTecnicoMovil: la de hoy, la próxima o la última).
--   · OS por OS (lo normal hoy): su programación vigente = la última no cancelada.
--   p_prog (OUT): NULL si no hay; p_mensaje (OUT): el porqué. No valida permisos ni escribe nada.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverVisitaReprogramacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverVisitaReprogramacionMovil(
    IN  p_id_usuario BIGINT,
    IN  p_id_os      BIGINT,
    OUT p_prog       BIGINT,
    OUT p_mensaje    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    SET p_prog = NULL, p_mensaje = NULL;
    IF FN_OsPorVisitas(p_id_os) = 1 THEN
        CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 0, 0, p_prog, p_mensaje);
    ELSE
        SELECT MAX(pr.id_programacion) INTO p_prog
        FROM   programacion pr
        WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL;
    END IF;
    IF p_prog IS NULL AND p_mensaje IS NULL THEN
        SET p_mensaje = 'No se encontró la programación de este servicio.';
    END IF;
END$$

DELIMITER ;
