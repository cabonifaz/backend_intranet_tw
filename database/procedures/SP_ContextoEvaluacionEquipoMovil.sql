-- ============================================================
-- SP_ContextoEvaluacionEquipoMovil  (App Mobile M18 — apoyo, NO es un endpoint)
-- Valida y arma, UNA sola vez, el contexto de trabajo de un equipo dentro de una evaluación. Lo usan todos los SP del Informe de Evaluación por equipo.
--   - El técnico (token) debe ser el responsable o el apoyo VIGENTE de la evaluación y la evaluación debe estar EN EJECUCIÓN (primero se inicia desde la lista).
--   - El equipo debe ser uno de los equipos de la evaluación.
--   - p_bloquear = 1 bloquea la fila de la evaluación (FOR UPDATE): el SP que escribe debe llamarlo DENTRO de su transacción.
--   - Especificaciones del equipo (clase, capacidad máxima, d y e en kg): SP_EspecEquipoMovil, con el ajuste del técnico en la evaluación (si lo hay) por encima.
-- Si algo impide trabajar, p_mensaje trae el texto para el técnico (y lo demás queda NULL). Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ContextoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ContextoEvaluacionEquipoMovil(
    IN  p_id_usuario    BIGINT,
    IN  p_id_evaluacion BIGINT,
    IN  p_id_equipo     BIGINT,
    IN  p_bloquear      TINYINT,
    OUT p_mensaje       VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_estado        VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_numero_eval   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_nombre_equipo VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_clase         VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_cap_max       DECIMAL(14,4),
    OUT p_d             DECIMAL(14,4),
    OUT p_e             DECIMAL(14,4)
)
BEGIN
    DECLARE v_resp   BIGINT DEFAULT NULL;
    DECLARE v_apoyo  BIGINT DEFAULT NULL;
    DECLARE v_unidad VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    SET p_mensaje = NULL, p_estado = NULL, p_numero_eval = NULL, p_nombre_equipo = NULL, p_clase = NULL, p_cap_max = NULL, p_d = NULL, p_e = NULL;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SET p_mensaje = 'Evaluación o equipo no encontrado.';
    ELSE
        IF IFNULL(p_bloquear, 0) = 1 THEN
            SELECT e.estado, e.numero_evaluacion, e.id_tecnico_responsable, e.id_tecnico_apoyo INTO p_estado, p_numero_eval, v_resp, v_apoyo
            FROM   evaluacion e
            WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL
            FOR UPDATE;
        ELSE
            SELECT e.estado, e.numero_evaluacion, e.id_tecnico_responsable, e.id_tecnico_apoyo INTO p_estado, p_numero_eval, v_resp, v_apoyo
            FROM   evaluacion e
            WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL;
        END IF;

        IF p_estado IS NULL THEN
            SET p_mensaje = 'La evaluación no existe.';
        ELSEIF p_id_usuario <> IFNULL(v_resp, 0) AND p_id_usuario <> IFNULL(v_apoyo, 0) THEN
            SET p_mensaje = CONCAT('La evaluación ', p_numero_eval, ' ya no está asignada a tu usuario.');
        ELSEIF p_estado = 'anulada' THEN
            SET p_mensaje = CONCAT('La evaluación ', p_numero_eval, ' fue anulada.');
        ELSEIF p_estado = 'finalizada' THEN
            SET p_mensaje = CONCAT('La evaluación ', p_numero_eval, ' ya está finalizada.');
        ELSEIF p_estado <> 'en_ejecucion' THEN
            SET p_mensaje = CONCAT('Primero inicia la evaluación ', p_numero_eval, '.');
        ELSE
            SELECT LEFT(COALESCE(NULLIF(TRIM(su.descripcion), ''), tc.String1, ec.clasificacion, 'Equipo'), 150) INTO p_nombre_equipo
            FROM   evaluacion_equipo ee
            JOIN   equipo_cliente    ec ON ec.id_equipo = ee.id_equipo
            LEFT JOIN suministros    su ON su.id_suministro = ec.id_suministro
            LEFT JOIN tabla_maestra  tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
            WHERE  ee.id_evaluacion = p_id_evaluacion AND ee.id_equipo = p_id_equipo AND ee.eliminado_en IS NULL
            LIMIT 1;
            IF p_nombre_equipo IS NULL THEN
                SET p_mensaje = 'El equipo no forma parte de esta evaluación.';
            ELSE
                CALL SP_EspecEquipoMovil(p_id_equipo, p_clase, v_unidad, p_cap_max, p_d, p_e);
                -- Ajuste de Cap. máx, d y e hecho por el técnico en esta evaluación (SP_GuardarEspecificacionesEvaluacionEquipoMovil): manda sobre los del equipo
                SELECT IFNULL(i.cap_max_ajustada, p_cap_max), IFNULL(i.d_ajustada, p_d), IFNULL(i.e_ajustada, p_e) INTO p_cap_max, p_d, p_e
                FROM   evaluacion_equipo_informe i
                WHERE  i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL AND i.cap_max_ajustada IS NOT NULL
                ORDER BY i.id_informe_eval DESC LIMIT 1;
            END IF;
        END IF;
    END IF;
END$$

DELIMITER ;
