-- ============================================================
-- SP_ObtenerValidacionSsomaOs  (M10 SSOMA · estado SSOMA de una OS/OM · lectura)
-- Resumen para el chip y el tab SSOMA de la OS/OM (resumenSsoma). Si la orden no tiene registro SSOMA (programada antes
-- del nuevo M10), tiene_validacion = 0 y el resto viene vacío. Acción ssoma_os_ver.
-- Resultados: 1 mensaje · 2 resumen.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerValidacionSsomaOs;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerValidacionSsomaOs(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver el estado SSOMA de las órdenes.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT os.id_os, os.numero, os.tipo, os.id_cliente, os.id_tipo_servicio,
           IF(v.id_os IS NULL, 0, 1) AS tiene_validacion,
           v.estado_ssoma, v.sin_matriz, v.personal_ok, v.proyecto_ok, v.empresa_ok, v.n_tecnicos_habilitados,
           v.id_homologacion, h.fecha_vencimiento AS homologacion_vence,
           v.id_usuario_asignado,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario_asignado,
           v.validado_en, IFNULL(v.actualizado_en, v.creado_en) AS estado_desde
    FROM   orden_servicio os
    LEFT JOIN ssoma_validacion_os v ON v.id_os = os.id_os
    LEFT JOIN ssoma_homologacion h ON h.id_homologacion = v.id_homologacion
    LEFT JOIN usuario u ON u.id_usuario = v.id_usuario_asignado
    WHERE  os.id_os = p_id_os;
END$$

DELIMITER ;
