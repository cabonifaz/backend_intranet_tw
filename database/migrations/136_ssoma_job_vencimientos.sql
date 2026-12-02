-- ============================================================
-- Migración 136 — Módulo 10 SSOMA (refactor 01/12/2026), fase 9: job diario de vencimientos
--   PARAMETROS_SSOMA.ultima_ejecucion_job_vencimientos (String3 = 'AAAA-MM-DD'): marca que evita procesar dos veces el mismo día.
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2, String3)
SELECT 1, (SELECT MAX(t.IdMaestro) FROM tabla_maestra t WHERE t.Descripcion = 'PARAMETROS_SSOMA' AND t.IdEmpresa = 1),
       'PARAMETROS_SSOMA', 3, NULL, 'Última fecha en que corrió el job diario de vencimientos SSOMA (lo actualiza el sistema)',
       'ultima_ejecucion_job_vencimientos', NULL
FROM DUAL
WHERE EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1)
  AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1
                    AND String2 = 'ultima_ejecucion_job_vencimientos');
