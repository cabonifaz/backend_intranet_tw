-- ============================================================
-- 172 · M18 Informe de Evaluación por equipo (app móvil, pedido del dueño)
-- El técnico evalúa cada equipo de la evaluación (en oficina o planta) en 4 etapas: Variables ambientales · Registro fotográfico (sin foto del informe) ·
-- Ensayos y Calibración · Cabecera del informe. Al cerrar el equipo se genera su «Informe de Evaluación» (IE-####-AAAA). Tablas propias: NO dependen de
-- orden_servicio ni de informe_tecnico (la evaluación no tiene OS).
--   evaluacion_equipo_informe    una fila vigente por evaluación + equipo: variables, forma del plato, resultado de los ensayos, cabecera (condiciones iniciales,
--                                estado B/R/M/N/A de componentes, celdas, resultado y recomendaciones), banderas de etapa y número del informe.
--   evaluacion_equipo_ensayo     lecturas de pesaje (linealidad) y excentricidad; error, EMP y resultado los calcula el servidor.
--   evaluacion_equipo_foto       tomas del registro fotográfico (4 obligatorias + «adicional» = falla encontrada, varias).
--   evaluacion_informe_secuencia correlativo anual del informe (IE-0001-2026), sembrado 2026 a 2035.
-- Idempotente. Sin FK ni UNIQUE (la integridad la cuidan los SP).
-- ============================================================

CREATE TABLE IF NOT EXISTS evaluacion_equipo_informe (
    id_informe_eval        BIGINT        NOT NULL AUTO_INCREMENT,
    id_evaluacion          BIGINT        NOT NULL,
    id_equipo              BIGINT        NOT NULL,
    id_tecnico             BIGINT        NULL,
    temperatura_c          DECIMAL(6,2)  NULL,
    humedad_pct            DECIMAL(5,2)  NULL,
    procedencia            VARCHAR(100)  NULL,
    variables_en           DATETIME      NULL,
    forma_plato            VARCHAR(20)   NULL,
    ensayos_finalizado_en  DATETIME      NULL,
    error_critico_motivo   VARCHAR(300)  NULL,
    criticos               INT           NOT NULL DEFAULT 0,
    error_maximo           DECIMAL(14,4) NULL,
    cie                    VARCHAR(40)   NULL,
    fecha_evaluacion       DATE          NULL,
    fuente                 TINYINT(1)    NULL,
    enciende               TINYINT(1)    NULL,
    pesa                   TINYINT(1)    NULL,
    detalle_condicion      VARCHAR(1000) NULL,
    estado_componentes     LONGTEXT      NULL,
    celdas                 LONGTEXT      NULL,
    tiempo_ejecucion_min   INT           NULL,
    detalle_resultado      VARCHAR(3000) NULL,
    resumen_resultado      VARCHAR(1000) NULL,
    recomendaciones        VARCHAR(2000) NULL,
    cabecera_en            DATETIME      NULL,
    etapa_variables        TINYINT(1)    NOT NULL DEFAULT 0,
    etapa_fotos            TINYINT(1)    NOT NULL DEFAULT 0,
    etapa_ensayos          TINYINT(1)    NOT NULL DEFAULT 0,
    etapa_cabecera         TINYINT(1)    NOT NULL DEFAULT 0,
    etapas_conformes       TINYINT       NOT NULL DEFAULT 0,
    numero                 VARCHAR(20)   NULL,
    resultado_global       VARCHAR(10)   NULL,
    generado_en            DATETIME      NULL,
    generado_por           BIGINT        NULL,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por             BIGINT        NULL,
    modificado_en          DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por         BIGINT        NULL,
    eliminado_en           DATETIME      NULL,
    eliminado_por          BIGINT        NULL,
    PRIMARY KEY (id_informe_eval),
    KEY ix_eval_eq_informe_ev (id_evaluacion, id_equipo),
    KEY ix_eval_eq_informe_numero (numero)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- Tipo de equipo del formato (laboratorio | sobremesa | unicelda | plataforma | camiones | determinadora | otros) y celdas de carga (camiones): columnas añadidas después
-- de la primera versión de la tabla; idempotente.
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'tipo_equipo') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN tipo_equipo VARCHAR(20) NULL AFTER celdas', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'cantidad_celdas') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN cantidad_celdas TINYINT NULL AFTER tipo_equipo', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- Ajuste de Cap. máx, d y e por el técnico (solo vale para esta evaluación; NO toca equipo_cliente): valores ajustados y originales (al primer ajuste), motivo, quién y cuándo;
-- ensayos_por_recalcular = 1 cuando el ajuste reabrió los ensayos ya guardados (se limpia al volver a guardarlos).
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'cap_max_ajustada') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN cap_max_ajustada DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'd_ajustada') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN d_ajustada DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'e_ajustada') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN e_ajustada DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'cap_max_original') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN cap_max_original DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'd_original') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN d_original DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'e_original') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN e_original DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'ajuste_motivo') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN ajuste_motivo VARCHAR(200) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'ajuste_specs_por') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN ajuste_specs_por BIGINT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'ajuste_specs_en') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN ajuste_specs_en DATETIME NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'ensayos_por_recalcular') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN ensayos_por_recalcular TINYINT(1) NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

