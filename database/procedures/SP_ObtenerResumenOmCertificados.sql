-- ============================================================
-- SP_ObtenerResumenOmCertificados  (M17 · HU-99 Detalle de la OM, tab Resumen · lectura)
-- Resultados: 1 mensaje
--   2 cabecera (OM, cliente, lugar, metrólogo de la OM, RQ, fecha de emisión, contacto, local)
--   3 KPIs y avance (instrumentos, asignados, finalizados, calibrados, en_calibracion, enviados, creados)
--   4 certificados subidos por tipo (id_tipo_certificado, tipo_certificado, cantidad)
--   5 actividad reciente (últimos 10: recepción, N° de certificado asignado, inicio de calibración, ensayos cerrados en la app,
--     certificado subido, certificado enviado), en hora de Lima.
-- Acción emision_certificados.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerResumenOmCertificados;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerResumenOmCertificados(
    IN p_id_usuario BIGINT,
    IN p_id_om      BIGINT
)
proc: BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_act;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_om AND tipo = 'OM' AND eliminado_en IS NULL
                     AND estado NOT IN ('borrador', 'anulada')) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden de metrología no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarBaseCertificadosOm(p_id_om);

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    -- 2. Cabecera
    SELECT os.id_os AS id_om, os.numero AS numero_om, os.estado AS estado_om, os.fecha_emision,
           os.id_cliente, c.razon_social AS cliente, c.ruc, r.numero AS psm_rq,
           IF(EXISTS (SELECT 1 FROM om_recepcion rc WHERE rc.id_os = os.id_os), 'laboratorio', 'in_situ') AS lugar,
           os.id_tecnico_principal AS id_metrologo,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS metrologo,
           os.id_contacto, ct.nombres AS contacto, ct.correo AS contacto_correo, ct.telefono_movil AS contacto_telefono,
           os.id_sede, sc.nombre AS sede
    FROM   orden_servicio os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN requerimiento r     ON r.id_requerimiento = os.id_requerimiento
    LEFT JOIN usuario u           ON u.id_usuario = os.id_tecnico_principal
    LEFT JOIN contacto_cliente ct ON ct.id_contacto = os.id_contacto
    LEFT JOIN sede_cliente sc     ON sc.id_sede = os.id_sede
    WHERE  os.id_os = p_id_om;

    -- 3. KPIs y avance por estado
    SELECT COUNT(*) AS instrumentos,
           IFNULL(SUM(estado IN ('asignado', 'finalizado')), 0) AS asignados,
           IFNULL(SUM(estado = 'finalizado'), 0) AS finalizados,
           IFNULL(SUM(estado = 'creado'), 0) AS creados,
           IFNULL(SUM(estado = 'asignado'), 0) AS en_estado_asignado,
           IFNULL(SUM(calibrado), 0) AS calibrados,
           IFNULL(SUM(en_calibracion), 0) AS en_calibracion,
           IFNULL(SUM(enviado_al_cliente_en IS NOT NULL), 0) AS enviados
    FROM   tmp_cert_eq;

    -- 4. Certificados subidos por tipo
    SELECT t.id_tipo_certificado, tc.String1 AS tipo_certificado, COUNT(*) AS cantidad
    FROM   tmp_cert_eq t
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    WHERE  t.id_certificado_om IS NOT NULL
    GROUP BY t.id_tipo_certificado, tc.String1
    ORDER BY cantidad DESC;

    -- 5. Actividad reciente
    DROP TEMPORARY TABLE IF EXISTS tmp_cert_act;
    CREATE TEMPORARY TABLE tmp_cert_act (fecha DATETIME, tipo VARCHAR(40), descripcion VARCHAR(400), id_os_equipo BIGINT NULL,
                                         id_usuario BIGINT NULL) DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

    INSERT INTO tmp_cert_act
    SELECT r.recibido_utc, 'recepcion',
           CONCAT('Recepción de ', (SELECT COUNT(*) FROM om_recepcion_equipo re WHERE re.id_recepcion = r.id_recepcion),
                  ' equipo(s) en laboratorio', IFNULL(CONCAT(' (guía ', r.numero_guia, ')'), '')), NULL, r.id_usuario_recibio
    FROM   om_recepcion r WHERE r.id_os = p_id_om AND r.recibido_utc IS NOT NULL;

    INSERT INTO tmp_cert_act
    SELECT tk.fecha_asignacion, 'correlativo_asignado',
           CONCAT('N° de certificado ', tk.correlativo_asignado, ' asignado al equipo ', IFNULL(ec.codigo_tw, '')),
           (SELECT oe.id FROM os_equipo oe WHERE oe.id_os = tk.id_os AND oe.id_equipo = tk.id_equipo AND oe.eliminado_en IS NULL LIMIT 1),
           tk.id_metrologo_asignado
    FROM   ticket_metrologia tk
    LEFT JOIN equipo_cliente ec ON ec.id_equipo = tk.id_equipo
    WHERE  tk.id_os = p_id_om AND tk.estado IN ('asignado', 'despachado') AND tk.fecha_asignacion IS NOT NULL
      AND  tk.correlativo_asignado IS NOT NULL;

    INSERT INTO tmp_cert_act
    SELECT t.iniciado_utc, 'inicio_calibracion', CONCAT('Inicio de calibración del equipo ', t.codigo_tw), t.id_os_equipo, t.id_metrologo
    FROM   tmp_cert_eq t WHERE t.iniciado_utc IS NOT NULL;

    INSERT INTO tmp_cert_act
    SELECT t.ensayos_finalizado_en, 'ensayos_cerrados',
           CONCAT('Ensayos cerrados en la app del equipo ', t.codigo_tw,
                  IF(t.resultado_global = 'fuera' OR t.error_critico = 1, ' (no conforme)', ' (conforme)')), t.id_os_equipo, t.id_metrologo
    FROM   tmp_cert_eq t WHERE t.ensayos_finalizado_en IS NOT NULL;

    INSERT INTO tmp_cert_act
    SELECT t.subido_en, 'certificado_subido', CONCAT('Certificado ', t.numero_certificado, ' subido (', t.codigo_tw, ')'),
           t.id_os_equipo, t.id_subido_por
    FROM   tmp_cert_eq t WHERE t.subido_en IS NOT NULL;

    INSERT INTO tmp_cert_act
    SELECT c.enviado_al_cliente_en, 'certificado_enviado', CONCAT('Certificado ', c.numero_certificado, ' enviado al cliente'),
           c.id_os_equipo, c.enviado_al_cliente_por
    FROM   certificado_om_equipo c WHERE c.id_os = p_id_om AND c.eliminado_en IS NULL AND c.enviado_al_cliente_en IS NOT NULL;

    SELECT CONVERT_TZ(a.fecha, '+00:00', '-05:00') AS fecha, a.tipo, a.descripcion, a.id_os_equipo,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario
    FROM   tmp_cert_act a
    LEFT JOIN usuario u ON u.id_usuario = a.id_usuario
    ORDER BY a.fecha DESC
    LIMIT 10;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_act;
    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
END$$

DELIMITER ;
