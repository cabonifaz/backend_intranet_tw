-- ============================================================
-- 159 · Carga rodante (balanzas de camiones)
--   informe_carga_rodante: lecturas del ensayo de carga rodante (Inicio / Medio / Final): carga L y la indicación de salida I; el servidor calcula
--   error, EMP y conformidad. Tabla propia: informe_ensayo.tipo es un ENUM que leen varias pantallas de la intranet. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS informe_carga_rodante (
    id_rodante     BIGINT        NOT NULL AUTO_INCREMENT,
    id_informe     BIGINT        NOT NULL,
    orden          TINYINT       NOT NULL,
    carga          DECIMAL(14,4) NOT NULL,
    indicacion     DECIMAL(14,4) NULL,
    error          DECIMAL(14,4) NULL,
    emp            DECIMAL(14,4) NULL,
    resultado      VARCHAR(12)   NULL,
    origen         VARCHAR(10)   NOT NULL DEFAULT 'tecnico',
    fecha_creacion DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por     BIGINT        NULL,
    eliminado_en   DATETIME      NULL,
    eliminado_por  BIGINT        NULL,
    PRIMARY KEY (id_rodante)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

SELECT 'Migración 159 · tabla creada (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'informe_carga_rodante';
