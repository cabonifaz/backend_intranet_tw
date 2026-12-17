-- ============================================================
-- SP_ObtenerArchivoConformidadOs  (Programación parcial fase 3 · conformidad por visita · intranet, solo lectura)
-- Ruta interna del archivo de una conformidad de la OS: p_tipo = pdf (constancia generada) | foto (formato físico firmado).
-- Acceso: os_bandeja, os_bandeja_operaciones, os_guardar o seg_bandeja.
-- Resultados: 1 mensaje · 2 (solo éxito) ruta.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerArchivoConformidadOs;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerArchivoConformidadOs(
    IN p_id_usuario    BIGINT,
    IN p_id_os         BIGINT,
    IN p_id_constancia BIGINT,
    IN p_tipo          VARCHAR(5) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_ruta VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    IF FN_PermisoAccion(p_id_usuario, 'os_bandeja') = 0 AND FN_PermisoAccion(p_id_usuario, 'os_bandeja_operaciones') = 0
       AND FN_PermisoAccion(p_id_usuario, 'os_guardar') = 0 AND FN_PermisoAccion(p_id_usuario, 'seg_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las conformidades del servicio.' AS Mensaje; LEAVE proc;
    END IF;
    IF IFNULL(p_tipo, '') NOT IN ('pdf', 'foto') THEN
        SELECT 1 AS IdTipoMensaje, 'El archivo pedido no es válido.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_ruta = (SELECT IF(p_tipo = 'pdf', k.ruta_pdf, k.ruta_foto)
                  FROM   os_constancia k
                  WHERE  k.id_constancia = p_id_constancia AND k.id_os = p_id_os
                  LIMIT 1);
    IF v_ruta IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La conformidad no tiene ese archivo.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT v_ruta AS ruta;
END$$

DELIMITER ;
