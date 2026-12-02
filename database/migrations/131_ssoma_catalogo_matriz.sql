-- ============================================================
-- Migración 131 — Módulo 10 SSOMA (refactor aprobado el 01/12/2026), fase 1: Catálogo de Requisitos (HU-46) y Matriz Cliente × Servicio (HU-47)
--   El M10 nuevo reemplaza al catálogo plano REQUISITO_SSOMA (tabla_maestra 48) + requisito_ssoma_cliente. El modelo viejo NO se toca aquí:
--   lo siguen usando la Programación (SP_EvaluarSsomaProgramacion), la app móvil (bloqueo «SSOMA bloqueado») y el tab SSOMA del expediente,
--   hasta que se migren al modelo nuevo en una fase posterior.
--   1. ssoma_requisito: catálogo (dueño Comercial). tipo personal | proyecto | empresa; área ssoma | contabilidad (proyecto y empresa → solo ssoma).
--      Borrado lógico (eliminado_en) solo si no está en uso; si está en uso solo puede inactivarse.
--   2. ssoma_requisito_historial: un registro por campo cambiado (alta, edición, estado, eliminación).
--   3. ssoma_celda_matriz + ssoma_celda_matriz_requisito + ssoma_celda_matriz_historial: matriz Cliente × Tipo de servicio (HU-47).
--      id_tipo_servicio = tabla_maestra.Num1 del catálogo TIPO_SERVICIO (igual que orden_servicio.id_tipo_servicio).
--   4. Módulo ssoma_catalogo (85 MODULO_SISTEMA, área comercial) con las acciones ssoma_catalogo_ver (nivel 1) y ssoma_catalogo_gestionar (nivel 2),
--      y su fila en permiso_area_rol: Comercial gestiona; SSOMA, Operaciones y Gerencia consultan; Gerencia/TI administradores administran.
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

