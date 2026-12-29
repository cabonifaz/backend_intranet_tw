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
