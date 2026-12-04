-- ============================================================
-- SP_CalcularPesosEquipos  (App Mobile — apoyo, NO es un endpoint)
-- Completa capacidad, d y división de verificación (en kg, SP_PesosEquipo) de cada id_equipo insertado en `tmp_pesos_equipo` (SP_PrepararPesosEquipos).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CalcularPesosEquipos;

DELIMITER $$

CREATE PROCEDURE SP_CalcularPesosEquipos()
BEGIN
    DECLARE v_id    BIGINT DEFAULT NULL;
    DECLARE v_cap   VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_d     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    equipos: LOOP
        SET v_id = (SELECT MIN(id_equipo) FROM tmp_pesos_equipo WHERE listo = 0);
        IF v_id IS NULL THEN
            LEAVE equipos;
        END IF;

        CALL SP_PesosEquipo(v_id, v_cap, v_d, v_verif);
        UPDATE tmp_pesos_equipo SET capacidad = v_cap, d = v_d, verif = v_verif, listo = 1 WHERE id_equipo = v_id;
    END LOOP;
END$$

DELIMITER ;
