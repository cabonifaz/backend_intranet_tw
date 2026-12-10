-- ============================================================
-- SP_ValidarServicioJefaturaMovil  (App Mobile — apoyo, no es un endpoint · SOLO LECTURA)
-- ¿El jefe puede ver este servicio? Mismo alcance que el Seguimiento del servicio (HU-30): menú de Jefatura, servicio de HOY y de su área.
-- p_mensaje NULL = puede; si no, el texto para mostrar.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ValidarServicioJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ValidarServicioJefaturaMovil(
    IN  p_id_usuario BIGINT,
    IN  p_id_os      BIGINT,
    OUT p_mensaje    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_area        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sede        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_general TINYINT DEFAULT 0;
    DECLARE v_existe      INT DEFAULT 0;

    SET p_mensaje = NULL;
    IF IFNULL(p_id_os, 0) <= 0 THEN
        SET p_mensaje = 'El servicio indicado no es válido.';
        LEAVE proc;
    END IF;
    CALL SP_ResolverJefaturaMovil(p_id_usuario, v_area, v_sede, v_aut_area, v_aut_general);
    IF v_area IS NULL THEN
        SET p_mensaje = 'Tu cargo no tiene el menú de Jefatura.';
        LEAVE proc;
    END IF;

    CALL SP_ArmarSeguimientoOperativo();
    CALL SP_ArmarAlcanceJefaturaMovil(v_area, p_id_os);
    SELECT COUNT(*) INTO v_existe FROM tmp_sg_os o JOIN tmp_jf_alc a ON a.id_os = o.id_os WHERE o.id_os = p_id_os;
    DROP TEMPORARY TABLE IF EXISTS tmp_jf_alc;
    CALL SP_LimpiarSeguimientoOperativo();
    IF v_existe = 0 THEN
        SET p_mensaje = 'El servicio no existe, no es de hoy o no pertenece a tu área.';
    END IF;
END$$

DELIMITER ;
