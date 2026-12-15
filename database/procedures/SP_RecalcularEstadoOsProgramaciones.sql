-- Programación parcial, fase 2 (app móvil). Ayuda interna: NO devuelve resultados (CALL desde los SPs de la app).
-- Deriva el estado de la OS a partir del estado de campo de sus programaciones activas (programacion.estado_campo, migración 150),
-- con una sola regla. Los SPs de la app actualizan la PROGRAMACIÓN (traslado, llegada, fin) y llaman a este SP en vez de escribir
-- orden_servicio.estado. No abre transacción (usa la del SP que llama) ni valida permisos.
-- Regla (sobre las programaciones no canceladas de la OS):
--   · sin programaciones activas → no cambia nada (OS antigua o emitida; el SP que llama sigue con su comportamiento por OS)
--   · alguna en_ejecucion → en_ejecucion (si la OS estaba pausada o bloqueada, se conserva ese estado)
--   · si no, alguna en_ruta → en_ruta
--   · todas finalizadas y (con PROGRAMACION_PARCIAL = 1) sin equipos pendientes por programar → finalizada
--   · si no → programada (o reprogramada si así estaba): quedan visitas por hacer o equipos por programar
-- Reflejo en la OS (lo siguen leyendo seguimiento, expediente y bandejas): en en_ruta / en_ejecucion, la llegada de la programación
--   en campo; en finalizada, la última hora de fin.
--   p_estado (OUT): estado de la OS al terminar (NULL si la OS no existe).
DROP PROCEDURE IF EXISTS SP_RecalcularEstadoOsProgramaciones;

DELIMITER $$

CREATE PROCEDURE SP_RecalcularEstadoOsProgramaciones(
    IN  p_id_os      BIGINT,
    IN  p_id_usuario BIGINT,
    OUT p_estado     VARCHAR(20)
)
proc: BEGIN
    DECLARE v_actual  VARCHAR(20);
    DECLARE v_nuevo   VARCHAR(20);
    DECLARE v_n       INT DEFAULT 0;
    DECLARE v_ejec    INT DEFAULT 0;
    DECLARE v_ruta    INT DEFAULT 0;
    DECLARE v_fin     INT DEFAULT 0;
    DECLARE v_pend    INT DEFAULT 0;
    DECLARE v_param   DECIMAL(18,6) DEFAULT 0;
    DECLARE v_campo   BIGINT DEFAULT NULL;
    DECLARE v_hora_fin TIME DEFAULT NULL;

    SET v_actual = (SELECT estado FROM orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL);
    SET p_estado = v_actual;
    IF v_actual IS NULL OR v_actual IN ('anulada', 'borrador') THEN LEAVE proc; END IF;

    SELECT COUNT(*),
           IFNULL(SUM(estado_campo = 'en_ejecucion'), 0),
           IFNULL(SUM(estado_campo = 'en_ruta'), 0),
           IFNULL(SUM(estado_campo = 'finalizada'), 0)
      INTO v_n, v_ejec, v_ruta, v_fin
    FROM programacion
    WHERE id_os = p_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;

    IF v_n = 0 THEN LEAVE proc; END IF;

    CALL SP_LeerParametroProgramacion('PROGRAMACION_PARCIAL', 0, v_param);
    IF v_param = 1 THEN
        SET v_pend = (SELECT COUNT(*) FROM os_equipo oe
                      WHERE oe.id_os = p_id_os AND oe.eliminado_en IS NULL
                        AND NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                                        JOIN programacion px ON px.id_programacion = pe.id_programacion AND px.id_os = p_id_os
                                                            AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL
                                        WHERE pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL));
    END IF;

    SET v_nuevo = CASE
        WHEN v_ejec > 0 THEN IF(v_actual IN ('pausada', 'bloqueada'), v_actual, 'en_ejecucion')
        WHEN v_ruta > 0 THEN 'en_ruta'
        WHEN v_fin = v_n AND v_pend = 0 THEN 'finalizada'
        ELSE IF(v_actual = 'reprogramada', 'reprogramada', 'programada')
    END;

    -- Programación de referencia para la llegada: la que está en campo (en ejecución primero)
    SET v_campo = (SELECT id_programacion FROM programacion
                   WHERE id_os = p_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL
                     AND estado_campo IN ('en_ejecucion', 'en_ruta')
                   ORDER BY (estado_campo = 'en_ejecucion') DESC, fecha_ejecucion, hora_inicio
                   LIMIT 1);

    SET v_hora_fin = (SELECT MAX(px.hora_fin_real) FROM programacion px
                      WHERE px.id_os = p_id_os AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL);

    UPDATE orden_servicio os
    LEFT JOIN programacion pr ON pr.id_programacion = v_campo
    SET    os.estado            = v_nuevo,
           os.hora_llegada_real = IF(v_campo IS NOT NULL, pr.hora_llegada_real, os.hora_llegada_real),
           os.latitud_llegada   = IF(v_campo IS NOT NULL, pr.latitud_llegada, os.latitud_llegada),
           os.longitud_llegada  = IF(v_campo IS NOT NULL, pr.longitud_llegada, os.longitud_llegada),
           os.hora_fin_real     = IF(v_nuevo = 'finalizada', IFNULL(v_hora_fin, os.hora_fin_real), os.hora_fin_real),
           os.modificado_por    = IFNULL(NULLIF(p_id_usuario, 0), os.modificado_por)
    WHERE  os.id_os = p_id_os
      AND  (os.estado <> v_nuevo OR v_campo IS NOT NULL OR v_nuevo = 'finalizada');

    SET p_estado = v_nuevo;
END$$

DELIMITER ;
