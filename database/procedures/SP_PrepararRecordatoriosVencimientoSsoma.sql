-- ============================================================
-- SP_PrepararRecordatoriosVencimientoSsoma  (M10 SSOMA · #4512 fase C · recordatorio de vencimiento al cliente · USO DEL SISTEMA)
-- Lo llama SsomaRecordatorioClienteWorker una vez al día. Toma el ÚLTIMO envío al cliente (no cancelado) de cada OS vigente
-- (no anulada ni finalizada) y, de los documentos que viajaron en ese envío (docs_enviados), los que hoy vencen dentro de
-- PARAMETROS_SSOMA.dias_recordatorio_cliente días (por defecto 7, fecha de vencimiento ACTUAL del documento: si se renovó, cuenta la nueva).
--   empresa → ssoma_doc_tw.id_doc · proyecto → ssoma_doc_proyecto_os.id_doc_proyecto (vigente) · personal → ssoma_doc_tecnico.id_doc
-- Registra cada documento en ssoma_recordatorio_cliente (uno por documento y fecha de vencimiento: no se repite) y devuelve los
-- pendientes (o fallidos con menos de 3 intentos) agrupados por envío. Los pendientes que ya no aplican quedan omitidos.
-- La API arma y envía el correo (texto base ssoma_correo_vencimiento) y luego llama a SP_RegistrarRecordatorioVencimientoSsoma.
-- GET_LOCK: otra instancia en curso → éxito sin filas.
-- Resultados: 1 mensaje · 2 envíos (id_envio, id_os, id_usuario (quien envió), numero, tipo_orden, razon_social, destinatarios, token_enlace, enlace_vigente,
--             enlace_vence_en en hora de Lima, usuario, correo_usuario, dias_parametro)
--             3 documentos (id_recordatorio, id_envio, tipo_doc, requisito, tecnico, fecha_vencimiento, dias).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PrepararRecordatoriosVencimientoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_PrepararRecordatoriosVencimientoSsoma()
proc: BEGIN
    DECLARE v_dias INT;
    DECLARE v_hoy  DATE;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DO RELEASE_LOCK('ssoma_recordatorio_cliente');
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_rc;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF GET_LOCK('ssoma_recordatorio_cliente', 0) = 0 THEN
        SELECT 2 AS IdTipoMensaje, 'Otra instancia está procesando los recordatorios.' AS Mensaje;
        SELECT NULL AS id_envio LIMIT 0;
        SELECT NULL AS id_recordatorio LIMIT 0;
        LEAVE proc;
    END IF;

    SET v_hoy = DATE(CONVERT_TZ(UTC_TIMESTAMP(), '+00:00', '-05:00'));
    SELECT IFNULL(MAX(Num2), 7) INTO v_dias
    FROM   tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'dias_recordatorio_cliente';
    SET v_dias = GREATEST(0, LEAST(IFNULL(v_dias, 7), 90));

    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_rc;
    CREATE TEMPORARY TABLE tmp_ssoma_rc (
        id_os             BIGINT,
        id_envio          BIGINT,
        tipo_doc          VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        id_doc            BIGINT,
        requisito         VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        tecnico           VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        fecha_vencimiento DATE
    );

    INSERT INTO tmp_ssoma_rc
    SELECT x.id_os, x.id_envio, x.tipo, x.id_doc, LEFT(x.requisito, 200), LEFT(x.tecnico, 200), x.fecha_vencimiento
    FROM (
        SELECT e.id_os, e.id_envio, j.tipo, j.id_doc, j.requisito, j.tecnico,
               CASE j.tipo
                   WHEN 'empresa'  THEN (SELECT dt.fecha_vencimiento FROM ssoma_doc_tw dt WHERE dt.id_doc = j.id_doc)
                   WHEN 'proyecto' THEN (SELECT dp.fecha_vencimiento FROM ssoma_doc_proyecto_os dp
                                         WHERE dp.id_doc_proyecto = j.id_doc AND dp.vigente = 1)
                   WHEN 'personal' THEN (SELECT dc.fecha_vencimiento FROM ssoma_doc_tecnico dc WHERE dc.id_doc = j.id_doc)
               END AS fecha_vencimiento
        FROM   ssoma_envio_cliente e
        JOIN   orden_servicio os ON os.id_os = e.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
        JOIN   JSON_TABLE(IFNULL(e.docs_enviados, JSON_ARRAY()), '$[*]'
                   COLUMNS (tipo      VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci PATH '$.tipo'      NULL ON EMPTY NULL ON ERROR,
                            id_doc    BIGINT                                                     PATH '$.id'        NULL ON EMPTY NULL ON ERROR,
                            requisito VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci PATH '$.requisito' NULL ON EMPTY NULL ON ERROR,
                            tecnico   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci PATH '$.tecnico'   NULL ON EMPTY NULL ON ERROR)) j
        WHERE  e.estado_respuesta <> 'cancelado'
          AND  e.id_envio = (SELECT MAX(e2.id_envio) FROM ssoma_envio_cliente e2 WHERE e2.id_os = e.id_os AND e2.estado_respuesta <> 'cancelado')
          AND  j.tipo IN ('empresa', 'proyecto', 'personal') AND j.id_doc IS NOT NULL
    ) x
    WHERE  x.fecha_vencimiento IS NOT NULL
      AND  x.fecha_vencimiento BETWEEN v_hoy AND DATE_ADD(v_hoy, INTERVAL v_dias DAY);

    START TRANSACTION;

    -- Lo pendiente que ya no aplica (documento renovado, OS cerrada, otro envío, ya vencido) se omite
    UPDATE ssoma_recordatorio_cliente r
    SET    r.estado = 'omitido'
    WHERE  r.estado IN ('pendiente', 'fallido')
      AND  NOT EXISTS (SELECT 1 FROM tmp_ssoma_rc c
                       WHERE c.id_os = r.id_os AND c.tipo_doc = r.tipo_doc AND c.id_doc = r.id_doc AND c.fecha_vencimiento = r.fecha_vencimiento);

    -- El pendiente sigue al último envío de la OS (destinatarios y enlace vigentes)
    UPDATE ssoma_recordatorio_cliente r
    JOIN   tmp_ssoma_rc c ON c.id_os = r.id_os AND c.tipo_doc = r.tipo_doc AND c.id_doc = r.id_doc AND c.fecha_vencimiento = r.fecha_vencimiento
    SET    r.id_envio = c.id_envio
    WHERE  r.estado IN ('pendiente', 'fallido') AND r.id_envio <> c.id_envio;

    INSERT INTO ssoma_recordatorio_cliente (id_os, id_envio, tipo_doc, id_doc, requisito, tecnico, fecha_vencimiento)
    SELECT c.id_os, c.id_envio, c.tipo_doc, c.id_doc, c.requisito, c.tecnico, c.fecha_vencimiento
    FROM   tmp_ssoma_rc c
    WHERE  NOT EXISTS (SELECT 1 FROM ssoma_recordatorio_cliente r
                       WHERE r.id_os = c.id_os AND r.tipo_doc = c.tipo_doc AND r.id_doc = c.id_doc AND r.fecha_vencimiento = c.fecha_vencimiento);

    COMMIT;
    DO RELEASE_LOCK('ssoma_recordatorio_cliente');
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_rc;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT e.id_envio, e.id_os, e.id_usuario, os.numero, os.tipo AS tipo_orden, c.razon_social,
           CAST(e.destinatarios AS CHAR) AS destinatarios, e.token_enlace,
           IF(e.token_enlace IS NOT NULL AND e.enlace_vence_en > UTC_TIMESTAMP(), 1, 0) AS enlace_vigente,
           CONVERT_TZ(e.enlace_vence_en, '+00:00', '-05:00') AS enlace_vence_en,
           TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) AS usuario, u.correo AS correo_usuario,
           v_dias AS dias_parametro
    FROM   ssoma_envio_cliente e
    JOIN   orden_servicio os ON os.id_os = e.id_os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN usuario u ON u.id_usuario = e.id_usuario
    WHERE  e.id_envio IN (SELECT r.id_envio FROM ssoma_recordatorio_cliente r
                          WHERE r.estado = 'pendiente' OR (r.estado = 'fallido' AND r.intentos < 3))
    ORDER BY e.id_envio;

    SELECT r.id_recordatorio, r.id_envio, r.tipo_doc, r.requisito, r.tecnico, r.fecha_vencimiento,
           DATEDIFF(r.fecha_vencimiento, v_hoy) AS dias
    FROM   ssoma_recordatorio_cliente r
    WHERE  r.estado = 'pendiente' OR (r.estado = 'fallido' AND r.intentos < 3)
    ORDER BY r.id_envio, r.fecha_vencimiento, r.requisito;
END$$

DELIMITER ;
