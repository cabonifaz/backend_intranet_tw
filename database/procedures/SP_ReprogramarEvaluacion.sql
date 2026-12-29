-- M18 Evaluaciones (HU-104) Reprogramar: cambia la fecha y/o los técnicos de una evaluación programada (no los equipos).
-- La fecha no puede ser anterior a hoy; el apoyo es opcional y distinto del responsable; técnicos activos de Servicio Técnico.
-- Notifica a los técnicos que entran o siguen (nueva fecha) y a los que salen. La app móvil leerá los técnicos nuevos de la
-- evaluación (id_servicio, si existe, lo actualiza la app). Acceso: evaluacion_gestionar. Resultados: 1 mensaje, 2 evaluación.
DROP PROCEDURE IF EXISTS SP_ReprogramarEvaluacion;

DELIMITER $$

CREATE PROCEDURE SP_ReprogramarEvaluacion(
    IN p_id_usuario             BIGINT,
    IN p_id_evaluacion          BIGINT,
    IN p_fecha_evaluacion       DATE,
    IN p_id_tecnico_responsable BIGINT,
    IN p_id_tecnico_apoyo       BIGINT,
    IN p_motivo                 VARCHAR(400) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_estado    VARCHAR(20) DEFAULT NULL;
    DECLARE v_numero    VARCHAR(20) DEFAULT NULL;
    DECLARE v_fecha_act DATE DEFAULT NULL;
    DECLARE v_resp_act  BIGINT DEFAULT NULL;
    DECLARE v_apoyo_act BIGINT DEFAULT NULL;
    DECLARE v_razon     VARCHAR(500) DEFAULT NULL;
    DECLARE v_usuario   VARCHAR(200) DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para reprogramar evaluaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET p_motivo = NULLIF(TRIM(IFNULL(p_motivo, '')), '');
    IF p_id_tecnico_apoyo IS NOT NULL AND p_id_tecnico_apoyo <= 0 THEN SET p_id_tecnico_apoyo = NULL; END IF;

    SELECT e.estado, e.numero_evaluacion, e.fecha_evaluacion, e.id_tecnico_responsable, e.id_tecnico_apoyo, c.razon_social
      INTO v_estado, v_numero, v_fecha_act, v_resp_act, v_apoyo_act, v_razon
    FROM evaluacion e LEFT JOIN cliente c ON c.id_cliente = e.id_cliente
    WHERE e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL;

    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_estado <> 'programada' THEN
        SELECT 1 AS IdTipoMensaje, 'Solo se puede reprogramar una evaluación programada.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_fecha_evaluacion IS NULL OR p_fecha_evaluacion < CURDATE() THEN
        SELECT 1 AS IdTipoMensaje, 'La nueva fecha es obligatoria y no puede ser anterior a hoy.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_tecnico_responsable, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Elige el técnico responsable.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_id_tecnico_apoyo IS NOT NULL AND p_id_tecnico_apoyo = p_id_tecnico_responsable THEN
        SELECT 1 AS IdTipoMensaje, 'El técnico de apoyo debe ser distinto del responsable.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM usuario u WHERE u.id_usuario = p_id_tecnico_responsable AND u.eliminado_en IS NULL AND u.estado = 'activo'
                     AND u.area = 'servicio_tecnico' AND (u.cargo IS NULL OR u.cargo NOT LIKE 'asistente\_%'))
       OR (p_id_tecnico_apoyo IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM usuario u WHERE u.id_usuario = p_id_tecnico_apoyo AND u.eliminado_en IS NULL AND u.estado = 'activo'
              AND u.area = 'servicio_tecnico' AND (u.cargo IS NULL OR u.cargo NOT LIKE 'asistente\_%'))) THEN
        SELECT 1 AS IdTipoMensaje, 'Los técnicos deben ser usuarios activos de Servicio Técnico.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_fecha_evaluacion = v_fecha_act AND p_id_tecnico_responsable = v_resp_act
       AND IFNULL(p_id_tecnico_apoyo, 0) = IFNULL(v_apoyo_act, 0) THEN
        SELECT 1 AS IdTipoMensaje, 'No hay cambios: la fecha y los técnicos son los mismos.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT LEFT(TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))), 200) INTO v_usuario FROM usuario WHERE id_usuario = p_id_usuario;

    START TRANSACTION;

    UPDATE evaluacion
    SET fecha_evaluacion = p_fecha_evaluacion, id_tecnico_responsable = p_id_tecnico_responsable, id_tecnico_apoyo = p_id_tecnico_apoyo,
        modificado_por = p_id_usuario
    WHERE id_evaluacion = p_id_evaluacion;

    INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario)
    VALUES (p_id_evaluacion, 'reprogramacion', 'Evaluación reprogramada',
            LEFT(CONCAT(IF(p_fecha_evaluacion <> v_fecha_act,
                           CONCAT('Fecha: ', DATE_FORMAT(v_fecha_act, '%d/%m/%Y'), ' a ', DATE_FORMAT(p_fecha_evaluacion, '%d/%m/%Y'), '. '), ''),
                        IF(p_id_tecnico_responsable <> v_resp_act OR IFNULL(p_id_tecnico_apoyo, 0) <> IFNULL(v_apoyo_act, 0), 'Cambio de técnicos. ', ''),
                        IFNULL(CONCAT('Motivo: ', p_motivo, '. '), ''), 'Por ', IFNULL(v_usuario, 'el sistema'), '.'), 1000),
            'programada', 'programada', p_id_usuario);

    -- Técnicos que entran o siguen
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                              modulo_origen, tipo_origen, prioridad_origen)
    SELECT x.id_usuario, 5,
           IF(x.id_usuario IN (IFNULL(v_resp_act, 0), IFNULL(v_apoyo_act, 0)), CONCAT('Evaluación reprogramada: ', v_numero),
              CONCAT('Nueva evaluación asignada: ', v_numero)),
           LEFT(CONCAT('Evaluación ', v_numero, ' de ', IFNULL(v_razon, 'el cliente'), ' para el ', DATE_FORMAT(p_fecha_evaluacion, '%d/%m/%Y'),
                       IFNULL(CONCAT('. Motivo: ', p_motivo), ''), '.'), 1000),
           'evaluacion', p_id_evaluacion, NOW(), p_id_usuario, 'evaluaciones',
           IF(x.id_usuario IN (IFNULL(v_resp_act, 0), IFNULL(v_apoyo_act, 0)), 'cambio_estado', 'asignacion'), 'normal'
    FROM (SELECT p_id_tecnico_responsable AS id_usuario UNION SELECT p_id_tecnico_apoyo) x
    WHERE x.id_usuario IS NOT NULL AND x.id_usuario <> p_id_usuario;

    -- Técnicos que salen
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                              modulo_origen, tipo_origen, prioridad_origen)
    SELECT x.id_usuario, 5, CONCAT('Asignación retirada: ', v_numero),
           LEFT(CONCAT('Ya no estás asignado a la evaluación ', v_numero, ' de ', IFNULL(v_razon, 'el cliente'), '.'), 1000),
           'evaluacion', p_id_evaluacion, NOW(), p_id_usuario, 'evaluaciones', 'cambio_estado', 'normal'
    FROM (SELECT v_resp_act AS id_usuario UNION SELECT v_apoyo_act) x
    WHERE x.id_usuario IS NOT NULL AND x.id_usuario <> p_id_usuario
      AND x.id_usuario <> p_id_tecnico_responsable AND x.id_usuario <> IFNULL(p_id_tecnico_apoyo, 0);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Evaluación ', v_numero, ' reprogramada.') AS Mensaje;

    SELECT e.id_evaluacion, e.numero_evaluacion, e.estado, 0 AS emitida,
           e.id_tecnico_responsable, e.id_tecnico_apoyo, e.fecha_evaluacion
    FROM evaluacion e WHERE e.id_evaluacion = p_id_evaluacion;
END$$

DELIMITER ;
