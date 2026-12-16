-- ============================================================
-- SP_ObtenerFirmasComparablesMovil  (App Mobile HU-17 — apoyo del caso de uso, solo lectura)
-- Lo que necesita el servicio de similitud antes de aceptar una firma por dispositivo: el umbral (FIRMA_SIMILITUD_MAXIMA_PCT, 90 por defecto) y las firmas
-- por dispositivo YA registradas en la misma OS por OTRAS personas (nombre y trazos; las del mismo responsable en otros informes no cuentan). La comparación la hace el servicio .NET ComparadorFirmas.
-- Resultados: 1 mensaje · 2 umbral (1 fila) · 3 firmas de otros responsables.
-- p_id_programacion: visita (programación parcial); obligatoria si la OS va por visitas. Las firmas comparadas siguen siendo las de toda la OS.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerFirmasComparablesMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerFirmasComparablesMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_clave      VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_prog   BIGINT DEFAULT NULL;
    DECLARE v_msg_v  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_umbral INT DEFAULT 90;
    DECLARE v_nombre_resp VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cargo_resp  VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje;
        LEAVE proc;
    END IF;
    SELECT IFNULL(MAX(m.Num2), 90) INTO v_umbral
    FROM   tabla_maestra m WHERE m.Descripcion = 'PARAMETRO_PROGRAMACION' AND m.String2 = 'FIRMA_SIMILITUD_MAXIMA_PCT' AND m.eliminado_en IS NULL;
    IF v_umbral < 50 OR v_umbral > 100 THEN SET v_umbral = 90; END IF;

    -- De quién es la firma que se va a registrar: cada informe tiene su clave, así que la persona se reconoce por nombre y cargo
    SET v_prog = p_id_programacion;
    CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 1, 1, v_prog, v_msg_v);
    IF v_msg_v IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg_v AS Mensaje;
        LEAVE proc;
    END IF;
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_prog, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    SELECT r.nombre, r.cargo INTO v_nombre_resp, v_cargo_resp FROM tmp_fm_resp r WHERE r.clave = p_clave;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_umbral AS umbral_pct;
    SELECT f.nombre AS nombre, CAST(f.trazos AS CHAR) AS trazos
    FROM   os_firma_responsable f
    WHERE  f.id_os = p_id_os AND f.clave <> IFNULL(p_clave, '') AND f.modo = 'dispositivo' AND f.trazos IS NOT NULL
      AND  NOT (v_nombre_resp IS NOT NULL AND TRIM(f.nombre) = TRIM(v_nombre_resp) AND TRIM(IFNULL(f.cargo, '')) = TRIM(IFNULL(v_cargo_resp, '')))
    ORDER BY f.id_firma;
END$$

DELIMITER ;
