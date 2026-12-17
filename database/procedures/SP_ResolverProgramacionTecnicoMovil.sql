-- Programación parcial, fases 2 y 3 (app móvil). Ayuda interna: NO devuelve resultados (se llama con CALL desde los SPs de la app).
-- Resuelve a qué programación (visita) de la OS se refiere el técnico.
--   Si la OS NO va por visitas (FN_OsPorVisitas = 0: parámetro PROGRAMACION_PARCIAL apagado, OS sin programación o con constancia
--   por OS ya iniciada) sale SIEMPRE NULL sin mensaje: el SP que llama sigue por OS, como antes.
--   Si va por visitas, p_id_programacion (INOUT):
--     · llega > 0: se valida que sea una programación activa (no cancelada) de la OS y que el usuario sea uno de sus técnicos
--       (programacion_tecnico); con p_solo_os = 1 basta con que sea de la OS (jefatura, registro desde la intranet, link público).
--       Si no cumple, sale NULL y p_mensaje dice por qué.
--     · llega NULL o 0:
--         p_estricto = 1 (firma, constancia, cierre): error, la visita es obligatoria (no se adivina).
--         p_estricto = 0 (agenda, objetivos, traslado, llegada, jornada): la del técnico, en fecha de Lima: la de HOY; si no hay,
--           la próxima; si no, la última pasada. Si el usuario no está en ninguna y la OS tiene UNA sola activa, esa.
--   p_mensaje (OUT): NULL = sin error.
-- No valida permisos ni escribe nada.
DROP PROCEDURE IF EXISTS SP_ResolverProgramacionTecnicoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverProgramacionTecnicoMovil(
    IN    p_id_usuario      BIGINT,
    IN    p_id_os           BIGINT,
    IN    p_estricto        TINYINT,
    IN    p_solo_os         TINYINT,
    INOUT p_id_programacion BIGINT,
    OUT   p_mensaje         VARCHAR(300)
)
proc: BEGIN
    DECLARE v_id    BIGINT DEFAULT NULL;
    DECLARE v_hoy   DATE;
    DECLARE v_n     INT DEFAULT 0;

    SET p_mensaje = NULL;
    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);

    IF FN_OsPorVisitas(p_id_os) = 0 THEN
        SET p_id_programacion = NULL;
        LEAVE proc;
    END IF;

    IF IFNULL(p_id_programacion, 0) > 0 THEN
        -- Subconsultas escalares: nunca disparan NOT FOUND (no activan los handlers del SP que llama)
        SET v_id = (SELECT pr.id_programacion
                    FROM   programacion pr
                    WHERE  pr.id_programacion = p_id_programacion AND pr.id_os = p_id_os
                      AND  pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                    LIMIT 1);
        IF v_id IS NULL THEN
            SET p_id_programacion = NULL;
            SET p_mensaje = 'La visita no existe, está cancelada o no es de esta orden.';
            LEAVE proc;
        END IF;
        IF IFNULL(p_solo_os, 0) = 0
           AND NOT EXISTS (SELECT 1 FROM programacion_tecnico pt
                           WHERE pt.id_programacion = v_id AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL) THEN
            SET p_id_programacion = NULL;
            SET p_mensaje = 'No estás asignado a esa visita de la orden.';
            LEAVE proc;
        END IF;
        SET p_id_programacion = v_id;
        LEAVE proc;
    END IF;

    IF IFNULL(p_estricto, 0) = 1 THEN
        SET p_id_programacion = NULL;
        SET p_mensaje = 'Esta orden se atiende por visitas: indica la visita (idProgramacion).';
        LEAVE proc;
    END IF;

    -- Sin programación enviada: la del técnico (hoy → próxima → última pasada), en fecha de Lima
    SET v_id = (SELECT pr.id_programacion
                FROM   programacion pr
                JOIN   programacion_tecnico pt ON pt.id_programacion = pr.id_programacion AND pt.id_usuario = p_id_usuario
                                              AND pt.eliminado_en IS NULL
                WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                ORDER BY (pr.fecha_ejecucion = v_hoy) DESC,
                         (pr.fecha_ejecucion > v_hoy) DESC,
                         IF(pr.fecha_ejecucion >= v_hoy, pr.fecha_ejecucion, NULL) ASC,
                         pr.fecha_ejecucion DESC,
                         pr.hora_inicio, pr.id_programacion
                LIMIT 1);

    IF v_id IS NULL THEN
        SELECT COUNT(*), MAX(pr.id_programacion) INTO v_n, v_id
        FROM   programacion pr
        WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL;
        IF v_n <> 1 THEN SET v_id = NULL; END IF;
    END IF;

    SET p_id_programacion = v_id;
END$$

DELIMITER ;
