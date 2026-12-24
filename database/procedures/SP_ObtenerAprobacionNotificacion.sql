-- ============================================================
-- SP_ObtenerAprobacionNotificacion  (Centro de Notificaciones de la intranet — "Aprobar" desde la notificación · solo lectura)
-- Para una notificación de tipo aprobacion_pendiente que dejó la app móvil (clave_alerta = 'aprobacion:<tipo>:<id>', tipo = reprogramacion | cierre) devuelve la solicitud
-- que sigue esperando una decisión y si ESTE usuario puede resolverla (encargado del área de la RQ o supervisión general, la misma regla de la app: SP_ResolverAprobadorMovil).
-- Solo una notificación del usuario del token (una ajena o sin aprobación responde «no encontrada»).
-- Resultados: 1 mensaje; 2 (tipo, id_solicitud, estado, puede_resolver, id_os, numero_os, tecnico, titulo, detalle, motivo, comentario, resuelto_por).  estado: pendiente | aprobada | rechazada.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerAprobacionNotificacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerAprobacionNotificacion(
    IN p_id_usuario      BIGINT,
    IN p_id_notificacion BIGINT
)
proc: BEGIN
    DECLARE v_clave     VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id        BIGINT DEFAULT NULL;
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_area_jefe VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_area_os   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_general   TINYINT DEFAULT 0;
    DECLARE v_puede     TINYINT DEFAULT 0;
    DECLARE v_no        VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT 'No se encontró la aprobación de esta notificación.';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SELECT n.clave_alerta INTO v_clave
    FROM   notificacion n
    WHERE  n.id_notificacion = p_id_notificacion AND n.id_usuario_destino = p_id_usuario AND n.eliminado_en IS NULL;
    IF v_clave IS NULL OR v_clave NOT LIKE 'aprobacion:%:%' THEN
        SELECT 1 AS IdTipoMensaje, v_no AS Mensaje; LEAVE proc;
    END IF;
    SET v_tipo = SUBSTRING_INDEX(SUBSTRING_INDEX(v_clave, ':', 2), ':', -1);
    SET v_id   = CAST(SUBSTRING_INDEX(v_clave, ':', -1) AS UNSIGNED);

    IF v_tipo = 'reprogramacion' THEN
        SELECT MAX(s.id_os) INTO v_id_os FROM reprogramacion_os_solicitud s WHERE s.id_solicitud = v_id AND s.eliminado_en IS NULL;
    ELSEIF v_tipo = 'cierre' THEN
        SELECT MAX(s.id_os) INTO v_id_os FROM cierre_os_solicitud s WHERE s.id_solicitud = v_id AND s.eliminado_en IS NULL;
    END IF;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, v_no AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ResolverAprobadorMovil(p_id_usuario, v_area_jefe, v_general);
    SET v_general = IFNULL(v_general, 0);
    SET v_area_os = (SELECT asr.area_usuario
                     FROM   orden_servicio os
                     JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                     JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                     JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                     WHERE  os.id_os = v_id_os LIMIT 1);
    SET v_puede = IF(v_general = 1 OR (v_area_jefe IS NOT NULL AND (v_area_os IS NULL OR v_area_os = v_area_jefe)), 1, 0);

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    IF v_tipo = 'reprogramacion' THEN
        SELECT 'reprogramacion' AS tipo, s.id_solicitud, s.estado, IF(s.estado = 'pendiente' AND v_puede = 1, 1, 0) AS puede_resolver, os.id_os, os.numero AS numero_os,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               'Reprogramar lo pendiente de la visita' AS titulo,
               CONCAT(s.pendientes, ' de ', s.objetivos, ' objetivo(s) quedan sin hacer · nueva fecha propuesta: ', DATE_FORMAT(s.fecha_propuesta, '%d/%m/%Y'), ' de ',
                      TIME_FORMAT(s.hora_inicio, '%H:%i'), ' a ', TIME_FORMAT(s.hora_fin, '%H:%i'), ' (misma orden).') AS detalle,
               s.motivo, s.comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por
        FROM   reprogramacion_os_solicitud s
        JOIN   orden_servicio os ON os.id_os = s.id_os
        LEFT JOIN usuario t ON t.id_usuario = s.id_tecnico
        LEFT JOIN usuario j ON j.id_usuario = s.id_jefe
        WHERE  s.id_solicitud = v_id;
    ELSE
        SELECT 'cierre' AS tipo, s.id_solicitud, s.estado, IF(s.estado = 'pendiente' AND v_puede = 1, 1, 0) AS puede_resolver, os.id_os, os.numero AS numero_os,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               'Cierre de orden con objetivos sin terminar' AS titulo,
               CONCAT(s.sin_terminar, ' de ', s.objetivos, ' objetivo(s) sin terminar · ', s.firmados, ' de ', s.objetivos, ' informe(s) firmado(s). Si se aprueba, la orden se cierra por completo.') AS detalle,
               s.motivo, s.comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por
        FROM   cierre_os_solicitud s
        JOIN   orden_servicio os ON os.id_os = s.id_os
        LEFT JOIN usuario t ON t.id_usuario = s.id_tecnico
        LEFT JOIN usuario j ON j.id_usuario = s.id_jefe
        WHERE  s.id_solicitud = v_id;
    END IF;
END$$

DELIMITER ;
