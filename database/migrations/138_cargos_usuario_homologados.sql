-- ============================================================
-- Migración 138 — Cargos de usuario homogéneos (2026-12-03, antes de la prueba con data real)
--   usuario.cargo debe guardar el CÓDIGO de CARGO_USUARIO (80), igual que area y rol_sistema: la app (HU-28) y los SPs
--   (SP_ResolverJefaturaMovil, etc.) comparan códigos. Había fichas con la etiqueta ("Jefe Comercial"), con erratas
--   ("Desarollador") o sin cargo.
--   1) Agrega al catálogo los cargos que se usan y no estaban: Líder Técnico, Product Owner (TI) y Asistente de Operaciones.
--   2) Pasa las etiquetas a su código (sin importar mayúsculas ni tildes) y corrige las erratas conocidas.
--   3) Técnicos sin cargo: Servicio Técnico → tecnico_campo; Metrología → metrologo (solo rol Usuario / Visor).
-- Desde ahora SP_GuardarUsuario normaliza el cargo al guardar (etiqueta → código).
-- Re-ejecutable.
-- ============================================================

-- 1) Cargos nuevos del catálogo
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 80, 'CARGO_USUARIO', n.num, n.etiqueta, n.codigo, n.area
FROM (SELECT 23 AS num, 'Líder Técnico' AS etiqueta, 'lider_tecnico' AS codigo, 'ti' AS area
      UNION ALL SELECT 24, 'Product Owner',            'product_owner',         'ti'
      UNION ALL SELECT 25, 'Asistente de Operaciones', 'asistente_operaciones', 'operaciones') n
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.IdMaestro = 80 AND t.IdEmpresa = 1 AND t.String2 = n.codigo);

-- 2a) Erratas y nombres libres conocidos → código
UPDATE usuario
SET    cargo = CASE
                   WHEN TRIM(cargo) IN ('Desarollador', 'Desarrolador', 'Developer') THEN 'desarrollador'
                   WHEN TRIM(cargo) IN ('Lider Tecnico', 'Líder Técnico', 'Tech Lead') THEN 'lider_tecnico'
                   WHEN TRIM(cargo) IN ('Servicio Tecnico', 'Servicio Técnico', 'Tecnico', 'Técnico', 'Técnico de Mantenimiento',
                                        'Técnico de Calibración', 'Técnico Senior') THEN 'tecnico_campo'
                   ELSE cargo
               END
WHERE  TRIM(cargo) IN ('Desarollador', 'Desarrolador', 'Developer', 'Lider Tecnico', 'Líder Técnico', 'Tech Lead',
                       'Servicio Tecnico', 'Servicio Técnico', 'Tecnico', 'Técnico', 'Técnico de Mantenimiento',
                       'Técnico de Calibración', 'Técnico Senior');

-- 2b) Etiqueta del catálogo → su código (la intercalación _ai_ci ignora mayúsculas y tildes)
UPDATE usuario u
JOIN   tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String1 = TRIM(u.cargo)
SET    u.cargo = c.String2
WHERE  u.cargo IS NOT NULL
  AND  NOT EXISTS (SELECT 1 FROM tabla_maestra k WHERE k.IdMaestro = 80 AND k.IdEmpresa = 1 AND k.String2 = u.cargo);

-- 2b') Código con otras mayúsculas ("Desarrollador") → el código exacto ('desarrollador')
UPDATE usuario u
JOIN   tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
SET    u.cargo = c.String2
WHERE  CAST(u.cargo AS BINARY) <> CAST(c.String2 AS BINARY);

-- 2c) Cargo vacío → NULL
UPDATE usuario SET cargo = NULL WHERE cargo IS NOT NULL AND TRIM(cargo) = '';

-- 3) Técnicos y metrólogos de campo sin cargo
UPDATE usuario SET cargo = 'tecnico_campo'
WHERE  cargo IS NULL AND area = 'servicio_tecnico' AND rol_sistema IN ('usuario', 'visor') AND eliminado_en IS NULL;
UPDATE usuario SET cargo = 'metrologo'
WHERE  cargo IS NULL AND area = 'metrologia' AND rol_sistema IN ('usuario', 'visor') AND eliminado_en IS NULL;

-- Verificación: cargos que siguen fuera del catálogo (corregirlos en la ficha del usuario)
SELECT u.id_usuario, CONCAT(u.nombre, ' ', u.apellido) AS usuario, u.area, u.rol_sistema, u.cargo AS cargo_fuera_de_catalogo
FROM   usuario u
WHERE  u.eliminado_en IS NULL AND u.cargo IS NOT NULL
  AND  NOT EXISTS (SELECT 1 FROM tabla_maestra c WHERE c.IdMaestro = 80 AND c.IdEmpresa = 1
                   AND CAST(c.String2 AS BINARY) = CAST(u.cargo AS BINARY));
