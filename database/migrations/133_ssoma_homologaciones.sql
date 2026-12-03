-- ============================================================
-- Migración 133 — Módulo 10 SSOMA (refactor 01/12/2026), fase 4: Homologaciones (HU-67)
--   ssoma_homologacion: una por cliente × tipo de servicio, con el documento vigente. Si está vigente (no vencida),
--   la sección Proyecto de la validación de la OS se da por cumplida (lo aplicará el motor de validación, fase 5).
--   ssoma_homologacion_version: cada alta o renovación es una versión nueva (la renovación obliga a resubir el documento).
--   Estado (vigente · por_vencer · vencida) calculado al leer con FN_EstadoVigenciaSsoma.
--   Permisos: los del módulo ssoma_expedientes (ssoma_expediente_ver / ssoma_expediente_gestionar).
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

CREATE TABLE IF NOT EXISTS ssoma_homologacion (
    id_homologacion   BIGINT        NOT NULL AUTO_INCREMENT,
    id_cliente        BIGINT        NOT NULL,
    id_tipo_servicio  BIGINT        NOT NULL,
    version           INT           NOT NULL DEFAULT 1,
    ruta_archivo      VARCHAR(500)  NOT NULL,
    nombre_archivo    VARCHAR(255)  NOT NULL,
    tipo_contenido    VARCHAR(100)  NOT NULL,
    tamano_bytes      BIGINT        NOT NULL DEFAULT 0,
    fecha_emision     DATE          NOT NULL,
    fecha_vencimiento DATE          NOT NULL,
    nota              VARCHAR(1000) NULL,
    creado_por        BIGINT        NOT NULL,
    creado_en         DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    modificado_por    BIGINT        NULL,
    modificado_en     DATETIME      NULL,
    PRIMARY KEY (id_homologacion),
    UNIQUE KEY ux_ssoma_homologacion (id_cliente, id_tipo_servicio),
    KEY ix_ssoma_homologacion_venc (fecha_vencimiento)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_homologacion_version (
    id_version        BIGINT        NOT NULL AUTO_INCREMENT,
    id_homologacion   BIGINT        NOT NULL,
    version           INT           NOT NULL,
    ruta_archivo      VARCHAR(500)  NOT NULL,
    nombre_archivo    VARCHAR(255)  NOT NULL,
    tipo_contenido    VARCHAR(100)  NOT NULL,
    tamano_bytes      BIGINT        NOT NULL DEFAULT 0,
    fecha_emision     DATE          NOT NULL,
    fecha_vencimiento DATE          NOT NULL,
    nota              VARCHAR(1000) NULL,
    subido_por        BIGINT        NOT NULL,
    subido_en         DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_version),
    KEY ix_ssoma_homologacion_ver (id_homologacion, version)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
