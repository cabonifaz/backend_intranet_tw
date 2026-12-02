-- ============================================================
-- FN_SsomaPermiteProgramar  (M10 SSOMA · «regla madre» del pase a Programación)
-- 1 = la OS/OM puede programarse según SSOMA; 0 = no.
--   · PARAMETROS_SSOMA.exigir_aceptacion_programacion = 0 (o no existe) → 1 (la Programación sigue como antes).
--   · La OS no tiene registro SSOMA (programada antes del nuevo M10)    → 1.
--   · Si no: solo aceptada_cliente. Ni habilitada_ssoma ni habilitada_con_excepcion califican (la excepción también va al cliente).
-- ============================================================
DROP FUNCTION IF EXISTS FN_SsomaPermiteProgramar;

DELIMITER $$

CREATE FUNCTION FN_SsomaPermiteProgramar(p_id_os BIGINT)
RETURNS TINYINT
READS SQL DATA
BEGIN
    DECLARE v_exigir TINYINT;
    DECLARE v_estado VARCHAR(30);

    SELECT IFNULL(MAX(Num2), 0) INTO v_exigir
    FROM   tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'exigir_aceptacion_programacion';
    IF v_exigir <> 1 THEN RETURN 1; END IF;

    SELECT MAX(estado_ssoma) INTO v_estado FROM ssoma_validacion_os WHERE id_os = p_id_os;
    IF v_estado IS NULL THEN RETURN 1; END IF;

    RETURN IF(v_estado = 'aceptada_cliente', 1, 0);
END$$

DELIMITER ;
