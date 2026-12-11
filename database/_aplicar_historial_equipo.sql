-- Historial de informes por equipo en la app. Ejecutar completo con Alt+X (No al aviso) ANTES de publicar la API.
-- Solo crea 1 procedimiento de lectura (no crea tablas ni toca datos). Generado de database/procedures/SP_ObtenerHistorialEquipoMovil.sql.

-- ============================================================
-- SP_ObtenerHistorialEquipoMovil  (App Mobile — historial de informes de un equipo · solo lectura)
-- Informes técnicos anteriores del MISMO equipo, de esta orden y de otras. Acceso: la OS indicada es del técnico (principal o de su personal) y el
-- equipo está en ella; no importa el estado de la OS ni la llegada, porque solo se consulta.
-- Mismas reglas que la bandeja de la intranet: sin borradores, sin complementarios y solo la última versión de cada OS + equipo.
-- No trae precios ni datos de la precotización.
-- Resultados: 1 mensaje · 2 equipo (1 fila) · 3 informes (el más reciente primero, máx. 50) · 4 fallas · 5 recomendaciones.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerHistorialEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerHistorialEquipoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_id_eq BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_hist_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SELECT oe.id_equipo INTO v_id_eq
    FROM   orden_servicio os
    JOIN   os_equipo oe ON oe.id_os = os.id_os AND oe.id = p_id_os_equipo AND oe.eliminado_en IS NULL
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
    LIMIT 1;
    IF v_id_eq IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Equipo no encontrado o no asignado a tu usuario.' AS Mensaje;
        LEAVE proc;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_hist_eq;
    CREATE TEMPORARY TABLE tmp_hist_eq (PRIMARY KEY (id_informe)) AS
    SELECT it.id_informe, it.numero, it.version, it.estado, it.id_os, it.id_tecnico, it.fecha_creacion,
           it.severidad_general, it.estado_equipo_final, it.diagnostico_principal
    FROM   informe_tecnico it
    WHERE  it.id_equipo = v_id_eq AND it.eliminado_en IS NULL AND it.estado <> 'borrador' AND it.id_informe_padre IS NULL
      AND  NOT EXISTS (SELECT 1 FROM informe_tecnico i2
                       WHERE i2.eliminado_en IS NULL AND i2.id_os <=> it.id_os AND i2.id_equipo <=> it.id_equipo
                         AND i2.estado <> 'borrador' AND i2.id_os IS NOT NULL AND i2.id_informe_padre IS NULL
                         AND (i2.version > it.version OR (i2.version = it.version AND i2.id_informe > it.id_informe)))
    ORDER BY it.fecha_creacion DESC, it.id_informe DESC
    LIMIT 50;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Equipo
    SELECT COALESCE(NULLIF(TRIM(su.descripcion), ''), NULLIF(TRIM(CONCAT_WS(' ', ec.marca, ec.modelo)), ''), 'Equipo') AS nombre,
           ec.marca, ec.modelo, NULLIF(TRIM(ec.num_serie), '') AS num_serie, ec.codigo_tw, NULLIF(ec.codigo_cliente, '') AS codigo_cliente
    FROM   equipo_cliente ec
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro
    WHERE  ec.id_equipo = v_id_eq;

    -- 3. Informes
    SELECT h.id_informe, h.numero, h.version, h.estado,
           DATE_FORMAT(COALESCE(os.fecha_ejecucion, DATE(h.fecha_creacion)), '%Y-%m-%d') AS fecha,
           os.numero AS numero_os, ts.String1 AS tipo_servicio,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS tecnico,
           h.severidad_general, h.estado_equipo_final, NULLIF(TRIM(h.diagnostico_principal), '') AS diagnostico,
           (SELECT COUNT(*) FROM informe_ensayo en WHERE en.id_informe = h.id_informe AND en.eliminado_en IS NULL) AS ensayos,
           (SELECT COUNT(*) FROM informe_ensayo en WHERE en.id_informe = h.id_informe AND en.eliminado_en IS NULL AND en.resultado = 'no_conforme') AS ensayos_no_conformes,
           IF(h.id_os <=> p_id_os, 1, 0) AS de_esta_orden
    FROM   tmp_hist_eq h
    LEFT JOIN orden_servicio os ON os.id_os = h.id_os
    LEFT JOIN tabla_maestra ts  ON ts.IdMaestro = 3 AND ts.IdEmpresa = 1 AND ts.Num1 = os.id_tipo_servicio
    LEFT JOIN usuario u         ON u.id_usuario = h.id_tecnico
    ORDER BY h.fecha_creacion DESC, h.id_informe DESC;

    -- 4. Fallas
    SELECT o.id_informe, o.titulo, NULLIF(TRIM(o.descripcion), '') AS detalle
    FROM   informe_observacion o
    JOIN   tmp_hist_eq h ON h.id_informe = o.id_informe
    WHERE  o.eliminado_en IS NULL
    ORDER BY o.id_informe, o.orden, o.id_observacion;

    -- 5. Recomendaciones
    SELECT r.id_informe, r.titulo
    FROM   informe_recomendacion r
    JOIN   tmp_hist_eq h ON h.id_informe = r.id_informe
    WHERE  r.eliminado_en IS NULL
    ORDER BY r.id_informe, r.orden, r.id_recomendacion;

    DROP TEMPORARY TABLE IF EXISTS tmp_hist_eq;
END$$

DELIMITER ;

SELECT 'Historial por equipo (debe ser 1)' AS verificacion, COUNT(*) AS procedimientos
FROM   information_schema.ROUTINES
WHERE  ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME = 'SP_ObtenerHistorialEquipoMovil';
