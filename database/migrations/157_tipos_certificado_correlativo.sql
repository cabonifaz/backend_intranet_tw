-- ============================================================
-- 157 · Tipos de certificado del correlativo
--   1. ticket_metrologia.tipo_certificado_otro: el tipo que escribe el técnico cuando elige "Otro".
--   2. Catálogo TIPO_CERTIFICADO_MET: metrológico, calibración, temperatura, masa, volumen y Otro (Num2 = orden en la lista).
--      "Calibración con pesas" y "Constancia de verificación" se dan de baja (eliminado_en): ya no se pueden elegir, pero los tickets
--      y certificados que ya los tienen siguen mostrando su nombre.
--   IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'tipo_certificado_otro'),
    'ALTER TABLE ticket_metrologia ADD COLUMN tipo_certificado_otro VARCHAR(100) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @id_cat  := (SELECT MAX(IdMaestro) FROM tabla_maestra WHERE Descripcion = 'TIPO_CERTIFICADO_MET');
SET @max_num := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1);

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2)
SELECT 1, @id_cat, 'TIPO_CERTIFICADO_MET', @max_num + v.n, v.orden, v.nombre, v.codigo
FROM (SELECT 1 AS n, 1 AS orden, 'Certificado metrológico'    AS nombre, 'certificado_metrologico' AS codigo
      UNION ALL SELECT 2, 3, 'Certificado de temperatura', 'certificado_temperatura'
      UNION ALL SELECT 3, 4, 'Certificado de masa',        'certificado_masa'
      UNION ALL SELECT 4, 5, 'Certificado de volumen',     'certificado_volumen'
      UNION ALL SELECT 5, 6, 'Otro',                       'otro') v
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.Descripcion = 'TIPO_CERTIFICADO_MET' AND t.IdEmpresa = 1 AND t.String2 = v.codigo);

UPDATE tabla_maestra SET Num2 = 2, eliminado_en = NULL
WHERE  Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1 AND String2 = 'certificado_calibracion';

UPDATE tabla_maestra SET eliminado_en = NOW()
WHERE  Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1 AND String2 IN ('calibracion_pesas', 'constancia_verificacion') AND eliminado_en IS NULL;

SELECT 'Migración 157 · tipos que verá el técnico (deben ser 6)' AS verificacion, GROUP_CONCAT(String1 ORDER BY COALESCE(Num2, Num1) SEPARATOR ' | ') AS valor
FROM   tabla_maestra WHERE Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1 AND eliminado_en IS NULL;
