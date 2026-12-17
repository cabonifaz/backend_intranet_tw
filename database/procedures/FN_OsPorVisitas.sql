-- Programación parcial (fases 2 y 3). ¿La OS se atiende POR VISITA en la app móvil? 1 = sí, 0 = por OS (comportamiento anterior).
--   1 solo si: PROGRAMACION_PARCIAL = 1, la OS tiene al menos una programación activa (no cancelada) y NO tiene una constancia
--   por OS ya iniciada (os_constancia con id_programacion NULL, anterior a la migración 153): esa OS termina por OS.
-- La usan todos los SPs de la app que leen o escriben por programación (agenda, objetivos, traslado, llegada, jornada, equipos,
-- firmas, constancia, cierre y enlace de firma), para que todos decidan igual.
DROP FUNCTION IF EXISTS FN_OsPorVisitas;

DELIMITER $$

CREATE FUNCTION FN_OsPorVisitas(
    p_id_os BIGINT
) RETURNS TINYINT
READS SQL DATA
BEGIN
    DECLARE v_param DECIMAL(18,6) DEFAULT 0;

    SET v_param = IFNULL((SELECT MAX(m.Num2) FROM tabla_maestra m
                          WHERE m.Descripcion = 'PARAMETRO_PROGRAMACION' AND m.IdEmpresa = 1
                            AND m.String2 = 'PROGRAMACION_PARCIAL' AND m.eliminado_en IS NULL), 0);
    IF v_param <> 1 THEN RETURN 0; END IF;

    IF NOT EXISTS (SELECT 1 FROM programacion pr
                   WHERE pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL) THEN
        RETURN 0;
    END IF;

    IF EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = p_id_os AND k.id_programacion IS NULL) THEN
        RETURN 0;
    END IF;

    RETURN 1;
END$$

DELIMITER ;
