-- ============================================================
-- Migración 135 — Módulo 10 SSOMA (refactor 01/12/2026), fase 7: Excepción (HU-68), Solicitud a Contabilidad (HU-69)
-- y Envío al cliente con su ciclo de respuesta (HU-73)
--   1. ssoma_excepcion: autorización de excepción por OS. INMUTABLE (sin UPDATE ni DELETE; un error se corrige con otra acción).
--   2. Catálogo MOTIVO_EXCEPCION_SSOMA en tabla_maestra (valores iniciales a confirmar con el cliente).
--   3. ssoma_solicitud_contabilidad (+ _tecnico): pedido por correo a Contabilidad de un documento personal de uno o más técnicos.
--   4. ssoma_envio_cliente: cada envío de la documentación al cliente (una ronda). estado_respuesta esperando · aceptado · observado · cancelado.
--      estado_previo: a qué estado vuelve la OS si se cancela el envío (habilitada_ssoma o habilitada_con_excepcion).
--   5. ssoma_observacion_cliente: observación del cliente sobre un envío (documentos observados + comentario).
--   Permisos: los del módulo ssoma_operacion (ssoma_os_ver / ssoma_os_gestionar).
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

CREATE TABLE IF NOT EXISTS ssoma_excepcion (
    id_excepcion           BIGINT       NOT NULL AUTO_INCREMENT,
    id_os                  BIGINT       NOT NULL,
    motivo                 VARCHAR(100) NOT NULL,
    sustento               TEXT         NOT NULL,
    requisitos_incumplidos JSON         NULL,
    tipo                   ENUM('solo_esta_os') NOT NULL DEFAULT 'solo_esta_os',
    id_usuario             BIGINT       NOT NULL,
    registrado_en          DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_excepcion),
    KEY ix_ssoma_excepcion_os (id_os, registrado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2)
SELECT 1, (SELECT IFNULL(MAX(t.IdMaestro), 0) + 1 FROM tabla_maestra t), 'MOTIVO_EXCEPCION_SSOMA', 1,
       'Coordinación especial con cliente', 'coordinacion_especial'
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'MOTIVO_EXCEPCION_SSOMA' AND IdEmpresa = 1);

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2)
SELECT 1, (SELECT MAX(t.IdMaestro) FROM tabla_maestra t WHERE t.Descripcion = 'MOTIVO_EXCEPCION_SSOMA' AND t.IdEmpresa = 1),
       'MOTIVO_EXCEPCION_SSOMA', v.n, v.nombre, v.codigo
FROM (SELECT 2 AS n, 'Documento en trámite' AS nombre, 'documento_en_tramite' AS codigo UNION ALL
      SELECT 3, 'Autorización verbal del cliente', 'autorizacion_verbal' UNION ALL
      SELECT 4, 'Urgencia operativa', 'urgencia_operativa') v
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.Descripcion = 'MOTIVO_EXCEPCION_SSOMA' AND t.IdEmpresa = 1 AND t.String2 = v.codigo);

CREATE TABLE IF NOT EXISTS ssoma_solicitud_contabilidad (
    id_solicitud     BIGINT        NOT NULL AUTO_INCREMENT,
    id_requisito     BIGINT        NOT NULL,
    id_os            BIGINT        NULL,
    nota             VARCHAR(1000) NULL,
    correo_destino   VARCHAR(150)  NOT NULL,
    n_envios         INT           NOT NULL DEFAULT 1,
    id_mensaje       VARCHAR(200)  NULL,
    id_usuario       BIGINT        NOT NULL,
    registrado_en    DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ultimo_envio_en  DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_solicitud),
    KEY ix_ssoma_sol_cont_req (id_requisito)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_solicitud_contabilidad_tecnico (
    id_solicitud BIGINT NOT NULL,
    id_tecnico   BIGINT NOT NULL,
    PRIMARY KEY (id_solicitud, id_tecnico),
    KEY ix_ssoma_sol_cont_tec (id_tecnico)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_envio_cliente (
    id_envio             BIGINT        NOT NULL AUTO_INCREMENT,
    id_os                BIGINT        NOT NULL,
    destinatarios        JSON          NOT NULL,
    docs_adjuntos        JSON          NOT NULL,
    mensaje              TEXT          NULL,
    estado_previo        ENUM('habilitada_ssoma','habilitada_con_excepcion') NOT NULL,
    estado_respuesta     ENUM('esperando','aceptado','observado','cancelado') NOT NULL DEFAULT 'esperando',
    id_mensaje_correo    VARCHAR(200)  NULL,
    id_usuario           BIGINT        NOT NULL,
    fecha_envio          DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    fecha_respuesta      DATE          NULL,
    nota_respuesta       VARCHAR(1000) NULL,
    motivo_cancelacion   VARCHAR(500)  NULL,
    id_usuario_respuesta BIGINT        NULL,
    respondido_en        DATETIME      NULL,
    PRIMARY KEY (id_envio),
    KEY ix_ssoma_envio_os (id_os, fecha_envio)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS ssoma_observacion_cliente (
    id_observacion    BIGINT        NOT NULL AUTO_INCREMENT,
    id_envio          BIGINT        NOT NULL,
    id_os             BIGINT        NOT NULL,
    docs_observados   JSON          NOT NULL,
    comentario        VARCHAR(1000) NULL,
    fecha_observacion DATE          NOT NULL,
    id_usuario        BIGINT        NOT NULL,
    registrado_en     DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_observacion),
    KEY ix_ssoma_obs_envio (id_envio)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
