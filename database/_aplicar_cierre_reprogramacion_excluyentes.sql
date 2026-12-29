-- Cierre de la orden y reprogramar lo pendiente son excluyentes (si se aprobó reprogramar, ya no se puede pedir cerrar la orden completa). Ejecutar en UNA ventana de DBeaver (Alt+X).
SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- ============================================================
-- SP_SolicitarCierreOsMovil  (App Mobile — el técnico pide cerrar por completo una OS / OM con objetivos sin terminar · escritura)
--   - El técnico sale del token; la OS debe ser suya, no estar finalizada ni anulada y tener al menos un objetivo sin informe generado.
--   - Aquí NO se cierra nada: queda la solicitud 'pendiente' y se avisa al encargado del área (regla Área + Rol; si no hay, a los administradores).
--     La orden se finaliza en SP_ResolverCierreOsMovil. Una sola solicitud pendiente por OS.
--   - Es excluyente con reprogramar lo pendiente: con una reprogramación esperando a Jefatura, o ya aprobada y con equipos por programar, NO se puede pedir el cierre de la orden
--     completa (la visita se cierra con normalidad y la orden vuelve a Programación Operativa).
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_SolicitarCierreOsMovil;

DELIMITER $$

CREATE PROCEDURE SP_SolicitarCierreOsMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_motivo     VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg     VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_motivo  VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;
    DECLARE v_sin     INT DEFAULT 0;
    DECLARE v_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sol     BIGINT DEFAULT NULL;
    DECLARE v_destinos INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_motivo = TRIM(IFNULL(p_motivo, ''));
    IF CHAR_LENGTH(v_motivo) < 3 THEN
        SELECT 1 AS IdTipoMensaje, 'Indica por qué quieres cerrar la orden sin terminar los objetivos.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_motivo) > 500 THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo puede tener hasta 500 caracteres.' AS Mensaje; LEAVE proc;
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
    IF EXISTS (SELECT 1 FROM cierre_os_solicitud s WHERE s.id_os = p_id_os AND s.estado = 'pendiente' AND s.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('El cierre de ', v_num, ' ya está esperando la aprobación de Jefatura.') AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM reprogramacion_os_solicitud r WHERE r.id_os = p_id_os AND r.estado = 'pendiente' AND r.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La reprogramación de lo pendiente de ', v_num, ' está esperando a Jefatura: espera su respuesta antes de pedir el cierre.') AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM reprogramacion_os_solicitud r WHERE r.id_os = p_id_os AND r.estado = 'aprobada' AND r.eliminado_en IS NULL)
       AND EXISTS (SELECT 1 FROM os_equipo oe WHERE oe.id_os = p_id_os AND oe.eliminado_en IS NULL AND FN_EquipoPendienteProgramar(p_id_os, oe.id_equipo) = 1) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Ya se aprobó reprogramar lo pendiente de ', v_num, ': cierra la visita con normalidad (firmas y constancia). La orden vuelve a Programación Operativa.') AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarFirmasOsMovil(p_id_os, NULL, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    SELECT COUNT(*) INTO v_sin FROM tmp_fm_inf WHERE id_informe IS NULL;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
    IF v_sin = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Todos los objetivos están terminados: cierra el servicio con las firmas y la constancia.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_area = (SELECT asr.area_usuario
                  FROM   orden_servicio os
                  JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                  JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                  JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                  WHERE  os.id_os = p_id_os LIMIT 1);
    SELECT TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_tecnico FROM usuario WHERE id_usuario = p_id_usuario;

    INSERT INTO cierre_os_solicitud (id_os, id_tecnico, motivo, objetivos, sin_terminar, firmados, estado, area_destino, solicitado_en, creado_por)
    VALUES (p_id_os, p_id_usuario, v_motivo, v_inf, v_sin, v_firm, 'pendiente', v_area, NOW(), p_id_usuario);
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
           CONCAT('Cierre de orden por aprobar: ', v_num),
           LEFT(CONCAT(v_tecnico, ' pide cerrar ', v_num, ' con ', v_sin, ' de ', v_inf, ' objetivo(s) sin terminar. Motivo: ', v_motivo), 3000),
           'orden_servicio', p_id_os, NOW(), p_id_usuario, 'control_campo', 'aprobacion_pendiente', 'alta', CONCAT('aprobacion:cierre:', v_sol)
    FROM   tmp_aprobadores a
    WHERE  a.id_usuario <> p_id_usuario;
    SET v_destinos = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (p_id_usuario, 5, 'Solicitud de cierre enviada', CONCAT(v_num, ' · esperando a Jefatura'), 'orden_servicio', p_id_os, NOW(), p_id_usuario);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_os, 'solicitar_cierre_os', v_estado, NULL,
            LEFT(CONCAT('El técnico pide cerrar ', v_num, ' con ', v_sin, ' de ', v_inf, ' objetivo(s) sin terminar'), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_solicitud', v_sol, 'motivo', v_motivo, 'notificados', v_destinos));
    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_destinos > 0,
              CONCAT('Solicitud enviada a Jefatura: ', v_num, ' se cerrará cuando la aprueben.'),
              'Solicitud registrada, pero no hay un encargado activo para avisar: comunícalo a tu jefe.') AS Mensaje;
END$$

DELIMITER ;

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

-- ============================================================
-- SP_ResolverReprogramacionMovil  (App Mobile — Jefatura aprueba o rechaza reprogramar los objetivos pendientes de una visita · escritura)
--   Solo el encargado del área de la RQ o la supervisión general (SP_ResolverAprobadorMovil). Rechazar exige un motivo.
--   Al aprobar, los objetivos de la visita que siguen sin informe generado SALEN de esa visita (programacion_equipo.eliminado_en) y quedan como equipos pendientes por programar de la
--   MISMA orden: conservan todo lo avanzado (informe, ensayos, fotos; los que estaban en proceso quedan pausados). Así la visita de hoy puede cerrarse con sus firmas y constancia, y
--   Programación agenda la nueva visita de la orden (SP_CrearProgramacion, con sus reglas de horario y SSOMA) tomando como referencia la fecha propuesta por el técnico, que va en el aviso.
--   No cierra la orden ni crea otra OS. Se notifica al técnico, al personal de la OS y a Programación (usuarios de Operaciones con prog_bandeja; si no hay, al encargado del área).
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverReprogramacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverReprogramacionMovil(
    IN p_id_jefe      BIGINT,
    IN p_id_solicitud BIGINT,
    IN p_aprobar      TINYINT,
    IN p_comentario   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_jefe      VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_area_jefe VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_general   TINYINT DEFAULT 0;
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_numero    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado_os VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_principal BIGINT DEFAULT NULL;
    DECLARE v_area_os   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico   BIGINT DEFAULT NULL;
    DECLARE v_prog      BIGINT DEFAULT NULL;
    DECLARE v_fecha     DATE DEFAULT NULL;
    DECLARE v_ini       TIME DEFAULT NULL;
    DECLARE v_fin       TIME DEFAULT NULL;
    DECLARE v_com       VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_codigos   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nom_tec   VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cliente   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aprobar   TINYINT DEFAULT 0;
    DECLARE v_obj       INT DEFAULT 0;
    DECLARE v_pend      INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_dest;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_aprobar = IF(IFNULL(p_aprobar, 0) = 1, 1, 0);
    SET v_com     = NULLIF(TRIM(IFNULL(p_comentario, '')), '');

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_jefe
    FROM   usuario u WHERE u.id_usuario = p_id_jefe AND u.eliminado_en IS NULL AND u.estado = 'activo';
    IF v_jefe IS NOT NULL THEN
        CALL SP_ResolverAprobadorMovil(p_id_jefe, v_area_jefe, v_general);
        SET v_general = IFNULL(v_general, 0);
    END IF;
    IF v_jefe IS NULL OR (v_area_jefe IS NULL AND v_general = 0) THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el encargado del área puede resolver la reprogramación.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_aprobar = 0 AND (v_com IS NULL OR CHAR_LENGTH(v_com) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo por el que no autorizas la reprogramación.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(s.id_os) INTO v_id_os FROM reprogramacion_os_solicitud s WHERE s.id_solicitud = p_id_solicitud AND s.eliminado_en IS NULL;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'No se encontró la solicitud de reprogramación.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.numero, os.estado, os.id_tecnico_principal INTO v_numero, v_estado_os, v_principal
    FROM   orden_servicio os WHERE os.id_os = v_id_os AND os.eliminado_en IS NULL
    FOR UPDATE;
    IF v_numero IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT s.estado, s.id_tecnico, s.id_programacion, s.fecha_propuesta, s.hora_inicio, s.hora_fin
    INTO   v_estado, v_tecnico, v_prog, v_fecha, v_ini, v_fin
    FROM   reprogramacion_os_solicitud s WHERE s.id_solicitud = p_id_solicitud AND s.eliminado_en IS NULL
    FOR UPDATE;
    IF v_estado <> 'pendiente' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta solicitud ya la resolvió otra persona.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_area_os = (SELECT asr.area_usuario
                     FROM   orden_servicio os
                     JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                     JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                     JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                     WHERE  os.id_os = v_id_os LIMIT 1);
    IF v_general = 0 AND v_area_os IS NOT NULL AND v_area_os <> v_area_jefe THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta orden no es de tu área: lo autoriza el encargado del área indicada en la RQ.' AS Mensaje; LEAVE proc;
    END IF;

    IF v_aprobar = 1 THEN
        IF v_estado_os IN ('anulada', 'finalizada') THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT('La orden está ', v_estado_os, ': rechaza la solicitud.') AS Mensaje; LEAVE proc;
        END IF;

        -- Lo que sigue pendiente HOY en la visita (puede haber cambiado desde que el técnico lo pidió)
        CALL SP_ArmarPendientesVisitaMovil(v_id_os, v_prog, v_obj, v_pend);
        IF v_pend = 0 THEN
            DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Ya no quedan objetivos pendientes en la visita: rechaza la solicitud.' AS Mensaje; LEAVE proc;
        END IF;
        SELECT LEFT(GROUP_CONCAT(t.codigo ORDER BY t.id_os_equipo SEPARATOR ', '), 500) INTO v_codigos FROM tmp_rp_pend t;

        -- Los que estaban en proceso quedan pausados (retoman al empezar la nueva visita; no se pierde lo avanzado)
        UPDATE os_equipo SET pausado = 1
        WHERE  id IN (SELECT t.id_os_equipo FROM tmp_rp_pend t) AND estado_ejecucion = 'en_proceso' AND pausado = 0 AND eliminado_en IS NULL;

        -- Salen de la visita: quedan como equipos pendientes por programar de la misma OS
        UPDATE programacion_equipo
        SET    eliminado_en = NOW(), eliminado_por = p_id_jefe
        WHERE  id_programacion = v_prog AND eliminado_en IS NULL
          AND  id_equipo IN (SELECT t.id_equipo FROM tmp_rp_pend t);
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
    END IF;

    -- Aprobada: la orden sigue abierta (vuelve a Programación Operativa), así que un cierre completo que estuviera esperando ya no aplica
    IF v_aprobar = 1 THEN
        UPDATE cierre_os_solicitud
        SET    estado = 'rechazada', id_jefe = p_id_jefe, resuelto_en = NOW(), comentario = 'Se aprobó reprogramar lo pendiente: la orden sigue abierta.', modificado_por = p_id_jefe
        WHERE  id_os = v_id_os AND estado = 'pendiente' AND eliminado_en IS NULL;
    END IF;

    UPDATE reprogramacion_os_solicitud
    SET    estado = IF(v_aprobar = 1, 'aprobada', 'rechazada'), id_jefe = p_id_jefe, resuelto_en = NOW(), comentario = v_com, modificado_por = p_id_jefe
    WHERE  id_solicitud = p_id_solicitud;

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nom_tec FROM usuario u WHERE u.id_usuario = v_tecnico;
    SELECT COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) INTO v_cliente
    FROM   orden_servicio os LEFT JOIN cliente cl ON cl.id_cliente = os.id_cliente WHERE os.id_os = v_id_os;

    -- Aviso al técnico y al personal de la OS
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT d.id_usuario, 5,
           IF(v_aprobar = 1, 'Reprogramación aprobada', 'Reprogramación rechazada'),
           LEFT(CONCAT(v_numero, ' · ', v_jefe,
                       IF(v_aprobar = 1,
                          CONCAT(' aprobó reprogramar lo pendiente (', IFNULL(v_codigos, ''), ') para el ', DATE_FORMAT(v_fecha, '%d/%m/%Y'), '. Ya puedes cerrar la visita de hoy; Programación agendará la nueva visita en la misma orden.'),
                          ' no aprobó la reprogramación: los objetivos siguen en tu visita.'),
                       IF(v_com IS NULL, '', CONCAT(IF(v_aprobar = 1, ' Comentario: ', ' Motivo: '), v_com))), 3000),
           'orden_servicio', v_id_os, NOW(), p_id_jefe
    FROM (
        SELECT v_tecnico AS id_usuario FROM DUAL
        UNION
        SELECT v_principal FROM DUAL WHERE v_principal IS NOT NULL
        UNION
        SELECT op.id_usuario FROM os_personal op WHERE op.id_os = v_id_os AND op.eliminado_en IS NULL
    ) d;

    -- Aprobada: aviso a Programación para que agende la nueva visita (Operaciones con prog_bandeja; si no hay, el encargado del área)
    IF v_aprobar = 1 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_dest;
        CREATE TEMPORARY TABLE tmp_rp_dest (id_usuario BIGINT NOT NULL, PRIMARY KEY (id_usuario));
        INSERT IGNORE INTO tmp_rp_dest (id_usuario)
        SELECT u.id_usuario
        FROM   usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_jefe AND u.area = 'operaciones'
          AND  FN_PermisoAccion(u.id_usuario, 'prog_bandeja') = 1;
        IF NOT EXISTS (SELECT 1 FROM tmp_rp_dest) THEN
            DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
            CALL SP_ArmarAprobadoresOsMovil(v_id_os);
            INSERT IGNORE INTO tmp_rp_dest (id_usuario) SELECT a.id_usuario FROM tmp_aprobadores a WHERE a.id_usuario <> p_id_jefe;
            DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        END IF;
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        SELECT d.id_usuario, 5, CONCAT('Programar nueva visita: ', v_numero),
               LEFT(CONCAT(v_numero, IF(v_cliente IS NULL, '', CONCAT(' de ', v_cliente)), ': ', IFNULL(v_nom_tec, 'el técnico'), ' dejó ', v_pend, IF(v_pend = 1, ' objetivo pendiente (', ' objetivos pendientes ('),
                           IFNULL(v_codigos, ''), '). Quedan por programar en la misma orden; el técnico propone el ', DATE_FORMAT(v_fecha, '%d/%m/%Y'), ' de ', TIME_FORMAT(v_ini, '%H:%i'), ' a ',
                           TIME_FORMAT(v_fin, '%H:%i'), '. Aprobó ', v_jefe, '.'), 3000),
               'orden_servicio', v_id_os, NOW(), p_id_jefe
        FROM   tmp_rp_dest d;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_dest;
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', v_id_os, IF(v_aprobar = 1, 'aprobar_reprogramacion_pendientes', 'rechazar_reprogramacion_pendientes'), v_estado_os, v_estado_os,
            LEFT(CONCAT(v_jefe, IF(v_aprobar = 1, ' aprobó', ' no aprobó'), ' reprogramar los objetivos pendientes de ', v_numero), 300),
            p_id_jefe, NOW(), JSON_OBJECT('id_solicitud', p_id_solicitud, 'id_programacion', v_prog, 'fecha', v_fecha, 'comentario', v_com));

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_aprobar = 1, 'Reprogramación aprobada: los objetivos pendientes salieron de la visita y quedan por programar en la misma orden.', 'Reprogramación no autorizada.') AS Mensaje;
END$$

DELIMITER ;

