-- ============================================================
-- Migración 147 — #4482 (14/12/2026) La vinculación con los Tipos de Servicio base pasa del Suministro al Tipo de Suministro
--   tipo_suministro_tipo_servicio (N:N): cada Tipo de Suministro (tabla_maestra TIPO_SUMINISTRO, IdMaestro 72, por su Num1)
--   se amarra a uno o varios de los 8 tipos de servicio base (catálogo TIPO_SERVICIO vigente, por su Num1).
--   Cada suministro hereda los tipos de servicio de su tipo (suministros.tipo = String2 del tipo).
--   Traslado de datos: cada tipo recibe la UNIÓN de los tipos de servicio que tenían sus suministros (suministro_tipo_servicio,
--   migración 140). La tabla vieja NO se borra ni se vacía (queda como respaldo); el código ya no la lee ni la escribe.
--   IDEMPOTENTE.
-- ============================================================

CREATE TABLE IF NOT EXISTS tipo_suministro_tipo_servicio (
    id_tipo_suministro INT      NOT NULL,
    id_tipo_servicio   INT      NOT NULL,
    creado_por         BIGINT   NULL,
    creado_en          DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_tipo_suministro, id_tipo_servicio),
    KEY ix_tipo_suministro_tipo_servicio_tipo (id_tipo_servicio)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

INSERT IGNORE INTO tipo_suministro_tipo_servicio (id_tipo_suministro, id_tipo_servicio, creado_por)
SELECT DISTINCT tm.Num1, st.id_tipo_servicio, st.creado_por
FROM   suministro_tipo_servicio st
JOIN   suministros s    ON s.id_suministro = st.id_suministro AND s.eliminado_en IS NULL
JOIN   tabla_maestra tm ON tm.IdMaestro = 72 AND tm.IdEmpresa = 1 AND tm.String2 = s.tipo AND tm.eliminado_en IS NULL
WHERE  tm.Num1 IS NOT NULL;
