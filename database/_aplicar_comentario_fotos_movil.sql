-- ============================================================
-- Comentario opcional por fotografía del registro fotográfico (App Mobile).
-- No crea ni cambia tablas (usa evidencia_fotografica.descripcion, migración 93) ni toca datos. Solo procedimientos. IDEMPOTENTE.
--   SP_ComentarEvidenciaMovil (nuevo) · SP_ObtenerEvidenciasMovil · SP_ObtenerEquipoServicioRuta
-- Ejecutar COMPLETO en DBeaver (Alt+X) sobre la base total_weight_stg, ANTES de publicar el backend nuevo.
-- ============================================================

-- ============================================================
-- SP_ComentarEvidenciaMovil  (App Mobile — comentario opcional de una foto del registro fotográfico · escritura)
-- El técnico escribe, cambia o borra (texto vacío) el comentario de una de sus fotos, hasta 200 caracteres, mientras el equipo siga en ejecución.
-- Se guarda en evidencia_fotografica.descripcion, que es la que ya muestran el detalle del informe técnico de la intranet, su PDF y la revisión de Jefatura.
-- La lectura del QR no es una foto: no lleva comentario. Acceso: SP_ContextoEquipoMovil (OS del técnico, Hard Stop). Deja el registro en auditoria_evento.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ComentarEvidenciaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ComentarEvidenciaMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_id_evidencia BIGINT,
    IN p_comentario   TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_eq    BIGINT;
    DECLARE v_est_eq   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_hab      TINYINT;
    DECLARE v_numero   INT;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_servicio VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_existe   BIGINT DEFAULT NULL;
    DECLARE v_codigo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_anterior VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nuevo    TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 OR IFNULL(p_id_evidencia, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_nuevo = NULLIF(TRIM(IFNULL(p_comentario, '')), '');
    IF CHAR_LENGTH(IFNULL(v_nuevo, '')) > 200 THEN
        SELECT 1 AS IdTipoMensaje, 'El comentario puede tener hasta 200 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_est_eq, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    IF v_msg IS NULL AND (v_hab = 0 OR v_est_eq <> 'en_ejecucion') THEN
        SET v_msg = IF(v_est_eq = 'pausado', 'El equipo está pausado: reanúdalo para comentar las fotos.',
                       IF(v_est_eq = 'completado', 'Este equipo ya está completado.', 'El servicio ya no está en curso: no se pueden comentar las fotos.'));
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT f.id_evidencia, f.codigo, f.descripcion INTO v_existe, v_codigo, v_anterior
    FROM   evidencia_fotografica f
    WHERE  f.id_evidencia = p_id_evidencia AND f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.id_informe IS NULL
      AND  f.url_archivo NOT LIKE 'qr://%' AND f.eliminado_en IS NULL
    FOR UPDATE;

    IF v_existe IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    IF NOT (v_anterior <=> v_nuevo) THEN
        UPDATE evidencia_fotografica SET descripcion = v_nuevo, modificado_por = p_id_usuario WHERE id_evidencia = p_id_evidencia;
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_equipo', p_id_os_equipo, 'comentar_evidencia', NULL, IF(v_nuevo IS NULL, 'borrado', 'guardado'),
                LEFT(CONCAT('Comentario de la evidencia ', IFNULL(v_codigo, ''), ' de ', v_num_os, IF(v_nuevo IS NULL, ' borrado.', ' guardado.')), 900),
                p_id_usuario, NOW(), JSON_OBJECT('id_evidencia', p_id_evidencia, 'codigo', v_codigo));
    END IF;

    COMMIT;
    SELECT 2 AS IdTipoMensaje, IF(v_nuevo IS NULL, 'Comentario borrado.', 'Comentario guardado.') AS Mensaje;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerEvidenciasMovil  (App Mobile HU-11 / HU-12 / HU-13 — panel de evidencias del equipo · lectura)
