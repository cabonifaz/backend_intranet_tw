-- ============================================================
-- SP_AsignarTipoServicioSsomaOs  (M10 SSOMA · HU-49 Ficha OS · escritura)
-- Completa o corrige el tipo de servicio de una OS/OM (orden_servicio.id_tipo_servicio) para cruzarla con la matriz.
-- Pensado para las órdenes emitidas antes de que el formulario de OS pidiera el tipo de servicio.
-- Reglas: la OS tiene registro SSOMA en pendiente_ssoma o habilitada_ssoma (enviada / aceptada / con excepción → [409]);
--         tipo de servicio del catálogo TIPO_SERVICIO. Evento tipo_servicio_asignado. La re-validación la dispara el back.
-- Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 (id_tipo_servicio, tipo_servicio).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AsignarTipoServicioSsomaOs;

DELIMITER $$

CREATE PROCEDURE SP_AsignarTipoServicioSsomaOs(
    IN p_id_usuario       BIGINT,
    IN p_id_os            BIGINT,
    IN p_id_tipo_servicio BIGINT
)
proc: BEGIN
    DECLARE v_estado   VARCHAR(30);
    DECLARE v_anterior BIGINT;
    DECLARE v_nombre   VARCHAR(200);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar la validación SSOMA de las órdenes.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(v.estado_ssoma), MAX(os.id_tipo_servicio) INTO v_estado, v_anterior
    FROM   ssoma_validacion_os v JOIN orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL
    WHERE  v.id_os = p_id_os;
    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La orden no está en la validación SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_estado NOT IN ('pendiente_ssoma', 'habilitada_ssoma') THEN
        SELECT 1 AS IdTipoMensaje, '[409] La orden ya avanzó en el flujo SSOMA: no se puede cambiar su tipo de servicio.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(ts.String1) INTO v_nombre
    FROM   tabla_maestra ts
    WHERE  ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = p_id_tipo_servicio
      AND  ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1);
    IF v_nombre IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El tipo de servicio no es válido.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;
    UPDATE orden_servicio SET id_tipo_servicio = p_id_tipo_servicio, modificado_por = p_id_usuario, modificado_en = NOW()
    WHERE  id_os = p_id_os;
    IF NOT (v_anterior <=> p_id_tipo_servicio) THEN
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (p_id_os, 'tipo_servicio_asignado', p_id_usuario,
                JSON_OBJECT('idTipoServicioAnterior', v_anterior, 'idTipoServicio', p_id_tipo_servicio, 'tipoServicio', v_nombre));
    END IF;
    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Tipo de servicio: ', v_nombre, '.') AS Mensaje;
    SELECT p_id_tipo_servicio AS id_tipo_servicio, v_nombre AS tipo_servicio;
END$$

DELIMITER ;
