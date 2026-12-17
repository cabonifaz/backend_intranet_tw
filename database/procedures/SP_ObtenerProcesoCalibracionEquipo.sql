-- ============================================================
-- SP_ObtenerProcesoCalibracionEquipo  (M17 · HU-100 Proceso de calibración de un equipo de la OM · lectura)
-- Todo sale de lo que la app ya guarda (informe_tecnico, variable_ambiental, informe_ensayo, evidencia_fotografica,
-- om_recepcion_foto) y del certificado subido en la intranet. Horas en hora de Lima.
-- Resultados: 1 mensaje
--   2 equipo (datos, estado M17, informe, patrón y método, resultado, incertidumbre, N° y tipo de certificado)
--   3 etapas (orden, codigo, nombre, fecha, completada): recepcion, asignacion, inicio_calibracion, variables_ambientales,
--     fin_calibracion, certificado_subido, envio, entrega (sin dato todavía)
--   4 condiciones ambientales (la última medición del equipo en la OM; 0 o 1 fila)
--   5 lecturas por punto (tipo, punto, patrón = carga, indicación = lectura, error, EMP = tolerancia, resultado)
--   6 fotos (origen recepcion | calibracion, id, codigo, es_video): se descargan con el endpoint de fotos del M17.
-- Acción emision_certificados.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerProcesoCalibracionEquipo;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerProcesoCalibracionEquipo(
    IN p_id_usuario   BIGINT,
    IN p_id_om        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_id_equipo  BIGINT;
    DECLARE v_id_informe BIGINT;
    DECLARE v_recibido   DATETIME;
    DECLARE v_iniciado   DATETIME;
    DECLARE v_fin        DATETIME;
    DECLARE v_subido     DATETIME;
    DECLARE v_enviado    DATETIME;
    DECLARE v_asignado   DATETIME;
    DECLARE v_ambiental  DATETIME;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarBaseCertificadosOm(p_id_om);

    SELECT MAX(id_equipo), MAX(id_informe), MAX(recibido_utc), MAX(iniciado_utc), MAX(ensayos_finalizado_en), MAX(subido_en),
           MAX(enviado_al_cliente_en)
      INTO v_id_equipo, v_id_informe, v_recibido, v_iniciado, v_fin, v_subido, v_enviado
    FROM   tmp_cert_eq WHERE id_os_equipo = p_id_os_equipo;
    IF v_id_equipo IS NULL THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 1 AS IdTipoMensaje, 'El equipo no pertenece a la orden de metrología.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(tk.fecha_asignacion) INTO v_asignado
    FROM   ticket_metrologia tk
    WHERE  tk.id_os = p_id_om AND tk.id_equipo = v_id_equipo AND tk.estado IN ('asignado', 'despachado');
    SELECT MAX(va.registrado_en) INTO v_ambiental
    FROM   variable_ambiental va WHERE va.id_os = p_id_om AND va.id_equipo = v_id_equipo;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    -- 2. Equipo
    SELECT t.id_os_equipo, t.id_equipo, t.codigo_tw AS numero, t.nombre, t.tipo, t.marca, t.modelo, t.serie, t.alcance, t.escala,
           t.puntos_calibracion, t.id_metrologo, t.metrologo, t.estado, t.puede_subir AS puede_subir_certificado, t.motivo_bloqueo,
           it.id_informe, COALESCE(it.numero_informe, it.numero) AS numero_informe,
           it.patron_ensayo AS patron, it.normativa AS metodo, it.incertidumbre, it.factor_k, it.error_maximo, it.error_maximo_detalle,
           IF(t.ensayos_finalizado_en IS NULL, NULL,
              IF(t.resultado_global = 'fuera' OR t.error_critico = 1, 'no_conforme', 'conforme')) AS resultado,
           it.error_critico_motivo,
           t.numero_certificado_app, t.id_tipo_certificado, COALESCE(IF(tc.String2 = 'otro', NULLIF(t.tipo_certificado_otro, ''), NULL), tc.String1) AS tipo_certificado,
           t.id_certificado_om, t.numero_certificado, t.nombre_archivo AS archivo_certificado
    FROM   tmp_cert_eq t
    LEFT JOIN informe_tecnico it ON it.id_informe = t.id_informe
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    WHERE  t.id_os_equipo = p_id_os_equipo;

    -- 3. Etapas
    SELECT e.orden, e.codigo, e.nombre, CONVERT_TZ(e.fecha, '+00:00', '-05:00') AS fecha, IF(e.fecha IS NULL, 0, 1) AS completada
    FROM (
        SELECT 1 AS orden, 'recepcion' AS codigo, 'Recepción del equipo' AS nombre, v_recibido AS fecha UNION ALL
        SELECT 2, 'asignacion',            'N° de certificado asignado',      v_asignado  UNION ALL
        SELECT 3, 'inicio_calibracion',    'Inicio de calibración',           v_iniciado  UNION ALL
        SELECT 4, 'variables_ambientales', 'Variables ambientales',           v_ambiental UNION ALL
        SELECT 5, 'fin_calibracion',       'Ensayos y fin de calibración',    v_fin       UNION ALL
        SELECT 6, 'certificado_subido',    'Certificado subido',              v_subido    UNION ALL
        SELECT 7, 'envio',                 'Enviado al cliente',              v_enviado   UNION ALL
        SELECT 8, 'entrega',               'Entrega',                         NULL
    ) e
    ORDER BY e.orden;

    -- 4. Condiciones ambientales (la última medición)
    SELECT va.temperatura_c, va.humedad_pct, va.presion_hpa, va.procedencia,
           CONVERT_TZ(va.registrado_en, '+00:00', '-05:00') AS registrado_en
    FROM   variable_ambiental va
    WHERE  va.id_os = p_id_om AND va.id_equipo = v_id_equipo
    ORDER BY va.registrado_en DESC, va.id_variable DESC
    LIMIT 1;

    -- 5. Lecturas por punto
    SELECT e.id_ensayo, e.tipo, e.orden, e.punto, e.carga AS patron, e.lectura AS indicacion, e.error, e.tolerancia AS emp,
           e.resultado, e.critico
    FROM   informe_ensayo e
    WHERE  e.id_informe = IFNULL(v_id_informe, 0)
    ORDER BY FIELD(e.tipo, 'pesaje', 'excentricidad'), e.orden, e.id_ensayo;

    -- 6. Fotos de recepción y de calibración
    SELECT 'recepcion' AS origen, f.id_foto AS id, CONCAT('recepcion_', f.orden) AS codigo, 0 AS es_video
    FROM   om_recepcion_foto f
    WHERE  f.id_os_equipo = p_id_os_equipo
    UNION ALL
    SELECT 'calibracion', ev.id_evidencia, ev.codigo, IFNULL(ev.es_video, 0)
    FROM   evidencia_fotografica ev
    WHERE  ev.id_os = p_id_om AND ev.id_equipo = v_id_equipo AND IFNULL(ev.vigente, 1) = 1;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
END$$

DELIMITER ;
