-- ============================================================
-- SP_CrearEnlaceFirmaResponsableMovil  (App Mobile — "Enviar link" / "Generar QR" en la firma del responsable)
-- Devuelve el enlace vigente de ese responsable o crea uno con p_token (30 días). Con él firma SOLO sus informes desde su propio equipo.
-- Resultados: 1 mensaje · 2 (solo éxito) token, vence_en (hora de Lima), numero_os.
-- p_id_programacion (programación parcial): obligatoria si la OS va por visitas: el responsable se busca en los informes de esa visita y el
--   enlace queda ligado a ella (os_firma_enlace.id_programacion).
-- Requiere las migraciones 105, 144, 145 y 153.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CrearEnlaceFirmaResponsableMovil;

DELIMITER $$

CREATE PROCEDURE SP_CrearEnlaceFirmaResponsableMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_clave      VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_token      VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_prog   BIGINT DEFAULT NULL;
    DECLARE v_msg_v  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_token  VARCHAR(43)  CHARACTER SET ascii COLLATE ascii_bin DEFAULT NULL;
    DECLARE v_nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_firmado TINYINT DEFAULT 0;
    DECLARE v_hasta  DATETIME DEFAULT NULL;
    DECLARE v_lock   BIGINT DEFAULT NULL;
    DECLARE v_ahora  DATETIME DEFAULT UTC_TIMESTAMP();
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
    SELECT r.nombre, r.firmado INTO v_nombre, v_firmado FROM tmp_fm_resp r WHERE r.clave = p_clave;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    IF v_nombre IS NULL THEN
        SET v_msg = 'Ese responsable no tiene informes generados en este servicio.';
    ELSEIF EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = p_id_os AND k.clave_visita = IFNULL(v_prog, 0) AND k.cerrada_en IS NOT NULL) THEN
        SET v_msg = 'El servicio ya está cerrado: el enlace ya no se puede usar.';
    ELSEIF v_firmado = 1 THEN
        SET v_msg = CONCAT(v_nombre, ' ya firmó sus informes.');
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT e.token, e.vence_en INTO v_token, v_hasta FROM os_firma_enlace e
    WHERE  e.id_os = p_id_os AND e.clave = p_clave AND (e.id_programacion <=> v_prog) AND e.usado_en IS NULL AND e.vence_en > v_ahora ORDER BY e.id_enlace DESC LIMIT 1;
    IF v_token IS NULL THEN
        SET v_token = p_token, v_hasta = v_ahora + INTERVAL 30 DAY;
        INSERT INTO os_firma_enlace (id_os, id_programacion, clave, token, creado_por, creado_en, vence_en)
        VALUES (p_id_os, v_prog, p_clave, v_token, p_id_usuario, v_ahora, v_hasta);
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_firma_responsable', p_id_os, 'enlace_firma_creado', NULL, 'pendiente', LEFT(CONCAT('Enlace de firma para ', v_nombre, ' · ', v_num), 900), p_id_usuario, NOW(),
                JSON_OBJECT('id_os', p_id_os, 'clave', p_clave));
    END IF;
    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_token AS token, CONVERT_TZ(v_hasta, '+00:00', '-05:00') AS vence_en, v_num AS numero_os;
END$$

DELIMITER ;
