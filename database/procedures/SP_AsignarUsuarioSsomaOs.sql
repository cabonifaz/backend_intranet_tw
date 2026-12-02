-- ============================================================
-- SP_AsignarUsuarioSsomaOs  (M10 SSOMA · HU-49 Ficha OS · escritura)
-- Asigna (o quita, con p_id_asignado NULL/0) el usuario SSOMA que gestiona la OS/OM.
-- Reglas: la OS tiene registro SSOMA; el asignado es un usuario activo del área ssoma. Evento asignacion_usuario.
-- Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 (id_usuario_asignado, usuario_asignado).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AsignarUsuarioSsomaOs;

DELIMITER $$

CREATE PROCEDURE SP_AsignarUsuarioSsomaOs(
    IN p_id_usuario  BIGINT,
    IN p_id_os       BIGINT,
    IN p_id_asignado BIGINT
)
proc: BEGIN
    DECLARE v_anterior BIGINT;
    DECLARE v_nombre   VARCHAR(220);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar la validación SSOMA de las órdenes.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ssoma_validacion_os WHERE id_os = p_id_os) THEN
        SELECT 1 AS IdTipoMensaje, 'La orden no está en la validación SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_id_asignado, 0) > 0 THEN
        SELECT MAX(TRIM(CONCAT(nombre, ' ', apellido))) INTO v_nombre
        FROM   usuario WHERE id_usuario = p_id_asignado AND eliminado_en IS NULL AND estado = 'activo' AND area = 'ssoma';
        IF v_nombre IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'El usuario a asignar debe ser un usuario activo del área SSOMA.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    START TRANSACTION;
    SELECT id_usuario_asignado INTO v_anterior FROM ssoma_validacion_os WHERE id_os = p_id_os FOR UPDATE;
    UPDATE ssoma_validacion_os SET id_usuario_asignado = NULLIF(p_id_asignado, 0) WHERE id_os = p_id_os;
    IF NOT (v_anterior <=> NULLIF(p_id_asignado, 0)) THEN
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (p_id_os, 'asignacion_usuario', p_id_usuario,
                JSON_OBJECT('idUsuarioAnterior', v_anterior, 'idUsuarioAsignado', NULLIF(p_id_asignado, 0), 'usuarioAsignado', v_nombre));
    END IF;
    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_nombre IS NULL, 'Asignación quitada.', CONCAT('Orden asignada a ', v_nombre, '.')) AS Mensaje;
    SELECT NULLIF(p_id_asignado, 0) AS id_usuario_asignado, v_nombre AS usuario_asignado;
END$$

DELIMITER ;
