-- ============================================================
-- SP_EliminarTipoSuministro  (#4482 · Maestros · Suministros · escritura)
-- Da de baja (borrado lógico) un Tipo de Suministro que ningún suministro vigente usa, y quita sus vínculos con los
-- tipos de servicio base (migración 147). Acción catalogo_suministro. Auditoría en auditoria_evento.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EliminarTipoSuministro;

DELIMITER $$

CREATE PROCEDURE SP_EliminarTipoSuministro(
    IN p_id_usuario BIGINT,
    IN p_id_tipo    INT
)
proc: BEGIN
    DECLARE v_codigo VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_usos   INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'catalogo_suministro') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para eliminar tipos de suministro.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT String2, String1 INTO v_codigo, v_nombre
    FROM tabla_maestra WHERE IdMaestro = 72 AND IdEmpresa = 1 AND Num1 = p_id_tipo AND eliminado_en IS NULL
    LIMIT 1;
    IF v_codigo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Tipo de suministro no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_usos FROM suministros WHERE tipo = v_codigo AND eliminado_en IS NULL;
    IF v_usos > 0 THEN
        SELECT 1 AS IdTipoMensaje,
               CONCAT('No se puede eliminar el tipo "', v_nombre, '": lo usan ', v_usos,
                      IF(v_usos = 1, ' suministro.', ' suministros.')) AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    UPDATE tabla_maestra SET eliminado_en = NOW(), eliminado_por = p_id_usuario
    WHERE IdMaestro = 72 AND IdEmpresa = 1 AND Num1 = p_id_tipo AND eliminado_en IS NULL;
    DELETE FROM tipo_suministro_tipo_servicio WHERE id_tipo_suministro = p_id_tipo;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('tipo_suministro', p_id_tipo, 'eliminar', NULL, NULL, CONCAT('Tipo de suministro ', v_nombre, ' eliminado.'),
            p_id_usuario, NOW(), JSON_OBJECT('codigo', v_codigo));

    COMMIT;
    SELECT 2 AS IdTipoMensaje, CONCAT('Tipo "', v_nombre, '" eliminado.') AS Mensaje;
END$$

DELIMITER ;
