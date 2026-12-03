-- ============================================================
-- SP_ObtenerHojasInformeFisicoMovil  (App Mobile · lectura con IA del informe a mano — apoyo de la API · SOLO LECTURA)
-- Antes de llamar a la IA, la API pide aquí las hojas del informe a mano del equipo:
--   - La OS debe ser del técnico (principal u os_personal) y el equipo un objetivo de esa OS; el servicio debe llevar informe físico.
--   - Hojas = la última captura vigente de cada página de la evidencia «informe» que la IA aprobó o el técnico forzó (las rechazadas no se leen), hasta 4.
--   - Límite de uso: 5 lecturas por técnico y equipo cada 10 minutos (cada lectura llama a la IA).
-- Resultados: 1 mensaje · 2 (id_evidencia = hoja 1, hojas) · 3 hojas (pagina, ruta), por página.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerHojasInformeFisicoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerHojasInformeFisicoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_estado  VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_fisico  TINYINT DEFAULT NULL;
    DECLARE v_id_eq   BIGINT DEFAULT NULL;
    DECLARE v_recient INT DEFAULT 0;
    DECLARE v_hoja1   BIGINT DEFAULT NULL;
    DECLARE v_hojas   INT DEFAULT 0;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT os.estado, os.informe_fisico INTO v_estado, v_fisico
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT oe.id_equipo INTO v_id_eq FROM os_equipo oe WHERE oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL;
    IF v_id_eq IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El equipo no forma parte de los objetivos de este servicio.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_fisico = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Este servicio no lleva informe físico.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_recient
    FROM   lectura_informe_fisico_movil l
    WHERE  l.creado_por = p_id_usuario AND l.id_os_equipo = p_id_os_equipo AND l.creado_en >= UTC_TIMESTAMP() - INTERVAL 10 MINUTE;
    IF v_recient >= 5 THEN
        SELECT 1 AS IdTipoMensaje, 'Ya leíste este informe varias veces. Espera unos minutos para volver a leerlo.' AS Mensaje; LEAVE proc;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_hojas_inf;
    CREATE TEMPORARY TABLE tmp_hojas_inf AS
    SELECT f.pagina, f.id_evidencia, f.url_archivo AS ruta
    FROM   evidencia_fotografica f
    WHERE  f.id_evidencia IN (SELECT MAX(f2.id_evidencia) FROM evidencia_fotografica f2
                              WHERE f2.id_os = p_id_os AND f2.id_equipo = v_id_eq AND f2.codigo = 'informe'
                                AND f2.vigente = 1 AND f2.eliminado_en IS NULL AND f2.es_video = 0
                              GROUP BY f2.pagina)
      AND  (f.override_aprobado = 1 OR f.validacion_ia <> 'rechazada')
      AND  f.url_archivo NOT LIKE 'qr://%'
    ORDER BY f.pagina
    LIMIT 4;

    -- (una tabla temporal no se puede abrir dos veces en la misma consulta en MySQL: dos lecturas separadas)
    SELECT t.id_evidencia INTO v_hoja1 FROM tmp_hojas_inf t ORDER BY t.pagina LIMIT 1;
    SELECT COUNT(*) INTO v_hojas FROM tmp_hojas_inf;
    IF v_hojas = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_hojas_inf;
        SELECT 1 AS IdTipoMensaje, 'Primero toma la foto del informe a mano en el Registro fotográfico (aprobada o aceptada).' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_hoja1 AS id_evidencia, v_hojas AS hojas;
    SELECT t.pagina, t.ruta FROM tmp_hojas_inf t ORDER BY t.pagina;
    DROP TEMPORARY TABLE IF EXISTS tmp_hojas_inf;
END$$

DELIMITER ;
