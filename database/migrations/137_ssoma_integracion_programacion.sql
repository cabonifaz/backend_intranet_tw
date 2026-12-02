-- ============================================================
-- Migración 137 — Módulo 10 SSOMA (refactor 01/12/2026), fase 10: integración con Programación (Mód 8), app móvil y Expediente
--   PARAMETROS_SSOMA.exigir_aceptacion_programacion (Num2): interruptor de la «regla madre».
--     0 (por defecto) → la Programación sigue como hoy (no exige la aceptación del cliente en SSOMA).
--     1               → solo se programa una OS/OM con estado SSOMA aceptada_cliente. Las OS sin registro SSOMA (programadas
--                        antes del nuevo M10) no se ven afectadas.
--   Se activa cuando el front del M10 esté conectado y probado:
--     UPDATE tabla_maestra SET Num2 = 1 WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'exigir_aceptacion_programacion';
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2, String3)
SELECT 1, (SELECT MAX(t.IdMaestro) FROM tabla_maestra t WHERE t.Descripcion = 'PARAMETROS_SSOMA' AND t.IdEmpresa = 1),
       'PARAMETROS_SSOMA', 4, 0, 'Exigir la aceptación del cliente en SSOMA para programar (1 = sí, 0 = no)',
       'exigir_aceptacion_programacion', NULL
FROM DUAL
WHERE EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1)
  AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1
                    AND String2 = 'exigir_aceptacion_programacion');
