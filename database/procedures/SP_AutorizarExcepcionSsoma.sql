-- ============================================================
-- SP_AutorizarExcepcionSsoma  (M10 SSOMA · HU-68 Excepción · escritura)
-- Autoriza una excepción para una OS que no cumple: pasa de pendiente_ssoma a habilitada_con_excepcion (evento excepcion_autorizada).
-- La excepción NO reemplaza la aprobación del cliente: la OS igual debe enviarse y ser aceptada.
-- Reglas: estado pendiente_ssoma (otro estado → [409]); motivo del catálogo MOTIVO_EXCEPCION_SSOMA (código o nombre);
--         sustento obligatorio (10 a 2000 caracteres); p_requisitos: arreglo JSON [{idRequisito, tipo, nombre}] (opcional).
-- Registro inmutable en ssoma_excepcion. Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 (id_excepcion, estado_ssoma).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AutorizarExcepcionSsoma;

DELIMITER $$

CREATE PROCEDURE SP_AutorizarExcepcionSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_motivo     VARCHAR(100)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_sustento   VARCHAR(2100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_requisitos TEXT
)
proc: BEGIN
    DECLARE v_estado   VARCHAR(30);
    DECLARE v_motivo   VARCHAR(100);
    DECLARE v_sustento VARCHAR(2100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id       BIGINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para autorizar excepciones SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(estado_ssoma) INTO v_estado FROM ssoma_validacion_os WHERE id_os = p_id_os;
    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La orden no está en la validación SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_estado <> 'pendiente_ssoma' THEN
        SELECT 1 AS IdTipoMensaje, '[409] Solo se puede autorizar una excepción a una orden pendiente de SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(String1) INTO v_motivo
    FROM   tabla_maestra
    WHERE  Descripcion = 'MOTIVO_EXCEPCION_SSOMA' AND IdEmpresa = 1 AND eliminado_en IS NULL
      AND  (String2 = TRIM(p_motivo) OR String1 = TRIM(p_motivo));
    IF v_motivo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Selecciona un motivo de excepción válido.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_sustento = TRIM(IFNULL(p_sustento, ''));
    IF CHAR_LENGTH(v_sustento) < 10 OR CHAR_LENGTH(v_sustento) > 2000 THEN
        SELECT 1 AS IdTipoMensaje, 'El sustento debe tener entre 10 y 2000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_requisitos IS NOT NULL AND (JSON_VALID(p_requisitos) = 0 OR JSON_TYPE(CAST(p_requisitos AS JSON)) <> 'ARRAY') THEN
        SELECT 1 AS IdTipoMensaje, 'La lista de requisitos incumplidos no es válida.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    INSERT INTO ssoma_excepcion (id_os, motivo, sustento, requisitos_incumplidos, id_usuario)
    VALUES (p_id_os, v_motivo, v_sustento, IF(p_requisitos IS NULL, NULL, CAST(p_requisitos AS JSON)), p_id_usuario);
    SET v_id = LAST_INSERT_ID();

    UPDATE ssoma_validacion_os SET estado_ssoma = 'habilitada_con_excepcion', actualizado_en = NOW() WHERE id_os = p_id_os;

    INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
    VALUES (p_id_os, 'excepcion_autorizada', p_id_usuario,
            JSON_OBJECT('idExcepcion', v_id, 'motivo', v_motivo, 'sustento', v_sustento,
                        'estadoAnterior', 'pendiente_ssoma', 'estadoNuevo', 'habilitada_con_excepcion',
                        'requisitosIncumplidos', IF(p_requisitos IS NULL, NULL, CAST(p_requisitos AS JSON))));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Excepción autorizada. La orden debe enviarse al cliente para su aceptación.' AS Mensaje;
    SELECT v_id AS id_excepcion, 'habilitada_con_excepcion' AS estado_ssoma;
END$$

DELIMITER ;
