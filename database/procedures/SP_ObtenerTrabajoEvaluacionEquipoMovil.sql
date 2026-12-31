-- ============================================================
-- SP_ObtenerTrabajoEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · solo lectura)
-- Pantalla «Trabajo en el equipo» de una evaluación: datos del equipo, las 4 etapas (variables, fotos, ensayos, cabecera; las banderas las decide
-- SP_RecalcularEtapasEvaluacionEquipoMovil), lo guardado de cada una y el estado del Informe de Evaluación. Exige la evaluación EN EJECUCIÓN y asignada al técnico.
--   1. mensaje · 2. equipo y evaluación (+ clase, capacidad, d y e en kg) · 3. informe (0 o 1 fila) · 4. lecturas de ensayo vigentes · 5. fotos vigentes
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerTrabajoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerTrabajoEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase  VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap    DECIMAL(14,4);
    DECLARE v_d      DECIMAL(14,4);
    DECLARE v_e      DECIMAL(14,4);
    DECLARE v_informe BIGINT DEFAULT NULL;
    DECLARE v_clase2 VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_unidad2 VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_m_cap  DECIMAL(14,4);
    DECLARE v_m_d    DECIMAL(14,4);
    DECLARE v_m_e    DECIMAL(14,4);

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 0, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT i.id_informe_eval INTO v_informe
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL
    ORDER BY i.id_informe_eval DESC LIMIT 1;

    -- Datos del equipo SIN el ajuste (para mostrar el valor original cuando el técnico lo ajustó)
    CALL SP_EspecEquipoMovil(p_id_equipo, v_clase2, v_unidad2, v_m_cap, v_m_d, v_m_e);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT p_id_evaluacion AS id_evaluacion, v_numero AS numero_evaluacion, v_estado AS estado,
           ec.id_equipo, ec.codigo_tw, NULLIF(ec.codigo_cliente, '') AS codigo_cliente, v_nombre AS nombre,
           NULLIF(TRIM(ec.marca), '') AS marca, NULLIF(TRIM(ec.modelo), '') AS modelo, NULLIF(TRIM(ec.num_serie), '') AS num_serie,
           v_clase AS clase, v_cap AS capacidad_max, v_d AS d, v_e AS e,
           CASE ec.clasificacion WHEN 'balanza_plataforma_industrial' THEN 'plataforma' WHEN 'bascula_camionera' THEN 'camiones'
                WHEN 'balanza_precision_analitica' THEN 'laboratorio' WHEN 'balanza_laboratorio' THEN 'laboratorio'
                WHEN 'balanza_comercial_sobremesa' THEN 'sobremesa' ELSE 'otros' END AS tipo_sugerido,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.cap_max_original, v_m_cap)) AS orig_cap,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.d_original, v_m_d))        AS orig_d,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.e_original, v_m_e))        AS orig_e,
           i.ajuste_motivo, i.ajuste_specs_en AS ajuste_en,
           NULLIF(TRIM(CONCAT(IFNULL(ua.nombre, ''), ' ', IFNULL(ua.apellido, ''))), '') AS ajuste_por
    FROM   equipo_cliente ec
    LEFT JOIN evaluacion_equipo_informe i ON i.id_informe_eval = v_informe
    LEFT JOIN usuario ua ON ua.id_usuario = i.ajuste_specs_por
    WHERE  ec.id_equipo = p_id_equipo;

    SELECT i.id_informe_eval, i.temperatura_c, i.humedad_pct, i.procedencia, i.variables_en,
           i.forma_plato, i.tipo_equipo, i.cantidad_celdas, i.ensayos_finalizado_en, i.error_critico_motivo, i.criticos, i.error_maximo,
           i.cie, i.fecha_evaluacion, i.fuente, i.enciende, i.pesa, i.detalle_condicion, i.estado_componentes, i.celdas, i.tiempo_ejecucion_min,
           i.detalle_resultado, i.resumen_resultado, i.recomendaciones, i.cabecera_en,
           i.etapa_variables, i.etapa_fotos, i.etapa_ensayos, i.etapa_cabecera, i.etapas_conformes,
           i.ensayos_por_recalcular, i.numero, i.resultado_global, i.generado_en
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_informe_eval = v_informe;

    SELECT n.tipo, n.grupo, n.orden, n.carga, n.lectura, n.error, n.tolerancia, n.resultado, n.critico
    FROM   evaluacion_equipo_ensayo n
    WHERE  n.id_informe_eval = v_informe AND n.eliminado_en IS NULL
    ORDER BY n.tipo, n.grupo, n.orden, n.id_ensayo;

    SELECT f.id_foto, f.codigo, f.numero, f.intento, f.capturado_en, f.comentario
    FROM   evaluacion_equipo_foto f
    WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.eliminado_en IS NULL
    ORDER BY f.codigo, f.numero, f.id_foto;
END$$

DELIMITER ;
