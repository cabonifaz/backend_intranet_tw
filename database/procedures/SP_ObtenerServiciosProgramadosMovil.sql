-- ============================================================
-- SP_ObtenerServiciosProgramadosMovil  (App Mobile HU-03 — Agenda de servicios)
-- Lista de servicios (OS) del técnico que inició sesión, para la app de campo.
--   p_filtro   : 'todos' | 'hoy' | 'pendientes' | 'en_ejecucion'   (vacío = todos)
--   p_busqueda : texto libre sobre N° de OS, RQ, OM o cliente     (vacío = sin filtro)
-- Mismo universo que el menú (HU-02): OS vigentes desde hoy (o en curso) donde el
-- técnico es principal o integra el personal (os_personal).
-- Programación parcial (FN_OsPorVisitas = 1): UNA FILA POR VISITA (programación activa y sin cerrar donde el técnico está en programacion_tecnico),
--   con id_programacion, codigo_programacion, n_visita y total_visitas. Fecha, horario, estado (programacion.estado_campo), responsable,
--   técnicos y objetivos son los de la visita; la visita sale de la agenda cuando se cierra (programacion.cerrada_en). Sin visitas: una fila
--   por OS con id_programacion NULL, como antes.
-- Estado general de la tarjeta:
--   BLOQUEADO : OS bloqueada, expediente con bloqueo sin resolver o SSOMA bloqueado.
--   PENDIENTE : el cliente aún NO confirmó la programación, o está programado para una fecha posterior a hoy. Se ve completo (solo BLOQUEADO deshabilita el detalle).
--   LISTO     : el cliente aceptó (os.confirmacion_cliente) y llegó el día programado (hoy o antes: servicio en curso o atrasado).
--   (SSOMA se muestra aparte en la tarjeta; no cambia LISTO/PENDIENTE.)
-- "Hoy" = fecha de Lima (UTC-5), calculada desde UTC; es la misma regla de SP_ObtenerSalidaHabilitadaMovil.
-- La regla de BLOQUEADO está también en SP_ObtenerBloqueoServicioMovil (la usa el detalle): si se cambia, cambiar las dos.
-- alerta_predictiva: texto de la alerta sin resolver de mayor prioridad (máx. 120 caracteres); alertas_predictivas, la cantidad.
--   No se listan los servicios ya CERRADOS (constancia por OS firmada y cerrada), aunque la OS siga programada/en curso en el sistema.
-- pendiente_conformidad = todos los objetivos (de la fila) con informe generado y sin cerrar (falta la firma del cliente); se listan aunque haya pasado
--   la fecha o la orden figure finalizada (sin visitas: mientras tengan informes de los últimos 30 días).
-- Solo lectura. Usa CTE (sin tablas temporales).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerServiciosProgramadosMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerServiciosProgramadosMovil(
    IN p_id_usuario BIGINT,
    IN p_filtro     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_filtro   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_busqueda VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_hoy      DATE;

    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_hoy      = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    SET v_filtro   = LOWER(TRIM(IFNULL(p_filtro, '')));
    SET v_busqueda = NULLIF(TRIM(IFNULL(p_busqueda, '')), '');

    IF v_filtro NOT IN ('', 'todos', 'hoy', 'pendientes', 'en_ejecucion') THEN
        SELECT 1 AS IdTipoMensaje, 'Filtro no válido. Use todos, hoy, pendientes o en_ejecucion.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    WITH os_tecnico AS (
        SELECT os.*, FN_OsPorVisitas(os.id_os) AS por_visitas
        FROM   orden_servicio os
        WHERE  os.eliminado_en IS NULL
          AND  os.estado IN ('programada', 'en_ruta', 'en_ejecucion', 'pausada', 'reprogramada', 'bloqueada', 'finalizada')
          AND  NOT EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = os.id_os AND k.id_programacion IS NULL AND k.cerrada_en IS NOT NULL)
          -- Por visitas: cada visita decide; sin visitas: vigentes, y además las que tienen informes recientes (pueden esperar la conformidad)
          AND  (FN_OsPorVisitas(os.id_os) = 1
                OR (os.estado <> 'finalizada' AND (os.fecha_ejecucion >= v_hoy OR os.estado IN ('en_ruta', 'en_ejecucion', 'pausada')))
                OR EXISTS (SELECT 1 FROM informe_tecnico ir WHERE ir.id_os = os.id_os AND ir.eliminado_en IS NULL
                             AND ir.generado_en >= UTC_TIMESTAMP() - INTERVAL 30 DAY))
          AND  (os.id_tecnico_principal = p_id_usuario
                OR EXISTS (SELECT 1 FROM os_personal op
                           WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL)
                OR EXISTS (SELECT 1 FROM programacion_tecnico pt JOIN programacion px ON px.id_programacion = pt.id_programacion
                           WHERE px.id_os = os.id_os AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL
                             AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL))
    ),
    -- Filas de la agenda: una por OS (sin visitas) o una por visita del técnico (por visitas)
    filas AS (
        SELECT o.id_os, CAST(NULL AS SIGNED) AS id_programacion, o.fecha_ejecucion, o.hora_inicio, o.hora_fin_estimada,
               o.estado AS estado_os, o.id_tecnico_principal,
               IF(o.estado <> 'finalizada' AND (o.fecha_ejecucion >= v_hoy OR o.estado IN ('en_ruta', 'en_ejecucion', 'pausada')), 1, 0) AS vigente
        FROM   os_tecnico o
        WHERE  o.por_visitas = 0
          AND  (o.id_tecnico_principal = p_id_usuario
                OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = o.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
        UNION ALL
        SELECT o.id_os, pr.id_programacion, pr.fecha_ejecucion, pr.hora_inicio, pr.hora_fin_estimada,
               CASE WHEN o.estado = 'bloqueada' THEN 'bloqueada'
                    WHEN pr.estado_campo = 'en_ejecucion' AND o.estado = 'pausada' THEN 'pausada'
                    ELSE pr.estado_campo END,
               pr.id_tecnico_principal,
               IF(pr.estado_campo <> 'finalizada' AND (pr.fecha_ejecucion >= v_hoy OR pr.estado_campo IN ('en_ruta', 'en_ejecucion')), 1, 0)
        FROM   os_tecnico o
        JOIN   programacion pr ON pr.id_os = o.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL AND pr.cerrada_en IS NULL
        WHERE  o.por_visitas = 1
          AND  EXISTS (SELECT 1 FROM programacion_tecnico pt
                       WHERE pt.id_programacion = pr.id_programacion AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL)
    ),
    -- Objetivos de cada fila. Sin visitas: equipos de la OS confirmados en las programaciones (sin selección, todos).
    -- Por visitas: los equipos de esa programación (sin selección, todos los de la OS).
    objetivos AS (
        SELECT f.id_os, f.id_programacion, oe.id_equipo
        FROM   filas f
        JOIN   os_equipo oe ON oe.id_os = f.id_os AND oe.eliminado_en IS NULL
        WHERE  (f.id_programacion IS NULL
                AND (NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                                 JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
                                 WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                                   AND  pe.eliminado_en IS NULL)
                     OR EXISTS (SELECT 1 FROM programacion_equipo pe
                                JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
                                WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                                  AND  pe.eliminado_en IS NULL AND pe.id_equipo = oe.id_equipo)))
           OR  (f.id_programacion IS NOT NULL
                AND ((NOT EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = f.id_programacion AND pe.eliminado_en IS NULL)
                      AND NOT EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = f.id_programacion AND pm.equipos_minimos IS NOT NULL))
                     OR EXISTS (SELECT 1 FROM programacion_equipo pe
                                WHERE pe.id_programacion = f.id_programacion AND pe.eliminado_en IS NULL AND pe.id_equipo = oe.id_equipo)
                     -- #4520: visita por cantidad mínima: los equipos tomados + los que siguen pendientes por programar
                     OR (EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = f.id_programacion AND pm.equipos_minimos IS NOT NULL)
                         AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1)))
    ),
    detalle AS (
        SELECT os.id_os,
               f.id_programacion,
               pr.codigo                                                   AS codigo_programacion,
               IF(f.id_programacion IS NULL, NULL,
                  (SELECT COUNT(*) FROM programacion p2
                   WHERE  p2.id_os = os.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL
                     AND  (p2.fecha_ejecucion, p2.hora_inicio, p2.id_programacion) <= (pr.fecha_ejecucion, pr.hora_inicio, pr.id_programacion))) AS n_visita,
               IF(f.id_programacion IS NULL, NULL,
                  (SELECT COUNT(*) FROM programacion p3
                   WHERE  p3.id_os = os.id_os AND p3.estado <> 'cancelada' AND p3.eliminado_en IS NULL)) AS total_visitas,
               os.numero                                                   AS numero_os,
               rq.numero                                                   AS numero_rq,
               (SELECT om.numero FROM orden_metrologia om
                WHERE  om.id_os = os.id_os AND om.eliminado_en IS NULL
                ORDER BY om.id_om LIMIT 1)                                 AS numero_om,
               COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social)    AS cliente,
               f.fecha_ejecucion,
               TIME_FORMAT(f.hora_inicio, '%H:%i')                         AS hora_inicio,
               TIME_FORMAT(f.hora_fin_estimada, '%H:%i')                   AS hora_fin,
               f.estado_os                                                 AS estado_os,
               s.nombre                                                    AS sede,
               (SELECT t.String1 FROM tabla_maestra t
                WHERE  t.Descripcion = 'TIPO_SERVICIO' AND t.IdEmpresa = 1 AND t.Num1 = os.id_tipo_servicio
                ORDER BY t.IdMaestro DESC LIMIT 1)                         AS tipo_servicio,
               TRIM(CONCAT(IFNULL(tp.nombre, ''), ' ', IFNULL(tp.apellido, ''))) AS responsable,
               IF(f.id_programacion IS NOT NULL,
                  (SELECT COUNT(*) FROM programacion_tecnico pt WHERE pt.id_programacion = f.id_programacion AND pt.eliminado_en IS NULL),
                  (SELECT COUNT(*) FROM os_personal op
                   WHERE  op.id_os = os.id_os AND op.eliminado_en IS NULL)
                  + IF(os.id_tecnico_principal IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM os_personal op
                                       WHERE  op.id_os = os.id_os AND op.id_usuario = os.id_tecnico_principal
                                         AND  op.eliminado_en IS NULL), 1, 0)) AS n_tecnicos,
               (SELECT COUNT(*) FROM objetivos ob WHERE ob.id_os = os.id_os AND ob.id_programacion <=> f.id_programacion) AS objetivos_total,
               (SELECT COUNT(DISTINCT ob.id_equipo) FROM objetivos ob
                JOIN   informe_tecnico it
                       ON it.id_os = os.id_os AND it.id_equipo = ob.id_equipo AND it.eliminado_en IS NULL
                      AND it.estado IN ('pendiente_revision', 'en_revision', 'aprobado')
                WHERE  ob.id_os = os.id_os AND ob.id_programacion <=> f.id_programacion) AS objetivos_completados,
               os.confirmacion_cliente                                     AS cliente_confirmado,
               f.vigente                                                   AS vigente,
               -- Trabajo terminado (informe generado en TODOS los objetivos de la fila) y sin cerrar: falta la conformidad del cliente
               IF(EXISTS (SELECT 1 FROM objetivos ob WHERE ob.id_os = os.id_os AND ob.id_programacion <=> f.id_programacion)
                  AND NOT EXISTS (SELECT 1 FROM objetivos ob WHERE ob.id_os = os.id_os AND ob.id_programacion <=> f.id_programacion
                                    AND NOT EXISTS (SELECT 1 FROM informe_tecnico ig WHERE ig.id_os = os.id_os AND ig.id_equipo = ob.id_equipo
                                                      AND ig.eliminado_en IS NULL AND ig.generado_en IS NOT NULL)), 1, 0) AS pendiente_conformidad,
               -- SSOMA: el del técnico en esta OS; si no figura en os_personal, el peor del equipo
               COALESCE(
                   (SELECT op.estado_ssoma FROM os_personal op
                    WHERE  op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL LIMIT 1),
                   (SELECT CASE WHEN SUM(op.estado_ssoma = 'bloqueado') > 0 THEN 'bloqueado'
                                WHEN SUM(op.estado_ssoma = 'pendiente') > 0 THEN 'pendiente'
                                WHEN COUNT(*) > 0 THEN 'habilitado' END
                    FROM   os_personal op WHERE op.id_os = os.id_os AND op.eliminado_en IS NULL),
                   'pendiente')                                            AS estado_ssoma,
               (SELECT COUNT(*) FROM alerta_predictiva ap
                WHERE  ap.id_os = os.id_os AND ap.resuelta = 0 AND ap.eliminado_en IS NULL) AS alertas_predictivas,
               (SELECT LEFT(ap.descripcion, 120) FROM alerta_predictiva ap
                WHERE  ap.id_os = os.id_os AND ap.resuelta = 0 AND ap.eliminado_en IS NULL
                ORDER BY ap.id_prioridad DESC, ap.fecha_generacion DESC LIMIT 1) AS alerta_predictiva,
               (SELECT eb.descripcion FROM expediente_bloqueador eb
                WHERE  eb.id_expediente = os.id_expediente AND eb.resuelto = 0
                  AND  eb.clase = 'bloqueo' AND eb.eliminado_en IS NULL
                ORDER BY eb.id_bloqueador LIMIT 1)                         AS bloqueo_expediente
        FROM   filas f
        JOIN   os_tecnico os ON os.id_os = f.id_os
        LEFT JOIN programacion       pr ON pr.id_programacion = f.id_programacion
        LEFT JOIN cliente            c  ON c.id_cliente      = os.id_cliente
        LEFT JOIN sede_cliente       s  ON s.id_sede         = os.id_sede
        LEFT JOIN usuario            tp ON tp.id_usuario     = f.id_tecnico_principal
        LEFT JOIN expediente_digital ed ON ed.id_expediente  = os.id_expediente
        LEFT JOIN requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
    ),
    con_estado AS (
        SELECT d.*,
               CASE
                   WHEN d.estado_os = 'bloqueada' OR d.bloqueo_expediente IS NOT NULL OR d.estado_ssoma = 'bloqueado'
                       THEN 'BLOQUEADO'
                   WHEN IFNULL(d.cliente_confirmado, 0) = 0
                       THEN 'PENDIENTE'
                   WHEN d.fecha_ejecucion <= v_hoy
                       THEN 'LISTO'
                   ELSE 'PENDIENTE'
               END AS estado_general,
               CASE
                   WHEN d.bloqueo_expediente IS NOT NULL THEN d.bloqueo_expediente
                   WHEN d.estado_ssoma = 'bloqueado'     THEN 'SSOMA bloqueado'
                   WHEN d.estado_os = 'bloqueada'        THEN 'Servicio bloqueado'
               END AS motivo_bloqueo
        FROM   detalle d
    )
    SELECT id_os, numero_os, numero_rq, numero_om, cliente, fecha_ejecucion, hora_inicio, estado_os,
           sede, responsable, objetivos_total, objetivos_completados, cliente_confirmado, estado_ssoma,
           alertas_predictivas, estado_general, motivo_bloqueo, hora_fin, tipo_servicio, n_tecnicos, alerta_predictiva, pendiente_conformidad,
           id_programacion, codigo_programacion, n_visita, total_visitas
    FROM   con_estado
    WHERE  (vigente = 1 OR pendiente_conformidad = 1)
      AND  (v_filtro IN ('', 'todos')
            OR (v_filtro = 'hoy'          AND fecha_ejecucion = v_hoy)
            OR (v_filtro = 'pendientes'   AND estado_general = 'PENDIENTE')
            OR (v_filtro = 'en_ejecucion' AND estado_os IN ('en_ruta', 'en_ejecucion', 'pausada')))
      AND  (v_busqueda IS NULL
            OR numero_os LIKE CONCAT('%', v_busqueda, '%')
            OR numero_rq LIKE CONCAT('%', v_busqueda, '%')
            OR numero_om LIKE CONCAT('%', v_busqueda, '%')
            OR cliente   LIKE CONCAT('%', v_busqueda, '%'))
    ORDER BY (estado_os IN ('en_ruta', 'en_ejecucion', 'pausada')) DESC, fecha_ejecucion, hora_inicio, id_os, n_visita;
END$$

DELIMITER ;
