-- ============================================================
-- SP_ListarBandejaEmisionCertificados  (M17 · HU-98 Bandeja del Jefe de Metrología · lectura)
-- OM emitidas (no borrador ni anuladas) con su avance de calibración y certificados.
-- Etapa de la OM (chips del prototipo, pedido 18/12/2026; cada OM cae en una sola):
--   emitidas        todos los equipos con certificado subido (y al menos un equipo)
--   sin_certificado todos los equipos calibrados (ensayos cerrados en la app), alguno sin certificado
--   en_recepcion    ningún equipo empezó la calibración (o la OM aún no tiene equipos)
--   en_calibracion  el resto: alguno empezó y no todos están calibrados
-- Filtros: p_q (N° de OM, cliente, RUC o N° de RQ)
--          p_estado (vacío/todos, en_recepcion, en_calibracion, sin_certificado, emitidas; se mantienen
--                    con_certificados_pendientes y todos_subidos por compatibilidad)
--          p_id_metrologo (técnico principal de la OM o metrólogo de alguno de sus equipos) · p_lugar (laboratorio, in_situ)
--          p_desde / p_hasta (fecha de emisión de la OM, AAAA-MM-DD) · p_pagina / p_limite (máx. 100).
-- lugar: laboratorio si la OM tiene recepción de equipos en el laboratorio; si no, in_situ.
-- Acción emision_certificados.
-- Resultados: 1 mensaje · 2 KPIs (om_emitidas, instrumentos, en_calibracion, sin_certificado) · 3 filas (con etapa) · 4 total
--             · 5 cantidad de OM por etapa con todos los filtros salvo el estado (chips: todas, en_recepcion, en_calibracion,
--               sin_certificado, emitidas).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarBandejaEmisionCertificados;

DELIMITER $$

