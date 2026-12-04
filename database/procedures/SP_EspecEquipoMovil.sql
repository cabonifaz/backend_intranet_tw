-- ============================================================
-- SP_EspecEquipoMovil  (App Mobile HU-10 / HU-15 — apoyo, NO es un endpoint)
-- Especificaciones metrológicas de un equipo, UNA sola vez: clase de exactitud, unidad, capacidad máxima, d y e (división de verificación; si no tiene,
-- la división mínima). La capacidad máxima, d y e se trabajan SIEMPRE en kg: los textos los leen SP_PesosEquipo y SP_PesoEnKg (cada valor con su propia unidad;
-- si d o e no la tienen, la del alcance del equipo). Lo usan SP_ContextoEnsayoMovil (Ensayos y Calibración) y SP_GuardarCabeceraInformeMovil (EMP de la
-- prueba de una falla). Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EspecEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_EspecEquipoMovil(
    IN  p_id_equipo BIGINT,
    OUT p_clase     VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_unidad    VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_cap_max   DECIMAL(14,4),
    OUT p_d         DECIMAL(14,4),
    OUT p_e         DECIMAL(14,4)
)
BEGIN
    DECLARE v_cap   VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_d     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_igual TINYINT DEFAULT 0;
    DECLARE v_kg    DECIMAL(18,7) DEFAULT NULL;

    SET p_clase = NULL, p_unidad = 'kg', p_cap_max = NULL, p_d = NULL, p_e = NULL;

    SELECT UPPER(NULLIF(TRIM(ec.clase_exactitud), '')), IFNULL(ec.division_verif_igual, 0)
    INTO   p_clase, v_igual
    FROM   equipo_cliente ec WHERE ec.id_equipo = p_id_equipo;

    CALL SP_PesosEquipo(p_id_equipo, v_cap, v_d, v_verif);
    CALL SP_PesoEnKg(v_cap, NULL, v_kg);
    SET p_cap_max = v_kg;
    CALL SP_PesoEnKg(v_d, NULL, v_kg);
    SET p_d = v_kg;
    CALL SP_PesoEnKg(IF(v_igual = 1, NULL, v_verif), NULL, v_kg);
    SET p_e = COALESCE(v_kg, p_d);
    SET p_unidad = 'kg';
END$$

DELIMITER ;
