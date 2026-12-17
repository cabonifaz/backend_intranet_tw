-- ============================================================
-- SP_CubrirFirmasConConstancia  (apoyo, NO es un endpoint)
-- Una sola firma del cliente vale para todo: copia la firma de la constancia (trazos o formato físico) a los responsables de los informes que aún no firmaron,
--   para que no haya que firmar informe por informe. No toca las firmas registradas una por una. Se llama dentro de la transacción del que firma.
-- p_id_programacion (programación parcial): la constancia de esa visita cubre solo los informes de esa visita. NULL = por OS, como siempre.
-- Requiere las migraciones 105 y 153.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CubrirFirmasConConstancia;

DELIMITER $$

CREATE PROCEDURE SP_CubrirFirmasConConstancia(
    IN p_id_os BIGINT,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_marca VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT 'Cubierto por la firma de la constancia';
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    CALL SP_ArmarFirmasOsMovil(p_id_os, p_id_programacion, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    INSERT INTO os_firma_responsable (id_os, clave, nombre, cargo, telefono, modo, trazos, hash_firma, nombre_firmante, ruta_foto, motivo, firmado_en, firmado_por, creado_por)
    SELECT p_id_os, r.clave, r.nombre, r.cargo, r.telefono, IF(k.trazos IS NULL, 'fisico', 'dispositivo'), k.trazos, k.hash_firma, k.firmante_nombre, NULL, v_marca,
           k.firmado_en, k.firmado_por, k.firmado_por
    FROM   tmp_fm_resp r
    JOIN   os_constancia k ON k.id_os = p_id_os AND k.clave_visita = IFNULL(p_id_programacion, 0) AND k.firmado_en IS NOT NULL
    LEFT JOIN os_firma_responsable f ON f.id_os = p_id_os AND f.clave = r.clave
    WHERE  r.firmado = 0 OR f.motivo = v_marca
    ON DUPLICATE KEY UPDATE os_firma_responsable.modo = VALUES(modo), os_firma_responsable.trazos = VALUES(trazos), os_firma_responsable.hash_firma = VALUES(hash_firma),
                            os_firma_responsable.nombre_firmante = VALUES(nombre_firmante), os_firma_responsable.ruta_foto = NULL, os_firma_responsable.motivo = v_marca,
                            os_firma_responsable.firmado_en = VALUES(firmado_en), os_firma_responsable.firmado_por = VALUES(firmado_por),
                            os_firma_responsable.version = os_firma_responsable.version + 1;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
END$$

DELIMITER ;