CREATE PROCEDURE SP_ListarBandejaEmisionCertificados(
    IN p_id_usuario   BIGINT,
    IN p_q            VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_estado       VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_metrologo BIGINT,
    IN p_lugar        VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_desde        DATE,
    IN p_hasta        DATE,
    IN p_pagina       INT,
    IN p_limite       INT
)
proc: BEGIN
    DECLARE v_q      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_lugar  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_limite INT;
    DECLARE v_offset INT;
    DECLARE v_c_todas  INT DEFAULT 0;
    DECLARE v_c_recep  INT DEFAULT 0;
    DECLARE v_c_calib  INT DEFAULT 0;
    DECLARE v_c_sincer INT DEFAULT 0;
    DECLARE v_c_emit   INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_om;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_q      = TRIM(IFNULL(p_q, ''));
    SET v_estado = LOWER(TRIM(IFNULL(p_estado, '')));
    SET v_lugar  = LOWER(TRIM(IFNULL(p_lugar, '')));
    SET v_limite = IF(IFNULL(p_limite, 0) BETWEEN 1 AND 100, p_limite, 20);
    SET v_offset = (GREATEST(IFNULL(p_pagina, 1), 1) - 1) * v_limite;

    CALL SP_ArmarBaseCertificadosOm(NULL);

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_om;
    CREATE TEMPORARY TABLE tmp_cert_om DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci AS
    SELECT os.id_os AS id_om, os.numero AS numero_om, os.estado AS estado_om, os.fecha_emision,
           os.id_cliente, c.razon_social AS cliente, c.ruc, r.numero AS numero_rq,
           IF(EXISTS (SELECT 1 FROM om_recepcion rc WHERE rc.id_os = os.id_os), 'laboratorio', 'in_situ') AS lugar,
           os.id_tecnico_principal AS id_metrologo,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS metrologo,
           IFNULL(x.n_equipos, 0) AS n_equipos, IFNULL(x.n_calibrados, 0) AS n_equipos_calibrados,
           IFNULL(x.n_en_calibracion, 0) AS n_en_calibracion, IFNULL(x.n_subidos, 0) AS n_certificados_subidos,
           IFNULL(x.n_enviados, 0) AS n_certificados_enviados, IFNULL(x.n_iniciados, 0) AS n_iniciados,
           IFNULL(x.metrologos, '') AS ids_metrologos,
           CAST('en_recepcion' AS CHAR(20)) AS etapa
    FROM   orden_servicio os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN requerimiento r ON r.id_requerimiento = os.id_requerimiento
    LEFT JOIN usuario u ON u.id_usuario = os.id_tecnico_principal
    LEFT JOIN (SELECT t.id_os, COUNT(*) AS n_equipos, SUM(t.calibrado) AS n_calibrados, SUM(t.en_calibracion) AS n_en_calibracion,
                      SUM(t.id_certificado_om IS NOT NULL) AS n_subidos, SUM(t.enviado_al_cliente_en IS NOT NULL) AS n_enviados,
                      SUM(t.iniciado_utc IS NOT NULL OR t.calibrado = 1 OR t.id_certificado_om IS NOT NULL) AS n_iniciados,
                      GROUP_CONCAT(DISTINCT t.id_metrologo) AS metrologos
               FROM tmp_cert_eq t GROUP BY t.id_os) x ON x.id_os = os.id_os
    WHERE  os.tipo = 'OM' AND os.eliminado_en IS NULL AND os.estado NOT IN ('borrador', 'anulada')
      AND  (v_q = '' OR os.numero LIKE CONCAT('%', v_q, '%') OR c.razon_social LIKE CONCAT('%', v_q, '%')
            OR c.ruc LIKE CONCAT('%', v_q, '%') OR r.numero LIKE CONCAT('%', v_q, '%'))
      AND  (p_desde IS NULL OR DATE(os.fecha_emision) >= p_desde)
      AND  (p_hasta IS NULL OR DATE(os.fecha_emision) <= p_hasta);

    UPDATE tmp_cert_om
    SET    etapa = CASE
                       WHEN n_equipos > 0 AND n_certificados_subidos >= n_equipos THEN 'emitidas'
                       WHEN n_equipos > 0 AND n_equipos_calibrados >= n_equipos   THEN 'sin_certificado'
                       WHEN n_equipos = 0 OR n_iniciados = 0                      THEN 'en_recepcion'
                       ELSE 'en_calibracion'
                   END;

    -- Filtros que no son el estado
    DELETE FROM tmp_cert_om
    WHERE (v_lugar IN ('laboratorio', 'in_situ') AND lugar <> v_lugar)
       OR (IFNULL(p_id_metrologo, 0) > 0 AND IFNULL(id_metrologo, 0) <> p_id_metrologo
           AND FIND_IN_SET(CAST(p_id_metrologo AS CHAR), ids_metrologos) = 0);

    -- Chips: cantidad por etapa antes de filtrar por estado
    SELECT COUNT(*), IFNULL(SUM(etapa = 'en_recepcion'), 0), IFNULL(SUM(etapa = 'en_calibracion'), 0),
           IFNULL(SUM(etapa = 'sin_certificado'), 0), IFNULL(SUM(etapa = 'emitidas'), 0)
      INTO v_c_todas, v_c_recep, v_c_calib, v_c_sincer, v_c_emit
    FROM   tmp_cert_om;

    DELETE FROM tmp_cert_om
    WHERE (v_estado IN ('en_recepcion', 'en_calibracion', 'sin_certificado', 'emitidas') AND etapa <> v_estado)
       OR (v_estado = 'con_certificados_pendientes' AND n_certificados_subidos >= n_equipos)
       OR (v_estado = 'todos_subidos' AND (n_equipos = 0 OR n_certificados_subidos < n_equipos));

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT COUNT(*) AS om_emitidas, IFNULL(SUM(n_equipos), 0) AS instrumentos, IFNULL(SUM(n_en_calibracion), 0) AS en_calibracion,
           IFNULL(SUM(n_equipos - n_certificados_subidos), 0) AS sin_certificado
    FROM   tmp_cert_om;

    SELECT id_om, numero_om, estado_om, fecha_emision, id_cliente, cliente, ruc,
           numero_rq AS psm_rq, lugar, id_metrologo, metrologo, n_equipos, n_equipos_calibrados, n_en_calibracion,
           n_certificados_subidos, n_certificados_enviados, etapa
    FROM   tmp_cert_om
    ORDER BY (n_certificados_subidos < n_equipos) DESC, fecha_emision DESC, id_om DESC
    LIMIT v_limite OFFSET v_offset;

    SELECT COUNT(*) AS total FROM tmp_cert_om;

    SELECT v_c_todas AS todas, v_c_recep AS en_recepcion, v_c_calib AS en_calibracion, v_c_sincer AS sin_certificado,
           v_c_emit AS emitidas;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
    DROP TEMPORARY TABLE IF EXISTS tmp_cert_om;
END$$

DELIMITER ;
