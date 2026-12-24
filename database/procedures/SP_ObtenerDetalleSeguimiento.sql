-- HU-18 Vista Detalle del Seguimiento de una propuesta.
-- Usa SP_CalcularSeguimientoComercial (mismo cálculo que la bandeja HU-17), así el estado,
-- la próxima acción y el SLA coinciden con lo que se ve en la bandeja.
-- Solo propuestas en seguimiento (enviadas al cliente o aceptadas con OC) y del área del usuario
-- (o todas con la acción propuesta_seguimiento_todas).
-- Resultados:
--   1 mensaje
--   2 cabecera: panel superior (monto, días, SLA restante), datos de la oportunidad,
--     próxima acción con prioridad y asignado, y permisos de los botones
--   3 timeline: creación y versiones, visto bueno, envío al cliente, reenvíos del correo (#4513, tipo correo_reenviado),
--     seguimientos, reprogramaciones y OC
--     (de todas las versiones de la propuesta), del más reciente al más antiguo
--   4 próximas acciones programadas (pendiente, vencida, realizada, reprogramada o cancelada). origen = manual | automatica:
--     las llamadas automáticas semanales (observación 4515, seguimiento_accion_automatica) vienen con id_seguimiento negativo
--     (= -id_accion_auto) y su semana; las de "Programar acción" (#4515 extra, migración 167) también vienen con id negativo,
--     origen manual y semana NULL
--   La cabecera (2) trae en proxima_accion* la primera pendiente de esas acciones cuando no hay próxima acción del
--     seguimiento (lo arma SP_CalcularSeguimientoComercial)
--   5 contactos del cliente (primero el de la propuesta)
--   6 documentos: PDF de cada versión, órdenes de compra y adjuntos de los seguimientos (HU-19)
DROP PROCEDURE IF EXISTS SP_ObtenerDetalleSeguimiento;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDetalleSeguimiento(
    IN p_id_usuario   BIGINT,
    IN p_id_propuesta BIGINT
)
BEGIN
    DECLARE v_dias_sin_resp  INT DEFAULT 7;
    DECLARE v_meta           INT DEFAULT 8;
    DECLARE v_sla_horas      INT DEFAULT 48;
    DECLARE v_alerta_horas   INT DEFAULT 24;
    DECLARE v_existe         INT DEFAULT 0;
    DECLARE v_abierta        INT DEFAULT 0;
    DECLARE v_id_cliente     BIGINT;
    DECLARE v_id_contacto    BIGINT;
    DECLARE v_numero         VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero_base VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_registrar      TINYINT DEFAULT 0;
    DECLARE v_cerrar         TINYINT DEFAULT 0;
    DECLARE v_reprogramar    TINYINT DEFAULT 0;

    CALL SP_CalcularSeguimientoComercial(p_id_usuario, p_id_propuesta,
                                         v_dias_sin_resp, v_meta, v_sla_horas, v_alerta_horas);

    SELECT COUNT(*), MAX(id_cliente), MAX(id_contacto),
           IFNULL(SUM(estado_seguimiento IN ('en_seguimiento', 'sin_respuesta', 'requiere_ajuste')), 0)
      INTO v_existe, v_id_cliente, v_id_contacto, v_abierta
    FROM tmp_seg;

    IF v_existe = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_seg;
        IF NOT EXISTS (SELECT 1 FROM propuesta_comercial
                       WHERE id_propuesta = p_id_propuesta AND eliminado_en IS NULL) THEN
            SELECT 1 AS IdTipoMensaje, 'La propuesta no existe.' AS Mensaje;
        ELSE
            SELECT 1 AS IdTipoMensaje,
                   'La propuesta no está en seguimiento comercial (debe ser la versión vigente y estar enviada al cliente) o no pertenece a tu área.' AS Mensaje;
        END IF;
    ELSE
        SELECT numero INTO v_numero FROM propuesta_comercial WHERE id_propuesta = p_id_propuesta;
        SELECT numero_base INTO v_numero_base FROM propuesta_comercial WHERE numero = v_numero LIMIT 1;
        SET v_registrar = FN_PermisoAccion(p_id_usuario, 'propuesta_seguimiento_registrar');
        SET v_cerrar    = FN_PermisoAccion(p_id_usuario, 'propuesta_seguimiento_cerrar');
        SET v_reprogramar = FN_PermisoAccion(p_id_usuario, 'propuesta_seguimiento_reprogramar');

        -- 1. Header
        SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

        -- 2. Cabecera
        SELECT
            t.id_propuesta, t.numero, t.version,
            t.id_requerimiento, r.numero                      AS numero_rq,
            t.id_cliente, c.razon_social, c.ruc,
            t.id_contacto, co.nombres                         AS contacto, co.cargo AS cargo_contacto,
            co.telefono_movil                                 AS telefono_contacto, co.correo AS correo_contacto,
            t.total, t.id_moneda, m.String3                   AS moneda, m.String2 AS moneda_simbolo,
            t.fecha_envio, t.dias_transcurridos, t.dias_sin_respuesta,
            t.id_responsable, CONCAT(u.nombre, ' ', u.apellido) AS responsable,
            t.interacciones, t.fecha_ult_interaccion,
            t.resultado_ult_codigo, t.resultado_ult,
            t.proxima_accion_codigo, t.proxima_accion, t.proxima_accion_detalle,
            t.vence_accion                                    AS proxima_accion_fecha,
            IF(t.vence_accion IS NULL, NULL, DATEDIFF(DATE(t.vence_accion), CURDATE()))   AS dias_para_accion,
            IF(t.vence_accion IS NULL, NULL, TIMESTAMPDIFF(HOUR, NOW(), t.vence_accion))   AS horas_para_accion,
            IF(t.vence_accion IS NULL, NULL, TIMESTAMPDIFF(MINUTE, NOW(), t.vence_accion)) AS minutos_para_accion,
            t.id_prioridad_accion, pr.String1                 AS prioridad_accion, pr.String3 AS prioridad_accion_codigo,
            COALESCE(t.id_responsable_accion, t.id_responsable) AS id_asignado,
            (SELECT CONCAT(ua.nombre, ' ', ua.apellido) FROM usuario ua
             WHERE ua.id_usuario = COALESCE(t.id_responsable_accion, t.id_responsable)) AS asignado,
            t.reprogramaciones,
            t.estado_seguimiento, t.estado_propuesta,
            t.sla_estado,
            CASE
                WHEN t.sla_estado = 'cumplido' THEN 100
                WHEN t.sla_estado = 'cerrado'  THEN NULL
                WHEN t.vence_accion IS NULL    THEN 0
                WHEN t.vence_accion <= t.inicio_sla OR NOW() >= t.vence_accion THEN 100
                ELSE LEAST(100, GREATEST(0, ROUND(TIMESTAMPDIFF(MINUTE, t.inicio_sla, NOW()) * 100
                                                  / TIMESTAMPDIFF(MINUTE, t.inicio_sla, t.vence_accion))))
            END                                               AS sla_pct,
            v_sla_horas                                       AS sla_horas,
            t.fecha_aceptacion, t.fecha_rechazo,
            (t.fecha_primera_oc IS NOT NULL)                  AS tiene_oc,
            t.oc_por_validar,
            -- Botones (las acciones se registran en sus propias HU)
            (v_abierta > 0 AND v_registrar = 1)               AS puede_registrar_seguimiento,
            (v_abierta > 0 AND v_registrar = 1)               AS puede_ejecutar_accion,
            (v_abierta > 0 AND v_cerrar = 1)                  AS puede_registrar_aceptacion,
            (v_abierta > 0 AND v_cerrar = 1)                  AS puede_registrar_rechazo,
            (v_abierta > 0 AND v_reprogramar = 1)             AS puede_reprogramar,
            s.permite_reactivacion                            AS permite_reactivacion
        FROM tmp_seg t
        LEFT JOIN seguimiento_comercial s ON s.id_seguimiento   = t.id_ult_seg
        LEFT JOIN requerimiento r         ON r.id_requerimiento = t.id_requerimiento
        LEFT JOIN cliente c               ON c.id_cliente       = t.id_cliente
        LEFT JOIN contacto_cliente co     ON co.id_contacto     = t.id_contacto
        LEFT JOIN usuario u               ON u.id_usuario       = t.id_responsable
        LEFT JOIN tabla_maestra m         ON m.IdMaestro  = 1 AND m.IdEmpresa  = 1 AND m.Num1  = t.id_moneda
        LEFT JOIN tabla_maestra pr        ON pr.IdMaestro = 7 AND pr.IdEmpresa = 1 AND pr.Num1 = t.id_prioridad_accion;

        DROP TEMPORARY TABLE IF EXISTS tmp_seg;

        -- 3. Timeline (todas las versiones de la propuesta)
        SELECT x.* FROM (
            -- Creación de cada versión
            SELECT p.fecha_creacion AS fecha, 'propuesta_creada' AS tipo,
                   IF(p.version = 1, 'Propuesta generada', CONCAT('Nueva versión v', p.version)) AS titulo,
                   IF(p.version = 1, CONCAT('Se creó la propuesta ', p.numero, '.'),
                      IFNULL(p.descripcion_cambios, CONCAT('Se creó la versión ', p.version, ' de la propuesta.'))) AS descripcion,
                   p.version, p.id_creador AS id_usuario, CONCAT(u.nombre, ' ', u.apellido) AS usuario,
                   NULL AS canal_codigo, NULL AS canal, NULL AS resultado_codigo, NULL AS id_seguimiento,
                   NULL AS duracion_minutos, NULL AS asunto, 0 AS adjuntos
            FROM propuesta_comercial p
            LEFT JOIN usuario u ON u.id_usuario = p.id_creador
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL

            UNION ALL
            -- Solicitud de visto bueno
            SELECT vb.fecha_solicitud, 'vb_solicitado', 'Enviada a visto bueno',
                   IFNULL(vb.comentario, 'Se solicitó el visto bueno de la propuesta.'),
                   p.version, vb.creado_por, CONCAT(u.nombre, ' ', u.apellido),
                   NULL, NULL, NULL, NULL, NULL, NULL, 0
            FROM visto_bueno vb
            JOIN propuesta_comercial p ON p.id_propuesta = vb.id_propuesta
            LEFT JOIN usuario u ON u.id_usuario = vb.creado_por
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL AND vb.eliminado_en IS NULL

            UNION ALL
            -- Respuesta del visto bueno
            SELECT vb.fecha_respuesta, CONCAT('vb_', vb.estado),
                   CASE vb.estado
                       WHEN 'aprobado'  THEN 'Visto bueno aprobado'
                       WHEN 'devuelto'  THEN 'Devuelta para corrección'
                       WHEN 'rechazado' THEN 'Visto bueno rechazado'
                       WHEN 'cancelado' THEN 'Visto bueno cancelado'
                       ELSE CONCAT('Visto bueno ', vb.estado)
                   END,
                   vb.comentario_respuesta,
                   p.version, vb.resuelto_por, CONCAT(u.nombre, ' ', u.apellido),
                   NULL, NULL, NULL, NULL, NULL, NULL, 0
            FROM visto_bueno vb
            JOIN propuesta_comercial p ON p.id_propuesta = vb.id_propuesta
            LEFT JOIN usuario u ON u.id_usuario = vb.resuelto_por
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL AND vb.eliminado_en IS NULL
              AND vb.fecha_respuesta IS NOT NULL

            UNION ALL
            -- Envío al cliente
            SELECT COALESCE(p.fecha_envio_cliente, p.fecha_envio), 'enviada_cliente', 'Propuesta enviada al cliente',
                   CONCAT('Se envió la versión ', p.version, ' al cliente.'),
                   p.version, COALESCE(p.enviado_cliente_por, p.id_responsable, p.id_creador), CONCAT(u.nombre, ' ', u.apellido),
                   NULL, NULL, NULL, NULL, NULL, NULL, 0
            FROM propuesta_comercial p
            LEFT JOIN usuario u ON u.id_usuario = COALESCE(p.enviado_cliente_por, p.id_responsable, p.id_creador)
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL
              AND COALESCE(p.fecha_envio_cliente, p.fecha_envio) IS NOT NULL

            UNION ALL
            -- Interacciones de seguimiento
            SELECT s.fecha_interaccion,
                   CASE s.estado
                       WHEN 'cerrado_aceptacion' THEN 'cierre_aceptacion'
                       WHEN 'cerrado_rechazo'    THEN 'cierre_rechazo'
                       ELSE 'seguimiento'
                   END,
                   CASE s.estado
                       WHEN 'cerrado_aceptacion' THEN CONCAT('Propuesta aceptada por el cliente',
                                                             IFNULL(CONCAT(' (', tac.String1, ')'), ''))
                       WHEN 'cerrado_rechazo'    THEN 'Propuesta rechazada por el cliente'
                       ELSE IF(cn.String2 = 'CORREO' AND s.asunto IS NOT NULL,
                               CONCAT('Correo: ', s.asunto),
                               CONCAT(IFNULL(cn.String1, 'Seguimiento'),
                                      IF(rs.String1 IS NULL, '', CONCAT(' - ', rs.String1))))
                   END,
                   CASE s.estado
                       WHEN 'cerrado_aceptacion' THEN CONCAT('Confirmó: ', IFNULL(cc.nombres, '-'),
                                                             IFNULL(CONCAT('. ', s.notas), ''))
                       WHEN 'cerrado_rechazo'    THEN CONCAT('Motivo: ', IFNULL(mr.String1, '-'),
                                                             IFNULL(CONCAT('. ', s.notas), ''))
                       ELSE s.notas
                   END,
                   p.version, COALESCE(s.creado_por, s.id_responsable), CONCAT(u.nombre, ' ', u.apellido),
                   cn.String2, cn.String1, rs.String2, s.id_seguimiento,
                   s.duracion_minutos, s.asunto,
                   (SELECT COUNT(*) FROM seguimiento_adjunto a
                    WHERE a.id_seguimiento = s.id_seguimiento AND a.eliminado_en IS NULL)
            FROM seguimiento_comercial s
            JOIN propuesta_comercial p ON p.id_propuesta = s.id_propuesta
            LEFT JOIN tabla_maestra cn ON cn.IdMaestro = 26 AND cn.IdEmpresa = 1 AND cn.Num1 = s.id_canal
            LEFT JOIN tabla_maestra rs ON rs.IdMaestro = 27 AND rs.IdEmpresa = 1 AND rs.Num1 = s.id_resultado
            LEFT JOIN tabla_maestra tac ON tac.Descripcion = 'TIPO_ACEPTACION_PROPUESTA' AND tac.IdEmpresa = 1 AND tac.Num1 = s.id_tipo_aceptacion
            LEFT JOIN tabla_maestra mr  ON mr.IdMaestro = 10 AND mr.IdEmpresa = 1 AND mr.Num1 = s.id_motivo_cierre AND s.estado = 'cerrado_rechazo'
            LEFT JOIN contacto_cliente cc ON cc.id_contacto = s.id_contacto
            LEFT JOIN usuario u ON u.id_usuario = COALESCE(s.creado_por, s.id_responsable)
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL AND s.eliminado_en IS NULL

            UNION ALL
            -- Reprogramaciones de la próxima acción (HU-20)
            SELECT r.creado_en, 'accion_reprogramada',
                   CONCAT('Acción reprogramada: ', IFNULL(ta.String1, 'seguimiento')),
                   CONCAT(IFNULL(DATE_FORMAT(r.fecha_anterior, '%d/%m/%Y %H:%i'), 'sin fecha'), ' → ',
                          DATE_FORMAT(r.fecha_nueva, '%d/%m/%Y %H:%i'),
                          '. Motivo: ', IFNULL(mo.String1, ''), '. ', r.detalle),
                   p.version, r.creado_por, CONCAT(u.nombre, ' ', u.apellido),
                   NULL, NULL, NULL, NULL, NULL, NULL, 0
            FROM seguimiento_reprogramacion r
            JOIN propuesta_comercial p ON p.id_propuesta = r.id_propuesta
            LEFT JOIN tabla_maestra ta ON ta.Descripcion = 'TIPO_ACCION_SEGUIMIENTO' AND ta.IdEmpresa = 1 AND ta.Num1 = r.id_tipo_accion_nueva
            LEFT JOIN tabla_maestra mo ON mo.Descripcion = 'MOTIVO_REPROGRAMACION_SEGUIMIENTO' AND mo.IdEmpresa = 1 AND mo.Num1 = r.id_motivo
            LEFT JOIN usuario u ON u.id_usuario = r.creado_por
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL AND r.eliminado_en IS NULL

            UNION ALL
            -- Reenvíos del correo al cliente (#4513)
            SELECT e.enviado_en, 'correo_reenviado',
                   IF(e.correo_enviado = 1, 'Propuesta reenviada al cliente', 'Reenvío al cliente fallido'),
                   CONCAT('Para: ',
                          IFNULL((SELECT GROUP_CONCAT(j.correo ORDER BY j.n SEPARATOR ', ')
                                  FROM JSON_TABLE(e.para_json, '$[*]' COLUMNS (n FOR ORDINALITY, correo VARCHAR(200) PATH '$.correo')) j), '-'),
                          IF(e.correo_enviado = 1, '', CONCAT('. Error: ', IFNULL(e.correo_error, 'sin detalle')))),
                   p.version, e.enviado_por, CONCAT(u.nombre, ' ', u.apellido),
                   'CORREO', 'Correo', NULL, NULL, NULL, e.asunto, 0
            FROM propuesta_envio_cliente e
            JOIN propuesta_comercial p ON p.id_propuesta = e.id_propuesta
            LEFT JOIN usuario u ON u.id_usuario = e.enviado_por
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL AND e.eliminado_en IS NULL
              AND e.tipo = 'reenvio'

            UNION ALL
            -- Órdenes de compra
            SELECT oc.fecha_registro, 'orden_compra',
                   CONCAT('Orden de compra ', oc.numero_oc, ' registrada'),
                   CONCAT('Estado: ', REPLACE(oc.estado, '_', ' ')),
                   p.version, oc.creado_por, CONCAT(u.nombre, ' ', u.apellido),
                   NULL, NULL, NULL, NULL, NULL, NULL, 0
            FROM orden_compra oc
            JOIN propuesta_comercial p ON p.numero_base = v_numero_base AND p.eliminado_en IS NULL
                                      AND (oc.id_propuesta = p.id_propuesta
                                           OR oc.id_oc IN (SELECT op.id_oc FROM oc_propuesta op
                                                           WHERE op.id_propuesta = p.id_propuesta AND op.eliminado_en IS NULL))
            LEFT JOIN usuario u ON u.id_usuario = oc.creado_por
            WHERE oc.eliminado_en IS NULL
        ) x
        WHERE x.fecha IS NOT NULL
        ORDER BY x.fecha DESC, x.id_seguimiento DESC;

        -- 4. Próximas acciones programadas (versión vigente): las registradas por el comercial y las automáticas semanales
        SELECT acc.* FROM (
        SELECT
            s.id_seguimiento,
            s.proxima_accion_fecha                    AS fecha,
            ta.String2                                AS tipo_codigo,
            IFNULL(ta.String1, 'Seguimiento')         AS tipo,
            s.proxima_accion_detalle                  AS detalle,
            s.id_prioridad_accion,
            pr.String1                                AS prioridad,
            pr.String3                                AS prioridad_codigo,
            s.id_responsable                          AS id_asignado,
            CONCAT(u.nombre, ' ', u.apellido)         AS asignado,
            CASE
                WHEN EXISTS (SELECT 1 FROM seguimiento_reprogramacion rp
                             WHERE rp.id_propuesta = s.id_propuesta AND rp.eliminado_en IS NULL
                               AND rp.fecha_anterior = s.proxima_accion_fecha
                               AND rp.fecha_nueva <> s.proxima_accion_fecha)
                    THEN 'reprogramada'
                WHEN EXISTS (SELECT 1 FROM seguimiento_comercial s2
                             WHERE s2.id_propuesta = s.id_propuesta AND s2.eliminado_en IS NULL
                               AND (s2.fecha_interaccion > s.fecha_interaccion
                                    OR (s2.fecha_interaccion = s.fecha_interaccion AND s2.id_seguimiento > s.id_seguimiento)))
                    THEN 'realizada'
                WHEN s.estado = 'activo' AND s.proxima_accion_fecha < NOW() THEN 'vencida'
                WHEN s.estado = 'activo' THEN 'pendiente'
                ELSE 'cancelada'
            END                                       AS estado,
            s.fecha_interaccion                       AS programada_en,
            'manual'                                  AS origen,
            CAST(NULL AS SIGNED)                      AS semana
        FROM seguimiento_comercial s
        LEFT JOIN tabla_maestra ta ON ta.Descripcion = 'TIPO_ACCION_SEGUIMIENTO' AND ta.IdEmpresa = 1
                                  AND ta.Num1 = s.id_tipo_proxima_accion
        LEFT JOIN tabla_maestra pr ON pr.IdMaestro = 7 AND pr.IdEmpresa = 1 AND pr.Num1 = s.id_prioridad_accion
        LEFT JOIN usuario u        ON u.id_usuario = s.id_responsable
        WHERE s.id_propuesta = p_id_propuesta AND s.eliminado_en IS NULL
          AND s.proxima_accion_fecha IS NOT NULL
          -- Una acción que se mantuvo en seguimientos posteriores se muestra una sola vez (la última copia)
          AND NOT EXISTS (SELECT 1 FROM seguimiento_comercial s3
                          WHERE s3.id_propuesta = s.id_propuesta AND s3.eliminado_en IS NULL
                            AND s3.proxima_accion_fecha = s.proxima_accion_fecha
                            AND IFNULL(s3.id_tipo_proxima_accion, 0) = IFNULL(s.id_tipo_proxima_accion, 0)
                            AND (s3.fecha_interaccion > s.fecha_interaccion
                                 OR (s3.fecha_interaccion = s.fecha_interaccion AND s3.id_seguimiento > s.id_seguimiento)))

        UNION ALL
        -- Llamadas automáticas semanales (observación 4515) y acciones de "Programar acción" (origen manual, migración 167)
        SELECT
            -a.id_accion_auto,
            a.fecha_accion,
            ta.String2,
            IFNULL(ta.String1, IF(a.origen = 'manual', 'Seguimiento', 'Llamada de seguimiento')),
            IF(a.origen = 'manual', a.detalle,
               CONCAT('Llamada automática de la semana ', a.semana, ' (del ', DATE_FORMAT(a.inicio_semana, '%d/%m'),
                      ' al ', DATE_FORMAT(a.fecha_accion, '%d/%m'), ')')),
            a.id_prioridad,
            pr.String1,
            pr.String3,
            a.id_responsable,
            CONCAT(u.nombre, ' ', u.apellido),
            CASE
                WHEN a.estado = 'pendiente' AND EXISTS (SELECT 1 FROM seguimiento_comercial sr
                                                        WHERE sr.id_propuesta = a.id_propuesta AND sr.eliminado_en IS NULL
                                                          AND sr.fecha_interaccion BETWEEN a.inicio_semana
                                                              AND IF(a.origen = 'manual', a.fecha_accion + INTERVAL 1 DAY, a.fecha_accion))
                    THEN 'realizada'
                WHEN a.estado = 'pendiente' AND a.fecha_accion < NOW() THEN 'vencida'
                ELSE a.estado
            END,
            a.creado_en,
            IF(a.origen = 'manual', 'manual', 'automatica'),
            a.semana
        FROM seguimiento_accion_automatica a
        LEFT JOIN tabla_maestra ta ON ta.Descripcion = 'TIPO_ACCION_SEGUIMIENTO' AND ta.IdEmpresa = 1
                                  AND ta.Num1 = a.id_tipo_accion
        LEFT JOIN tabla_maestra pr ON pr.IdMaestro = 7 AND pr.IdEmpresa = 1 AND pr.Num1 = a.id_prioridad
        LEFT JOIN usuario u        ON u.id_usuario = a.id_responsable
        WHERE a.id_propuesta = p_id_propuesta AND a.eliminado_en IS NULL
        ) acc
        ORDER BY acc.fecha DESC, acc.id_seguimiento DESC;

        -- 5. Contactos del cliente
        SELECT
            co.id_contacto, co.nombres, co.cargo, co.area, co.correo,
            co.telefono_movil, co.telefono_anexo, co.estado,
            CAST(co.es_contacto_principal AS UNSIGNED)           AS es_contacto_principal,
            CAST(co.autorizado_aprobar_cotizaciones AS UNSIGNED) AS autorizado_aprobar_cotizaciones,
            (co.id_contacto = IFNULL(v_id_contacto, 0))          AS es_contacto_propuesta
        FROM contacto_cliente co
        WHERE co.id_cliente = v_id_cliente AND co.SoftDelete = 0
        ORDER BY (co.id_contacto = IFNULL(v_id_contacto, 0)) DESC,
                 co.es_contacto_principal DESC, co.nombres;

        -- 6. Documentos
        SELECT d.* FROM (
            SELECT 'propuesta_pdf' AS tipo,
                   CONCAT(p.numero, '-V', p.version, '.pdf') AS nombre,
                   COALESCE(p.fecha_envio, p.fecha_creacion) AS fecha,
                   p.version,
                   CONCAT('/api/crm/propuestas/', p.id_propuesta, '/pdf') AS url,
                   p.estado
            FROM propuesta_comercial p
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL

            UNION ALL
            SELECT 'orden_compra', CONCAT('OC ', oc.numero_oc), oc.fecha_registro,
                   p.version,
                   IF(oc.url_archivo_pdf IS NULL, NULL, CONCAT('/api/crm/ordenes-compra/', oc.id_oc, '/pdf')),
                   oc.estado
            FROM orden_compra oc
            JOIN propuesta_comercial p ON p.numero_base = v_numero_base AND p.eliminado_en IS NULL
                                      AND (oc.id_propuesta = p.id_propuesta
                                           OR oc.id_oc IN (SELECT op.id_oc FROM oc_propuesta op
                                                           WHERE op.id_propuesta = p.id_propuesta AND op.eliminado_en IS NULL))
            WHERE oc.eliminado_en IS NULL

            UNION ALL
            SELECT 'adjunto_seguimiento', a.nombre_archivo, a.creado_en,
                   p.version, CONCAT('/api/crm/seguimiento/adjuntos/', a.id_adjunto), NULL
            FROM seguimiento_adjunto a
            JOIN seguimiento_comercial s ON s.id_seguimiento = a.id_seguimiento AND s.eliminado_en IS NULL
            JOIN propuesta_comercial p   ON p.id_propuesta   = s.id_propuesta
            WHERE p.numero_base = v_numero_base AND p.eliminado_en IS NULL AND a.eliminado_en IS NULL
        ) d
        ORDER BY d.fecha DESC;
    END IF;
END$$

DELIMITER ;
