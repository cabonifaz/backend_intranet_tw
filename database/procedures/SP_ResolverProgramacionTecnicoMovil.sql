-- Programación parcial, fase 2 (app móvil). Ayuda interna: NO devuelve resultados (se llama con CALL desde los SPs de la app).
-- Resuelve a qué programación de la OS se refiere el técnico, para filtrar equipos, traslado, llegada y jornada.
--   p_id_programacion (INOUT):
--     · llega > 0: se valida que sea una programación activa (no cancelada) de la OS y que el usuario sea uno de sus técnicos
--       (programacion_tecnico). Si no cumple, sale NULL y p_mensaje dice por qué.
--     · llega NULL o 0: se toma la del técnico en ese momento: la de HOY; si no hay, la próxima; si no, la última pasada.
--       Si el usuario no está en ninguna (jefatura, consulta) y la OS tiene UNA sola programación activa, se toma esa.
--       Si la OS no tiene programación (antigua) o tiene varias y el usuario no está en ninguna, sale NULL sin mensaje
--       (el SP que llama sigue con el comportamiento por OS).
--   p_mensaje (OUT): NULL = sin error; texto = la programación enviada no es válida para ese usuario.
-- Mismo patrón que SP_ContextoFirmaMovil / SP_ContextoEquipoMovil. No valida permisos ni escribe nada.
DROP PROCEDURE IF EXISTS SP_ResolverProgramacionTecnicoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverProgramacionTecnicoMovil(
    IN    p_id_usuario      BIGINT,
    IN    p_id_os           BIGINT,
    INOUT p_id_programacion BIGINT,
    OUT   p_mensaje         VARCHAR(300)
)
proc: BEGIN
    DECLARE v_id    BIGINT DEFAULT NULL;
    DECLARE v_hoy   DATE;
    DECLARE v_n     INT DEFAULT 0;

    SET p_mensaje = NULL;
    SET v_hoy = CURDATE();

    IF IFNULL(p_id_programacion, 0) > 0 THEN
        -- Subconsultas escalares: nunca disparan NOT FOUND (no activan los handlers del SP que llama)
        SET v_id = (SELECT pr.id_programacion
                    FROM   programacion pr
                    WHERE  pr.id_programacion = p_id_programacion AND pr.id_os = p_id_os
                      AND  pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                    LIMIT 1);
        IF v_id IS NULL THEN
            SET p_id_programacion = NULL;
            SET p_mensaje = 'La programación no existe, está cancelada o no es de esta orden.';
            LEAVE proc;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM programacion_tecnico pt
                       WHERE pt.id_programacion = v_id AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL) THEN
            SET p_id_programacion = NULL;
            SET p_mensaje = 'No estás asignado a esa programación de la orden.';
            LEAVE proc;
        END IF;
        SET p_id_programacion = v_id;
        LEAVE proc;
    END IF;

    -- Sin programación enviada: la del técnico (hoy → próxima → última pasada)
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
