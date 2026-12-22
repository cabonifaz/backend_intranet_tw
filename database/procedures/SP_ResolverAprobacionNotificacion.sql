-- ============================================================
-- SP_ResolverAprobacionNotificacion  (Centro de Notificaciones de la intranet — aprobar o rechazar desde la notificación · escritura)
-- Resuelve la solicitud a la que apunta la notificación (clave_alerta = 'aprobacion:<tipo>:<id>') con el MISMO procedimiento que usa la app móvil, así las reglas
-- (alcance Área + Rol, motivo obligatorio al rechazar, una sola resolución) y los avisos son idénticos:
--   reprogramacion → SP_ResolverReprogramacionMovil · cierre → SP_ResolverCierreOsMovil.
-- Una notificación ajena responde «no encontrada». Al resolverse la solicitud, la notificación queda leída. La respuesta es la de ese procedimiento (un mensaje).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverAprobacionNotificacion;

DELIMITER $$

CREATE PROCEDURE SP_ResolverAprobacionNotificacion(
    IN p_id_usuario      BIGINT,
    IN p_id_notificacion BIGINT,
    IN p_aprobar         TINYINT,
    IN p_comentario      VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_clave  VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id     BIGINT DEFAULT NULL;
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SELECT n.clave_alerta INTO v_clave
    FROM   notificacion n
    WHERE  n.id_notificacion = p_id_notificacion AND n.id_usuario_destino = p_id_usuario AND n.eliminado_en IS NULL;
    IF v_clave IS NULL OR v_clave NOT LIKE 'aprobacion:%:%' THEN
        SELECT 1 AS IdTipoMensaje, 'No se encontró la aprobación de esta notificación.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_tipo = SUBSTRING_INDEX(SUBSTRING_INDEX(v_clave, ':', 2), ':', -1);
    SET v_id   = CAST(SUBSTRING_INDEX(v_clave, ':', -1) AS UNSIGNED);

    IF v_tipo = 'reprogramacion' THEN
        CALL SP_ResolverReprogramacionMovil(p_id_usuario, v_id, p_aprobar, p_comentario);
        SELECT s.estado INTO v_estado FROM reprogramacion_os_solicitud s WHERE s.id_solicitud = v_id;
    ELSEIF v_tipo = 'cierre' THEN
        CALL SP_ResolverCierreOsMovil(p_id_usuario, v_id, p_aprobar, p_comentario);
        SELECT s.estado INTO v_estado FROM cierre_os_solicitud s WHERE s.id_solicitud = v_id;
    END IF;

    -- Ya resuelta (por este usuario o por otro): la notificación deja de estar pendiente de leer
    IF v_estado IS NOT NULL AND v_estado <> 'pendiente' THEN
        UPDATE notificacion SET leido = 1, fecha_lectura = IFNULL(fecha_lectura, NOW())
        WHERE  id_notificacion = p_id_notificacion AND id_usuario_destino = p_id_usuario AND leido = 0;
    END IF;
END$$

DELIMITER ;
