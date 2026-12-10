-- ============================================================
-- Migración 140 — #4482 (08/12/2026) Vincular el suministro de clase servicio con los Tipos de Servicio base (N:N)
--   suministro_tipo_servicio: un suministro de clase 'servicio' se amarra a uno o varios de los 8 tipos de servicio base del
--   catálogo TIPO_SERVICIO (tabla_maestra.Num1 del IdMaestro vigente, el mismo que usan orden_servicio.id_tipo_servicio y la
--   matriz SSOMA). Las "combinaciones" (ej. Mantenimiento + Calibración) son suministros con varios tipos: no se crean tipos nuevos.
--   La derivación del tipo de servicio de la OS/OM desde estos vínculos queda pendiente de la regla que confirme el cliente.
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

CREATE TABLE IF NOT EXISTS suministro_tipo_servicio (
    id_suministro    BIGINT   NOT NULL,
    id_tipo_servicio INT      NOT NULL,
    creado_por       BIGINT   NULL,
    creado_en        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_suministro, id_tipo_servicio),
    KEY ix_suministro_tipo_servicio_tipo (id_tipo_servicio)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
