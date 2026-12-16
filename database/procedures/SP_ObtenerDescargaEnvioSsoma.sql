-- ============================================================
-- SP_ObtenerDescargaEnvioSsoma  (M10 SSOMA · #4488 link de descarga · público, sin sesión)
-- El cliente abre el link del correo: valida el token (existe y no venció) y devuelve los documentos que viajaron
-- en ese envío (la API arma el ZIP con esas rutas exactas). Suma una descarga.
-- Sin permiso por usuario: el acceso lo da el token (32 bytes aleatorios). Mensaje único si no sirve, sin pistas.
-- Resultados: 1 mensaje · 2 cabecera (numero, razon_social, enlace_vence_en en hora de Lima)
--             3 documentos (tipo, requisito, tecnico, nombre, ruta).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerDescargaEnvioSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDescargaEnvioSsoma(
    IN p_token VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin
)
proc: BEGIN
    DECLARE v_id    BIGINT;
    DECLARE v_os    BIGINT;
    DECLARE v_vence DATETIME;
    DECLARE v_docs  JSON;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF p_token IS NULL OR p_token NOT REGEXP '^[A-Za-z0-9_-]{43}$' THEN
        SELECT 1 AS IdTipoMensaje, 'Este enlace ya no está disponible.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(id_envio), MAX(id_os), MAX(enlace_vence_en) INTO v_id, v_os, v_vence
    FROM   ssoma_envio_cliente WHERE token_enlace = p_token;
    IF v_id IS NULL OR v_vence IS NULL OR v_vence < UTC_TIMESTAMP() THEN
        SELECT 1 AS IdTipoMensaje, 'Este enlace ya no está disponible.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT docs_enviados INTO v_docs FROM ssoma_envio_cliente WHERE id_envio = v_id;

    UPDATE ssoma_envio_cliente SET descargas = descargas + 1, ultima_descarga_en = NOW() WHERE id_envio = v_id;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT os.numero, c.razon_social, CONVERT_TZ(v_vence, '+00:00', '-05:00') AS enlace_vence_en
    FROM   orden_servicio os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    WHERE  os.id_os = v_os;

    SELECT j.tipo, j.requisito, j.tecnico, j.nombre, j.ruta
    FROM   JSON_TABLE(IFNULL(v_docs, JSON_ARRAY()), '$[*]' COLUMNS (
               tipo      VARCHAR(20)  PATH '$.tipo',
               requisito VARCHAR(255) PATH '$.requisito',
               tecnico   VARCHAR(255) PATH '$.tecnico',
               nombre    VARCHAR(255) PATH '$.nombre',
               ruta      VARCHAR(500) PATH '$.ruta')) j
    WHERE  j.ruta IS NOT NULL;
END$$

DELIMITER ;
