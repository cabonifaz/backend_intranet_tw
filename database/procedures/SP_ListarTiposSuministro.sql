-- ============================================================
-- SP_ListarTiposSuministro  (#4482 · Maestros · Suministros · lectura)
-- Tipos de Suministro (tabla_maestra TIPO_SUMINISTRO, IdMaestro 72) con los tipos de servicio base vinculados (migración 147).
--   p_clase: filtra por la clase del tipo (String3); NULL o vacío = todas. Los tipos sin clase salen en cualquier filtro.
--   p_id_tipo: un solo tipo (Num1); NULL o 0 = todos. Si se pide uno que no existe, responde mensaje 1.
-- Resultados: 1 mensaje · 2 tipos (id, codigo, nombre, clase, suministros: cuántos suministros vigentes lo usan)
--             · 3 vínculos (id_tipo_suministro, id_tipo_servicio, nombre, codigo).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarTiposSuministro;

DELIMITER $$

CREATE PROCEDURE SP_ListarTiposSuministro(
    IN p_clase   VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_tipo INT
)
proc: BEGIN
    DECLARE v_ids_maestro INT;

    IF IFNULL(p_id_tipo, 0) > 0 AND NOT EXISTS (
        SELECT 1 FROM tabla_maestra WHERE IdMaestro = 72 AND IdEmpresa = 1 AND Num1 = p_id_tipo AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Tipo de suministro no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(IdMaestro) INTO v_ids_maestro FROM tabla_maestra WHERE Descripcion = 'TIPO_SERVICIO' AND IdEmpresa = 1;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT tm.Num1 AS id, tm.String2 AS codigo, tm.String1 AS nombre, tm.String3 AS clase,
           (SELECT COUNT(*) FROM suministros s WHERE s.tipo = tm.String2 AND s.eliminado_en IS NULL) AS suministros
    FROM   tabla_maestra tm
    WHERE  tm.IdMaestro = 72 AND tm.IdEmpresa = 1 AND tm.eliminado_en IS NULL
      AND  (IFNULL(p_id_tipo, 0) = 0 OR tm.Num1 = p_id_tipo)
      AND  (IFNULL(p_clase, '') = '' OR tm.String3 = p_clase OR IFNULL(tm.String3, '') = '')
    ORDER BY tm.String1;

    SELECT tt.id_tipo_suministro, tt.id_tipo_servicio, ts.String1 AS nombre, ts.String2 AS codigo
    FROM   tipo_suministro_tipo_servicio tt
    JOIN   tabla_maestra tm ON tm.IdMaestro = 72 AND tm.IdEmpresa = 1 AND tm.Num1 = tt.id_tipo_suministro AND tm.eliminado_en IS NULL
    LEFT JOIN tabla_maestra ts ON ts.IdMaestro = v_ids_maestro AND ts.IdEmpresa = 1 AND ts.Num1 = tt.id_tipo_servicio
    WHERE  (IFNULL(p_id_tipo, 0) = 0 OR tt.id_tipo_suministro = p_id_tipo)
      AND  (IFNULL(p_clase, '') = '' OR tm.String3 = p_clase OR IFNULL(tm.String3, '') = '')
    ORDER BY tt.id_tipo_suministro, tt.id_tipo_servicio;
END$$

DELIMITER ;
