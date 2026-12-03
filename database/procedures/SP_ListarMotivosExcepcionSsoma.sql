-- ============================================================
-- SP_ListarMotivosExcepcionSsoma  (M10 SSOMA · HU-68 · lectura)
-- Catálogo MOTIVO_EXCEPCION_SSOMA (tabla_maestra). Acción ssoma_os_ver.
-- Resultados: 1 mensaje · 2 motivos (codigo, nombre).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarMotivosExcepcionSsoma;

DELIMITER $$

CREATE PROCEDURE SP_ListarMotivosExcepcionSsoma(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los motivos de excepción SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT String2 AS codigo, String1 AS nombre
    FROM   tabla_maestra
    WHERE  Descripcion = 'MOTIVO_EXCEPCION_SSOMA' AND IdEmpresa = 1 AND eliminado_en IS NULL
    ORDER BY Num1;
END$$

DELIMITER ;
