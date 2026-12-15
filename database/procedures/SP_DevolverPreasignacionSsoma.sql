-- Flujo Operaciones antes de SSOMA (reunión con el cliente 14/12/2026, bloque 1) — SSOMA pide a Operaciones reasignar.
-- Cuando SSOMA detecta que un técnico pre-asignado no puede habilitarse, devuelve la OS/OM al paso 1 de Operaciones: la
-- pre-asignación vigente queda devuelta (con el motivo), la OS sale de SSOMA y Operaciones vuelve a pre-asignar.
-- Acceso: ssoma_os_gestionar.
--   p_motivo: obligatorio (10 a 500 caracteres): qué técnico y por qué.
-- Reglas: la OS existe, está EMITIDA, está en SSOMA y todavía no tiene la aceptación del cliente (aceptada_cliente no se devuelve).
-- Efectos: pre-asignación devuelta, registro SSOMA retirado (la línea de tiempo se conserva con el evento devuelta_operaciones),
--   auditoría y aviso a Operaciones (supervisores y administradores) y a quien pre-asignó.
-- Resultados: 1 mensaje, 2 (id_os, numero, motivo).
DROP PROCEDURE IF EXISTS SP_DevolverPreasignacionSsoma;

DELIMITER $$

CREATE PROCEDURE SP_DevolverPreasignacionSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_motivo     VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_numero  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo    VARCHAR(5)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado  VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ssoma   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_motivo  VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_pre  BIGINT DEFAULT NULL;
    DECLARE v_creador BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar la validación SSOMA de las órdenes.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_motivo = NULLIF(TRIM(IFNULL(p_motivo, '')), '');
    IF v_motivo IS NULL OR CHAR_LENGTH(v_motivo) < 10 THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo de la devolución (al menos 10 caracteres): qué técnico y por qué.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT numero, tipo, estado INTO v_numero, v_tipo, v_estado
    FROM orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL FOR UPDATE;
    IF v_numero IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'La orden no existe.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_estado <> 'emitida' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La orden ', v_numero, ' está ', REPLACE(v_estado, '_', ' '), ': ya no se devuelve a Operaciones.') AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT estado_ssoma INTO v_ssoma FROM ssoma_validacion_os WHERE id_os = p_id_os FOR UPDATE;
    IF v_ssoma IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La orden ', v_numero, ' no está en SSOMA: ya está en Operaciones.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_ssoma = 'aceptada_cliente' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La orden ', v_numero, ' ya tiene la aceptación del cliente: no se devuelve a Operaciones.') AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT MAX(id_preasignacion) INTO v_id_pre
    FROM os_preasignacion WHERE id_os = p_id_os AND estado = 'vigente' AND eliminado_en IS NULL;
    SELECT creado_por INTO v_creador FROM os_preasignacion WHERE id_preasignacion = v_id_pre;

    UPDATE os_preasignacion
    SET estado = 'devuelta', motivo_devolucion = v_motivo, devuelta_por = p_id_usuario, devuelta_en = NOW(), modificado_por = p_id_usuario
    WHERE id_os = p_id_os AND estado = 'vigente' AND eliminado_en IS NULL;

    DELETE FROM ssoma_validacion_os WHERE id_os = p_id_os;

    INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
    VALUES (p_id_os, 'devuelta_operaciones', p_id_usuario,
            JSON_OBJECT('estadoAnterior', v_ssoma, 'motivo', v_motivo, 'idPreasignacion', v_id_pre));

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion,
                                  id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_os, 'ssoma_devolver_operaciones', 'emitida', 'emitida',
            LEFT(CONCAT('SSOMA devolvió la ', v_tipo, ' ', v_numero, ' a Operaciones para reasignar técnicos: ', v_motivo), 1000),
            p_id_usuario, NOW(), JSON_OBJECT('estadoSsomaAnterior', v_ssoma, 'idPreasignacion', v_id_pre));

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT u.id_usuario, 5, CONCAT('Reasignar técnicos: ', v_numero),
           LEFT(CONCAT('SSOMA devolvió la ', v_tipo, ' ', v_numero, ': ', v_motivo, ' Vuelve a pre-asignarla.'), 1000),
           'orden_servicio', p_id_os, NOW(), p_id_usuario
    FROM usuario u
    WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_usuario
      AND ((u.area = 'operaciones' AND u.rol_sistema IN ('supervisor', 'administrador')) OR u.id_usuario = v_creador);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('La orden ', v_numero, ' volvió a Operaciones para reasignar técnicos.') AS Mensaje;
    SELECT p_id_os AS id_os, v_numero AS numero, v_motivo AS motivo;
END$$

DELIMITER ;
