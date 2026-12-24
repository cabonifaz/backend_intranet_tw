-- ============================================================
-- 166 · Categorías de Textos Base (#4512, observaciones del cliente 18/12/2026)
--   Lo mismo que Jazir aplicó a mano en staging el 22 y 23/12/2026, ahora en el repo para pre-prod y producción:
--   1. Renombra las 4 categorías del wizard de propuesta con el prefijo propuesta_ (también en texto_base.tipo_categoria).
--   2. Crea la categoría propuesta_suministros_cliente y las 9 de correos y PDF que salen al cliente.
--   3. Da de baja (SoftDelete) los textos de 5 categorías que nada usa: servicio_saludo, comercial_saludo, garantia, legal, firma_pie.
--   Num1 = siguiente libre del catálogo 70 en cada base. IDEMPOTENTE: no duplica ni pisa lo que ya exista.
-- ============================================================

-- 1. Renombrado (solo si el nombre nuevo aún no existe)
SET @ya := (SELECT COUNT(*) FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'propuesta_detalle');
UPDATE tabla_maestra SET String2 = 'propuesta_detalle', String1 = 'Propuesta · Detalle'
WHERE  IdMaestro = 70 AND String2 = 'propuesta' AND @ya = 0;

SET @ya := (SELECT COUNT(*) FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'propuesta_condiciones');
UPDATE tabla_maestra SET String2 = 'propuesta_condiciones', String1 = 'Propuesta · Condiciones Comerciales'
WHERE  IdMaestro = 70 AND String2 = 'condiciones' AND @ya = 0;

SET @ya := (SELECT COUNT(*) FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'propuesta_recomendaciones');
UPDATE tabla_maestra SET String2 = 'propuesta_recomendaciones', String1 = 'Propuesta · Recomendaciones'
WHERE  IdMaestro = 70 AND String2 = 'recomendaciones' AND @ya = 0;

SET @ya := (SELECT COUNT(*) FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'propuesta_suministros_cliente');
UPDATE tabla_maestra SET String2 = 'propuesta_suministros_cliente', String1 = 'Propuesta · Suministros a cargo del Cliente'
WHERE  IdMaestro = 70 AND String2 = 'suministros_cliente' AND @ya = 0;

UPDATE texto_base SET tipo_categoria = 'propuesta_detalle'             WHERE tipo_categoria = 'propuesta';
UPDATE texto_base SET tipo_categoria = 'propuesta_condiciones'         WHERE tipo_categoria = 'condiciones';
UPDATE texto_base SET tipo_categoria = 'propuesta_recomendaciones'     WHERE tipo_categoria = 'recomendaciones';
UPDATE texto_base SET tipo_categoria = 'propuesta_suministros_cliente' WHERE tipo_categoria = 'suministros_cliente';

-- 2. Categorías nuevas (una por una, con el siguiente Num1 libre)
SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'Propuesta · Suministros a cargo del Cliente', 'propuesta_suministros_cliente', 'TXT-SUM-CLI' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'propuesta_suministros_cliente');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'Saludo (PDF)', 'propuesta_saludo', 'TXT-PROP-SAL' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'propuesta_saludo');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'Correo de envío', 'propuesta_correo_envio', 'TXT-PROP-CORR-ENV' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'propuesta_correo_envio');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'Correo de reenvío', 'propuesta_correo_reenvio', 'TXT-PROP-CORR-REE' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'propuesta_correo_reenvio');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'Certificado · Correo envío', 'certificado_correo_envio', 'TXT-CERT-CORR-ENV' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'certificado_correo_envio');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'SSOMA · Correo envío expediente', 'ssoma_correo_envio', 'TXT-SSOMA-CORR-ENV' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'ssoma_correo_envio');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'SSOMA · Correo vencimiento', 'ssoma_correo_vencimiento', 'TXT-SSOMA-CORR-VEN' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'ssoma_correo_vencimiento');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'Móvil · Correo constancia servicio', 'constancia_correo_envio', 'TXT-CONS-CORR-ENV' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'constancia_correo_envio');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'Móvil · Cuerpo PDF constancia', 'constancia_pdf_cuerpo', 'TXT-CONS-PDF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'constancia_pdf_cuerpo');

SET @n := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE IdMaestro = 70);
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 70, 'CATEGORIA_TEXTO_BASE', @n + 1, 'Móvil · Correo recepción OM', 'recepcion_om_correo', 'TXT-RECOM-CORR' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 70 AND String2 = 'recepcion_om_correo');

-- 3. Textos de categorías que nada usa
UPDATE texto_base SET SoftDelete = 1
WHERE  tipo_categoria IN ('servicio_saludo', 'comercial_saludo', 'garantia', 'legal', 'firma_pie') AND SoftDelete = 0;

SELECT 'Migración 166 · categorías de Textos Base (debe ser 13)' AS verificacion, COUNT(*) AS valor
FROM   tabla_maestra WHERE IdMaestro = 70
  AND  String2 IN ('propuesta_detalle', 'propuesta_condiciones', 'propuesta_recomendaciones', 'propuesta_suministros_cliente',
                   'propuesta_saludo', 'propuesta_correo_envio', 'propuesta_correo_reenvio', 'certificado_correo_envio',
                   'ssoma_correo_envio', 'ssoma_correo_vencimiento', 'constancia_correo_envio', 'constancia_pdf_cuerpo', 'recepcion_om_correo');
