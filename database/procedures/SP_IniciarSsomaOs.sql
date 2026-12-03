-- ============================================================
-- SP_IniciarSsomaOs  (M10 SSOMA · motor de validación · USO DEL SISTEMA)
-- Lo llama el back justo después de emitir o re-emitir una OS/OM (SP_GuardarOrdenServicio). No valida permiso: la acción ya
-- la autorizó la emisión.
--   · OS emitida sin registro SSOMA → la registra en pendiente_ssoma (evento os_recibida) y la evalúa (puede quedar habilitada_ssoma).
--   · Con registro → solo la re-evalúa (re-emisión).
--   · OS ya programada o en curso sin registro → no se registra (opción A del 02/12/2026).
-- Resultados: 1 mensaje · 2 (id_os, registrada, estado_anterior, estado_nuevo, alerta).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_IniciarSsomaOs;

DELIMITER $$

CREATE PROCEDURE SP_IniciarSsomaOs(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_estado_os  VARCHAR(30);
    DECLARE v_registrada TINYINT DEFAULT 0;
    DECLARE v_ant        VARCHAR(30);
    DECLARE v_nue        VARCHAR(30);
    DECLARE v_alerta     TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SELECT MAX(estado) INTO v_estado_os FROM orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL;
    IF v_estado_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    IF NOT EXISTS (SELECT 1 FROM ssoma_validacion_os WHERE id_os = p_id_os) THEN
        IF v_estado_os <> 'emitida' THEN
            ROLLBACK;
            SELECT 2 AS IdTipoMensaje, 'La orden no está pendiente de programar: no entra a la validación SSOMA.' AS Mensaje;
            SELECT p_id_os AS id_os, 0 AS registrada, NULL AS estado_anterior, NULL AS estado_nuevo, 0 AS alerta;
            LEAVE proc;
        END IF;
        INSERT INTO ssoma_validacion_os (id_os, estado_ssoma) VALUES (p_id_os, 'pendiente_ssoma');
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (p_id_os, 'os_recibida', NULLIF(p_id_usuario, 0), JSON_OBJECT('origen', 'emision'));
        SET v_registrada = 1;
    END IF;

    CALL SP_EvaluarSsomaOsInterno(p_id_os, 'emision', p_id_usuario, v_ant, v_nue, v_alerta);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Estado SSOMA: ', v_nue, '.') AS Mensaje;
    SELECT p_id_os AS id_os, v_registrada AS registrada, IF(v_registrada = 1, NULL, v_ant) AS estado_anterior, v_nue AS estado_nuevo, v_alerta AS alerta;
END$$

DELIMITER ;
