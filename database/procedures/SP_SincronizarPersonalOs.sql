-- Programación parcial, fase 2 (app móvil). Ayuda interna: NO devuelve resultados (CALL desde SPs de la app o de la intranet).
-- Deja os_personal de la OS = la suma de los técnicos de sus programaciones activas (no canceladas): da de baja a quien ya no
-- está en ninguna y agrega a quien falta. El técnico principal de la OS queda como "Técnico principal"; los demás como apoyo.
-- Úsalo después de reasignar técnicos de una programación (SP_ReasignarTecnicoMovil). Sin programaciones activas no cambia nada
-- (OS antigua). No abre transacción ni valida permisos.
DROP PROCEDURE IF EXISTS SP_SincronizarPersonalOs;

DELIMITER $$

CREATE PROCEDURE SP_SincronizarPersonalOs(
    IN p_id_os      BIGINT,
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_principal BIGINT DEFAULT NULL;

    IF NOT EXISTS (SELECT 1 FROM programacion WHERE id_os = p_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL) THEN
        LEAVE proc;
    END IF;

    SET v_principal = (SELECT id_tecnico_principal FROM orden_servicio WHERE id_os = p_id_os);

    UPDATE os_personal
    SET    eliminado_en = NOW(), eliminado_por = NULLIF(p_id_usuario, 0)
    WHERE  id_os = p_id_os AND eliminado_en IS NULL
      AND  id_usuario NOT IN (SELECT pt.id_usuario FROM programacion_tecnico pt
                              JOIN programacion pr ON pr.id_programacion = pt.id_programacion
                              WHERE pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                                AND pt.eliminado_en IS NULL);

    INSERT INTO os_personal (id_os, id_usuario, rol_en_servicio, estado_ssoma, creado_por)
    SELECT p_id_os, t.id_usuario, IF(t.id_usuario <=> v_principal, 'Técnico principal', 'Técnico de apoyo'), 'habilitado',
           NULLIF(p_id_usuario, 0)
    FROM  (SELECT DISTINCT pt.id_usuario
           FROM programacion_tecnico pt
           JOIN programacion pr ON pr.id_programacion = pt.id_programacion
           WHERE pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL AND pt.eliminado_en IS NULL) t
    WHERE NOT EXISTS (SELECT 1 FROM os_personal pp WHERE pp.id_os = p_id_os AND pp.id_usuario = t.id_usuario AND pp.eliminado_en IS NULL);
END$$

DELIMITER ;
