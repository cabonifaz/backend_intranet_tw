-- ============================================================
-- SP_EstadoJornadaMovil  (App Mobile HU-20 — apoyo, NO es un endpoint)
-- UNA sola regla del estado de la jornada. Con el «Inicio de labores» marcado quedan libres el refrigerio (se come a cualquier hora, y es opcional) y la
-- «Salida de planta» (no se sabe cuánto dura el trabajo), así que el estado sale de QUÉ marcaciones hay, no de cuántas:
--   finalizada (fin_labores) > en_refrigerio (inicio sin fin de refrigerio) > salio_planta (salida_planta) > en_labores (inicio_labores) > sin_iniciar
-- p_siguiente es el paso SUGERIDO; qué se puede marcar lo valida SP_RegistrarMarcacionJornadaMovil. p_n = cantidad de marcaciones.
-- Salida adicional (HU-20): ya salió de una planta pero tiene OTRO servicio del día en ejecución → el paso sugerido vuelve a ser «salida_planta»:
-- cada salida concluye el servicio en ejecución (ver SP_RegistrarMarcacionJornadaMovil); sin servicio en ejecución el siguiente es «fin_labores».
-- Solo lectura. (El Seguimiento Operativo usa esta misma tabla de estados en SP_ArmarSeguimientoOperativo.)
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EstadoJornadaMovil;

DELIMITER $$

CREATE PROCEDURE SP_EstadoJornadaMovil(
    IN  p_id_usuario BIGINT,
    IN  p_fecha      DATE,
    OUT p_n          INT,
    OUT p_estado     VARCHAR(20),
    OUT p_siguiente  VARCHAR(20),
    OUT p_ultima_utc DATETIME
)
BEGIN
    DECLARE v_ini TINYINT DEFAULT 0;
    DECLARE v_ri  TINYINT DEFAULT 0;
    DECLARE v_rf  TINYINT DEFAULT 0;
    DECLARE v_sal TINYINT DEFAULT 0;
    DECLARE v_fin TINYINT DEFAULT 0;

    SELECT COUNT(*), MAX(j.marcado_utc),
           IFNULL(MAX(j.tipo = 'inicio_labores'), 0), IFNULL(MAX(j.tipo = 'inicio_refrigerio'), 0), IFNULL(MAX(j.tipo = 'fin_refrigerio'), 0),
           IFNULL(MAX(j.tipo = 'salida_planta'), 0), IFNULL(MAX(j.tipo = 'fin_labores'), 0)
    INTO   p_n, p_ultima_utc, v_ini, v_ri, v_rf, v_sal, v_fin
    FROM   jornada_marcacion j
    WHERE  j.id_usuario = p_id_usuario AND j.fecha = p_fecha;

    SET p_estado = CASE WHEN v_fin = 1 THEN 'finalizada' WHEN v_ri = 1 AND v_rf = 0 THEN 'en_refrigerio'
                        WHEN v_sal = 1 THEN 'salio_planta' WHEN v_ini = 1 THEN 'en_labores' ELSE 'sin_iniciar' END;
    SET p_siguiente = CASE WHEN v_fin = 1 THEN NULL WHEN v_ini = 0 THEN 'inicio_labores' WHEN v_ri = 1 AND v_rf = 0 THEN 'fin_refrigerio'
                           WHEN v_sal = 1 THEN 'fin_labores' WHEN v_ri = 0 THEN 'inicio_refrigerio' ELSE 'salida_planta' END;
    IF p_siguiente = 'fin_labores' AND EXISTS (SELECT 1 FROM orden_servicio os
                           WHERE os.eliminado_en IS NULL AND os.estado = 'en_ejecucion'
                             AND (os.id_tecnico_principal = p_id_usuario
                                  OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
                             AND EXISTS (SELECT 1 FROM programacion pg WHERE pg.id_os = os.id_os AND pg.estado = 'confirmada' AND pg.eliminado_en IS NULL AND pg.fecha_ejecucion = p_fecha)) THEN
        SET p_siguiente = 'salida_planta';
    END IF;
END$$

DELIMITER ;
