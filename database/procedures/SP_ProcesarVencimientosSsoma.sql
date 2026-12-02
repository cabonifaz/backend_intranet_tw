-- ============================================================
-- SP_ProcesarVencimientosSsoma  (M10 SSOMA · job diario de vencimientos · USO DEL SISTEMA)
-- Lo llama SsomaVencimientosWorker una vez al día (desde las 00:30). Corre una sola vez por fecha aunque haya varias instancias
-- o reinicios: GET_LOCK + PARAMETROS_SSOMA.ultima_ejecucion_job_vencimientos (String3 = 'AAAA-MM-DD').
--   1. Notificación «Documento SSOMA por vencer» a los usuarios activos del área ssoma por cada documento (técnico, TW u homologación)
--      que hoy entra en el umbral (vence exactamente en umbral días).
--   2. Notificación «Documento SSOMA vencido» por cada documento que venció ayer (fecha_vencimiento = ayer).
--   3. Devuelve los documentos vencidos ayer (para el evento SignalR ssoma.doc_vencido). La re-validación de las OS la dispara el back
--      a continuación (SP_RevalidarSsoma 'todas', causa vencimiento).
-- p_forzar = 1 → ignora la marca del día (para pruebas manuales).
-- Resultados: 1 mensaje · 2 resumen (ya_ejecutado, n_por_vencer, n_vencidos, n_notificaciones) · 3 documentos vencidos ayer.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ProcesarVencimientosSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ProcesarVencimientosSsoma(
    IN p_forzar TINYINT
)
proc: BEGIN
    DECLARE v_umbral  INT;
    DECLARE v_hoy     CHAR(10);
    DECLARE v_ultima  VARCHAR(20);
    DECLARE v_n_notif INT DEFAULT 0;
    DECLARE v_n_pv    INT DEFAULT 0;
    DECLARE v_n_v     INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DO RELEASE_LOCK('ssoma_job_vencimientos');
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_job;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF GET_LOCK('ssoma_job_vencimientos', 0) = 0 THEN
        SELECT 2 AS IdTipoMensaje, 'Otra instancia está procesando los vencimientos.' AS Mensaje;
        SELECT 1 AS ya_ejecutado, 0 AS n_por_vencer, 0 AS n_vencidos, 0 AS n_notificaciones;
        SELECT NULL AS origen, NULL AS id_doc LIMIT 0;
        LEAVE proc;
    END IF;

    SET v_hoy = DATE_FORMAT(CURDATE(), '%Y-%m-%d');
    SELECT MAX(String3) INTO v_ultima
    FROM   tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'ultima_ejecucion_job_vencimientos';
    IF IFNULL(p_forzar, 0) = 0 AND v_ultima = v_hoy THEN
        DO RELEASE_LOCK('ssoma_job_vencimientos');
        SELECT 2 AS IdTipoMensaje, 'Los vencimientos de hoy ya se procesaron.' AS Mensaje;
        SELECT 1 AS ya_ejecutado, 0 AS n_por_vencer, 0 AS n_vencidos, 0 AS n_notificaciones;
        SELECT NULL AS origen, NULL AS id_doc LIMIT 0;
        LEAVE proc;
    END IF;

    SELECT IFNULL(MAX(Num2), 30) INTO v_umbral
    FROM   tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'umbral_por_vencer_dias';

    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_job;
    CREATE TEMPORARY TABLE tmp_ssoma_job (
        origen    VARCHAR(20),
        id_doc    BIGINT,
        tipo      VARCHAR(10),   -- por_vencer | vencido
        documento VARCHAR(200),
        titular   VARCHAR(400),
        vence     DATE
    );

    INSERT INTO tmp_ssoma_job
    SELECT 'tecnico', d.id_doc, IF(d.fecha_vencimiento < CURDATE(), 'vencido', 'por_vencer'), r.nombre,
           TRIM(CONCAT(u.nombre, ' ', u.apellido)), d.fecha_vencimiento
    FROM   ssoma_doc_tecnico d
    JOIN   ssoma_requisito r ON r.id_requisito = d.id_requisito AND r.estado = 'activo' AND r.eliminado_en IS NULL
    JOIN   usuario u ON u.id_usuario = d.id_tecnico AND u.eliminado_en IS NULL AND u.estado = 'activo'
    WHERE  d.fecha_vencimiento IN (DATE_SUB(CURDATE(), INTERVAL 1 DAY), DATE_ADD(CURDATE(), INTERVAL v_umbral DAY));

    INSERT INTO tmp_ssoma_job
    SELECT 'tw', d.id_doc, IF(d.fecha_vencimiento < CURDATE(), 'vencido', 'por_vencer'), r.nombre, 'Total Weight', d.fecha_vencimiento
    FROM   ssoma_doc_tw d
    JOIN   ssoma_requisito r ON r.id_requisito = d.id_requisito AND r.estado = 'activo' AND r.eliminado_en IS NULL
    WHERE  d.fecha_vencimiento IN (DATE_SUB(CURDATE(), INTERVAL 1 DAY), DATE_ADD(CURDATE(), INTERVAL v_umbral DAY));

    INSERT INTO tmp_ssoma_job
    SELECT 'homologacion', h.id_homologacion, IF(h.fecha_vencimiento < CURDATE(), 'vencido', 'por_vencer'), 'Homologación',
           c.razon_social, h.fecha_vencimiento
    FROM   ssoma_homologacion h
    JOIN   cliente c ON c.id_cliente = h.id_cliente
    WHERE  h.fecha_vencimiento IN (DATE_SUB(CURDATE(), INTERVAL 1 DAY), DATE_ADD(CURDATE(), INTERVAL v_umbral DAY));

    SELECT IFNULL(SUM(tipo = 'por_vencer'), 0), IFNULL(SUM(tipo = 'vencido'), 0) INTO v_n_pv, v_n_v FROM tmp_ssoma_job;

    START TRANSACTION;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT u.id_usuario, 5,
           IF(j.tipo = 'vencido', CONCAT('Documento SSOMA vencido: ', j.documento), CONCAT('Documento SSOMA por vencer: ', j.documento)),
           IF(j.tipo = 'vencido',
              CONCAT(j.documento, ' de ', j.titular, ' venció el ', DATE_FORMAT(j.vence, '%d/%m/%Y'),
                     '. Las órdenes que lo exigen se re-validaron.'),
              CONCAT(j.documento, ' de ', j.titular, ' vence el ', DATE_FORMAT(j.vence, '%d/%m/%Y'), ' (en ', v_umbral, ' días).')),
           CONCAT('ssoma_', j.origen), j.id_doc, NOW(), NULL
    FROM   tmp_ssoma_job j
    CROSS JOIN usuario u
    WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.area = 'ssoma';
    SET v_n_notif = ROW_COUNT();

    UPDATE tabla_maestra SET String3 = v_hoy
    WHERE  Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'ultima_ejecucion_job_vencimientos';

    COMMIT;
    DO RELEASE_LOCK('ssoma_job_vencimientos');

    SELECT 2 AS IdTipoMensaje, CONCAT('Vencimientos procesados: ', v_n_pv, ' por vencer, ', v_n_v, ' vencidos.') AS Mensaje;
    SELECT 0 AS ya_ejecutado, v_n_pv AS n_por_vencer, v_n_v AS n_vencidos, v_n_notif AS n_notificaciones;
    SELECT origen, id_doc FROM tmp_ssoma_job WHERE tipo = 'vencido' ORDER BY origen, id_doc;

    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_job;
END$$

DELIMITER ;
