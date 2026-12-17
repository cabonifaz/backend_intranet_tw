-- ============================================================
-- SP_ListarEnviosClienteSsoma  (M10 SSOMA · HU-73 · lectura)
-- Historial de envíos al cliente de la OS (todas las rondas) con su respuesta. Acción ssoma_os_ver.
-- Resultados: 1 mensaje · 2 envíos (destinatarios y docs_adjuntos en JSON; docs_observados de la observación si la hubo;
--             #4488: modo_envio, token_enlace, vencimiento, descargas y docs_enviados; la API no expone las rutas).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarEnviosClienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarEnviosClienteSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los envíos SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT e.id_envio, e.fecha_envio, CAST(e.destinatarios AS CHAR) AS destinatarios, CAST(e.docs_adjuntos AS CHAR) AS docs_adjuntos,
           e.mensaje, e.estado_previo, e.estado_respuesta, e.fecha_respuesta, e.nota_respuesta, e.motivo_cancelacion, e.respondido_en,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS enviado_por,
           NULLIF(TRIM(CONCAT(IFNULL(ur.nombre, ''), ' ', IFNULL(ur.apellido, ''))), '') AS respondido_por,
           CAST(o.docs_observados AS CHAR) AS docs_observados, o.comentario AS comentario_observacion,
           -- #4488 link de descarga (14/12/2026): la API arma la URL con el token
           e.modo_envio, e.token_enlace,
           CONVERT_TZ(e.enlace_vence_en, '+00:00', '-05:00') AS enlace_vence_en,
           IF(e.enlace_vence_en IS NOT NULL AND e.enlace_vence_en < UTC_TIMESTAMP(), 1, 0) AS enlace_vencido,
           e.enlace_regenerado_en, e.descargas, e.ultima_descarga_en,
           CAST(e.docs_enviados AS CHAR) AS docs_enviados
    FROM   ssoma_envio_cliente e
    LEFT JOIN usuario u  ON u.id_usuario  = e.id_usuario
    LEFT JOIN usuario ur ON ur.id_usuario = e.id_usuario_respuesta
    LEFT JOIN ssoma_observacion_cliente o ON o.id_envio = e.id_envio
    WHERE  e.id_os = p_id_os
    ORDER BY e.fecha_envio DESC, e.id_envio DESC;
END$$

DELIMITER ;
