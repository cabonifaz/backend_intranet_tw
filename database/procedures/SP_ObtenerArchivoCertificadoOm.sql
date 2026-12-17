-- ============================================================
-- SP_ObtenerArchivoCertificadoOm  (M17 · HU-100 / HU-101 descarga de archivos · lectura)
-- Ruta del archivo de un equipo de la OM:
--   p_origen certificado: el Excel subido (p_id se ignora)
--   p_origen recepcion  : foto de recepción (om_recepcion_foto.id_foto, del mismo equipo)
--   p_origen calibracion: foto o video de la app (evidencia_fotografica.id_evidencia, de la misma OM y equipo)
-- Acción emision_certificados.
-- Resultados: 1 mensaje · 2 (ruta, nombre_archivo, tipo_contenido: NULL en las fotos, la API lo deduce por la extensión).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerArchivoCertificadoOm;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerArchivoCertificadoOm(
    IN p_id_usuario   BIGINT,
    IN p_id_om        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_origen       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id           BIGINT
)
proc: BEGIN
    DECLARE v_id_equipo BIGINT;
    DECLARE v_ruta      VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre    VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo      VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(oe.id_equipo) INTO v_id_equipo
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.tipo = 'OM' AND os.eliminado_en IS NULL
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_om AND oe.eliminado_en IS NULL;
    IF v_id_equipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Archivo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_origen = 'certificado' THEN
        SELECT MAX(ruta_archivo), MAX(nombre_archivo), MAX(tipo_contenido) INTO v_ruta, v_nombre, v_tipo
        FROM   certificado_om_equipo WHERE id_os = p_id_om AND id_os_equipo = p_id_os_equipo AND eliminado_en IS NULL;
    ELSEIF p_origen = 'recepcion' THEN
        SELECT MAX(f.ruta), MAX(CONCAT('recepcion-', f.id_foto)) INTO v_ruta, v_nombre
        FROM   om_recepcion_foto f WHERE f.id_foto = p_id AND f.id_os_equipo = p_id_os_equipo;
    ELSEIF p_origen = 'calibracion' THEN
        SELECT MAX(ev.url_archivo), MAX(CONCAT(IFNULL(ev.codigo, 'foto'), '-', ev.id_evidencia)) INTO v_ruta, v_nombre
        FROM   evidencia_fotografica ev WHERE ev.id_evidencia = p_id AND ev.id_os = p_id_om AND ev.id_equipo = v_id_equipo;
    END IF;

    IF NULLIF(TRIM(v_ruta), '') IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Archivo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT v_ruta AS ruta, v_nombre AS nombre_archivo, v_tipo AS tipo_contenido;
END$$

DELIMITER ;
