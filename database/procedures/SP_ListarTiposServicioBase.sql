-- ============================================================
-- SP_ListarTiposServicioBase  (#4482 · Maestros · Suministros · lectura)
-- Los tipos de servicio base del negocio (catálogo TIPO_SERVICIO vigente: el mismo de la OS/OM y de la matriz SSOMA),
-- para el selector múltiple de la ficha del suministro de clase servicio.
-- Resultados: 1 mensaje · 2 tipos (id_tipo_servicio, nombre, codigo).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarTiposServicioBase;

DELIMITER $$

CREATE PROCEDURE SP_ListarTiposServicioBase()
BEGIN
    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT ts.Num1 AS id_tipo_servicio, ts.String1 AS nombre, ts.String2 AS codigo
    FROM   tabla_maestra ts
    WHERE  ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.eliminado_en IS NULL
      AND  ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1)
    ORDER BY ts.Num1;
END$$

DELIMITER ;
