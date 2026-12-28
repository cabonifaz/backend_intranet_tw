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
