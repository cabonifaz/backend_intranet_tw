-- M18 Informe de Evaluación visible en la INTRANET (detalle de la evaluación con el informe por equipo y PDF). Requiere _aplicar_informe_evaluacion_movil.sql y _aplicar_informe_evaluacion_pdf_movil.sql ya ejecutados. Ejecutar ANTES de desplegar el backend, en UNA ventana de DBeaver con Alt+X (Ejecutar script, sin selección). Idempotente.
SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- M18 Evaluaciones (HU-104) Detalle: resumen, RQ origen, programación, equipos, historial e Informes de Evaluación por equipo (los genera la app móvil).
-- puede_editar / puede_reprogramar / puede_anular consideran el estado y el permiso evaluacion_gestionar.
-- Acceso: evaluacion_bandeja o evaluacion_gestionar. Resultados: 1 mensaje, 2 cabecera, 3 equipos, 4 historial, 5 informes por equipo (uno por equipo de la evaluación; numero NULL = aún sin generar).
DROP PROCEDURE IF EXISTS SP_ObtenerDetalleEvaluacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDetalleEvaluacion(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT
)
proc: BEGIN
    DECLARE v_gestiona TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_gestiona = IF(FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 1, 1, 0);
    IF v_gestiona = 0 AND FN_PermisoAccion(p_id_usuario, 'evaluacion_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las evaluaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM evaluacion WHERE id_evaluacion = p_id_evaluacion AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT e.id_evaluacion, e.numero_evaluacion, e.estado, e.recojo_equipos, e.fecha_evaluacion, e.observaciones_internas,
           e.id_servicio, e.creado_en, e.emitido_en,
           NULLIF(TRIM(CONCAT(IFNULL(uc.nombre, ''), ' ', IFNULL(uc.apellido, ''))), '') AS creado_por,
           NULLIF(TRIM(CONCAT(IFNULL(ue.nombre, ''), ' ', IFNULL(ue.apellido, ''))), '') AS emitido_por,
           e.id_cliente, c.razon_social AS cliente, c.ruc,
           e.id_sede, sc.nombre AS nombre_sede, sc.direccion_exacta AS direccion_sede,
           NULLIF(CONCAT_WS(', ', NULLIF(sc.distrito, ''), NULLIF(sc.provincia, '')), '') AS ciudad_sede,
           e.id_rq, r.numero AS numero_rq, r.fecha_creacion AS fecha_rq, r.descripcion AS descripcion_cliente,
           r.fecha_necesidad AS fecha_solicitada,
           COALESCE(r.id_responsable, r.id_usuario_creador) AS id_comercial,
           NULLIF(TRIM(CONCAT(IFNULL(uco.nombre, ''), ' ', IFNULL(uco.apellido, ''))), '') AS comercial,
           e.id_tecnico_responsable AS id_tecnico,
           NULLIF(TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))), '') AS tecnico,
           COALESCE(ct.String1, ut.cargo) AS cargo_tecnico,
           e.id_tecnico_apoyo,
           NULLIF(TRIM(CONCAT(IFNULL(ua.nombre, ''), ' ', IFNULL(ua.apellido, ''))), '') AS tecnico_apoyo,
           COALESCE(ca.String1, ua.cargo) AS cargo_tecnico_apoyo,
           e.id_motivo_anulacion, ma.String1 AS motivo_anulacion, e.comentario_anulacion, e.anulado_en,
           NULLIF(TRIM(CONCAT(IFNULL(uan.nombre, ''), ' ', IFNULL(uan.apellido, ''))), '') AS anulado_por,
           IF(v_gestiona = 1 AND e.estado IN ('borrador', 'programada'), 1, 0) AS puede_editar,
           IF(v_gestiona = 1 AND e.estado = 'programada', 1, 0)                AS puede_reprogramar,
           IF(v_gestiona = 1 AND e.estado IN ('borrador', 'programada'), 1, 0) AS puede_anular,
           IF(v_gestiona = 1 AND e.estado = 'borrador', 1, 0)                  AS puede_emitir
    FROM evaluacion e
    LEFT JOIN requerimiento r  ON r.id_requerimiento = e.id_rq
    LEFT JOIN cliente c        ON c.id_cliente = e.id_cliente
    LEFT JOIN sede_cliente sc  ON sc.id_sede = e.id_sede
    LEFT JOIN usuario uc       ON uc.id_usuario = e.creado_por
    LEFT JOIN usuario ue       ON ue.id_usuario = e.emitido_por
    LEFT JOIN usuario uan      ON uan.id_usuario = e.anulado_por
    LEFT JOIN usuario uco      ON uco.id_usuario = COALESCE(r.id_responsable, r.id_usuario_creador)
    LEFT JOIN usuario ut       ON ut.id_usuario = e.id_tecnico_responsable
    LEFT JOIN usuario ua       ON ua.id_usuario = e.id_tecnico_apoyo
    LEFT JOIN tabla_maestra ct ON ct.IdMaestro = 80 AND ct.IdEmpresa = 1 AND ct.String2 = ut.cargo
    LEFT JOIN tabla_maestra ca ON ca.IdMaestro = 80 AND ca.IdEmpresa = 1 AND ca.String2 = ua.cargo
    LEFT JOIN tabla_maestra ma ON ma.Descripcion = 'MOTIVO_ANULACION_EVALUACION' AND ma.IdEmpresa = 1 AND ma.Num1 = e.id_motivo_anulacion
    WHERE e.id_evaluacion = p_id_evaluacion;

    SELECT ec.id_equipo, ec.codigo_tw AS numero,
           COALESCE(tc.String1, ec.clasificacion) AS nombre,
           COALESCE(tc.String1, ec.clasificacion) AS tipo,
           ec.marca, ec.modelo, ec.num_serie AS serie, ec.codigo_cliente,
           ec.id_sede, sc.nombre AS sede, ec.estado_operativo
    FROM evaluacion_equipo ee
    JOIN equipo_cliente ec     ON ec.id_equipo = ee.id_equipo
    LEFT JOIN sede_cliente sc  ON sc.id_sede = ec.id_sede
    LEFT JOIN tabla_maestra tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
    WHERE ee.id_evaluacion = p_id_evaluacion AND ee.eliminado_en IS NULL
    ORDER BY ec.codigo_tw, ec.id_equipo;

    SELECT h.id_historial, h.tipo, h.titulo, h.descripcion, h.estado_anterior, h.estado_nuevo, h.fecha,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS usuario
    FROM evaluacion_historial h
    LEFT JOIN usuario u ON u.id_usuario = h.id_usuario
    WHERE h.id_evaluacion = p_id_evaluacion
    ORDER BY h.fecha DESC, h.id_historial DESC;

    SELECT ee.id_equipo, ec.codigo_tw, NULLIF(ec.codigo_cliente, '') AS codigo_cliente,
           COALESCE(tc.String1, ec.clasificacion) AS nombre,
           i.numero, i.generado_en, i.resultado_global, IFNULL(i.etapas_conformes, 0) AS etapas_conformes,
           NULLIF(TRIM(CONCAT(IFNULL(ug.nombre, ''), ' ', IFNULL(ug.apellido, ''))), '') AS tecnico,
           i.tipo_equipo,
           IF(i.cap_max_ajustada IS NOT NULL OR i.d_ajustada IS NOT NULL OR i.e_ajustada IS NOT NULL, 1, 0) AS especificaciones_ajustadas
    FROM evaluacion_equipo ee
    JOIN equipo_cliente ec     ON ec.id_equipo = ee.id_equipo
    LEFT JOIN tabla_maestra tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
    LEFT JOIN evaluacion_equipo_informe i
           ON i.id_informe_eval = (SELECT MAX(x.id_informe_eval) FROM evaluacion_equipo_informe x
                                   WHERE x.id_evaluacion = ee.id_evaluacion AND x.id_equipo = ee.id_equipo AND x.eliminado_en IS NULL)
    LEFT JOIN usuario ug       ON ug.id_usuario = i.generado_por
    WHERE ee.id_evaluacion = p_id_evaluacion AND ee.eliminado_en IS NULL
    ORDER BY ec.codigo_tw, ec.id_equipo;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerDatosInformeEvaluacionIntranet  (M18 — PDF del Informe de Evaluación de un equipo desde la INTRANET · solo lectura)
