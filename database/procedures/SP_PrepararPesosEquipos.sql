-- ============================================================
-- SP_PrepararPesosEquipos  (App Mobile — apoyo, NO es un endpoint)
-- Crea vacía la tabla temporal `tmp_pesos_equipo` para los listados: quien llama inserta los id_equipo, ejecuta SP_CalcularPesosEquipos, une por id_equipo
-- y termina con DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PrepararPesosEquipos;

DELIMITER $$

CREATE PROCEDURE SP_PrepararPesosEquipos()
BEGIN
    DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo;
    CREATE TEMPORARY TABLE tmp_pesos_equipo (
        id_equipo BIGINT NOT NULL,
        capacidad VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        d         VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        verif     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        listo     TINYINT NOT NULL DEFAULT 0,
        PRIMARY KEY (id_equipo));
END$$

DELIMITER ;
