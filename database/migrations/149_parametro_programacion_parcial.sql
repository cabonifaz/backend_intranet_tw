-- ============================================================
-- Migración 149 — Programación parcial (reunión con el cliente 14/12/2026, bloque 3), fase 1
--   Parámetro PROGRAMACION_PARCIAL en PARAMETRO_PROGRAMACION (Num2): 1 = una OS/OM se puede programar por partes (varias
--   programaciones activas, cada equipo en una sola); 0 = una sola programación activa por OS (comportamiento anterior).
--   Se crea APAGADO (0). Se enciende solo donde la app móvil ya maneja varias programaciones por OS (fase 2) y el cliente
--   definió el cierre (fase 3). En staging se enciende aparte para integrar el front.
--   No cambia datos existentes. IDEMPOTENTE.
-- ============================================================

SET @id_param := (SELECT MAX(IdMaestro) FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROGRAMACION' AND IdEmpresa = 1);

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2)
SELECT 1, @id_param, 'PARAMETRO_PROGRAMACION',
       (SELECT IFNULL(MAX(t.Num1), 0) + 1 FROM tabla_maestra t WHERE t.Descripcion = 'PARAMETRO_PROGRAMACION' AND t.IdEmpresa = 1),
       0, '1 = programación parcial: una OS se programa por partes, con equipos distintos en cada programación; 0 = una sola programación activa por OS',
       'PROGRAMACION_PARCIAL'
FROM DUAL
WHERE @id_param IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.Descripcion = 'PARAMETRO_PROGRAMACION' AND t.IdEmpresa = 1
                    AND t.String2 = 'PROGRAMACION_PARCIAL');

-- ── Verificación ─────────────────────────────────────────────────────────────
SELECT 'Migración 149 parámetro PROGRAMACION_PARCIAL (debe ser 1)' AS verificacion,
       (SELECT COUNT(*) FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROGRAMACION' AND IdEmpresa = 1
          AND String2 = 'PROGRAMACION_PARCIAL' AND eliminado_en IS NULL) AS valor;
