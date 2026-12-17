-- ============================================================
-- SP_ObtenerOrdenesGastoMovil  (App Mobile — OS / OM sobre las que el técnico puede registrar un gasto, incluidas las finalizadas)
--   Órdenes donde el técnico es principal, está en os_personal o en la programación vigente; no anuladas. Entran las que ya admiten gasto (programación
--   confirmada) y las FINALIZADAS (estado finalizada o constancia cerrada) aunque no la tengan. Últimos 180 días; máx. 150, la más reciente primero.
--   Mismas reglas que SP_RendirGastoMovil, que vuelve a validar al guardar. Solo lectura.
-- Resultados: 1 mensaje · 2 órdenes.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerOrdenesGastoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerOrdenesGastoMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_hoy DATE;

    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL AND estado = 'activo') THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT x.id_os, x.numero_os, x.tipo, x.cliente, x.fecha_ejecucion, x.finalizada, x.rendicion_cerrada,
           IF(x.estado_os IN ('en_ruta', 'en_ejecucion', 'pausada'), 1, 0) AS en_curso
    FROM (
        SELECT os.id_os, os.numero AS numero_os, os.tipo, os.estado AS estado_os, os.fecha_ejecucion,
               COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social) AS cliente,
               IF(os.estado = 'finalizada' OR EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = os.id_os AND k.clave_visita = 0 AND k.cerrada_en IS NOT NULL), 1, 0) AS finalizada,
               IF(EXISTS (SELECT 1 FROM programacion_rendicion r WHERE r.id_programacion = p.id_programacion AND r.eliminado_en IS NULL), 1, 0) AS rendicion_cerrada,
               p.estado AS estado_prog
        FROM orden_servicio os
        LEFT JOIN programacion p ON p.id_programacion = (SELECT MAX(p2.id_programacion) FROM programacion p2
                                                          WHERE p2.id_os = os.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL)
        LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
        WHERE os.eliminado_en IS NULL AND os.estado <> 'anulada'
          AND (os.fecha_ejecucion IS NULL OR os.fecha_ejecucion >= v_hoy - INTERVAL 180 DAY)
          AND (os.id_tecnico_principal = p_id_usuario
               OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL)
               OR EXISTS (SELECT 1 FROM programacion_tecnico pt WHERE pt.id_programacion = p.id_programacion AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL))
    ) x
    WHERE x.finalizada = 1 OR x.estado_prog = 'confirmada'
    ORDER BY x.fecha_ejecucion DESC, x.id_os DESC
    LIMIT 150;
END$$

DELIMITER ;
