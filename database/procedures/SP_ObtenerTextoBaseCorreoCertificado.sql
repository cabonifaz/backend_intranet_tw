-- ============================================================
-- SP_ObtenerTextoBaseCorreoCertificado  (M17 · #4512 fase B, correo de envio de certificados al cliente)
-- Plantilla del correo: el texto base ACTIVO y PREDETERMINADO de la categoria certificado_correo_envio (Maestros, Textos Base).
--   nombre = asunto, texto_clausula = cuerpo (la API reemplaza las variables Cliente, Fecha, OM y CantidadCertificados).
-- Sin plantilla responde exito sin filas y la API usa el texto fijo de siempre.
-- Resultados: 1 mensaje · 2 (asunto, cuerpo) o vacio.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerTextoBaseCorreoCertificado;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerTextoBaseCorreoCertificado()
BEGIN
    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT tb.nombre AS asunto, tb.texto_clausula AS cuerpo
    FROM   texto_base tb
    WHERE  tb.tipo_categoria = 'certificado_correo_envio'
      AND  LOWER(tb.estado) = 'activo'
      AND  tb.es_predeterminado = 1
      AND  tb.SoftDelete = 0
      AND  TRIM(IFNULL(tb.texto_clausula, '')) <> ''
    ORDER BY IFNULL(tb.FchMod, tb.FchCre) DESC, tb.id_texto_base DESC
    LIMIT 1;
END$$

DELIMITER ;
