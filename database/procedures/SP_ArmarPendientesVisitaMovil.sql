-- ============================================================
-- SP_ArmarPendientesVisitaMovil  (App Mobile — reprogramación de pendientes · apoyo, NO es un endpoint)
-- Arma en la tabla temporal tmp_rp_pend los objetivos de UNA visita (programación) que siguen sin informe técnico generado: los equipos de programacion_equipo
-- de esa programación (id_os_equipo, id_equipo, código). Quien la llame debe terminar con DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend.
--   p_n_obj  (OUT): equipos elegidos para la visita.
--   p_n_pend (OUT): los que siguen sin informe generado.
-- Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ArmarPendientesVisitaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ArmarPendientesVisitaMovil(
    IN  p_id_os           BIGINT,
    IN  p_id_programacion BIGINT,
    OUT p_n_obj           INT,
    OUT p_n_pend          INT
)
BEGIN
    DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
    CREATE TEMPORARY TABLE tmp_rp_pend (
        id_os_equipo BIGINT NOT NULL,
        id_equipo    BIGINT NOT NULL,
        codigo       VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        PRIMARY KEY (id_os_equipo)
    ) ENGINE=InnoDB;

    SELECT COUNT(DISTINCT oe.id) INTO p_n_obj
    FROM   os_equipo oe
    JOIN   programacion_equipo pe ON pe.id_equipo = oe.id_equipo AND pe.id_programacion = p_id_programacion AND pe.eliminado_en IS NULL
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL;

    INSERT IGNORE INTO tmp_rp_pend (id_os_equipo, id_equipo, codigo)
    SELECT oe.id, oe.id_equipo, COALESCE(NULLIF(ec.codigo_cliente, ''), ec.codigo_tw)
    FROM   os_equipo oe
    JOIN   programacion_equipo pe ON pe.id_equipo = oe.id_equipo AND pe.id_programacion = p_id_programacion AND pe.eliminado_en IS NULL
    LEFT JOIN equipo_cliente ec   ON ec.id_equipo = oe.id_equipo
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  NOT EXISTS (SELECT 1 FROM informe_tecnico it
                       WHERE  it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.generado_en IS NOT NULL AND it.eliminado_en IS NULL);

    SELECT COUNT(*) INTO p_n_pend FROM tmp_rp_pend;
END$$

DELIMITER ;
