-- ============================================================
-- SP_ListarCertificadosOm  (M17 · HU-101 Detalle de la OM, tab Certificados · lectura)
-- Un registro por equipo con su situación:
--   enviado (subido y enviado al cliente) · subido (subido, falta enviar) · listo_para_subir (ensayos cerrados y N° guardado
--   en la app) · en_calibracion (iniciado, sin ensayos cerrados) · pendiente (aún no se calibra o falta el N° en la app).
-- Filtros: p_situacion (vacío/todos o una de las anteriores; subidos = subido + enviado) · p_id_tipo_certificado.
-- Acción emision_certificados.
-- Resultados: 1 mensaje · 2 KPIs (subidos, listos_para_subir, en_calibracion, enviados_al_cliente, pendientes_envio) · 3 lista.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarCertificadosOm;

DELIMITER $$

CREATE PROCEDURE SP_ListarCertificadosOm(
    IN p_id_usuario          BIGINT,
    IN p_id_om               BIGINT,
    IN p_situacion           VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_tipo_certificado INT
)
proc: BEGIN
    DECLARE v_sit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_om AND tipo = 'OM' AND eliminado_en IS NULL
                     AND estado NOT IN ('borrador', 'anulada')) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden de metrología no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_sit = LOWER(TRIM(IFNULL(p_situacion, '')));

    CALL SP_ArmarBaseCertificadosOm(p_id_om);

    ALTER TABLE tmp_cert_eq ADD COLUMN situacion VARCHAR(20) NULL;
    UPDATE tmp_cert_eq
    SET    situacion = CASE
                           WHEN enviado_al_cliente_en IS NOT NULL THEN 'enviado'
                           WHEN id_certificado_om IS NOT NULL     THEN 'subido'
                           WHEN puede_subir = 1                   THEN 'listo_para_subir'
                           WHEN en_calibracion = 1                THEN 'en_calibracion'
                           ELSE 'pendiente'
                       END;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT IFNULL(SUM(situacion IN ('subido', 'enviado')), 0) AS subidos,
           IFNULL(SUM(situacion = 'listo_para_subir'), 0)     AS listos_para_subir,
           IFNULL(SUM(situacion = 'en_calibracion'), 0)       AS en_calibracion,
           IFNULL(SUM(situacion = 'enviado'), 0)              AS enviados_al_cliente,
           IFNULL(SUM(situacion = 'subido'), 0)               AS pendientes_envio
    FROM   tmp_cert_eq;

    SELECT t.id_os_equipo, t.orden AS item, t.codigo_tw AS equipo, t.nombre, t.serie, t.estado, t.situacion,
           t.id_tipo_certificado, COALESCE(IF(tc.String2 = 'otro', NULLIF(t.tipo_certificado_otro, ''), NULL), tc.String1) AS tipo_certificado,
           COALESCE(t.numero_certificado, t.numero_certificado_app) AS numero_certificado,
           t.id_certificado_om, t.nombre_archivo,
           NULLIF(TRIM(CONCAT(IFNULL(us.nombre, ''), ' ', IFNULL(us.apellido, ''))), '') AS subido_por,
           CONVERT_TZ(t.subido_en, '+00:00', '-05:00')             AS subido_en,
           CONVERT_TZ(t.iniciado_utc, '+00:00', '-05:00')          AS inicio_calibracion,
           CONVERT_TZ(t.ensayos_finalizado_en, '+00:00', '-05:00') AS fin_calibracion,
           CONVERT_TZ(t.enviado_al_cliente_en, '+00:00', '-05:00') AS enviado_al_cliente_en,
           t.puede_subir AS puede_subir_certificado, t.motivo_bloqueo, t.metrologo
    FROM   tmp_cert_eq t
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    LEFT JOIN usuario us ON us.id_usuario = t.id_subido_por
    WHERE  (v_sit IN ('', 'todos') OR t.situacion = v_sit OR (v_sit = 'subidos' AND t.situacion IN ('subido', 'enviado')))
      AND  (IFNULL(p_id_tipo_certificado, 0) = 0 OR t.id_tipo_certificado = p_id_tipo_certificado)
    ORDER BY t.orden, t.id_os_equipo;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
END$$

DELIMITER ;
