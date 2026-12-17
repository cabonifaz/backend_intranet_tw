-- ============================================================
-- SP_ObtenerFirmaPublica  (página pública de firma — sin sesión: el acceso lo da el enlace)
-- tipo = conformidad (constancia: todos los informes) · informes (solo los del responsable del enlace).
-- Resultados: 1 mensaje · 2 (solo éxito) tipo, id_os, id_usuario (técnico del enlace; no se envía al navegador), numero_os, cliente, contacto_nombre, id_programacion ·
--   3 informes (id_os_equipo, numero_informe, equipo, codigo_equipo).
-- Programación parcial: si el enlace es de una visita (os_firma_enlace.id_programacion), solo los informes de esa visita.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerFirmaPublica;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerFirmaPublica(
    IN p_token VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin
)
proc: BEGIN
    DECLARE p_id_os BIGINT DEFAULT NULL;
    DECLARE v_usuario BIGINT DEFAULT NULL;
    DECLARE v_clave VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_responsable VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_prog BIGINT DEFAULT NULL;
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

    CALL SP_ValidarEnlaceFirma(p_token, p_id_os, v_usuario, v_clave, v_prog);
    IF p_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Este enlace ya no está disponible.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarFirmasOsMovil(p_id_os, v_prog, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    SELECT r.nombre INTO v_responsable FROM tmp_fm_resp r WHERE r.clave = v_clave;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT IF(v_clave IS NULL, 'conformidad', 'informes') AS tipo, v_clave AS clave, os.id_os, v_usuario AS id_usuario, os.numero AS numero_os, COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social) AS cliente, IF(v_clave IS NULL, cc.nombres, v_responsable) AS contacto_nombre,
           v_prog AS id_programacion
    FROM   orden_servicio os
    LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN contacto_cliente cc ON cc.id_contacto = os.id_contacto AND cc.SoftDelete = 0
    WHERE  os.id_os = p_id_os;
    SELECT i.id_os_equipo, i.numero_informe, i.equipo, i.codigo_equipo FROM tmp_fm_inf i WHERE i.completo = 1 AND (v_clave IS NULL OR i.clave = v_clave) ORDER BY i.n;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
END$$

DELIMITER ;
