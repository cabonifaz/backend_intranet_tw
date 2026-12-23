-- ============================================================
-- 164 · Registro de los correos de la propuesta al cliente (#4513 reenviar propuesta)
--   propuesta_envio_cliente: cada envío (el original de HU-10b) y cada reenvío, con lo que se mandó (PARA, CC, asunto, cuerpo y plantilla).
--   Sirve para precargar el modal de reenvío con el último correo y para el timeline del seguimiento (reenvíos).
--   correo_envio (migración 53) ya registra el resultado de Brevo, pero no guarda CC ni el cuerpo. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS propuesta_envio_cliente (
    id_envio        BIGINT       NOT NULL AUTO_INCREMENT,
    id_propuesta    BIGINT       NOT NULL,
    tipo            VARCHAR(10)  NOT NULL,
    para_json       JSON         NOT NULL,
    cc_json         JSON         NULL,
    asunto          VARCHAR(300) NOT NULL,
    cuerpo_html     MEDIUMTEXT   NOT NULL,
    id_plantilla    INT          NULL,
    correo_enviado  TINYINT(1)   NOT NULL DEFAULT 0,
    correo_error    VARCHAR(500) NULL,
    enviado_por     BIGINT       NOT NULL,
    enviado_en      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_en       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por      BIGINT       NULL,
    eliminado_en    DATETIME     NULL,
    eliminado_por   BIGINT       NULL,
    PRIMARY KEY (id_envio),
    KEY ix_propuesta_envio_cliente (id_propuesta, enviado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

SELECT 'Migración 164 · tabla creada (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'propuesta_envio_cliente';