-- Mismo contenido que SP_ObtenerDatosInformeEvaluacionMovil, pero el acceso se valida por PERMISO (evaluacion_bandeja o evaluacion_gestionar) y no por ser el
-- técnico de la evaluación: tras validarlo, reutiliza el SP móvil con el técnico responsable (o el apoyo) de la evaluación, así la validación del móvil no se debilita.
-- El informe del equipo debe estar GENERADO (si no, regla 1 con el motivo). Resultados: los mismos 4 del SP móvil.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerDatosInformeEvaluacionIntranet;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDatosInformeEvaluacionIntranet(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
)
proc: BEGIN
    DECLARE v_tecnico BIGINT DEFAULT NULL;
    DECLARE v_existe  TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 AND FN_PermisoAccion(p_id_usuario, 'evaluacion_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las evaluaciones.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 1, COALESCE(e.id_tecnico_responsable, e.id_tecnico_apoyo) INTO v_existe, v_tecnico
    FROM   evaluacion e
    WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL;

    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_tecnico IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo aún no se ha generado.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ObtenerDatosInformeEvaluacionMovil(v_tecnico, p_id_evaluacion, p_id_equipo);
END$$

DELIMITER ;

SELECT 'Informe de Evaluación en la intranet' AS verificacion,
       IF((SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME IN ('SP_ObtenerDetalleEvaluacion', 'SP_ObtenerDatosInformeEvaluacionIntranet', 'SP_ObtenerDatosInformeEvaluacionMovil')) = 3
          AND (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe') = 1, 'OK', 'REVISAR') AS estado;
