-- ============================================================
-- Migración 143 — El GASTO se separa del VIÁTICO
--   fuera_rendicion = 1 pasa a significar: GASTO aparte de lo asignado (origen 'reembolso'). No suma en "rendido", "por rendir" ni en el saldo de la
--   rendición; se paga aparte cuando el Jefe de Operaciones lo aprueba. Los gastos de rendiciones YA CERRADAS no se tocan (su saldo ya se liquidó).
--   IDEMPOTENTE.
-- ============================================================
UPDATE gasto_viatico g
SET g.fuera_rendicion = 1
WHERE g.tipo = 'gasto_solicitado' AND g.origen = 'reembolso' AND g.fuera_rendicion = 0 AND g.eliminado_en IS NULL
  AND NOT EXISTS (SELECT 1 FROM programacion_rendicion r
                  WHERE r.eliminado_en IS NULL
                    AND r.id_programacion = COALESCE(g.id_programacion,
                        (SELECT MAX(p.id_programacion) FROM programacion p WHERE p.id_os = g.id_os AND p.estado <> 'cancelada' AND p.eliminado_en IS NULL)));
