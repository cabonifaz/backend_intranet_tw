-- #4512 (Textos Base para correos y PDF que lee el cliente) — texto base vigente de una categoría.
--   Devuelve el texto base ACTIVO y PREDETERMINADO de la categoría (tabla_maestra 70, String2). Si hay varios, el de menor
--   orden_aparicion y luego el más reciente. Convención para correos: nombre = asunto, texto_clausula = cuerpo.
--   Las variables ({Cliente}, {RUC}, {Fecha}, ...) las reemplaza la API. Sin texto configurado: éxito sin filas
--   (la API usa su texto por defecto).
-- Resultados: 1 mensaje · 2 (id_texto_base, codigo_corto, nombre, texto_clausula), 0 o 1 fila.
DROP PROCEDURE IF EXISTS SP_ObtenerTextoBasePredeterminado;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerTextoBasePredeterminado(
    IN p_tipo_categoria VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    IF IFNULL(TRIM(p_tipo_categoria), '') = '' THEN
        SELECT 1 AS IdTipoMensaje, 'Indique la categoría del texto base.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT tb.id_texto_base, tb.codigo_corto, tb.nombre, tb.texto_clausula
    FROM texto_base tb
    WHERE tb.SoftDelete = 0
      AND tb.tipo_categoria = TRIM(p_tipo_categoria)
      AND tb.estado = 'activo'
      AND tb.es_predeterminado = 1
      AND IFNULL(TRIM(tb.texto_clausula), '') <> ''
    ORDER BY tb.orden_aparicion, tb.id_texto_base DESC
    LIMIT 1;
END$$

DELIMITER ;
