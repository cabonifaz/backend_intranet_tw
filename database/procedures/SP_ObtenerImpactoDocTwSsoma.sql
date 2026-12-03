-- ============================================================
-- SP_ObtenerImpactoDocTwSsoma  (M10 SSOMA · HU-66 Expediente TW · lectura)
-- Impacto de un documento TW: qué clientes / servicios lo exigen en la matriz y cuántas OS activas se bloquearían si vence.
-- OS activas = emitida, programada, en_ruta, en_ejecucion, pausada, reprogramada o bloqueada. Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 resumen (n_clientes, n_celdas, n_os_activas) · 3 detalle por cliente y servicio.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerImpactoDocTwSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerImpactoDocTwSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_doc     BIGINT
)
proc: BEGIN
    DECLARE v_id_requisito BIGINT;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los expedientes SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(id_requisito) INTO v_id_requisito FROM ssoma_doc_tw WHERE id_doc = p_id_doc;
    IF v_id_requisito IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Documento no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT COUNT(DISTINCT x.id_cliente) AS n_clientes, COUNT(*) AS n_celdas, IFNULL(SUM(x.n_os_activas), 0) AS n_os_activas
    FROM (
        SELECT m.id_cliente,
               (SELECT COUNT(*) FROM orden_servicio os
                WHERE os.id_cliente = m.id_cliente AND os.id_tipo_servicio = m.id_tipo_servicio AND os.eliminado_en IS NULL
                  AND os.estado IN ('emitida', 'programada', 'en_ruta', 'en_ejecucion', 'pausada', 'reprogramada', 'bloqueada')) AS n_os_activas
        FROM   ssoma_celda_matriz_requisito cr
        JOIN   ssoma_celda_matriz m ON m.id_celda = cr.id_celda AND m.configurada = 1
        WHERE  cr.id_requisito = v_id_requisito
    ) x;

    SELECT m.id_cliente, c.razon_social, m.id_tipo_servicio, ts.String1 AS tipo_servicio,
           (SELECT COUNT(*) FROM orden_servicio os
            WHERE os.id_cliente = m.id_cliente AND os.id_tipo_servicio = m.id_tipo_servicio AND os.eliminado_en IS NULL
              AND os.estado IN ('emitida', 'programada', 'en_ruta', 'en_ejecucion', 'pausada', 'reprogramada', 'bloqueada')) AS n_os_activas
    FROM   ssoma_celda_matriz_requisito cr
    JOIN   ssoma_celda_matriz m ON m.id_celda = cr.id_celda AND m.configurada = 1
    JOIN   cliente c ON c.id_cliente = m.id_cliente
    LEFT JOIN tabla_maestra ts ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = m.id_tipo_servicio
          AND ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1)
    WHERE  cr.id_requisito = v_id_requisito
    ORDER BY n_os_activas DESC, c.razon_social, ts.String1;
END$$

DELIMITER ;
