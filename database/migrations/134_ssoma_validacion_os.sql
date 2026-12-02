-- ============================================================
-- Migración 134 — Módulo 10 SSOMA (refactor 01/12/2026), fase 5: Motor de validación automática por OS/OM
--   1. ssoma_validacion_os: estado SSOMA de cada OS/OM (orden_servicio, OS y OM) + resultado de las 3 secciones.
--      estado_ssoma: pendiente_ssoma · habilitada_ssoma · habilitada_con_excepcion · enviada_cliente · aceptada_cliente.
--      (observada_cliente no se guarda: es instantáneo y vuelve a pendiente_ssoma; queda como evento.)
--   2. ssoma_evento: línea de tiempo por OS (HU-71). Solo INSERT: nunca se edita ni se borra.
--   3. ssoma_doc_proyecto_os: documentos de proyecto por OS (los sube SSOMA en la ficha, fase 6). El motor ya los lee.
--      Al reemplazar un documento, el anterior queda vigente = 0 (histórico).
--   4. Módulo ssoma_operacion (área ssoma) con ssoma_os_ver (nivel 1) y ssoma_os_gestionar (nivel 2): bandeja, ficha, excepción,
--      envío al cliente (fases 6 y 7). SSOMA gestiona; Operaciones, Comercial y Gerencia consultan.
--   5. Carga inicial (opción A acordada el 02/12/2026): solo las OS/OM EMITIDAS aún no programadas entran como pendiente_ssoma.
--      Las programadas o en curso no se tocan. La primera evaluación la hace CALL SP_RevalidarSsoma(...) en el script de la fase.
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

CREATE TABLE IF NOT EXISTS ssoma_validacion_os (
    id_os                  BIGINT      NOT NULL,
    estado_ssoma           ENUM('pendiente_ssoma','habilitada_ssoma','habilitada_con_excepcion','enviada_cliente','aceptada_cliente')
                                       NOT NULL DEFAULT 'pendiente_ssoma',
    sin_matriz             TINYINT(1)  NOT NULL DEFAULT 1,
    personal_ok            TINYINT(1)  NOT NULL DEFAULT 0,
    proyecto_ok            TINYINT(1)  NOT NULL DEFAULT 0,
    empresa_ok             TINYINT(1)  NOT NULL DEFAULT 0,
    n_tecnicos_habilitados INT         NOT NULL DEFAULT 0,
    id_homologacion        BIGINT      NULL,
    id_usuario_asignado    BIGINT      NULL,
    validado_en            DATETIME    NULL,
    creado_en              DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    actualizado_en         DATETIME    NULL,
    PRIMARY KEY (id_os),
    KEY ix_ssoma_validacion_estado (estado_ssoma)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_evento (
    id_evento     BIGINT      NOT NULL AUTO_INCREMENT,
    id_os         BIGINT      NOT NULL,
    tipo          VARCHAR(40) NOT NULL,
    id_usuario    BIGINT      NULL,
    registrado_en DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    payload       JSON        NULL,
    PRIMARY KEY (id_evento),
    KEY ix_ssoma_evento_os (id_os, registrado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_doc_proyecto_os (
    id_doc_proyecto        BIGINT        NOT NULL AUTO_INCREMENT,
    id_os                  BIGINT        NOT NULL,
    id_requisito           BIGINT        NOT NULL,
    vigente                TINYINT(1)    NOT NULL DEFAULT 1,
    ruta_archivo           VARCHAR(500)  NOT NULL,
    nombre_archivo         VARCHAR(255)  NOT NULL,
    tipo_contenido         VARCHAR(100)  NOT NULL,
    tamano_bytes           BIGINT        NOT NULL DEFAULT 0,
    fecha_emision          DATE          NULL,
    fecha_vencimiento      DATE          NULL,
    observado_cliente      TINYINT(1)    NOT NULL DEFAULT 0,
    comentario_observacion VARCHAR(1000) NULL,
    fecha_observacion      DATE          NULL,
    subido_por             BIGINT        NOT NULL,
    subido_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_doc_proyecto),
    KEY ix_ssoma_doc_proy_os (id_os, id_requisito, vigente)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ── Módulo, acciones y permisos ─────────────────────────────────────────────────────────────
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 85, 'MODULO_SISTEMA',
       (SELECT IFNULL(MAX(t.Num1), 0) FROM tabla_maestra t WHERE t.IdMaestro = 85 AND t.IdEmpresa = 1) + 1,
       'SSOMA: Bandeja, ficha de la OS, excepciones y envío al cliente', 'ssoma_operacion', 'ssoma'
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 85 AND IdEmpresa = 1 AND String2 = 'ssoma_operacion');

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 88, 'ACCION_SISTEMA', v.nivel, v.nombre, v.codigo, 'ssoma_operacion'
FROM (
    SELECT 1 AS nivel, 'Ver la bandeja SSOMA, el estado SSOMA de las OS/OM, su ficha y su línea de tiempo (HU-48, HU-49, HU-71)' AS nombre,
           'ssoma_os_ver' AS codigo UNION ALL
    SELECT 2, 'Gestionar la validación SSOMA de las OS/OM: documentos de proyecto, asignación, excepciones y envío al cliente (HU-49, HU-68, HU-73)',
           'ssoma_os_gestionar'
) v
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.IdMaestro = 88 AND t.IdEmpresa = 1 AND t.String2 = v.codigo);

INSERT IGNORE INTO permiso_area_rol (area, rol, modulo, acceso, UsuMod, FchMod)
SELECT a.area, r.rol, 'ssoma_operacion',
       CASE
           WHEN a.area IN ('gerencia', 'ti', 'ssoma') AND r.rol = 'administrador' THEN 'administrar'
           WHEN a.area = 'ssoma' AND r.rol = 'supervisor'                         THEN 'supervisar'
           WHEN a.area = 'ssoma' AND r.rol = 'usuario'                            THEN 'editar'
           WHEN a.area IN ('ssoma', 'operaciones', 'gerencia', 'comercial')       THEN 'ver'
           ELSE 'ninguno'
       END,
       'migracion_134', NOW()
FROM (SELECT 'comercial' AS area UNION ALL SELECT 'operaciones' UNION ALL SELECT 'ssoma' UNION ALL
      SELECT 'gerencia' UNION ALL SELECT 'ti' UNION ALL SELECT 'administracion' UNION ALL
      SELECT 'metrologia' UNION ALL SELECT 'servicio_tecnico' UNION ALL SELECT 'calidad') a
CROSS JOIN (SELECT 'administrador' AS rol UNION ALL SELECT 'supervisor' UNION ALL
            SELECT 'usuario' UNION ALL SELECT 'visor') r
WHERE NOT (a.area = 'ti' AND r.rol <> 'administrador');

-- ── Carga inicial (opción A): OS/OM emitidas aún no programadas ─────────────────────────────
INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
SELECT os.id_os, 'os_recibida', NULL, JSON_OBJECT('origen', 'carga_inicial')
FROM   orden_servicio os
WHERE  os.eliminado_en IS NULL AND os.estado = 'emitida'
  AND  NOT EXISTS (SELECT 1 FROM ssoma_validacion_os v WHERE v.id_os = os.id_os);

INSERT IGNORE INTO ssoma_validacion_os (id_os, estado_ssoma)
SELECT os.id_os, 'pendiente_ssoma'
FROM   orden_servicio os
WHERE  os.eliminado_en IS NULL AND os.estado = 'emitida';
