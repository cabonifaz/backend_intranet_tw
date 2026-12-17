-- ============================================================
-- 152 · M17 Emisión de Certificados (HU-98 a HU-101, Sprint 6) · Jefe de Metrología en la intranet
-- El técnico de Metrología calibra en la app y guarda el N° de certificado (CC-####-AAAA) en informe_tecnico. En la intranet
-- el Jefe sube el Excel del certificado por equipo: el nombre del archivo debe ser ese N° (opción A, validada con el cliente).
-- Subido, el equipo queda Finalizado y luego se envía al cliente (uno o todos). Sin reemplazo, sin anular.
--   certificado_om_equipo: un certificado por equipo de la OM (único lógico por id_os_equipo, lo valida el SP).
--   El archivo vive en el almacenamiento (IAlmacenArchivos): ruta_archivo, como los demás módulos recientes. Horas en UTC.
-- Permisos: módulo emision_certificados · emision_certificados (ver, nivel 1) · emision_certificados_gestionar (subir y
--   enviar, nivel 2). Jefe de Metrología = área metrologia con rol supervisor o administrador.
-- Idempotente.
-- ============================================================

CREATE TABLE IF NOT EXISTS certificado_om_equipo (
    id_certificado_om      BIGINT        NOT NULL AUTO_INCREMENT,
    id_os                  BIGINT        NOT NULL,
    id_os_equipo           BIGINT        NOT NULL,
    id_equipo              BIGINT        NOT NULL,
    id_informe             BIGINT        NULL,
    id_tipo_certificado    INT           NULL,
    numero_certificado     VARCHAR(20)   NOT NULL,
    ruta_archivo           VARCHAR(500)  NOT NULL,
    nombre_archivo         VARCHAR(255)  NOT NULL,
    tipo_contenido         VARCHAR(100)  NOT NULL,
    tamano_bytes           BIGINT        NOT NULL DEFAULT 0,
    estado                 ENUM('subido') NOT NULL DEFAULT 'subido',
    subido_por             BIGINT        NOT NULL,
    subido_en              DATETIME      NOT NULL,
    enviado_al_cliente_en  DATETIME      NULL,
    enviado_al_cliente_por BIGINT        NULL,
    enviado_a              VARCHAR(1000) NULL,
    id_mensaje_correo      VARCHAR(200)  NULL,
    creado_por             BIGINT        NOT NULL,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    modificado_por         BIGINT        NULL,
    modificado_en          DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
    eliminado_en           DATETIME      NULL,
    PRIMARY KEY (id_certificado_om),
    KEY ix_cert_om_os (id_os),
    KEY ix_cert_om_equipo (id_os_equipo),
    KEY ix_cert_om_numero (numero_certificado)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 85, 'MODULO_SISTEMA',
       (SELECT IFNULL(MAX(t.Num1), 0) FROM tabla_maestra t WHERE t.IdMaestro = 85 AND t.IdEmpresa = 1) + 1,
       'Emisión de Certificados: bandeja de OM, proceso de calibración, subida y envío de certificados', 'emision_certificados', 'metrologia'
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 85 AND IdEmpresa = 1 AND String2 = 'emision_certificados');

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 88, 'ACCION_SISTEMA', v.nivel, v.nombre, v.codigo, 'emision_certificados'
FROM (
    SELECT 1 AS nivel, 'Ver la bandeja de emisión de certificados, el detalle de la OM, el proceso de calibración y los certificados (HU-98 a HU-101)' AS nombre,
           'emision_certificados' AS codigo UNION ALL
    SELECT 2, 'Subir el certificado (Excel) de cada equipo y enviarlo al cliente (HU-101)', 'emision_certificados_gestionar'
) v
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.IdMaestro = 88 AND t.IdEmpresa = 1 AND t.String2 = v.codigo);

INSERT IGNORE INTO permiso_area_rol (area, rol, modulo, acceso, UsuMod, FchMod)
SELECT a.area, r.rol, 'emision_certificados',
       CASE
           WHEN a.area IN ('gerencia', 'ti', 'metrologia') AND r.rol = 'administrador' THEN 'administrar'
           WHEN a.area = 'metrologia' AND r.rol = 'supervisor'                         THEN 'supervisar'
           WHEN a.area IN ('metrologia', 'gerencia', 'calidad')                        THEN 'ver'
           ELSE 'ninguno'
       END,
       'migracion_152', NOW()
FROM (SELECT 'comercial' AS area UNION ALL SELECT 'operaciones' UNION ALL SELECT 'ssoma' UNION ALL
      SELECT 'gerencia' UNION ALL SELECT 'ti' UNION ALL SELECT 'administracion' UNION ALL
      SELECT 'metrologia' UNION ALL SELECT 'servicio_tecnico' UNION ALL SELECT 'calidad') a
CROSS JOIN (SELECT 'administrador' AS rol UNION ALL SELECT 'supervisor' UNION ALL
            SELECT 'usuario' UNION ALL SELECT 'visor') r
WHERE NOT (a.area = 'ti' AND r.rol <> 'administrador');

SELECT 'Migración 152 M17 Emisión de Certificados' AS verificacion,
       IF(EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'certificado_om_equipo')
          AND (SELECT COUNT(*) FROM tabla_maestra WHERE IdMaestro = 88 AND IdEmpresa = 1
               AND String2 IN ('emision_certificados', 'emision_certificados_gestionar')) = 2
          AND EXISTS (SELECT 1 FROM permiso_area_rol WHERE modulo = 'emision_certificados'), 'OK', 'REVISAR') AS estado;