CREATE TABLE IF NOT EXISTS evaluacion_equipo_ensayo (
    id_ensayo              BIGINT        NOT NULL AUTO_INCREMENT,
    id_informe_eval        BIGINT        NOT NULL,
    tipo                   VARCHAR(15)   NOT NULL,
    grupo                  INT           NULL,
    orden                  INT           NOT NULL,
    carga                  DECIMAL(14,4) NULL,
    lectura                DECIMAL(14,4) NULL,
    error                  DECIMAL(14,4) NULL,
    tolerancia             DECIMAL(14,4) NULL,
    resultado              VARCHAR(12)   NULL,
    critico                TINYINT(1)    NOT NULL DEFAULT 0,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por             BIGINT        NULL,
    eliminado_en           DATETIME      NULL,
    eliminado_por          BIGINT        NULL,
    PRIMARY KEY (id_ensayo),
    KEY ix_eval_eq_ensayo_inf (id_informe_eval)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS evaluacion_equipo_foto (
    id_foto                BIGINT        NOT NULL AUTO_INCREMENT,
    id_evaluacion          BIGINT        NOT NULL,
    id_equipo              BIGINT        NOT NULL,
    codigo                 VARCHAR(20)   NOT NULL,
    numero                 INT           NOT NULL DEFAULT 1,
    intento                INT           NOT NULL DEFAULT 1,
    ruta_archivo           VARCHAR(500)  NOT NULL,
    latitud                DECIMAL(10,7) NULL,
    longitud               DECIMAL(10,7) NULL,
    precision_m            DECIMAL(8,1)  NULL,
    capturado_en           DATETIME      NULL,
    comentario             VARCHAR(200)  NULL,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por             BIGINT        NULL,
    eliminado_en           DATETIME      NULL,
    eliminado_por          BIGINT        NULL,
    PRIMARY KEY (id_foto),
    KEY ix_eval_eq_foto_ev (id_evaluacion, id_equipo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS evaluacion_informe_secuencia (
    id_secuencia           INT           NOT NULL AUTO_INCREMENT,
    anio                   INT           NOT NULL,
    ultimo                 INT           NOT NULL DEFAULT 0,
    PRIMARY KEY (id_secuencia)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

INSERT INTO evaluacion_informe_secuencia (anio, ultimo)
SELECT y.anio, 0
FROM (SELECT 2026 AS anio UNION ALL SELECT 2027 UNION ALL SELECT 2028 UNION ALL SELECT 2029 UNION ALL SELECT 2030 UNION ALL
      SELECT 2031 UNION ALL SELECT 2032 UNION ALL SELECT 2033 UNION ALL SELECT 2034 UNION ALL SELECT 2035) y
WHERE NOT EXISTS (SELECT 1 FROM evaluacion_informe_secuencia s WHERE s.anio = y.anio);

SELECT 'Migración 172 Informe de Evaluación por equipo' AS verificacion,
       IF((SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()
           AND TABLE_NAME IN ('evaluacion_equipo_informe', 'evaluacion_equipo_ensayo', 'evaluacion_equipo_foto', 'evaluacion_informe_secuencia')) = 4
          AND (SELECT COUNT(*) FROM evaluacion_informe_secuencia) >= 10, 'OK', 'REVISAR') AS estado;