-- ── 1. Catálogo de requisitos ───────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS ssoma_requisito (
    id_requisito     BIGINT        NOT NULL AUTO_INCREMENT,
    nombre           VARCHAR(200)  NOT NULL,
    tipo             ENUM('personal','proyecto','empresa') NOT NULL,
    area_responsable ENUM('ssoma','contabilidad')          NOT NULL,
    tiene_vigencia   TINYINT(1)    NOT NULL DEFAULT 0,
    vigencia_meses   INT           NULL,
    descripcion      VARCHAR(1000) NULL,
    estado           ENUM('activo','inactivo') NOT NULL DEFAULT 'activo',
    creado_por       BIGINT        NOT NULL,
    creado_en        DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    modificado_por   BIGINT        NULL,
    modificado_en    DATETIME      NULL,
    eliminado_en     DATETIME      NULL,
    PRIMARY KEY (id_requisito),
    KEY ix_ssoma_req_tipo (tipo, estado)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ── 2. Historial del catálogo ───────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS ssoma_requisito_historial (
    id_historial   BIGINT        NOT NULL AUTO_INCREMENT,
    id_requisito   BIGINT        NOT NULL,
    campo          VARCHAR(40)   NOT NULL,
    valor_anterior VARCHAR(1000) NULL,
    valor_nuevo    VARCHAR(1000) NULL,
    id_usuario     BIGINT        NOT NULL,
    registrado_en  DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_historial),
    KEY ix_ssoma_req_hist (id_requisito, registrado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ── 3. Matriz Cliente × Tipo de servicio ────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS ssoma_celda_matriz (
    id_celda         BIGINT     NOT NULL AUTO_INCREMENT,
    id_cliente       BIGINT     NOT NULL,
    id_tipo_servicio BIGINT     NOT NULL,
    configurada      TINYINT(1) NOT NULL DEFAULT 0,
    creado_por       BIGINT     NOT NULL,
    creado_en        DATETIME   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    modificado_por   BIGINT     NULL,
    modificado_en    DATETIME   NULL,
    PRIMARY KEY (id_celda),
    UNIQUE KEY ux_ssoma_celda (id_cliente, id_tipo_servicio)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_celda_matriz_requisito (
    id_celda     BIGINT NOT NULL,
    id_requisito BIGINT NOT NULL,
    PRIMARY KEY (id_celda, id_requisito),
    KEY ix_ssoma_celda_req (id_requisito)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_celda_matriz_historial (
    id_historial  BIGINT   NOT NULL AUTO_INCREMENT,
    id_celda      BIGINT   NOT NULL,
    accion        ENUM('agrego','quito','copio') NOT NULL,
    id_requisito  BIGINT   NULL,
    detalle       VARCHAR(300) NULL,
    id_usuario    BIGINT   NOT NULL,
    registrado_en DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_historial),
    KEY ix_ssoma_celda_hist (id_celda, registrado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ── 4. Módulo, acciones y permisos ──────────────────────────────────────────────────────────
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 85, 'MODULO_SISTEMA',
       (SELECT IFNULL(MAX(t.Num1), 0) FROM tabla_maestra t WHERE t.IdMaestro = 85 AND t.IdEmpresa = 1) + 1,
       'SSOMA: Catálogo de requisitos y matriz', 'ssoma_catalogo', 'comercial'
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 85 AND IdEmpresa = 1 AND String2 = 'ssoma_catalogo');

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 88, 'ACCION_SISTEMA', v.nivel, v.nombre, v.codigo, 'ssoma_catalogo'
FROM (
    SELECT 1 AS nivel, 'Ver el catálogo de requisitos SSOMA, la matriz Cliente × Servicio y sus historiales (HU-46, HU-47)' AS nombre,
           'ssoma_catalogo_ver' AS codigo UNION ALL
    SELECT 2, 'Crear, editar, inactivar y eliminar requisitos SSOMA y configurar la matriz Cliente × Servicio (HU-46, HU-47)',
           'ssoma_catalogo_gestionar'
) v
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.IdMaestro = 88 AND t.IdEmpresa = 1 AND t.String2 = v.codigo);

-- INSERT IGNORE: no pisa cambios hechos a mano en la matriz de permisos.
INSERT IGNORE INTO permiso_area_rol (area, rol, modulo, acceso, UsuMod, FchMod)
SELECT a.area, r.rol, 'ssoma_catalogo',
       CASE
           WHEN a.area IN ('gerencia', 'ti', 'comercial') AND r.rol = 'administrador' THEN 'administrar'
           WHEN a.area = 'comercial' AND r.rol = 'supervisor'                         THEN 'supervisar'
           WHEN a.area = 'comercial' AND r.rol = 'usuario'                            THEN 'editar'
           WHEN a.area IN ('ssoma', 'operaciones', 'gerencia', 'comercial')           THEN 'ver'
           ELSE 'ninguno'
       END,
       'migracion_131', NOW()
FROM (SELECT 'comercial' AS area UNION ALL SELECT 'operaciones' UNION ALL SELECT 'ssoma' UNION ALL
      SELECT 'gerencia' UNION ALL SELECT 'ti' UNION ALL SELECT 'administracion' UNION ALL
      SELECT 'metrologia' UNION ALL SELECT 'servicio_tecnico' UNION ALL SELECT 'calidad') a
CROSS JOIN (SELECT 'administrador' AS rol UNION ALL SELECT 'supervisor' UNION ALL
            SELECT 'usuario' UNION ALL SELECT 'visor') r
WHERE NOT (a.area = 'ti' AND r.rol <> 'administrador');

-- ── Verificación (solo lectura) ─────────────────────────────────────────────────────────────
SELECT 'Migración 131 (debe ser 8)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('ssoma_requisito', 'ssoma_requisito_historial', 'ssoma_celda_matriz',
                             'ssoma_celda_matriz_requisito', 'ssoma_celda_matriz_historial'))
     + (SELECT COUNT(*) FROM tabla_maestra WHERE IdMaestro = 85 AND IdEmpresa = 1 AND String2 = 'ssoma_catalogo')
     + (SELECT COUNT(*) FROM tabla_maestra WHERE IdMaestro = 88 AND IdEmpresa = 1 AND String2 IN ('ssoma_catalogo_ver', 'ssoma_catalogo_gestionar')) AS valor;
