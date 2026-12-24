-- ============================================================
-- 168 · Recordatorio al cliente de documentos SSOMA por vencer (#4512 fase C, pedido 24/12/2026)
--   ssoma_recordatorio_cliente: un registro por documento del último envío al cliente de cada OS que vence pronto (documento + fecha de vencimiento).
--   Lo crea SP_PrepararRecordatoriosVencimientoSsoma (worker diario) y lo cierra SP_RegistrarRecordatorioVencimientoSsoma con el resultado del correo.
--   Si el documento se renueva (otra fecha de vencimiento), vuelve a avisarse cuando se acerque la nueva fecha.
--   PARAMETROS_SSOMA.dias_recordatorio_cliente (Num2, por defecto 7): días antes del vencimiento en que se avisa al cliente.
--   No cambia datos existentes. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS ssoma_recordatorio_cliente (
    id_recordatorio    BIGINT        NOT NULL AUTO_INCREMENT,
    id_os              BIGINT        NOT NULL,
    id_envio           BIGINT        NOT NULL,
    tipo_doc           VARCHAR(10)   NOT NULL,
    id_doc             BIGINT        NOT NULL,
    requisito          VARCHAR(200)  NULL,
    tecnico            VARCHAR(200)  NULL,
    fecha_vencimiento  DATE          NOT NULL,
    estado             ENUM('pendiente','enviado','fallido','omitido') NOT NULL DEFAULT 'pendiente',
    intentos           INT           NOT NULL DEFAULT 0,
    id_mensaje_correo  VARCHAR(200)  NULL,
    error              VARCHAR(500)  NULL,
    enviado_en         DATETIME      NULL,
    creado_en          DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    modificado_en      DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (id_recordatorio),
    UNIQUE KEY ux_ssoma_record_cli (id_os, tipo_doc, id_doc, fecha_vencimiento),
    KEY ix_ssoma_record_cli_estado (estado, id_envio)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2, String3)
SELECT 1, (SELECT MAX(t.IdMaestro) FROM tabla_maestra t WHERE t.Descripcion = 'PARAMETROS_SSOMA' AND t.IdEmpresa = 1),
       'PARAMETROS_SSOMA',
       (SELECT IFNULL(MAX(t.Num1), 0) + 1 FROM tabla_maestra t WHERE t.Descripcion = 'PARAMETROS_SSOMA' AND t.IdEmpresa = 1),
       7, 'Días antes del vencimiento de un documento SSOMA en que se avisa al cliente por correo', 'dias_recordatorio_cliente', NULL
FROM DUAL
WHERE EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1)
  AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'dias_recordatorio_cliente');

SELECT 'Migración 168 · tabla ssoma_recordatorio_cliente (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ssoma_recordatorio_cliente'
UNION ALL
SELECT 'Migración 168 · parámetro dias_recordatorio_cliente (debe ser 1)', COUNT(*)
FROM   tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'dias_recordatorio_cliente';
