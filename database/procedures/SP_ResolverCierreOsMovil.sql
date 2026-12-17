-- ============================================================
-- SP_ResolverCierreOsMovil  (App Mobile — Jefatura aprueba o rechaza cerrar una OS / OM con objetivos sin terminar · escritura)
--   Solo el encargado del área de la RQ o la supervisión general (SP_ResolverAprobadorMovil). Rechazar exige un motivo.
--   Al aprobar se cierra la orden COMPLETA: orden_servicio 'finalizada' y todas sus programaciones activas con estado_campo 'finalizada'
--   (con eso SP_EvaluarCampoMovil ya no deja retomarla). Un equipo que estuviera en ejecución queda pausado, para que no le impida al técnico
--   trabajar en otra orden. Los informes, firmas y fotos no se tocan. Se notifica a los técnicos de la OS y queda en la auditoría.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverCierreOsMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverCierreOsMovil(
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
    DECLARE v_com       VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aprobar   TINYINT DEFAULT 0;
    DECLARE v_ahora     DATETIME DEFAULT UTC_TIMESTAMP();

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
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
        SELECT 1 AS IdTipoMensaje, 'Solo el encargado del área puede resolver el cierre de la orden.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_aprobar = 0 AND (v_com IS NULL OR CHAR_LENGTH(v_com) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo por el que no autorizas el cierre.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(s.id_os) INTO v_id_os FROM cierre_os_solicitud s WHERE s.id_solicitud = p_id_solicitud AND s.eliminado_en IS NULL;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'No se encontró la solicitud de cierre.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.numero, os.estado, os.id_tecnico_principal INTO v_numero, v_estado_os, v_principal
    FROM   orden_servicio os WHERE os.id_os = v_id_os AND os.eliminado_en IS NULL
    FOR UPDATE;
    IF v_numero IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT s.estado, s.id_tecnico INTO v_estado, v_tecnico
    FROM   cierre_os_solicitud s WHERE s.id_solicitud = p_id_solicitud AND s.eliminado_en IS NULL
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
        IF v_estado_os = 'anulada' THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'La orden está anulada: rechaza la solicitud.' AS Mensaje; LEAVE proc;
        END IF;

        UPDATE os_equipo SET pausado = 1
        WHERE  id_os = v_id_os AND estado_ejecucion = 'en_proceso' AND pausado = 0 AND eliminado_en IS NULL;

        UPDATE programacion
        SET    estado_campo = 'finalizada', cerrada_en = IFNULL(cerrada_en, v_ahora), cerrada_por = IFNULL(cerrada_por, p_id_jefe),
               hora_fin_real = IFNULL(hora_fin_real, TIME(v_ahora - INTERVAL 5 HOUR)), modificado_por = p_id_jefe
        WHERE  id_os = v_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;

        UPDATE orden_servicio
        SET    estado = 'finalizada', hora_fin_real = IFNULL(hora_fin_real, TIME(v_ahora - INTERVAL 5 HOUR))
        WHERE  id_os = v_id_os;
    END IF;

    UPDATE cierre_os_solicitud
    SET    estado = IF(v_aprobar = 1, 'aprobada', 'rechazada'), id_jefe = p_id_jefe, resuelto_en = NOW(), comentario = v_com, modificado_por = p_id_jefe
    WHERE  id_solicitud = p_id_solicitud;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT d.id_usuario, 5,
           IF(v_aprobar = 1, 'Cierre de orden aprobado', 'Cierre de orden rechazado'),
           LEFT(CONCAT(v_numero, ' · ', v_jefe,
                       IF(v_aprobar = 1, ' aprobó el cierre: la orden quedó cerrada y no se puede retomar.', ' no aprobó el cierre: la orden sigue abierta.'),
                       IF(v_com IS NULL, '', CONCAT(IF(v_aprobar = 1, ' Comentario: ', ' Motivo: '), v_com))), 3000),
           'orden_servicio', v_id_os, NOW(), p_id_jefe
    FROM (
        SELECT v_tecnico AS id_usuario FROM DUAL
        UNION
        SELECT v_principal FROM DUAL WHERE v_principal IS NOT NULL
        UNION
        SELECT op.id_usuario FROM os_personal op WHERE op.id_os = v_id_os AND op.eliminado_en IS NULL
    ) d;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', v_id_os, IF(v_aprobar = 1, 'cierre_os_con_pendientes', 'rechazar_cierre_os'), v_estado_os, IF(v_aprobar = 1, 'finalizada', v_estado_os),
            LEFT(CONCAT(v_jefe, IF(v_aprobar = 1, ' aprobó', ' no aprobó'), ' cerrar ', v_numero, ' con objetivos sin terminar'), 300),
            p_id_jefe, NOW(), JSON_OBJECT('id_solicitud', p_id_solicitud, 'comentario', v_com));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_aprobar = 1, 'Cierre aprobado: la orden quedó cerrada.', 'Cierre no autorizado.') AS Mensaje;
END$$

DELIMITER ;
