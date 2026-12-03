-- ============================================================
-- Migración 132 — Módulo 10 SSOMA (refactor 01/12/2026), fase 3: Expediente del Técnico (HU-50) y Expediente TW (HU-66)
--   1. ssoma_doc_tecnico (+ _version): documento vigente por técnico y requisito de tipo personal. Cada subida es una versión nueva.
--   2. ssoma_doc_tw (+ _version): documento vigente de la empresa por requisito de tipo empresa.
--      El estado (vigente · por_vencer · vencido · faltante / no_cargado) NO se guarda: se calcula al leer con FN_EstadoVigenciaSsoma.
--   3. Catálogo PARAMETROS_SSOMA en tabla_maestra (String2 = código, Num2 = valor numérico, String3 = valor texto):
--      umbral_por_vencer_dias = 30 · correo_destinatario_contabilidad (vacío: lo llena SSOMA desde Maestros).
--   4. Módulo ssoma_expedientes (área ssoma) con las acciones ssoma_expediente_ver (nivel 1) y ssoma_expediente_gestionar (nivel 2).
--      SSOMA gestiona; Operaciones, Comercial y Gerencia consultan; Gerencia/TI administradores administran.
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

-- ── 1. Expediente del técnico ───────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS ssoma_doc_tecnico (
    id_doc            BIGINT       NOT NULL AUTO_INCREMENT,
    id_tecnico        BIGINT       NOT NULL,
    id_requisito      BIGINT       NOT NULL,
    version           INT          NOT NULL DEFAULT 1,
    ruta_archivo      VARCHAR(500) NOT NULL,
    nombre_archivo    VARCHAR(255) NOT NULL,
    tipo_contenido    VARCHAR(100) NOT NULL,
    tamano_bytes      BIGINT       NOT NULL DEFAULT 0,
    fecha_emision     DATE         NULL,
    fecha_vencimiento DATE         NULL,
    creado_por        BIGINT       NOT NULL,
    creado_en         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    modificado_por    BIGINT       NULL,
    modificado_en     DATETIME     NULL,
    PRIMARY KEY (id_doc),
    UNIQUE KEY ux_ssoma_doc_tecnico (id_tecnico, id_requisito),
    KEY ix_ssoma_doc_tecnico_req (id_requisito),
    KEY ix_ssoma_doc_tecnico_venc (fecha_vencimiento)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_doc_tecnico_version (
    id_version        BIGINT       NOT NULL AUTO_INCREMENT,
    id_doc            BIGINT       NOT NULL,
    version           INT          NOT NULL,
    ruta_archivo      VARCHAR(500) NOT NULL,
    nombre_archivo    VARCHAR(255) NOT NULL,
    tipo_contenido    VARCHAR(100) NOT NULL,
    tamano_bytes      BIGINT       NOT NULL DEFAULT 0,
    fecha_emision     DATE         NULL,
    fecha_vencimiento DATE         NULL,
    motivo            VARCHAR(500) NULL,
    subido_por        BIGINT       NOT NULL,
    subido_en         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_version),
    KEY ix_ssoma_doc_tecnico_ver (id_doc, version)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ── 2. Expediente TW ────────────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS ssoma_doc_tw (
    id_doc            BIGINT       NOT NULL AUTO_INCREMENT,
    id_requisito      BIGINT       NOT NULL,
    version           INT          NOT NULL DEFAULT 1,
    ruta_archivo      VARCHAR(500) NOT NULL,
    nombre_archivo    VARCHAR(255) NOT NULL,
    tipo_contenido    VARCHAR(100) NOT NULL,
    tamano_bytes      BIGINT       NOT NULL DEFAULT 0,
    fecha_emision     DATE         NULL,
    fecha_vencimiento DATE         NULL,
    creado_por        BIGINT       NOT NULL,
    creado_en         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    modificado_por    BIGINT       NULL,
    modificado_en     DATETIME     NULL,
    PRIMARY KEY (id_doc),
    UNIQUE KEY ux_ssoma_doc_tw (id_requisito),
    KEY ix_ssoma_doc_tw_venc (fecha_vencimiento)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_doc_tw_version (
    id_version        BIGINT       NOT NULL AUTO_INCREMENT,
    id_doc            BIGINT       NOT NULL,
    version           INT          NOT NULL,
    ruta_archivo      VARCHAR(500) NOT NULL,
    nombre_archivo    VARCHAR(255) NOT NULL,
    tipo_contenido    VARCHAR(100) NOT NULL,
    tamano_bytes      BIGINT       NOT NULL DEFAULT 0,
    fecha_emision     DATE         NULL,
    fecha_vencimiento DATE         NULL,
    motivo            VARCHAR(500) NULL,
    subido_por        BIGINT       NOT NULL,
    subido_en         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_version),
    KEY ix_ssoma_doc_tw_ver (id_doc, version)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ── 3. Parámetros SSOMA ─────────────────────────────────────────────────────────────────────
-- IdMaestro nuevo (el siguiente libre) solo si el catálogo aún no existe.
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2, String3)
SELECT 1, (SELECT IFNULL(MAX(t.IdMaestro), 0) + 1 FROM tabla_maestra t), 'PARAMETROS_SSOMA', 1, 30,
       'Días antes del vencimiento para marcar un documento como por vencer', 'umbral_por_vencer_dias', NULL
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1);

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2, String3)
SELECT 1, (SELECT MAX(t.IdMaestro) FROM tabla_maestra t WHERE t.Descripcion = 'PARAMETROS_SSOMA' AND t.IdEmpresa = 1),
       'PARAMETROS_SSOMA', 2, NULL, 'Correo de Contabilidad para solicitar documentos del personal', 'correo_destinatario_contabilidad', NULL
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'correo_destinatario_contabilidad');