-- El panel del "Registro fotográfico": las 9 evidencias (SP_CatalogoEvidenciasMovil) con su estado, el avance "N de 9 completas" y lo que necesita el
-- botón "Guardar y volver" (puede_guardar = todas completas: 9, u 8 si el servicio no tiene informe físico, ver SP_ResumenEvidenciasMovil; la cabecera trae informe_fisico). Acceso: SP_ContextoEquipoMovil (OS del técnico, Hard Stop, equipo iniciado).
--   estado de cada evidencia: pendiente | aprobada | rechazada | forzada | omitida  (omitida = la IA no estuvo disponible; cuenta como completa)
--   Para una evidencia FORZADA (HU-12) trae lo de "Ver detalles": motivo del técnico, rechazo de la IA, quién la aceptó, cuándo y los intentos previos.
--   Informe a mano: paginas = hojas válidas; la tarjeta muestra la primera.
--   comentario = el que escribió el técnico en esa foto (SP_ComentarEvidenciaMovil), en las 9 evidencias y en las adicionales.
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 evidencias (9 filas) · 4 fotos adicionales (sin tope; no cuentan en el avance ni en "Guardar y volver").
--   p_previo = 1 (HU-18, descarga por adelantado con señal): usa SP_ContextoEquipoPrevioMovil (sin el Hard Stop de la llegada ni el de "equipo iniciado"); puede_registrar sale 0 mientras el
--   equipo no esté en ejecución. 0 = el comportamiento de siempre.
-- Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerEvidenciasMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerEvidenciasMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_previo       TINYINT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_eq    BIGINT;
    DECLARE v_est_eq   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_hab      TINYINT;
    DECLARE v_numero   INT;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_servicio VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_rq       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_total    INT;
    DECLARE v_compl    INT;
    DECLARE v_forz     INT;
    DECLARE v_rech     INT;
    DECLARE v_oblig    INT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_previo, 0) = 1 THEN
        CALL SP_ContextoEquipoPrevioMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_est_eq, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    ELSE
        CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_est_eq, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    END IF;
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT rq.numero INTO v_rq
    FROM   orden_servicio os
    JOIN   expediente_digital ed ON ed.id_expediente = os.id_expediente
    JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
    WHERE  os.id_os = p_id_os LIMIT 1;

    CALL SP_ResumenEvidenciasMovil(p_id_os, v_id_eq, v_total, v_compl, v_forz, v_rech, v_oblig);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Cabecera
    SELECT p_id_os AS id_os, p_id_os_equipo AS id_os_equipo, v_num_os AS numero_os, v_nombre AS nombre, v_numero AS numero, v_servicio AS servicio_sigla,
           NULLIF(TRIM(ec.num_serie), '') AS num_serie, NULLIF(ec.codigo_cliente, '') AS codigo_cliente, ec.codigo_tw, ec.marca, ec.modelo,
           v_est_eq AS estado, IF(v_est_eq = 'en_ejecucion' AND v_hab = 1, 1, 0) AS puede_registrar, v_rq AS numero_rq,
           v_total AS total, v_compl AS completas, v_forz AS forzadas, v_rech AS rechazadas, v_oblig AS obligatorias_faltan,
           IF(v_compl = v_total, 1, 0) AS puede_guardar,
           IF(EXISTS (SELECT 1 FROM orden_servicio os WHERE os.id_os = p_id_os AND os.informe_fisico = 0), 0, 1) AS informe_fisico
    FROM   equipo_cliente ec WHERE ec.id_equipo = v_id_eq;

    -- 3. Las 9 evidencias (la última captura de cada una)
    SELECT c.orden, c.codigo, c.nombre, c.descripcion, c.obligatoria, c.medio,
           CASE WHEN f.id_evidencia IS NULL THEN 'pendiente'
                WHEN f.override_aprobado = 1 THEN 'forzada'
                ELSE f.validacion_ia END AS estado,
           f.id_evidencia, f.intento, f.es_video, f.duracion_seg,
           (SELECT COUNT(*) FROM evidencia_fotografica p
            WHERE p.id_os = p_id_os AND p.id_equipo = v_id_eq AND p.codigo = c.codigo AND p.vigente = 1 AND p.eliminado_en IS NULL
              AND (p.override_aprobado = 1 OR p.validacion_ia <> 'rechazada')) AS paginas,
           f.motivo_rechazo_ia, f.motivo_forzado,
           TRIM(CONCAT(IFNULL(uf.nombre, ''), ' ', IFNULL(uf.apellido, ''))) AS forzada_por,
           IF(f.forzada_en IS NULL, NULL, CONVERT_TZ(f.forzada_en, '+00:00', '-05:00')) AS forzada_en,
           IF(f.id_evidencia IS NULL, 0, f.intento - 1) AS intentos_previos,
           CONVERT_TZ(f.timestamp_captura, '+00:00', '-05:00') AS capturada_en,
           CAST(f.resultado_ia AS CHAR) AS resultado_ia,
           IF(f.ruta_cuadro IS NULL, 0, 1) AS tiene_cuadro,
           -- Envío tardío (HU-18): la toma se hizo sin señal y la app la mandó después. Sale de envio_diferido_movil (tipo 'evidencia', misma hora de captura ± 2 s)
           IF(ed.id_envio IS NULL, 0, 1) AS enviada_tarde,
           IF(ed.id_envio IS NULL, NULL, CONVERT_TZ(ed.recibido_utc, '+00:00', '-05:00')) AS recibida_en,
           IF(ed.id_envio IS NULL, 0, ed.retraso_seg) AS retraso_seg,
           f.descripcion AS comentario
    FROM   tmp_cat_evid c
    LEFT JOIN evidencia_fotografica f
           ON f.id_evidencia = (SELECT MAX(f2.id_evidencia) FROM evidencia_fotografica f2
                                WHERE f2.id_os = p_id_os AND f2.id_equipo = v_id_eq AND f2.codigo = c.codigo
                                  AND f2.pagina = 1 AND f2.vigente = 1 AND f2.eliminado_en IS NULL)
    LEFT JOIN usuario uf ON uf.id_usuario = f.id_usuario_override
    LEFT JOIN envio_diferido_movil ed
           ON ed.id_envio = (SELECT MAX(d2.id_envio) FROM envio_diferido_movil d2
                             WHERE d2.tipo = 'evidencia' AND d2.id_os = p_id_os AND d2.id_os_equipo = p_id_os_equipo
                               AND f.id_evidencia IS NOT NULL AND d2.id_usuario = f.id_usuario
                               AND ABS(TIMESTAMPDIFF(SECOND, d2.capturado_utc, f.timestamp_captura)) <= 2)
    ORDER BY c.orden;

    -- 4. Fotos adicionales (opcionales, no cuentan en las 9): de la más antigua a la más reciente
    SELECT f.id_evidencia, f.pagina AS numero, CONVERT_TZ(f.timestamp_captura, '+00:00', '-05:00') AS capturada_en, f.descripcion AS comentario
    FROM   evidencia_fotografica f
    WHERE  f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'adicional' AND f.eliminado_en IS NULL
    ORDER BY f.pagina, f.id_evidencia;

    DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;
