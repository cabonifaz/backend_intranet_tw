-- ============================================================
-- SP_ObtenerOrdenRevisionMovil  (App Mobile HU-33 — "Todo lo trabajado" en la OS / OM de un informe · solo lectura)
-- Se pide A PARTIR DE UN INFORME, para usar la misma comprobación de acceso del detalle (rt_bandeja + regla ÁREA + ROL: SP_FijarAlcanceInformesMovil → SP_ArmarBaseInformes).
-- finalizada = la orden está 'finalizada' o su constancia está cerrada (el mismo criterio del menú). Una orden finalizada solo se ve en la app: se modifica o aprueba en la intranet.
-- Resultados: 1 mensaje · 2 la orden (1 fila) · 3 sus equipos (uno por objetivo, con su informe si ya se generó y si está firmado: SP_ArmarFirmasOsMovil, HU-17)
--   · 4 solo en una OM: el certificado de cada equipo (SP_ArmarBaseCertificadosOm, los mismos datos de la pestaña Certificados de la intranet). En una OS sale vacío.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerOrdenRevisionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerOrdenRevisionMovil(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT
)
proc: BEGIN
    DECLARE v_tiene  TINYINT DEFAULT 0;
    DECLARE v_id_os  BIGINT DEFAULT NULL;
    DECLARE v_es_om  TINYINT DEFAULT 0;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_informe, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe indicado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_FijarAlcanceInformesMovil(p_id_usuario, v_tiene);
    IF v_tiene = 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformes(p_id_usuario, p_id_informe);
    SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
    SELECT MAX(b.id_os) INTO v_id_os FROM tmp_rt_base b;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT IF(os.tipo = 'OM', 1, 0) INTO v_es_om FROM orden_servicio os WHERE os.id_os = v_id_os;

    CALL SP_ArmarFirmasOsMovil(v_id_os, NULL, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    IF v_es_om = 1 THEN
        CALL SP_ArmarBaseCertificadosOm(v_id_os);
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 La orden
    SELECT os.numero AS numero_os, v_es_om AS es_metrologia,
           IF(os.estado = 'finalizada'
              OR EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = os.id_os AND k.clave_visita = 0 AND k.cerrada_en IS NOT NULL), 1, 0) AS finalizada,
           c.razon_social AS cliente, s.nombre AS sede,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS tecnico,
           DATE_FORMAT(os.fecha_ejecucion, '%Y-%m-%d') AS fecha_ejecucion,
           TIME_FORMAT(os.hora_llegada_real, '%H:%i')  AS hora_llegada,
           TIME_FORMAT(os.hora_fin_real, '%H:%i')      AS hora_fin,
           v_inf AS equipos, v_comp AS informes, v_firm AS firmados,
           (SELECT DATE_FORMAT(CONVERT_TZ(MAX(k.firmado_en), '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') FROM os_constancia k WHERE k.id_os = os.id_os) AS constancia_firmada_en,
           (SELECT DATE_FORMAT(CONVERT_TZ(MAX(k.cerrada_en), '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') FROM os_constancia k WHERE k.id_os = os.id_os) AS constancia_cerrada_en
    FROM   orden_servicio os
    LEFT JOIN cliente      c ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente s ON s.id_sede    = os.id_sede
    LEFT JOIN usuario      u ON u.id_usuario = os.id_tecnico_principal
    WHERE  os.id_os = v_id_os;

    -- 3 Sus equipos
    SELECT i.id_informe, i.numero_informe, i.equipo, i.codigo_equipo, ti.String1 AS trabajo, oe.estado_ejecucion, i.resp_nombre AS responsable, i.firmado
    FROM   tmp_fm_inf i
    JOIN   os_equipo oe ON oe.id = i.id_os_equipo
    LEFT JOIN tabla_maestra ti ON ti.Descripcion = 'TIPO_INTERVENCION_EQUIPO' AND ti.IdEmpresa = 1 AND ti.Num1 = oe.id_tipo_intervencion
    ORDER BY i.n;

    -- 4 Certificados (solo OM)
    IF v_es_om = 1 THEN
        SELECT t.id_informe, t.codigo_tw AS codigo_equipo, t.nombre AS equipo, t.serie, t.estado, COALESCE(IF(tc.String2 = 'otro', NULLIF(t.tipo_certificado_otro, ''), NULL), tc.String1) AS tipo_certificado,
               COALESCE(t.numero_certificado, t.numero_certificado_app) AS numero_certificado, t.nombre_archivo,
               NULLIF(TRIM(CONCAT(IFNULL(us.nombre, ''), ' ', IFNULL(us.apellido, ''))), '') AS subido_por,
               DATE_FORMAT(CONVERT_TZ(t.subido_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s')             AS emitido_en,
               DATE_FORMAT(CONVERT_TZ(t.iniciado_utc, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s')          AS inicio_calibracion,
               DATE_FORMAT(CONVERT_TZ(t.ensayos_finalizado_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') AS fin_calibracion,
               t.metrologo,
               DATE_FORMAT(CONVERT_TZ(t.enviado_al_cliente_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') AS enviado_en,
               IF(t.id_certificado_om IS NULL, 0, 1) AS subido,
               t.en_calibracion, t.puede_subir
        FROM   tmp_cert_eq t
        LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
        LEFT JOIN usuario us ON us.id_usuario = t.id_subido_por
        ORDER BY t.orden, t.id_os_equipo;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
    ELSE
        SELECT NULL AS id_informe FROM DUAL WHERE FALSE;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
END$$

DELIMITER ;
