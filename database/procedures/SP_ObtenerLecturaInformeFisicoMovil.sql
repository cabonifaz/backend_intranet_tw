-- ============================================================
-- SP_ObtenerLecturaInformeFisicoMovil  (App Mobile · lectura con IA del informe a mano · SOLO LECTURA)
-- La última lectura del informe a mano del equipo, para proponer sus valores en Variables ambientales y Ensayos. Solo para el técnico de la OS.
--   vigente = 1 si la hoja leída sigue siendo la foto vigente del informe (si se volvió a tomar, hay que leerla de nuevo).
-- Resultados: 1 mensaje · 2 (0 o 1 fila: id_lectura, leido_en, hojas, vigente, datos).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerLecturaInformeFisicoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerLecturaInformeFisicoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_id_eq  BIGINT DEFAULT NULL;
    DECLARE v_actual BIGINT DEFAULT NULL;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT oe.id_equipo INTO v_id_eq
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_id_eq IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(f.id_evidencia) INTO v_actual FROM evidencia_fotografica f
    WHERE  f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'informe' AND f.pagina = 1 AND f.vigente = 1 AND f.eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT l.id_lectura, CONVERT_TZ(l.creado_en, '+00:00', '-05:00') AS leido_en, l.hojas,
           IF(v_actual IS NOT NULL AND l.id_evidencia = v_actual, 1, 0) AS vigente, CAST(l.datos AS CHAR) AS datos
    FROM   lectura_informe_fisico_movil l
    WHERE  l.id_os = p_id_os AND l.id_os_equipo = p_id_os_equipo AND l.eliminado_en IS NULL
    ORDER BY l.id_lectura DESC LIMIT 1;
END$$

DELIMITER ;