END$$

DELIMITER ;

-- HU-52 (Sprint 5) Drill-down de un equipo: sub-pestañas Fotos / Ensayos / Documentos / Observaciones / Mediciones. SOLO LECTURA.
-- p_seccion: fotos | ensayos | documentos | observaciones | mediciones (lista cerrada). El equipo debe pertenecer a la OS (anti-IDOR).
-- Resultados: 1 mensaje · 2 filas con forma común: Id, Titulo, Detalle, Fecha, Url, Resultado, UltimaHaceMin, IdEvidencia, UrlCuadro (miniatura del video), EsVideo.
-- Incluye lo que el técnico guarda en la app: fotos del registro fotográfico y de las fallas (evidencia_fotografica; IdEvidencia sirve para pedir la imagen),
-- ensayos y lecturas de pesaje / excentricidad (informe_ensayo) y las fallas de la cabecera del informe (informe_observacion, con su foto). Los ids negativos son del informe
-- (no chocan con los de la metrología).
DROP PROCEDURE IF EXISTS SP_ObtenerEquipoServicioRuta;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerEquipoServicioRuta(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_id_equipo  BIGINT,
    IN p_seccion    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        CALL SP_LimpiarSeguimientoOperativo();
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_equipo, 0) <= 0 OR IFNULL(p_seccion, '') NOT IN ('fotos', 'ensayos', 'documentos', 'observaciones', 'mediciones') THEN
        SELECT 1 AS IdTipoMensaje, 'El equipo o la sección no es válida.' AS Mensaje;
        LEAVE proc;
    END IF;
    CALL SP_PrepararDetalleServicioRuta(p_id_usuario, p_id_os, v_msg);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje;
        LEAVE proc;
    END IF;
    CALL SP_LimpiarSeguimientoOperativo();
    IF NOT EXISTS (SELECT 1 FROM os_equipo oe WHERE oe.id_os = p_id_os AND oe.id_equipo = p_id_equipo AND oe.eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'El equipo no pertenece a este servicio.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    IF p_seccion = 'fotos' THEN
        SELECT f.id_evidencia AS Id,
               COALESCE(t.String1, CASE f.codigo WHEN 'qr' THEN 'QR del equipo' WHEN 'placa' THEN 'Placa del equipo' WHEN 'informe' THEN 'Informe a mano' WHEN 'falla' THEN 'Falla del informe' ELSE 'Foto' END) AS Titulo,
               CONCAT_WS(' · ', IF(f.override_aprobado = 1, 'Forzada por el técnico', NULL), f.validacion_ia, NULLIF(TRIM(IFNULL(f.descripcion, '')), '')) AS Detalle,
               DATE_FORMAT(CONVERT_TZ(f.timestamp_captura, '+00:00', '-05:00'), '%H:%i') AS Fecha, f.url_archivo AS Url, NULL AS Resultado,
               TIMESTAMPDIFF(MINUTE, f.timestamp_captura, UTC_TIMESTAMP()) AS UltimaHaceMin, f.id_evidencia AS IdEvidencia,
               NULLIF(TRIM(IFNULL(f.ruta_cuadro, '')), '') AS UrlCuadro, IFNULL(f.es_video, 0) AS EsVideo
        FROM evidencia_fotografica f LEFT JOIN tabla_maestra t ON t.IdEmpresa = 1 AND t.Descripcion = 'TIPO_EVIDENCIA' AND t.Num1 = f.id_tipo_evidencia
        WHERE f.id_os = p_id_os AND f.id_equipo = p_id_equipo AND f.eliminado_en IS NULL AND IFNULL(f.vigente, 1) = 1
        ORDER BY f.timestamp_captura DESC, f.id_evidencia DESC LIMIT 200;
    ELSEIF p_seccion = 'ensayos' THEN
        SELECT x.Id, x.Titulo, x.Detalle, x.Fecha, x.Url, x.Resultado, x.UltimaHaceMin, NULL AS IdEvidencia, NULL AS UrlCuadro, 0 AS EsVideo FROM (
            SELECT MIN(mm.id_medicion) AS Id, COALESCE(t.String1, CONCAT('Prueba ', mm.id_tipo_prueba)) AS Titulo,
                   CONCAT(COUNT(*), ' mediciones') AS Detalle, DATE_FORMAT(CONVERT_TZ(MAX(mm.creado_en), '+00:00', '-05:00'), '%H:%i') AS Fecha, NULL AS Url,
                   IF(SUM(mm.resultado = 'no_cumple') > 0, 'no_cumple', 'cumple') AS Resultado, TIMESTAMPDIFF(MINUTE, MAX(mm.creado_en), UTC_TIMESTAMP()) AS UltimaHaceMin
            FROM medicion_metrologica mm JOIN orden_metrologia om ON om.id_om = mm.id_om AND om.eliminado_en IS NULL
            LEFT JOIN tabla_maestra t ON t.IdEmpresa = 1 AND t.Descripcion = 'TIPO_PRUEBA_METROLOGICA' AND t.Num1 = mm.id_tipo_prueba
            WHERE om.id_os = p_id_os AND mm.id_equipo = p_id_equipo AND mm.eliminado_en IS NULL
            GROUP BY mm.id_tipo_prueba, t.String1
            UNION ALL
            SELECT -MIN(ie.id_ensayo), IF(ie.tipo = 'pesaje', 'Pesaje', 'Excentricidad'),
                   CONCAT(COUNT(*), IF(COUNT(*) = 1, ' lectura', ' lecturas'), IF(SUM(ie.resultado = 'no_conforme') > 0, ' · hay lecturas fuera del EMP', ' · todas dentro del EMP')),
                   DATE_FORMAT(CONVERT_TZ(MAX(ie.creado_en), '+00:00', '-05:00'), '%H:%i'), NULL,
                   IF(SUM(ie.resultado = 'no_conforme') > 0, 'no_cumple', 'cumple'), TIMESTAMPDIFF(MINUTE, MAX(ie.creado_en), UTC_TIMESTAMP())
            FROM informe_ensayo ie
            WHERE ie.eliminado_en IS NULL AND ie.id_informe = (SELECT i2.id_informe FROM informe_tecnico i2 WHERE i2.id_os = p_id_os AND i2.id_equipo = p_id_equipo AND i2.eliminado_en IS NULL ORDER BY i2.version DESC, i2.id_informe DESC LIMIT 1)
            GROUP BY ie.tipo
        ) x ORDER BY x.Titulo;
    ELSEIF p_seccion = 'documentos' THEN
        SELECT d.id_documento AS Id, COALESCE(t.String1, 'Documento') AS Titulo, d.nombre_archivo AS Detalle,
               DATE_FORMAT(CONVERT_TZ(d.fecha_carga, '+00:00', '-05:00'), '%H:%i') AS Fecha, d.url_archivo AS Url, CONCAT('v', d.version) AS Resultado,
               TIMESTAMPDIFF(MINUTE, d.fecha_carga, UTC_TIMESTAMP()) AS UltimaHaceMin, NULL AS IdEvidencia, NULL AS UrlCuadro, 0 AS EsVideo
        FROM documento_adjunto d LEFT JOIN tabla_maestra t ON t.IdEmpresa = 1 AND t.Descripcion = 'TIPO_DOCUMENTO_ADJUNTO' AND t.Num1 = d.id_tipo_documento
        WHERE d.eliminado_en IS NULL AND d.entidad_tipo IN ('orden_servicio', 'orden_metrologia')
          AND ((d.entidad_tipo = 'orden_servicio' AND d.id_entidad = p_id_os)
            OR (d.entidad_tipo = 'orden_metrologia' AND d.id_entidad IN (SELECT om.id_om FROM orden_metrologia om WHERE om.id_os = p_id_os AND om.eliminado_en IS NULL)))
        ORDER BY d.fecha_carga DESC, d.id_documento DESC LIMIT 100;
    ELSEIF p_seccion = 'observaciones' THEN
        SELECT x.Id, x.Titulo, x.Detalle, x.Fecha, NULL AS Url, x.Resultado, x.Min AS UltimaHaceMin, x.IdEvidencia, NULL AS UrlCuadro, 0 AS EsVideo FROM (
            SELECT b.id_observacion AS Id, TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) AS Titulo, b.texto AS Detalle,
                   DATE_FORMAT(CONVERT_TZ(b.fecha_utc, '+00:00', '-05:00'), '%H:%i') AS Fecha, NULL AS Resultado,
                   TIMESTAMPDIFF(MINUTE, b.fecha_utc, UTC_TIMESTAMP()) AS Min, b.fecha_utc AS f, NULL AS IdEvidencia
            FROM os_equipo_observacion b LEFT JOIN usuario u ON u.id_usuario = b.id_usuario
            WHERE b.id_os = p_id_os AND b.id_equipo = p_id_equipo AND b.eliminado_en IS NULL
            UNION ALL
            SELECT 0, 'Observación de ejecución', oe.observacion_ejecucion, DATE_FORMAT(CONVERT_TZ(oe.fecha_ejecucion, '+00:00', '-05:00'), '%H:%i'), NULL,
                   TIMESTAMPDIFF(MINUTE, oe.fecha_ejecucion, UTC_TIMESTAMP()), oe.fecha_ejecucion, NULL
            FROM os_equipo oe WHERE oe.id_os = p_id_os AND oe.id_equipo = p_id_equipo AND oe.eliminado_en IS NULL AND NULLIF(oe.observacion_ejecucion, '') IS NOT NULL
            UNION ALL
            SELECT -io.id_observacion, io.titulo,
                   CONCAT_WS(' · ', NULLIF(io.descripcion, ''), IF(NULLIF(io.ubicacion, '') IS NULL, NULL, CONCAT('Ubicación: ', io.ubicacion)),
                             IF(io.nivel_afectacion IS NULL, NULL, CONCAT('Nivel: ', io.nivel_afectacion))),
                   DATE_FORMAT(CONVERT_TZ(io.creado_en, '+00:00', '-05:00'), '%H:%i'), io.nivel_afectacion,
                   TIMESTAMPDIFF(MINUTE, io.creado_en, UTC_TIMESTAMP()), io.creado_en, io.id_evidencia
            FROM informe_observacion io
            WHERE io.eliminado_en IS NULL AND io.id_informe = (SELECT i2.id_informe FROM informe_tecnico i2 WHERE i2.id_os = p_id_os AND i2.id_equipo = p_id_equipo AND i2.eliminado_en IS NULL ORDER BY i2.version DESC, i2.id_informe DESC LIMIT 1)
        ) x ORDER BY x.f DESC LIMIT 100;
    ELSE
        SELECT x.Id, x.Titulo, x.Detalle, x.Fecha, x.Url, x.Resultado, x.UltimaHaceMin, NULL AS IdEvidencia, NULL AS UrlCuadro, 0 AS EsVideo FROM (
            SELECT mm.id_medicion AS Id, CONCAT(COALESCE(t.String1, CONCAT('Prueba ', mm.id_tipo_prueba)), ' #', mm.numero_prueba) AS Titulo,
                   CONCAT('Carga ', IFNULL(mm.carga_aplicada, '-'), ' · Lectura ', IFNULL(mm.lectura_instrumento, '-'), ' · Error ', IFNULL(mm.error, '-'), ' · MPE ', IFNULL(mm.tolerancia_mpe, '-')) AS Detalle,
                   DATE_FORMAT(CONVERT_TZ(mm.creado_en, '+00:00', '-05:00'), '%H:%i') AS Fecha, NULL AS Url, mm.resultado AS Resultado,
                   TIMESTAMPDIFF(MINUTE, mm.creado_en, UTC_TIMESTAMP()) AS UltimaHaceMin, mm.creado_en AS f
            FROM medicion_metrologica mm JOIN orden_metrologia om ON om.id_om = mm.id_om AND om.eliminado_en IS NULL
            LEFT JOIN tabla_maestra t ON t.IdEmpresa = 1 AND t.Descripcion = 'TIPO_PRUEBA_METROLOGICA' AND t.Num1 = mm.id_tipo_prueba
            WHERE om.id_os = p_id_os AND mm.id_equipo = p_id_equipo AND mm.eliminado_en IS NULL
            UNION ALL
            SELECT -ie.id_ensayo,
                   CONCAT(IF(ie.tipo = 'pesaje', 'Pesaje', 'Excentricidad'), ' · ', ie.punto, IF(ie.tipo = 'excentricidad' AND ie.grupo IS NOT NULL, CONCAT(' (carga ', ie.grupo, ')'), '')),
                   CONCAT('Carga ', IFNULL(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(ie.carga AS CHAR))), '-'),
                          ' · Lectura ', IFNULL(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(ie.lectura AS CHAR))), '-'),
                          ' · Error ', IFNULL(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(ie.error AS CHAR))), '-'),
                          ' · EMP ', IFNULL(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(ie.tolerancia AS CHAR))), '-')),
                   DATE_FORMAT(CONVERT_TZ(ie.creado_en, '+00:00', '-05:00'), '%H:%i'), NULL, IF(ie.resultado = 'no_conforme', 'no_cumple', 'cumple'),
                   TIMESTAMPDIFF(MINUTE, ie.creado_en, UTC_TIMESTAMP()), ie.creado_en
            FROM informe_ensayo ie
            WHERE ie.eliminado_en IS NULL AND ie.id_informe = (SELECT i2.id_informe FROM informe_tecnico i2 WHERE i2.id_os = p_id_os AND i2.id_equipo = p_id_equipo AND i2.eliminado_en IS NULL ORDER BY i2.version DESC, i2.id_informe DESC LIMIT 1)
        ) x ORDER BY x.f DESC, x.Id DESC LIMIT 500;
    END IF;
END$$

DELIMITER ;

SELECT 'Comentario de fotos (debe ser 3)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE()
           AND ROUTINE_NAME IN ('SP_ComentarEvidenciaMovil', 'SP_ObtenerEvidenciasMovil', 'SP_ObtenerEquipoServicioRuta')) AS valor;
