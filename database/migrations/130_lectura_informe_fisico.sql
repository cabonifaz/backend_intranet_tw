-- ============================================================
-- Migración 130 — App móvil: lectura con IA de la foto del informe a mano (formato de campo)
--   lectura_informe_fisico_movil guarda lo que la IA leyó de las hojas del informe a mano de un equipo: Variables ambientales (temperatura y humedad inicial/final,
--   procedencia) y Ensayos y calibración (patrón, forma del plato, pesaje y excentricidad), en JSON ya saneado por la API. NO llena nada por sí sola: la app propone esos
--   valores en Variables y Ensayos y el técnico los revisa y guarda con los endpoints de siempre (que vuelven a validar y calculan error, EMP y conformidad).
--   id_evidencia = la hoja 1 vigente que se leyó: si el técnico vuelve a tomar la foto, la lectura deja de estar vigente.
--   No cambia datos existentes. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS lectura_informe_fisico_movil (
    id_lectura   BIGINT       NOT NULL AUTO_INCREMENT,
    id_os        BIGINT       NOT NULL,
    id_equipo    BIGINT       NOT NULL,
    id_os_equipo BIGINT       NOT NULL,
    id_evidencia BIGINT       NOT NULL,
    hojas        INT          NOT NULL DEFAULT 1,
    datos        JSON         NOT NULL,
    motor        VARCHAR(80)  NULL,
    creado_en    DATETIME     NOT NULL,  -- UTC
    creado_por   BIGINT       NOT NULL,
    eliminado_en DATETIME     NULL,
    PRIMARY KEY (id_lectura),
    KEY ix_lifm_equipo (id_os, id_os_equipo, id_lectura),
    KEY ix_lifm_usuario (creado_por, creado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- Verificación (solo lectura): debe ser 1
SELECT 'Tabla lectura_informe_fisico_movil creada (debe ser 1)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'lectura_informe_fisico_movil') AS valor;
