-- ============================================================
-- SP_ObtenerFichaSsomaOs  (M10 SSOMA · HU-48 Modal detalle / HU-49 Ficha OS SSOMA · lectura)
-- Resultados: 1 mensaje
--   2 cabecera: datos de la OS/OM + estado SSOMA + secciones + homologación + usuario asignado
--   3 requisitos de la celda (cliente × tipo de servicio) con su cumplimiento:
--       personal → n_tecnicos (técnicos con documento no vencido de ese requisito); cumple si > 0
--       proyecto → cubierto_homologacion | cargado | observado | faltante (documento de proyecto vigente de la OS)
--       empresa  → vigente | por_vencer | vencido | no_cargado (documento TW)
--   4 técnicos: con pre-asignación de Operaciones (flujo 14/12/2026) los tentativos con rol y cumple; sin ella, los habilitados
--     (cumplen todos los requisitos personales de la celda). La cabecera trae la pre-asignación (fecha y franja tentativas).
--   5 historial (ssoma_evento), del más reciente al más antiguo (últimos 200)
--   6 última excepción autorizada (0 o 1 fila) · 7 envío al cliente esperando respuesta (0 o 1 fila)
-- Sin registro SSOMA (OS anterior al nuevo M10): tiene_validacion = 0 y los conjuntos 3 a 5 vienen vacíos. Acción ssoma_os_ver.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerFichaSsomaOs;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerFichaSsomaOs(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_cli      BIGINT;
    DECLARE v_ts       BIGINT;
    DECLARE v_id_celda BIGINT;
    DECLARE v_hom      BIGINT;
    DECLARE v_tiene    TINYINT DEFAULT 0;
    DECLARE v_id_pre   BIGINT DEFAULT NULL;
    DECLARE v_n_pre    INT DEFAULT 0;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la ficha SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(id_cliente), MAX(id_tipo_servicio) INTO v_cli, v_ts
    FROM   orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL;
    IF v_cli IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT IF(COUNT(*) > 0, 1, 0), MAX(id_homologacion) INTO v_tiene, v_hom FROM ssoma_validacion_os WHERE id_os = p_id_os;
    SELECT MAX(id_celda) INTO v_id_celda
    FROM   ssoma_celda_matriz WHERE id_cliente = v_cli AND id_tipo_servicio = v_ts AND configurada = 1;
    IF v_tiene = 0 THEN SET v_id_celda = NULL; END IF;

    -- Flujo 14/12/2026: técnicos tentativos de Operaciones (los requisitos personales se miden sobre ellos)
    SELECT MAX(id_preasignacion) INTO v_id_pre
    FROM   os_preasignacion WHERE id_os = p_id_os AND estado = 'vigente' AND eliminado_en IS NULL;
    SELECT COUNT(*) INTO v_n_pre FROM os_preasignacion_tecnico WHERE id_preasignacion = IFNULL(v_id_pre, 0) AND eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    -- 2. Cabecera
    SELECT os.id_os, os.numero, os.tipo, os.estado AS estado_os, os.fecha_emision, os.fecha_programada_desde, os.fecha_programada_hasta,
           os.id_cliente, c.razon_social, c.ruc, os.id_sede, s.nombre AS sede, os.id_tipo_servicio, ts.String1 AS tipo_servicio,
           v_tiene AS tiene_validacion, v.estado_ssoma, IFNULL(v.sin_matriz, 1) AS sin_matriz,
           IFNULL(v.personal_ok, 0) AS personal_ok, IFNULL(v.proyecto_ok, 0) AS proyecto_ok, IFNULL(v.empresa_ok, 0) AS empresa_ok,
           IFNULL(v.n_tecnicos_habilitados, 0) AS n_tecnicos_habilitados,
           v.id_homologacion, h.fecha_vencimiento AS homologacion_vence, h.nombre_archivo AS homologacion_archivo,
           v.id_usuario_asignado, NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario_asignado,
           v.validado_en, IFNULL(v.actualizado_en, v.creado_en) AS estado_desde,
           -- Pre-asignación de Operaciones (flujo 14/12/2026)
           pa.id_preasignacion, pa.fecha_tentativa,
           TIME_FORMAT(pa.hora_inicio, '%H:%i') AS hora_inicio_tentativa, TIME_FORMAT(pa.hora_fin, '%H:%i') AS hora_fin_tentativa,
           pa.observaciones AS observaciones_preasignacion,
           NULLIF(TRIM(CONCAT(IFNULL(upa.nombre, ''), ' ', IFNULL(upa.apellido, ''))), '') AS preasignado_por
    FROM   orden_servicio os
    LEFT JOIN os_preasignacion pa ON pa.id_preasignacion = v_id_pre
    LEFT JOIN usuario upa ON upa.id_usuario = pa.creado_por
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente s ON s.id_sede = os.id_sede
    LEFT JOIN tabla_maestra ts ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = os.id_tipo_servicio
          AND ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1)
    LEFT JOIN ssoma_validacion_os v ON v.id_os = os.id_os
    LEFT JOIN ssoma_homologacion h ON h.id_homologacion = v.id_homologacion
    LEFT JOIN usuario u ON u.id_usuario = v.id_usuario_asignado
    WHERE  os.id_os = p_id_os;

    -- 3. Requisitos de la celda
    SELECT r.id_requisito, r.nombre, r.tipo, r.area_responsable, r.tiene_vigencia,
           CASE r.tipo
               WHEN 'personal' THEN IF(IF(v_id_pre IS NULL, pt.n_tecnicos > 0, pt.n_tecnicos = v_n_pre AND v_n_pre > 0), 1, 0)
               WHEN 'proyecto' THEN IF(v_hom IS NOT NULL OR (dp.id_doc_proyecto IS NOT NULL AND dp.observado_cliente = 0), 1, 0)
               ELSE IF(tw.id_doc IS NOT NULL AND (tw.fecha_vencimiento IS NULL OR tw.fecha_vencimiento >= CURDATE()), 1, 0)
           END AS cumple,
           CASE r.tipo
               WHEN 'personal' THEN IF(IF(v_id_pre IS NULL, pt.n_tecnicos > 0, pt.n_tecnicos = v_n_pre AND v_n_pre > 0),
                                       'cumple', 'sin_tecnicos')
               WHEN 'proyecto' THEN CASE WHEN v_hom IS NOT NULL THEN 'cubierto_homologacion'
                                         WHEN dp.id_doc_proyecto IS NULL THEN 'faltante'
                                         WHEN dp.observado_cliente = 1 THEN 'observado'
                                         ELSE 'cargado' END
               ELSE IF(tw.id_doc IS NULL, 'no_cargado', FN_EstadoVigenciaSsoma(tw.fecha_vencimiento))
           END AS estado,
           IF(r.tipo = 'personal', IFNULL(pt.n_tecnicos, 0), NULL) AS n_tecnicos,
           CASE r.tipo WHEN 'proyecto' THEN dp.id_doc_proyecto WHEN 'empresa' THEN tw.id_doc END AS id_doc,
           CASE r.tipo WHEN 'proyecto' THEN dp.nombre_archivo WHEN 'empresa' THEN tw.nombre_archivo END AS nombre_archivo,
           CASE r.tipo WHEN 'proyecto' THEN dp.fecha_vencimiento WHEN 'empresa' THEN tw.fecha_vencimiento END AS fecha_vencimiento,
           IF(r.tipo = 'proyecto', dp.subido_en, NULL) AS subido_en,
           IF(r.tipo = 'proyecto', dp.comentario_observacion, NULL) AS comentario_observacion,
           IF(r.tipo = 'proyecto', dp.fecha_observacion, NULL) AS fecha_observacion
    FROM   ssoma_celda_matriz_requisito cr
    JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.estado = 'activo' AND r.eliminado_en IS NULL
    LEFT JOIN (SELECT d.id_requisito, COUNT(DISTINCT d.id_tecnico) AS n_tecnicos
               FROM   ssoma_doc_tecnico d
               JOIN   usuario u ON u.id_usuario = d.id_tecnico AND u.eliminado_en IS NULL AND u.estado = 'activo'
                                AND u.area IN ('servicio_tecnico', 'metrologia')
               WHERE  (d.fecha_vencimiento IS NULL OR d.fecha_vencimiento >= CURDATE())
                 -- con pre-asignación solo cuentan los técnicos tentativos
                 AND  (v_id_pre IS NULL OR EXISTS (SELECT 1 FROM os_preasignacion_tecnico x
                                                   WHERE x.id_preasignacion = v_id_pre AND x.id_usuario = d.id_tecnico
                                                     AND x.eliminado_en IS NULL))
               GROUP BY d.id_requisito) pt ON pt.id_requisito = r.id_requisito
    LEFT JOIN ssoma_doc_proyecto_os dp ON dp.id_os = p_id_os AND dp.id_requisito = r.id_requisito AND dp.vigente = 1
    LEFT JOIN ssoma_doc_tw tw ON tw.id_requisito = r.id_requisito
    WHERE  cr.id_celda = IFNULL(v_id_celda, 0)
    ORDER BY FIELD(r.tipo, 'personal', 'proyecto', 'empresa'), r.nombre;

    -- 4. Técnicos. Con pre-asignación (14/12/2026): los técnicos tentativos, cada uno con su rol y si cumple los requisitos
    --    personales de la celda (cumple = 0 → SSOMA puede devolver la OS a Operaciones). Sin pre-asignación: los habilitados.
    IF v_id_pre IS NOT NULL THEN
        SELECT u.id_usuario AS id_tecnico, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS nombre, COALESCE(c.String1, u.cargo) AS cargo, u.area,
               pt.rol, 1 AS tentativo,
               IF(v_id_celda IS NOT NULL AND NOT EXISTS (
                      SELECT 1
                      FROM   ssoma_celda_matriz_requisito cr
                      JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'personal' AND r.estado = 'activo' AND r.eliminado_en IS NULL
                      LEFT JOIN ssoma_doc_tecnico d ON d.id_tecnico = u.id_usuario AND d.id_requisito = r.id_requisito
                      WHERE  cr.id_celda = v_id_celda
                        AND  (d.id_doc IS NULL OR d.fecha_vencimiento < CURDATE())), 1, 0) AS cumple,
               -- motivo: requisitos personales que le faltan (NULL si cumple)
               (SELECT GROUP_CONCAT(CONCAT(r.nombre, IF(d.id_doc IS NULL, ' no cargado',
                                           CONCAT(' vencido ', DATE_FORMAT(d.fecha_vencimiento, '%d/%m/%Y'))))
                                    ORDER BY r.nombre SEPARATOR '; ')
                FROM   ssoma_celda_matriz_requisito cr
                JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'personal' AND r.estado = 'activo' AND r.eliminado_en IS NULL
                LEFT JOIN ssoma_doc_tecnico d ON d.id_tecnico = u.id_usuario AND d.id_requisito = r.id_requisito
                WHERE  cr.id_celda = IFNULL(v_id_celda, 0)
                  AND  (d.id_doc IS NULL OR d.fecha_vencimiento < CURDATE())) AS motivo
        FROM   os_preasignacion_tecnico pt
        JOIN   usuario u ON u.id_usuario = pt.id_usuario
        LEFT JOIN tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
        WHERE  pt.id_preasignacion = v_id_pre AND pt.eliminado_en IS NULL
        ORDER BY (pt.rol = 'principal') DESC, nombre;
    ELSE
        SELECT u.id_usuario AS id_tecnico, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS nombre, COALESCE(c.String1, u.cargo) AS cargo, u.area,
               NULL AS rol, 0 AS tentativo, 1 AS cumple, NULL AS motivo
        FROM   usuario u
        LEFT JOIN tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
        WHERE  v_id_celda IS NOT NULL
          AND  u.eliminado_en IS NULL AND u.estado = 'activo'
          AND  u.area IN ('servicio_tecnico', 'metrologia')
          AND  (u.cargo IS NULL OR (u.cargo NOT LIKE 'jefe\_%' AND u.cargo NOT LIKE 'asistente\_%'))
          AND  NOT EXISTS (
                   SELECT 1
                   FROM   ssoma_celda_matriz_requisito cr
                   JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'personal' AND r.estado = 'activo' AND r.eliminado_en IS NULL
                   LEFT JOIN ssoma_doc_tecnico d ON d.id_tecnico = u.id_usuario AND d.id_requisito = r.id_requisito
                   WHERE  cr.id_celda = v_id_celda
                     AND  (d.id_doc IS NULL OR d.fecha_vencimiento < CURDATE()))
        ORDER BY nombre;
    END IF;

    -- 5. Historial
    SELECT e.id_evento, e.tipo, e.id_usuario, NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario,
           e.registrado_en, CAST(e.payload AS CHAR) AS payload
    FROM   ssoma_evento e
    LEFT JOIN usuario u ON u.id_usuario = e.id_usuario
    WHERE  e.id_os = p_id_os
    ORDER BY e.registrado_en DESC, e.id_evento DESC
    LIMIT 200;

    -- 6. Última excepción autorizada (0 o 1 fila)
    SELECT x.id_excepcion, x.motivo, x.sustento, CAST(x.requisitos_incumplidos AS CHAR) AS requisitos_incumplidos, x.registrado_en,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS autorizado_por
    FROM   ssoma_excepcion x
    LEFT JOIN usuario u ON u.id_usuario = x.id_usuario
    WHERE  x.id_os = p_id_os
    ORDER BY x.registrado_en DESC, x.id_excepcion DESC
    LIMIT 1;

    -- 7. Envío al cliente esperando respuesta (0 o 1 fila)
    SELECT e.id_envio, e.fecha_envio, CAST(e.destinatarios AS CHAR) AS destinatarios, CAST(e.docs_adjuntos AS CHAR) AS docs_adjuntos,
           e.estado_previo, NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS enviado_por
    FROM   ssoma_envio_cliente e
    LEFT JOIN usuario u ON u.id_usuario = e.id_usuario
    WHERE  e.id_os = p_id_os AND e.estado_respuesta = 'esperando'
    ORDER BY e.id_envio DESC
    LIMIT 1;
END$$

DELIMITER ;
