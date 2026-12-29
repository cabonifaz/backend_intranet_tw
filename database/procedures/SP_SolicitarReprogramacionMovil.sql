-- ============================================================
-- SP_SolicitarReprogramacionMovil  (App Mobile — el técnico propone reprogramar los objetivos que quedaron sin concluir en su visita · escritura)
--   - El técnico sale del token; la OS debe ser suya y no estar cerrada ni anulada, (funciona con o sin el parámetro PROGRAMACION_PARCIAL).
--   - Se reprograma la visita del técnico (SP_ResolverVisitaReprogramacionMovil): los equipos elegidos de esa visita que siguen sin informe generado. La nueva fecha va
--     DENTRO de la misma OS / OM (no se crea otra orden). Fecha posterior a hoy (Lima), hora fin posterior a la de inicio, motivo de 3 a 500 caracteres.
--   - Aquí NO se mueve nada: queda la solicitud 'pendiente' y se avisa al encargado del área (SP_ArmarAprobadoresOsMovil; si no hay, a los administradores).
--     Los objetivos salen de la visita en SP_ResolverReprogramacionMovil. Una sola solicitud pendiente por OS. Lo avanzado en los equipos no se toca.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_SolicitarReprogramacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_SolicitarReprogramacionMovil(
    IN p_id_usuario  BIGINT,
    IN p_id_os       BIGINT,
    IN p_fecha       DATE,
    IN p_hora_inicio TIME,
    IN p_hora_fin    TIME,
    IN p_motivo      VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg     VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_pmsg    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_motivo  VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_codigos VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_prog    BIGINT DEFAULT NULL;
    DECLARE v_obj     INT DEFAULT 0;
    DECLARE v_pend    INT DEFAULT 0;
    DECLARE v_sol     BIGINT DEFAULT NULL;
    DECLARE v_destinos INT DEFAULT 0;
    DECLARE v_hoy     DATE;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    SET v_motivo = TRIM(IFNULL(p_motivo, ''));
    IF CHAR_LENGTH(v_motivo) < 3 THEN
        SELECT 1 AS IdTipoMensaje, 'Indica por qué reprogramas lo que quedó pendiente.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_motivo) > 500 THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo puede tener hasta 500 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha IS NULL OR p_hora_inicio IS NULL OR p_hora_fin IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Indica la fecha y el horario propuestos.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha <= v_hoy THEN
        SELECT 1 AS IdTipoMensaje, 'La nueva fecha debe ser posterior a hoy.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_hora_fin <= p_hora_inicio THEN
        SELECT 1 AS IdTipoMensaje, 'La hora de fin debe ser posterior a la de inicio.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.estado INTO v_estado FROM orden_servicio os WHERE os.id_os = p_id_os FOR UPDATE;
    IF v_estado = 'finalizada' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_num, ' ya está cerrada.') AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM cierre_os_solicitud c WHERE c.id_os = p_id_os AND c.estado = 'pendiente' AND c.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El cierre de la orden está esperando a Jefatura: espera su respuesta antes de reprogramar lo pendiente.' AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM reprogramacion_os_solicitud s WHERE s.id_os = p_id_os AND s.estado = 'pendiente' AND s.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La reprogramación de ', v_num, ' ya está esperando la aprobación de Jefatura.') AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ResolverVisitaReprogramacionMovil(p_id_usuario, p_id_os, v_prog, v_pmsg);
    IF v_prog IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, IFNULL(v_pmsg, 'No se encontró tu visita de este servicio.') AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM programacion pr WHERE pr.id_programacion = v_prog AND pr.cerrada_en IS NOT NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta visita ya está cerrada.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarPendientesVisitaMovil(p_id_os, v_prog, v_obj, v_pend);
    SELECT LEFT(GROUP_CONCAT(t.codigo ORDER BY t.id_os_equipo SEPARATOR ', '), 500) INTO v_codigos FROM tmp_rp_pend t;
    DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
    IF v_obj = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta visita no tiene equipos elegidos en la programación: avisa a Programación.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_pend = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'No quedan objetivos pendientes en esta visita: cierra el servicio con las firmas y la constancia.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_area = (SELECT asr.area_usuario
                  FROM   orden_servicio os
                  JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                  JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                  JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                  WHERE  os.id_os = p_id_os LIMIT 1);
    SELECT TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_tecnico FROM usuario WHERE id_usuario = p_id_usuario;

    INSERT INTO reprogramacion_os_solicitud (id_os, id_programacion, id_tecnico, fecha_propuesta, hora_inicio, hora_fin, motivo, objetivos, pendientes, estado, area_destino, solicitado_en, creado_por)
    VALUES (p_id_os, v_prog, p_id_usuario, p_fecha, p_hora_inicio, p_hora_fin, v_motivo, v_obj, v_pend, 'pendiente', v_area, NOW(), p_id_usuario);
    SET v_sol = LAST_INSERT_ID();

    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    CALL SP_ArmarAprobadoresOsMovil(p_id_os);
    IF (SELECT COUNT(*) FROM tmp_aprobadores WHERE id_usuario <> p_id_usuario) = 0 THEN
        INSERT IGNORE INTO tmp_aprobadores (id_usuario)
        SELECT u.id_usuario FROM usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.rol_sistema IN ('administrador', 'admin');
    END IF;
    -- Para el Centro de Notificaciones de la intranet: tipo «aprobación pendiente» y la clave que permite aprobar desde la notificación (SP_ResolverAprobacionNotificacion)
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por, modulo_origen, tipo_origen, prioridad_origen, clave_alerta)
    SELECT a.id_usuario, 5,
           CONCAT('Reprogramación por aprobar: ', v_num),
           LEFT(CONCAT(v_tecnico, ' propone reprogramar ', v_pend, ' de ', v_obj, ' objetivo(s) de ', v_num, IF(v_codigos IS NULL, '', CONCAT(' (', v_codigos, ')')),
                       ' para el ', DATE_FORMAT(p_fecha, '%d/%m/%Y'), ' de ', TIME_FORMAT(p_hora_inicio, '%H:%i'), ' a ', TIME_FORMAT(p_hora_fin, '%H:%i'), '. Motivo: ', v_motivo), 3000),
           'orden_servicio', p_id_os, NOW(), p_id_usuario, 'programacion', 'aprobacion_pendiente', 'alta', CONCAT('aprobacion:reprogramacion:', v_sol)
    FROM   tmp_aprobadores a
    WHERE  a.id_usuario <> p_id_usuario;
    SET v_destinos = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (p_id_usuario, 5, 'Solicitud de reprogramación enviada', CONCAT(v_num, ' · esperando a Jefatura'), 'orden_servicio', p_id_os, NOW(), p_id_usuario);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_os, 'solicitar_reprogramacion_pendientes', v_estado, NULL,
            LEFT(CONCAT('El técnico propone reprogramar ', v_pend, ' de ', v_obj, ' objetivo(s) de ', v_num, ' para el ', DATE_FORMAT(p_fecha, '%d/%m/%Y')), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_solicitud', v_sol, 'id_programacion', v_prog, 'fecha', p_fecha, 'motivo', v_motivo, 'notificados', v_destinos));
    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_destinos > 0,
              CONCAT('Solicitud enviada a Jefatura: lo pendiente de ', v_num, ' se reprogramará cuando la aprueben.'),
              'Solicitud registrada, pero no hay un encargado activo para avisar: comunícalo a tu jefe.') AS Mensaje;
END$$

DELIMITER ;