-- ── 4. Módulo, acciones y permisos ──────────────────────────────────────────────────────────
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 85, 'MODULO_SISTEMA',
       (SELECT IFNULL(MAX(t.Num1), 0) FROM tabla_maestra t WHERE t.IdMaestro = 85 AND t.IdEmpresa = 1) + 1,
       'SSOMA: Expedientes del técnico y de TW', 'ssoma_expedientes', 'ssoma'
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 85 AND IdEmpresa = 1 AND String2 = 'ssoma_expedientes');

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 88, 'ACCION_SISTEMA', v.nivel, v.nombre, v.codigo, 'ssoma_expedientes'
FROM (
    SELECT 1 AS nivel, 'Ver los expedientes SSOMA del técnico y de TW y sus documentos (HU-50, HU-66)' AS nombre,
           'ssoma_expediente_ver' AS codigo UNION ALL
    SELECT 2, 'Subir y renovar documentos de los expedientes SSOMA del técnico y de TW (HU-50, HU-66)',
           'ssoma_expediente_gestionar'
) v
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.IdMaestro = 88 AND t.IdEmpresa = 1 AND t.String2 = v.codigo);

INSERT IGNORE INTO permiso_area_rol (area, rol, modulo, acceso, UsuMod, FchMod)
SELECT a.area, r.rol, 'ssoma_expedientes',
       CASE
           WHEN a.area IN ('gerencia', 'ti', 'ssoma') AND r.rol = 'administrador' THEN 'administrar'
           WHEN a.area = 'ssoma' AND r.rol = 'supervisor'                         THEN 'supervisar'
           WHEN a.area = 'ssoma' AND r.rol = 'usuario'                            THEN 'editar'
           WHEN a.area IN ('ssoma', 'operaciones', 'gerencia', 'comercial')       THEN 'ver'
           ELSE 'ninguno'
       END,
       'migracion_132', NOW()
FROM (SELECT 'comercial' AS area UNION ALL SELECT 'operaciones' UNION ALL SELECT 'ssoma' UNION ALL
      SELECT 'gerencia' UNION ALL SELECT 'ti' UNION ALL SELECT 'administracion' UNION ALL
      SELECT 'metrologia' UNION ALL SELECT 'servicio_tecnico' UNION ALL SELECT 'calidad') a
CROSS JOIN (SELECT 'administrador' AS rol UNION ALL SELECT 'supervisor' UNION ALL
            SELECT 'usuario' UNION ALL SELECT 'visor') r
WHERE NOT (a.area = 'ti' AND r.rol <> 'administrador');
