-- ============================================================
-- SP_ListarClientesSinMatrizSsoma  (M10 SSOMA · HU-47 Matriz Cliente × Servicio · lectura)
-- Clientes activos sin ninguna celda configurada. n_os_activas = OS emitidas o en curso (las que quedarían sin validar SSOMA).
-- Ordena primero los que tienen OS activas. Acción ssoma_catalogo_ver.
-- Resultados: 1 mensaje · 2 clientes.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarClientesSinMatrizSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarClientesSinMatrizSsoma(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la matriz SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT c.id_cliente, c.razon_social, c.nombre_comercial, c.ruc,
           (SELECT COUNT(*) FROM orden_servicio os
            WHERE os.id_cliente = c.id_cliente AND os.eliminado_en IS NULL
              AND os.estado IN ('emitida', 'programada', 'en_ruta', 'en_ejecucion', 'pausada', 'reprogramada', 'bloqueada')) AS n_os_activas
    FROM   cliente c
    WHERE  c.eliminado_en IS NULL AND c.estado = 'activo'
      AND  NOT EXISTS (SELECT 1 FROM ssoma_celda_matriz m WHERE m.id_cliente = c.id_cliente AND m.configurada = 1)
    ORDER BY n_os_activas DESC, c.razon_social;
END$$

DELIMITER ;
