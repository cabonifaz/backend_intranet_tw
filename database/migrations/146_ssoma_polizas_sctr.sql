-- ============================================================
-- Migracion 146 - #4487 M10 SSOMA: Polizas SCTR como maestro TW (modelo charla, respuesta del cliente 04/12/2026)
--   Una poliza = proveedor + fecha de inicio + fecha de fin + documento de sustento + 1 o varios tecnicos.
--   1. ssoma_requisito.es_sctr: marca el requisito SCTR del catalogo. Ese requisito no admite subida manual en el expediente
--      del tecnico: su documento lo proyecta la poliza vigente (SP_ProyectarSctrTecnicos).
--      Se marca el requisito personal cuyo nombre contiene SCTR (el de menor id) y, si no hay ninguno, se crea.
--   2. ssoma_sctr: la poliza. El estado vigente, por vencer o vencida se calcula al leer con fecha_fin. Solo anulada se guarda.
--   3. ssoma_sctr_tecnico: tecnicos vinculados. Desvincular no borra la fila (desvinculado_en), asi queda el historico.
--   4. ssoma_sctr_historial: eventos de la poliza (alta, edicion, documento, tecnico vinculado o desvinculado, anulacion).
--   Permisos: los del modulo ssoma_expedientes (ssoma_expediente_ver y ssoma_expediente_gestionar).
--   No borra ni cambia datos existentes salvo marcar el requisito. IDEMPOTENTE.
-- ============================================================

-- 1. Flag del requisito SCTR
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()
                             AND TABLE_NAME = 'ssoma_requisito' AND COLUMN_NAME = 'es_sctr'),
               'ALTER TABLE ssoma_requisito ADD COLUMN es_sctr TINYINT(1) NOT NULL DEFAULT 0 AFTER estado',
               'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @ya_sctr := (SELECT COUNT(*) FROM ssoma_requisito WHERE es_sctr = 1 AND eliminado_en IS NULL);
SET @id_sctr := (SELECT MIN(id_requisito) FROM ssoma_requisito
                 WHERE eliminado_en IS NULL AND tipo = 'personal' AND nombre LIKE '%SCTR%');
UPDATE ssoma_requisito SET es_sctr = 1 WHERE id_requisito = @id_sctr AND @ya_sctr = 0;

INSERT INTO ssoma_requisito (nombre, tipo, area_responsable, tiene_vigencia, vigencia_meses, descripcion, estado, es_sctr, creado_por)
SELECT 'SCTR (Seguro Complementario de Trabajo de Riesgo)', 'personal', 'contabilidad', 1, 12,
       'Se gestiona desde Polizas SCTR: el tecnico cumple si esta vinculado a una poliza vigente.', 'activo', 1,
       (SELECT MIN(id_usuario) FROM usuario)
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM ssoma_requisito WHERE es_sctr = 1 AND eliminado_en IS NULL);

-- 2. Poliza
CREATE TABLE IF NOT EXISTS ssoma_sctr (
    id_sctr          BIGINT        NOT NULL AUTO_INCREMENT,
    proveedor        VARCHAR(200)  NOT NULL,
    numero_poliza    VARCHAR(60)   NULL,
    fecha_inicio     DATE          NOT NULL,
    fecha_fin        DATE          NOT NULL,
    ruta_archivo     VARCHAR(500)  NOT NULL,
    nombre_archivo   VARCHAR(255)  NOT NULL,
    tipo_contenido   VARCHAR(100)  NOT NULL,
    tamano_bytes     BIGINT        NOT NULL DEFAULT 0,
    observaciones    VARCHAR(500)  NULL,
    anulada          TINYINT(1)    NOT NULL DEFAULT 0,
    motivo_anulacion VARCHAR(500)  NULL,
    anulado_por      BIGINT        NULL,
    anulado_en       DATETIME      NULL,
    creado_por       BIGINT        NOT NULL,
    creado_en        DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    modificado_por   BIGINT        NULL,
    modificado_en    DATETIME      NULL,
    PRIMARY KEY (id_sctr),
    KEY ix_ssoma_sctr_fin (anulada, fecha_fin)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- 3. Tecnicos vinculados
CREATE TABLE IF NOT EXISTS ssoma_sctr_tecnico (
    id_vinculo       BIGINT   NOT NULL AUTO_INCREMENT,
    id_sctr          BIGINT   NOT NULL,
    id_tecnico       BIGINT   NOT NULL,
    vinculado_por    BIGINT   NOT NULL,
    vinculado_en     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    desvinculado_por BIGINT   NULL,
    desvinculado_en  DATETIME NULL,
    PRIMARY KEY (id_vinculo),
    KEY ix_ssoma_sctr_tec_poliza (id_sctr, desvinculado_en),
    KEY ix_ssoma_sctr_tec_tecnico (id_tecnico, desvinculado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- 4. Historial
CREATE TABLE IF NOT EXISTS ssoma_sctr_historial (
    id_historial  BIGINT        NOT NULL AUTO_INCREMENT,
    id_sctr       BIGINT        NOT NULL,
    evento        VARCHAR(30)   NOT NULL,
    id_tecnico    BIGINT        NULL,
    detalle       VARCHAR(1000) NULL,
    id_usuario    BIGINT        NOT NULL,
    registrado_en DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_historial),
    KEY ix_ssoma_sctr_hist (id_sctr, registrado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- Verificacion (solo lectura)
SELECT 'Migracion 146 (debe ser 5)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('ssoma_sctr', 'ssoma_sctr_tecnico', 'ssoma_sctr_historial'))
     + (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'ssoma_requisito' AND COLUMN_NAME = 'es_sctr')
     + (SELECT IF(COUNT(*) = 1, 1, 0) FROM ssoma_requisito WHERE es_sctr = 1 AND eliminado_en IS NULL) AS valor;
