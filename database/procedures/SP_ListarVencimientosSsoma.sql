-- ============================================================
-- SP_ListarVencimientosSsoma  (M10 SSOMA · HU-70 Vencimientos · lectura)
-- Documentos con vencimiento ya pasado o dentro del umbral (PARAMETROS_SSOMA.umbral_por_vencer_dias, por defecto 30):
--   origen tecnico (ssoma_doc_tecnico de técnicos activos) · tw (ssoma_doc_tw) · homologacion (ssoma_homologacion).
-- criticidad: vencido (ya pasó) · hoy · semana (1 a 7 días) · mes (8 días al umbral).
-- impacto_os: OS en validación SSOMA (pendiente, habilitada o enviada al cliente) que dependen del documento:
--   técnico y TW → OS cuya celda configurada exige ese requisito; homologación → OS del mismo cliente + servicio.
-- Filtros: p_origen, p_criticidad, p_busqueda (documento o titular). Solo requisitos activos. Acción ssoma_expediente_ver.
-- Resultados: 1 mensaje · 2 resumen por criticidad · 3 filas (ordenadas por fecha de vencimiento).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarVencimientosSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarVencimientosSsoma(
    IN p_id_usuario  BIGINT,
    IN p_origen      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_criticidad  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda    VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_umbral INT;
    DECLARE v_origen VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_crit   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_q      VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los vencimientos SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_origen = NULLIF(LOWER(TRIM(p_origen)), '');
    SET v_crit   = NULLIF(LOWER(TRIM(p_criticidad)), '');
    SET v_q      = NULLIF(TRIM(p_busqueda), '');
    IF v_origen IS NOT NULL AND v_origen NOT IN ('tecnico', 'tw', 'homologacion') THEN
        SELECT 1 AS IdTipoMensaje, 'Origen no válido: use tecnico, tw u homologacion.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_crit IS NOT NULL AND v_crit NOT IN ('vencido', 'hoy', 'semana', 'mes') THEN
        SELECT 1 AS IdTipoMensaje, 'Criticidad no válida: use vencido, hoy, semana o mes.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT IFNULL(MAX(Num2), 30) INTO v_umbral
    FROM   tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'umbral_por_vencer_dias';

    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_venc;
    CREATE TEMPORARY TABLE tmp_ssoma_venc (
        origen            VARCHAR(20),
        id_doc            BIGINT,
        id_requisito      BIGINT NULL,
        documento         VARCHAR(200),
        id_titular        BIGINT NULL,
        titular           VARCHAR(400),
        fecha_vencimiento DATE,
        dias              INT,
        criticidad        VARCHAR(10),
        impacto_os        INT
    );

    INSERT INTO tmp_ssoma_venc
    SELECT 'tecnico', d.id_doc, r.id_requisito, r.nombre, u.id_usuario, TRIM(CONCAT(u.nombre, ' ', u.apellido)),
           d.fecha_vencimiento, DATEDIFF(d.fecha_vencimiento, CURDATE()), NULL,
           (SELECT COUNT(*) FROM ssoma_validacion_os v
            JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
            JOIN   ssoma_celda_matriz m ON m.id_cliente = os.id_cliente AND m.id_tipo_servicio = os.id_tipo_servicio AND m.configurada = 1
            JOIN   ssoma_celda_matriz_requisito cr ON cr.id_celda = m.id_celda AND cr.id_requisito = r.id_requisito
            WHERE  v.estado_ssoma IN ('pendiente_ssoma', 'habilitada_ssoma', 'enviada_cliente'))
    FROM   ssoma_doc_tecnico d
    JOIN   ssoma_requisito r ON r.id_requisito = d.id_requisito AND r.estado = 'activo' AND r.eliminado_en IS NULL
    JOIN   usuario u ON u.id_usuario = d.id_tecnico AND u.eliminado_en IS NULL AND u.estado = 'activo'
    WHERE  d.fecha_vencimiento IS NOT NULL AND d.fecha_vencimiento <= DATE_ADD(CURDATE(), INTERVAL v_umbral DAY)
      AND  (v_origen IS NULL OR v_origen = 'tecnico');

    INSERT INTO tmp_ssoma_venc
    SELECT 'tw', d.id_doc, r.id_requisito, r.nombre, NULL, 'Total Weight',
           d.fecha_vencimiento, DATEDIFF(d.fecha_vencimiento, CURDATE()), NULL,
           (SELECT COUNT(*) FROM ssoma_validacion_os v
            JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
            JOIN   ssoma_celda_matriz m ON m.id_cliente = os.id_cliente AND m.id_tipo_servicio = os.id_tipo_servicio AND m.configurada = 1
            JOIN   ssoma_celda_matriz_requisito cr ON cr.id_celda = m.id_celda AND cr.id_requisito = r.id_requisito
            WHERE  v.estado_ssoma IN ('pendiente_ssoma', 'habilitada_ssoma', 'enviada_cliente'))
    FROM   ssoma_doc_tw d
    JOIN   ssoma_requisito r ON r.id_requisito = d.id_requisito AND r.estado = 'activo' AND r.eliminado_en IS NULL
    WHERE  d.fecha_vencimiento IS NOT NULL AND d.fecha_vencimiento <= DATE_ADD(CURDATE(), INTERVAL v_umbral DAY)
      AND  (v_origen IS NULL OR v_origen = 'tw');

    INSERT INTO tmp_ssoma_venc
    SELECT 'homologacion', h.id_homologacion, NULL, 'Homologación', h.id_cliente,
           CONCAT(c.razon_social, ' · ', IFNULL(ts.String1, CONCAT('Servicio ', h.id_tipo_servicio))),
           h.fecha_vencimiento, DATEDIFF(h.fecha_vencimiento, CURDATE()), NULL,
           (SELECT COUNT(*) FROM ssoma_validacion_os v
            JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
            WHERE  os.id_cliente = h.id_cliente AND os.id_tipo_servicio = h.id_tipo_servicio
              AND  v.estado_ssoma IN ('pendiente_ssoma', 'habilitada_ssoma', 'enviada_cliente'))
    FROM   ssoma_homologacion h
    JOIN   cliente c ON c.id_cliente = h.id_cliente
    LEFT JOIN tabla_maestra ts ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = h.id_tipo_servicio
          AND ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1)
    WHERE  h.fecha_vencimiento <= DATE_ADD(CURDATE(), INTERVAL v_umbral DAY)
      AND  (v_origen IS NULL OR v_origen = 'homologacion');

    UPDATE tmp_ssoma_venc
    SET    criticidad = CASE WHEN dias < 0 THEN 'vencido' WHEN dias = 0 THEN 'hoy' WHEN dias <= 7 THEN 'semana' ELSE 'mes' END;

    IF v_q IS NOT NULL THEN
        DELETE FROM tmp_ssoma_venc WHERE documento NOT LIKE CONCAT('%', v_q, '%') AND titular NOT LIKE CONCAT('%', v_q, '%');
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT COUNT(*) AS total,
           IFNULL(SUM(criticidad = 'vencido'), 0) AS vencidos,
           IFNULL(SUM(criticidad = 'hoy'), 0)     AS vencen_hoy,
           IFNULL(SUM(criticidad = 'semana'), 0)  AS esta_semana,
           IFNULL(SUM(criticidad = 'mes'), 0)     AS proximos_dias,
           v_umbral AS umbral_dias
    FROM   tmp_ssoma_venc;

    SELECT origen, id_doc, id_requisito, documento, id_titular, titular, fecha_vencimiento, dias, criticidad, impacto_os
    FROM   tmp_ssoma_venc
    WHERE  v_crit IS NULL OR criticidad = v_crit
    ORDER BY fecha_vencimiento, impacto_os DESC, documento;

    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_venc;
END$$

DELIMITER ;
