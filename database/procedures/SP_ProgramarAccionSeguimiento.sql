-- #4515 extra (24/12/2026, migración 167) — "Programar acción" del Detalle de Seguimiento: agenda una acción manual adicional a las
-- llamadas automáticas semanales, sin registrar una interacción (sin canal, resultado ni notas).
-- Se guarda en seguimiento_accion_automatica con origen = manual y semana NULL (ventana de realización: un día antes y un día
-- después de la fecha). El aviso anticipado (p_minutos_antes: 5, 10, 15, 20, 30 o 60, NULL = 15) lo manda el worker de
-- recordatorios (seguimiento_recordatorio origen programada). SP_ProcesarAccionesAutomaticasSeguimiento la marca realizada si se
-- registra un seguimiento en su ventana, o vencida si pasa la ventana; al cerrar el seguimiento queda cancelada.
-- Reglas (las mismas de la próxima acción de SP_RegistrarSeguimiento):
--   acción propuesta_seguimiento_registrar, propuesta en seguimiento ABIERTO y en alcance del usuario;
--   tipo de tarea del catálogo, fecha futura (hasta 1 año), prioridad del catálogo, responsable activo del área (o el mismo usuario).
--   Si el responsable es otra persona, se le notifica.
-- Resultados: 1 mensaje, 2 id_seguimiento (negativo = -id_accion_auto, como en las próximas acciones del detalle).
DROP PROCEDURE IF EXISTS SP_ProgramarAccionSeguimiento;

DELIMITER $$

CREATE PROCEDURE SP_ProgramarAccionSeguimiento(
    IN p_id_usuario      BIGINT,
    IN p_id_propuesta    BIGINT,
    IN p_id_tipo_accion  INT,
    IN p_fecha_accion    DATETIME,
    IN p_id_responsable  BIGINT,
    IN p_id_prioridad    INT,
    IN p_detalle         VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_minutos_antes   INT
)
proc: BEGIN
    DECLARE v_dias_sin_resp  INT;
    DECLARE v_meta           INT;
    DECLARE v_sla_horas      INT;
    DECLARE v_alerta_horas   INT;
    DECLARE v_existe         INT DEFAULT 0;
    DECLARE v_abierta        INT DEFAULT 0;
    DECLARE v_id_resp_prop   BIGINT;
    DECLARE v_numero         VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area           VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo_accion    VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_detalle        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_usuario        VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_minutos        INT;
    DECLARE v_id_accion      BIGINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_seg;
        SELECT 3 AS IdTipoMensaje,
               CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_detalle = NULLIF(TRIM(IFNULL(p_detalle, '')), '');
    SET v_minutos = IFNULL(p_minutos_antes, 15);

    IF FN_PermisoAccion(p_id_usuario, 'propuesta_seguimiento_registrar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para programar acciones de seguimiento.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Propuesta en seguimiento abierto y en alcance
    CALL SP_CalcularSeguimientoComercial(p_id_usuario, p_id_propuesta,
                                         v_dias_sin_resp, v_meta, v_sla_horas, v_alerta_horas);
    SELECT COUNT(*), MAX(id_responsable), MAX(numero),
           IFNULL(SUM(estado_seguimiento IN ('en_seguimiento', 'sin_respuesta', 'requiere_ajuste')), 0)
      INTO v_existe, v_id_resp_prop, v_numero, v_abierta
    FROM tmp_seg;
    DROP TEMPORARY TABLE IF EXISTS tmp_seg;

    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La propuesta no está en seguimiento comercial o no pertenece a tu área.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_abierta = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El seguimiento de esta propuesta ya está cerrado (aceptada o rechazada).' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT MAX(String1) INTO v_tipo_accion
    FROM tabla_maestra
    WHERE Descripcion = 'TIPO_ACCION_SEGUIMIENTO' AND IdEmpresa = 1 AND Num1 = p_id_tipo_accion;
    IF v_tipo_accion IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Seleccione el tipo de tarea de la acción.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_fecha_accion IS NULL OR p_fecha_accion <= NOW() THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha y hora de la acción deben ser futuras.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_fecha_accion > NOW() + INTERVAL 1 YEAR THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha de la acción no puede ser mayor a un año.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_id_prioridad IS NULL OR NOT EXISTS (
        SELECT 1 FROM tabla_maestra WHERE IdMaestro = 7 AND IdEmpresa = 1 AND Num1 = p_id_prioridad) THEN
        SELECT 1 AS IdTipoMensaje, 'Seleccione la prioridad de la acción.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT area INTO v_area FROM usuario WHERE id_usuario = v_id_resp_prop;
    IF p_id_responsable IS NULL OR NOT EXISTS (
        SELECT 1 FROM usuario
        WHERE id_usuario = p_id_responsable AND eliminado_en IS NULL AND estado = 'activo'
          AND (area = v_area OR id_usuario = p_id_usuario)) THEN
        SELECT 1 AS IdTipoMensaje, 'Seleccione un responsable activo del área para la acción.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF v_minutos NOT IN (5, 10, 15, 20, 30, 60) THEN
        SELECT 1 AS IdTipoMensaje,
               'Seleccione con cuántos minutos de anticipación desea la notificación (5, 10, 15, 20, 30 o 60).' AS Mensaje;
        LEAVE proc;
    END IF;

    IF EXISTS (SELECT 1 FROM seguimiento_accion_automatica
               WHERE id_propuesta = p_id_propuesta AND eliminado_en IS NULL AND estado = 'pendiente'
                 AND origen = 'manual' AND fecha_accion = p_fecha_accion AND IFNULL(id_tipo_accion, 0) = p_id_tipo_accion) THEN
        SELECT 1 AS IdTipoMensaje, 'Ya hay una acción de ese tipo programada para esa misma fecha y hora.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    INSERT INTO seguimiento_accion_automatica (id_propuesta, origen, semana, inicio_semana, fecha_accion, id_tipo_accion,
                                               id_prioridad, id_responsable, detalle, minutos_antes, creado_por)
    VALUES (p_id_propuesta, 'manual', NULL, p_fecha_accion - INTERVAL 1 DAY, p_fecha_accion, p_id_tipo_accion,
            p_id_prioridad, p_id_responsable, v_detalle, v_minutos, p_id_usuario);
    SET v_id_accion = LAST_INSERT_ID();

    INSERT INTO seguimiento_recordatorio (id_propuesta, origen, id_origen, id_usuario_destino, id_tipo_accion,
                                          fecha_accion, minutos_antes, fecha_notificar, creado_por)
    VALUES (p_id_propuesta, 'programada', v_id_accion, p_id_responsable, p_id_tipo_accion,
            p_fecha_accion, v_minutos, p_fecha_accion - INTERVAL v_minutos MINUTE, p_id_usuario);

    IF p_id_responsable <> p_id_usuario THEN
        SELECT CONCAT(nombre, ' ', apellido) INTO v_usuario FROM usuario WHERE id_usuario = p_id_usuario;
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        VALUES (p_id_responsable, 5,
                LEFT(CONCAT('Acción programada: ', v_numero), 150),
                CONCAT(IFNULL(v_usuario, 'Un usuario'), ' te asignó "', v_tipo_accion, '" para la propuesta ', v_numero,
                       ' el ', DATE_FORMAT(p_fecha_accion, '%d/%m/%Y %H:%i'), '.'),
                'propuesta', p_id_propuesta, NOW(), p_id_usuario);
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Acción programada.' AS Mensaje;
    SELECT -v_id_accion AS id_seguimiento;
END$$

DELIMITER ;
