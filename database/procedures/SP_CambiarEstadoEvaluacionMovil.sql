-- ============================================================
-- SP_CambiarEstadoEvaluacionMovil  (App Mobile M18 — Evaluaciones de Servicio Técnico · escritura)
-- El técnico (responsable o apoyo) inicia o finaliza una evaluación que la intranet dejó programada.
--   iniciar   : programada -> en_ejecucion        (historial tipo 'inicio')
--   finalizar : en_ejecucion -> finalizada        (historial tipo 'finalizacion', con la observación opcional)
--               libera los equipos: equipo_cliente.estado_operativo pasa a NULL solo si siguen en 'evaluacion' y no están en otra evaluación activa
--               (programada o en ejecución), igual que al anular desde la intranet.
--   - Repetir una acción ya aplicada (reintento de la app tras perder la señal) responde éxito sin duplicar nada ("repetida").
--   - El técnico sale del token y debe ser el responsable o el apoyo de la evaluación VIGENTE: si la intranet la reprogramó a otro técnico o la anuló
--     mientras el teléfono estaba sin señal, la acción se rechaza con un mensaje claro y la app la descarta avisando.
--   - Sin señal: la app guarda la acción con la hora en que se tocó (p_capturado_utc, UTC del teléfono; solo se respeta si no es futura
--     —tolerancia 5 min— ni tiene más de 24 h); esa hora queda en evaluacion_historial.fecha (hora de Lima).
--   - Finalizar exige que TODOS los equipos de la evaluación tengan generado su Informe de Evaluación (SP_FinalizarEquipoEvaluacionMovil); si falta alguno, regla 1 con su lista.
--   - No crea OS ni programación. No toca la ficha de la intranet (observaciones_internas): la observación del técnico queda en el historial.
-- Resultados: 1 mensaje; 2 (id_evaluacion, estado, repetida, diferida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CambiarEstadoEvaluacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_CambiarEstadoEvaluacionMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_accion        VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_observacion   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_capturado_utc DATETIME
)
proc: BEGIN
    DECLARE v_accion      VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_observacion VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_numero      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_resp        BIGINT DEFAULT NULL;
    DECLARE v_apoyo       BIGINT DEFAULT NULL;
    DECLARE v_usuario     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora_utc   DATETIME;
    DECLARE v_capt_utc    DATETIME;
    DECLARE v_diferida    TINYINT DEFAULT 0;
    DECLARE v_fecha_lima  DATETIME;
    DECLARE v_nuevo       VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_detalle     VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pendientes  INT DEFAULT 0;
    DECLARE v_lista       VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación no encontrada.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_accion = LOWER(TRIM(IFNULL(p_accion, '')));
    IF v_accion NOT IN ('iniciar', 'finalizar') THEN
        SELECT 1 AS IdTipoMensaje, 'La acción no es válida.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(p_observacion, '')) > 500 THEN
        SELECT 1 AS IdTipoMensaje, 'La observación puede tener hasta 500 caracteres.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_observacion = IF(v_accion = 'finalizar', NULLIF(TRIM(IFNULL(p_observacion, '')), ''), NULL);

    -- Hora de la acción: la del servidor, salvo una guardada sin conexión (la hora del teléfono, sin futuro ni más de 24 h)
    SET v_ahora_utc = UTC_TIMESTAMP();
    SET v_capt_utc  = v_ahora_utc;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora_utc - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora_utc + INTERVAL 5 MINUTE THEN
        SET v_capt_utc = LEAST(p_capturado_utc, v_ahora_utc);
    END IF;
    SET v_diferida   = IF(v_capt_utc < v_ahora_utc - INTERVAL 2 MINUTE, 1, 0);
    SET v_fecha_lima = v_capt_utc - INTERVAL 5 HOUR;

    START TRANSACTION;

    -- La fila se bloquea: dos acciones a la vez (o una de la intranet) esperan su turno
    SELECT e.estado, e.numero_evaluacion, e.id_tecnico_responsable, e.id_tecnico_apoyo INTO v_estado, v_numero, v_resp, v_apoyo
    FROM   evaluacion e
    WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL
    FOR UPDATE;

    IF v_estado IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_id_usuario <> IFNULL(v_resp, 0) AND p_id_usuario <> IFNULL(v_apoyo, 0) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La evaluación ', v_numero, ' ya no está asignada a tu usuario.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Reintento de una acción ya aplicada
    IF (v_accion = 'iniciar' AND v_estado = 'en_ejecucion') OR (v_accion = 'finalizar' AND v_estado = 'finalizada') THEN
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, CONCAT('Evaluación ', v_numero, IF(v_accion = 'iniciar', ' iniciada.', ' finalizada.')) AS Mensaje;
        SELECT p_id_evaluacion AS id_evaluacion, v_estado AS estado, 1 AS repetida, v_diferida AS diferida;
        LEAVE proc;
    END IF;

    IF v_estado = 'anulada' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La evaluación ', v_numero, ' fue anulada.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_estado = 'borrador' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La evaluación ', v_numero, ' aún no está programada.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_accion = 'iniciar' AND v_estado <> 'programada' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La evaluación ', v_numero, ' ya está finalizada.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_accion = 'finalizar' AND v_estado <> 'en_ejecucion' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Primero inicia la evaluación ', v_numero, '.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Finalizar exige el Informe de Evaluación generado de CADA equipo (el técnico los cierra uno a uno desde «Trabajo en el equipo»)
    IF v_accion = 'finalizar' THEN
        SELECT COUNT(*), LEFT(GROUP_CONCAT(COALESCE(NULLIF(ec.codigo_tw, ''), ec.codigo_cliente, CONCAT('equipo ', ee.id_equipo)) ORDER BY ee.id_evaluacion_equipo SEPARATOR ', '), 300)
        INTO   v_pendientes, v_lista
        FROM   evaluacion_equipo ee
        JOIN   equipo_cliente ec ON ec.id_equipo = ee.id_equipo
        WHERE  ee.id_evaluacion = p_id_evaluacion AND ee.eliminado_en IS NULL
          AND  NOT EXISTS (SELECT 1 FROM evaluacion_equipo_informe i
                           WHERE i.id_evaluacion = ee.id_evaluacion AND i.id_equipo = ee.id_equipo AND i.eliminado_en IS NULL AND i.numero IS NOT NULL);
        IF v_pendientes > 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje,
                   CONCAT('No es posible finalizar la evaluación ', v_numero, ': falta generar el Informe de Evaluación de ',
                          IF(v_pendientes = 1, 'este equipo: ', CONCAT('estos ', v_pendientes, ' equipos: ')), v_lista, '.') AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    SELECT LEFT(TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))), 200) INTO v_usuario FROM usuario WHERE id_usuario = p_id_usuario;
    SET v_nuevo = IF(v_accion = 'iniciar', 'en_ejecucion', 'finalizada');

    UPDATE evaluacion SET estado = v_nuevo, modificado_por = p_id_usuario WHERE id_evaluacion = p_id_evaluacion;

    IF v_accion = 'finalizar' THEN
        UPDATE equipo_cliente ec
        JOIN   evaluacion_equipo ee ON ee.id_equipo = ec.id_equipo AND ee.id_evaluacion = p_id_evaluacion AND ee.eliminado_en IS NULL
        SET    ec.estado_operativo = NULL, ec.UsuMod = LEFT(CONCAT('auto: evaluacion ', v_numero, ' finalizada'), 100), ec.FchMod = NOW()
        WHERE  ec.estado_operativo = 'evaluacion'
          AND  NOT EXISTS (SELECT 1 FROM evaluacion_equipo e2
                           JOIN   evaluacion ev2 ON ev2.id_evaluacion = e2.id_evaluacion
                           WHERE  e2.id_equipo = ec.id_equipo AND e2.eliminado_en IS NULL AND ev2.eliminado_en IS NULL
                             AND  ev2.id_evaluacion <> p_id_evaluacion AND ev2.estado IN ('programada', 'en_ejecucion'));
    END IF;

    SET v_detalle = CONCAT(IF(v_accion = 'iniciar', 'Iniciada', 'Finalizada'), ' por ', IFNULL(v_usuario, 'el técnico'), ' desde la app móvil',
                           IF(v_diferida = 1, ' (registrada sin señal y enviada después)', ''), '.',
                           IF(v_observacion IS NULL, '', CONCAT(' Observación: ', v_observacion)));
    INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario, fecha)
    VALUES (p_id_evaluacion, IF(v_accion = 'iniciar', 'inicio', 'finalizacion'),
            IF(v_accion = 'iniciar', 'Evaluación iniciada', 'Evaluación finalizada'),
            LEFT(v_detalle, 1000), v_estado, v_nuevo, p_id_usuario, v_fecha_lima);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Evaluación ', v_numero, IF(v_accion = 'iniciar', ' iniciada.', ' finalizada.')) AS Mensaje;
    SELECT p_id_evaluacion AS id_evaluacion, v_nuevo AS estado, 0 AS repetida, v_diferida AS diferida;
END$$

DELIMITER ;
