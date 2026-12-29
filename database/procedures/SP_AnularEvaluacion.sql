-- M18 Evaluaciones (HU-104) Anular una evaluación en borrador o programada (en ejecución ya la abrió el técnico).
-- Motivo tipificado (MOTIVO_ANULACION_EVALUACION) + comentario de 20 a 500 caracteres, como la anulación de OS/OM.
-- Libera el estado operativo de los equipos (si siguen en evaluacion y no están en otra evaluación activa) y, si estaba
-- programada, avisa a los técnicos. La app móvil deja de mostrarla por el estado. Acceso: evaluacion_gestionar.
-- Resultados: 1 mensaje, 2 evaluación anulada.
DROP PROCEDURE IF EXISTS SP_AnularEvaluacion;

DELIMITER $$

CREATE PROCEDURE SP_AnularEvaluacion(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_motivo     INT,
    IN p_comentario    VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_estado  VARCHAR(20) DEFAULT NULL;
    DECLARE v_numero  VARCHAR(20) DEFAULT NULL;
    DECLARE v_resp    BIGINT DEFAULT NULL;
    DECLARE v_apoyo   BIGINT DEFAULT NULL;
    DECLARE v_motivo  VARCHAR(200) DEFAULT NULL;
    DECLARE v_razon   VARCHAR(500) DEFAULT NULL;
    DECLARE v_usuario VARCHAR(200) DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para anular evaluaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET p_comentario = TRIM(IFNULL(p_comentario, ''));

    SELECT e.estado, e.numero_evaluacion, e.id_tecnico_responsable, e.id_tecnico_apoyo, c.razon_social
      INTO v_estado, v_numero, v_resp, v_apoyo, v_razon
    FROM evaluacion e LEFT JOIN cliente c ON c.id_cliente = e.id_cliente
    WHERE e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL;

    SELECT LEFT(String1, 200) INTO v_motivo FROM tabla_maestra
    WHERE Descripcion = 'MOTIVO_ANULACION_EVALUACION' AND IdEmpresa = 1 AND Num1 = p_id_motivo AND eliminado_en IS NULL LIMIT 1;

    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_estado NOT IN ('borrador', 'programada') THEN
        SELECT 1 AS IdTipoMensaje, 'Solo se puede anular una evaluación en borrador o programada.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_motivo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Elige un motivo de anulación válido.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF CHAR_LENGTH(p_comentario) < 20 THEN
        SELECT 1 AS IdTipoMensaje, 'La justificación es obligatoria (mínimo 20 caracteres).' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT LEFT(TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))), 200) INTO v_usuario FROM usuario WHERE id_usuario = p_id_usuario;

    START TRANSACTION;

    UPDATE evaluacion
    SET estado = 'anulada', id_motivo_anulacion = p_id_motivo, comentario_anulacion = p_comentario,
        anulado_en = NOW(), anulado_por = p_id_usuario, modificado_por = p_id_usuario
    WHERE id_evaluacion = p_id_evaluacion;

    UPDATE equipo_cliente ec
    JOIN evaluacion_equipo ee ON ee.id_equipo = ec.id_equipo AND ee.id_evaluacion = p_id_evaluacion AND ee.eliminado_en IS NULL
    SET ec.estado_operativo = NULL, ec.UsuMod = LEFT(CONCAT('auto: evaluacion ', v_numero, ' anulada'), 100), ec.FchMod = NOW()
    WHERE ec.estado_operativo = 'evaluacion'
      AND NOT EXISTS (SELECT 1 FROM evaluacion_equipo e2
                      JOIN evaluacion ev2 ON ev2.id_evaluacion = e2.id_evaluacion
                      WHERE e2.id_equipo = ec.id_equipo AND e2.eliminado_en IS NULL AND ev2.eliminado_en IS NULL
                        AND ev2.id_evaluacion <> p_id_evaluacion AND ev2.estado IN ('programada', 'en_ejecucion'));

    INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario)
    VALUES (p_id_evaluacion, 'anulacion', 'Evaluación anulada',
            LEFT(CONCAT('Motivo: ', v_motivo, '. ', p_comentario, ' (', IFNULL(v_usuario, 'el sistema'), ').'), 1000),
            v_estado, 'anulada', p_id_usuario);

    IF v_estado = 'programada' THEN
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                                  modulo_origen, tipo_origen, prioridad_origen)
        SELECT x.id_usuario, 5, CONCAT('Evaluación anulada: ', v_numero),
               LEFT(CONCAT('Se anuló la evaluación ', v_numero, ' de ', IFNULL(v_razon, 'el cliente'), '. Motivo: ', v_motivo, '.'), 1000),
               'evaluacion', p_id_evaluacion, NOW(), p_id_usuario, 'evaluaciones', 'cambio_estado', 'alta'
        FROM (SELECT v_resp AS id_usuario UNION SELECT v_apoyo) x
        WHERE x.id_usuario IS NOT NULL AND x.id_usuario <> p_id_usuario;
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Evaluación ', v_numero, ' anulada.') AS Mensaje;

    SELECT e.id_evaluacion, e.numero_evaluacion, e.estado, 0 AS emitida,
           e.id_tecnico_responsable, e.id_tecnico_apoyo, e.fecha_evaluacion
    FROM evaluacion e WHERE e.id_evaluacion = p_id_evaluacion;
END$$

DELIMITER ;
