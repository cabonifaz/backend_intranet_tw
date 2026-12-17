-- ============================================================
-- SP_CrearEnlaceFirmaMovil  (App Mobile — "Enviar link o QR al cliente")
-- Devuelve el enlace vigente de la OS o crea uno con p_token (30 días). Solo el técnico del servicio, con TODOS los informes generados y sin firma del cliente.
-- Resultados: 1 mensaje · 2 (solo éxito) token, vence_en (hora de Lima), numero_os.
-- p_id_programacion (programación parcial): obligatoria si la OS va por visitas: el enlace es de esa visita (os_firma_enlace.id_programacion)
--   y exige los informes de esa visita.
-- Requiere las migraciones 105, 144 y 153.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CrearEnlaceFirmaMovil;

DELIMITER $$

CREATE PROCEDURE SP_CrearEnlaceFirmaMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_token      VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_prog  BIGINT DEFAULT NULL;
    DECLARE v_msg_v VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_msg   VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_token VARCHAR(43)  CHARACTER SET ascii COLLATE ascii_bin DEFAULT NULL;
    DECLARE v_hasta DATETIME DEFAULT NULL;
    DECLARE v_lock  BIGINT DEFAULT NULL;
    DECLARE v_ahora DATETIME DEFAULT UTC_TIMESTAMP();
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    SET v_prog = p_id_programacion;
    CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 1, 1, v_prog, v_msg_v);
    IF v_msg_v IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg_v AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;
    SELECT os.id_os INTO v_lock FROM orden_servicio os WHERE os.id_os = p_id_os FOR UPDATE;
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_prog, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    IF EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = p_id_os AND k.clave_visita = IFNULL(v_prog, 0)
                 AND (k.firmado_en IS NOT NULL OR k.cerrada_en IS NOT NULL)) THEN
        SET v_msg = 'El cliente ya firmó la constancia: el enlace ya no se puede usar.';
    ELSEIF v_inf = 0 OR v_comp < v_inf THEN
        SET v_msg = 'Primero completa los informes de todos los equipos del servicio (incluido «Quién atiende en planta»).';
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT e.token, e.vence_en INTO v_token, v_hasta FROM os_firma_enlace e
    WHERE  e.id_os = p_id_os AND e.clave IS NULL AND (e.id_programacion <=> v_prog) AND e.usado_en IS NULL AND e.vence_en > v_ahora
    ORDER BY e.id_enlace DESC LIMIT 1;
    IF v_token IS NULL THEN
        SET v_token = p_token, v_hasta = v_ahora + INTERVAL 30 DAY;
        INSERT INTO os_firma_enlace (id_os, id_programacion, token, creado_por, creado_en, vence_en) VALUES (p_id_os, v_prog, v_token, p_id_usuario, v_ahora, v_hasta);
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_constancia', p_id_os, 'enlace_firma_creado', NULL, 'pendiente', CONCAT('Enlace de firma para el cliente creado · ', v_num), p_id_usuario, NOW(),
                JSON_OBJECT('id_os', p_id_os, 'id_programacion', v_prog));
    END IF;
    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_token AS token, CONVERT_TZ(v_hasta, '+00:00', '-05:00') AS vence_en, v_num AS numero_os;
END$$

DELIMITER ;
