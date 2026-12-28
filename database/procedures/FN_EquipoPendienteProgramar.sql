-- ============================================================
-- FN_EquipoPendienteProgramar  (#4520 programación por cantidad mínima · cálculo común de la programación parcial)
-- 1 si el equipo de la OS todavía espera una visita: no está ejecutado y ninguna programación activa de la OS lo tiene.
-- Una programación "lo tiene" (programacion_equipo) así:
--   · por equipos elegidos (equipos_minimos NULL, flujo del #4509): mientras la programación no esté cancelada;
--   · por cantidad mínima (equipos_minimos > 0): el equipo lo TOMÓ el técnico en la app y la visita sigue abierta
--     (sin cerrar ni finalizada). Si la visita se cierra con el equipo sin terminar, vuelve a quedar pendiente.
-- Un equipo ejecutado nunca está pendiente. La usan SP_ArmarBaseProgramacion, SP_PrepararProgramacion, SP_CrearProgramacion,
-- SP_ObtenerPendientesProgramacion, SP_RecalcularEstadoOsProgramaciones y SP_ValidarLoteProgramacionMasiva.
-- ============================================================
DROP FUNCTION IF EXISTS FN_EquipoPendienteProgramar;

DELIMITER $$

CREATE FUNCTION FN_EquipoPendienteProgramar(p_id_os BIGINT, p_id_equipo BIGINT)
RETURNS TINYINT
READS SQL DATA
BEGIN
    IF EXISTS (SELECT 1 FROM os_equipo oe
               WHERE oe.id_os = p_id_os AND oe.id_equipo = p_id_equipo AND oe.eliminado_en IS NULL
                 AND oe.estado_ejecucion = 'ejecutado') THEN
        RETURN 0;
    END IF;

    IF EXISTS (SELECT 1 FROM programacion_equipo pe
               JOIN programacion px ON px.id_programacion = pe.id_programacion AND px.id_os = p_id_os
                                   AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL
               WHERE pe.id_equipo = p_id_equipo AND pe.eliminado_en IS NULL
                 AND (px.equipos_minimos IS NULL
                      OR (px.cerrada_en IS NULL AND px.estado_campo <> 'finalizada'))) THEN
        RETURN 0;
    END IF;

    RETURN 1;
END$$

DELIMITER ;
