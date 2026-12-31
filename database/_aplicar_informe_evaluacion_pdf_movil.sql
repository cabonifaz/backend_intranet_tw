-- M18 PDF del Informe de Evaluación por equipo (app móvil). Requiere _aplicar_informe_evaluacion_movil.sql (migración 172 y SP del informe) ya ejecutado. Ejecutar ANTES de desplegar el backend, en UNA ventana de DBeaver con Alt+X (Ejecutar script, sin selección). Idempotente.
SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- ============================================================
-- SP_ObtenerDatosInformeEvaluacionMovil  (App Mobile M18 — PDF del Informe de Evaluación por equipo · solo lectura)
-- Capacidad, d y e: los vigentes en la evaluación (con el ajuste del técnico si lo hay) y, si hubo ajuste, los originales y el motivo.
-- Todo lo guardado del equipo en la evaluación, para armar el PDF «INFORME DE EVALUACIÓN». Solo el responsable o el apoyo de la evaluación (en cualquier
-- estado, para poder volver a verlo). El informe del equipo debe estar GENERADO (con número IE-####-AAAA). No devuelve archivos: solo la ruta de cada foto.
--   1. mensaje · 2. encabezado (evaluación, cliente, sede, contacto, técnicos, equipo, variables, condiciones, componentes, celdas, resultado, informe)
--   3. lecturas de ensayo vigentes · 4. fotos vigentes (ruta_archivo)
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerDatosInformeEvaluacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDatosInformeEvaluacionMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
)
proc: BEGIN
    DECLARE v_resp    BIGINT DEFAULT NULL;
    DECLARE v_apoyo   BIGINT DEFAULT NULL;
    DECLARE v_existe  TINYINT DEFAULT 0;
    DECLARE v_informe BIGINT DEFAULT NULL;
    DECLARE v_numero  VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_clase   VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_unidad  VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap     DECIMAL(14,4);
    DECLARE v_d       DECIMAL(14,4);
    DECLARE v_e       DECIMAL(14,4);

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 1, e.id_tecnico_responsable, e.id_tecnico_apoyo INTO v_existe, v_resp, v_apoyo
    FROM   evaluacion e
    WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL;

    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_id_usuario <> IFNULL(v_resp, 0) AND p_id_usuario <> IFNULL(v_apoyo, 0) THEN
        SELECT 1 AS IdTipoMensaje, 'La evaluación ya no está asignada a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM evaluacion_equipo ee WHERE ee.id_evaluacion = p_id_evaluacion AND ee.id_equipo = p_id_equipo AND ee.eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'El equipo no forma parte de esta evaluación.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT i.id_informe_eval, i.numero INTO v_informe, v_numero
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL
    ORDER BY i.id_informe_eval DESC LIMIT 1;

    IF v_informe IS NULL OR v_numero IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo aún no se ha generado: finaliza el trabajo en el equipo.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_EspecEquipoMovil(p_id_equipo, v_clase, v_unidad, v_cap, v_d, v_e);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT i.numero, i.generado_en, i.resultado_global,
           ev.numero_evaluacion, rq.numero AS numero_rq, ev.recojo_equipos,
           NULLIF(TRIM(COALESCE(NULLIF(c.razon_social, ''), c.nombre_comercial)), '') AS cliente,
           NULLIF(TRIM(c.ruc), '')                                  AS ruc,
           sc.nombre                                                AS sede,
           NULLIF(TRIM(sc.direccion_exacta), '')                    AS direccion,
           NULLIF(TRIM(co.nombres), '')                             AS contacto,
           NULLIF(TRIM(co.telefono_movil), '')                      AS contacto_telefono,
           NULLIF(TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))), '') AS responsable,
           NULLIF(TRIM(CONCAT(IFNULL(ua.nombre, ''), ' ', IFNULL(ua.apellido, ''))), '') AS apoyo,
           NULLIF(TRIM(CONCAT(IFNULL(uh.nombre, ''), ' ', IFNULL(uh.apellido, ''))), '') AS tecnico_informe,
           ec.id_equipo, ec.codigo_tw, NULLIF(ec.codigo_cliente, '') AS codigo_cliente,
           LEFT(COALESCE(NULLIF(TRIM(su.descripcion), ''), tc.String1, ec.clasificacion, 'Equipo'), 150) AS nombre_equipo,
           NULLIF(TRIM(ec.marca), '') AS marca, NULLIF(TRIM(ec.modelo), '') AS modelo, NULLIF(TRIM(ec.num_serie), '') AS num_serie,
           NULLIF(TRIM(ec.ubicacion_especifica), '') AS ubicacion,
           v_clase AS clase, IFNULL(i.cap_max_ajustada, v_cap) AS capacidad_max, IFNULL(i.d_ajustada, v_d) AS d, IFNULL(i.e_ajustada, v_e) AS e,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.cap_max_original, v_cap)) AS orig_cap,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.d_original, v_d))        AS orig_d,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.e_original, v_e))        AS orig_e,
           i.ajuste_motivo,
           i.temperatura_c, i.humedad_pct, i.procedencia,
           i.cie, i.fecha_evaluacion, i.fuente, i.enciende, i.pesa, i.detalle_condicion, i.estado_componentes, i.celdas, i.tiempo_ejecucion_min,
           i.detalle_resultado, i.resumen_resultado, i.recomendaciones,
           i.forma_plato, i.error_maximo, i.criticos, i.error_critico_motivo,
           COALESCE(i.tipo_equipo, CASE ec.clasificacion WHEN 'balanza_plataforma_industrial' THEN 'plataforma' WHEN 'bascula_camionera' THEN 'camiones'
                WHEN 'balanza_precision_analitica' THEN 'laboratorio' WHEN 'balanza_laboratorio' THEN 'laboratorio'
                WHEN 'balanza_comercial_sobremesa' THEN 'sobremesa' ELSE 'otros' END) AS tipo_equipo, i.cantidad_celdas
    FROM   evaluacion_equipo_informe i
    JOIN   evaluacion ev ON ev.id_evaluacion = i.id_evaluacion
    JOIN   equipo_cliente ec ON ec.id_equipo = i.id_equipo
    LEFT JOIN requerimiento rq ON rq.id_requerimiento = ev.id_rq
    LEFT JOIN cliente c        ON c.id_cliente        = ev.id_cliente
    LEFT JOIN sede_cliente sc  ON sc.id_sede          = ev.id_sede
    LEFT JOIN contacto_cliente co ON co.id_contacto   = rq.id_contacto
    LEFT JOIN usuario ut ON ut.id_usuario = ev.id_tecnico_responsable
    LEFT JOIN usuario ua ON ua.id_usuario = ev.id_tecnico_apoyo
    LEFT JOIN usuario uh ON uh.id_usuario = IFNULL(i.id_tecnico, i.generado_por)
    LEFT JOIN suministros   su ON su.id_suministro = ec.id_suministro
    LEFT JOIN tabla_maestra tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
    WHERE  i.id_informe_eval = v_informe;

    SELECT n.tipo, n.grupo, n.orden, n.carga, n.lectura, n.error, n.tolerancia, n.resultado, n.critico
    FROM   evaluacion_equipo_ensayo n
    WHERE  n.id_informe_eval = v_informe AND n.eliminado_en IS NULL
    ORDER BY n.tipo, n.grupo, n.orden, n.id_ensayo;

    SELECT f.id_foto, f.codigo, f.numero, f.comentario, f.capturado_en, f.ruta_archivo
    FROM   evaluacion_equipo_foto f
    WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.eliminado_en IS NULL
    ORDER BY f.codigo = 'adicional', f.codigo, f.numero, f.id_foto;
END$$

DELIMITER ;

SELECT 'PDF Informe de Evaluación' AS verificacion,
       IF((SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME IN ('SP_ObtenerDatosInformeEvaluacionMovil', 'SP_EspecEquipoMovil')) = 2
          AND (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe') = 1
          AND (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'cap_max_ajustada') = 1, 'OK', 'REVISAR') AS estado;
