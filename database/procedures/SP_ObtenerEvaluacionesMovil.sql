-- ============================================================
-- SP_ObtenerEvaluacionesMovil  (App Mobile M18 — Evaluaciones de Servicio Técnico · solo lectura)
-- Las evaluaciones del técnico que inició sesión: programadas o en ejecución, donde es el responsable o el apoyo (la intranet ya las programa con
-- fecha y técnico: NO pasan por Programación ni crean OS). Mientras estén en borrador, finalizadas o anuladas no se listan; si la intranet
-- reprograma a otro técnico, la evaluación deja de salir en esta lista sola.
--   1. mensaje · 2. evaluaciones · 3. equipos de esas evaluaciones (nombre del equipo = igual que los objetivos de la OS)
--      con sus etapas conformes (0 a 4) y el Informe de Evaluación generado (informe_generado, numero_informe) — M18 Informe de Evaluación por equipo.
-- iniciada_en = la hora en que el técnico la inició (la de la acción, aunque se haya registrado sin señal); NULL si aún no se inicia.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerEvaluacionesMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerEvaluacionesMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    IF IFNULL(p_id_usuario, 0) <= 0 OR NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT e.id_evaluacion,
           e.numero_evaluacion,
           rq.numero                                                   AS numero_rq,
           COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social)    AS cliente,
           sc.nombre                                                   AS sede,
           NULLIF(TRIM(sc.direccion_exacta), '')                       AS direccion,
           e.recojo_equipos,
           e.fecha_evaluacion,
           e.estado,
           IF(e.id_tecnico_responsable = p_id_usuario, 'responsable', 'apoyo') AS rol,
           NULLIF(TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))), '') AS responsable,
           NULLIF(TRIM(CONCAT(IFNULL(ua.nombre, ''), ' ', IFNULL(ua.apellido, ''))), '') AS apoyo,
           NULLIF(TRIM(e.observaciones_internas), '')                  AS observaciones,
           IF(e.estado = 'en_ejecucion',
              (SELECT MAX(h.fecha) FROM evaluacion_historial h WHERE h.id_evaluacion = e.id_evaluacion AND h.tipo = 'inicio'), NULL) AS iniciada_en
    FROM   evaluacion e
    LEFT JOIN requerimiento rq ON rq.id_requerimiento = e.id_rq
    LEFT JOIN cliente       c  ON c.id_cliente        = e.id_cliente
    LEFT JOIN sede_cliente  sc ON sc.id_sede          = e.id_sede
    LEFT JOIN usuario       ut ON ut.id_usuario       = e.id_tecnico_responsable
    LEFT JOIN usuario       ua ON ua.id_usuario       = e.id_tecnico_apoyo
    WHERE  e.eliminado_en IS NULL
      AND  e.estado IN ('programada', 'en_ejecucion')
      AND  (e.id_tecnico_responsable = p_id_usuario OR e.id_tecnico_apoyo = p_id_usuario)
    ORDER BY (e.estado = 'en_ejecucion') DESC, e.fecha_evaluacion, e.id_evaluacion;

    SELECT ee.id_evaluacion,
           ee.id_equipo,
           ec.codigo_tw,
           NULLIF(ec.codigo_cliente, '')                               AS codigo_cliente,
           LEFT(COALESCE(NULLIF(TRIM(su.descripcion), ''), tc.String1, ec.clasificacion, 'Equipo'), 150) AS nombre,
           NULLIF(TRIM(ec.marca), '')                                  AS marca,
           NULLIF(TRIM(ec.modelo), '')                                 AS modelo,
           NULLIF(TRIM(ec.num_serie), '')                              AS num_serie,
           IFNULL(inf.etapas_conformes, 0)                             AS etapas_conformes,
           IF(inf.numero IS NULL, 0, 1)                                AS informe_generado,
           inf.numero                                                  AS numero_informe
    FROM   evaluacion e
    JOIN   evaluacion_equipo ee ON ee.id_evaluacion = e.id_evaluacion AND ee.eliminado_en IS NULL
    JOIN   equipo_cliente    ec ON ec.id_equipo     = ee.id_equipo
    LEFT JOIN suministros    su ON su.id_suministro = ec.id_suministro
    LEFT JOIN tabla_maestra  tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
    LEFT JOIN evaluacion_equipo_informe inf ON inf.id_informe_eval = (SELECT MAX(x.id_informe_eval) FROM evaluacion_equipo_informe x
                                                                         WHERE x.id_evaluacion = ee.id_evaluacion AND x.id_equipo = ee.id_equipo AND x.eliminado_en IS NULL)
    WHERE  e.eliminado_en IS NULL
      AND  e.estado IN ('programada', 'en_ejecucion')
      AND  (e.id_tecnico_responsable = p_id_usuario OR e.id_tecnico_apoyo = p_id_usuario)
    ORDER BY ee.id_evaluacion, ee.id_evaluacion_equipo;
END$$

DELIMITER ;
