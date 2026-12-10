-- ============================================================
-- Migración 144 — Enlace (URL y QR) para que el cliente firme la conformidad del servicio.
--   Un enlace deja de servir cuando el cliente firma (por el medio que sea), cuando vence (30 días) o si la orden se anula. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS os_firma_enlace (
    id_enlace    BIGINT      NOT NULL AUTO_INCREMENT,
    id_os        BIGINT      NOT NULL,
    token        CHAR(43)    CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    creado_por   BIGINT      NOT NULL,
    creado_en    DATETIME    NOT NULL,
    vence_en     DATETIME    NOT NULL,
    usado_en     DATETIME    NULL,
    usado_ip     VARCHAR(45) NULL,
    PRIMARY KEY (id_enlace),
    UNIQUE KEY ux_enlace_token (token),
    KEY ix_enlace_os (id_os)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
