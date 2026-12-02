-- ============================================================
-- FN_EstadoVigenciaSsoma  (M10 SSOMA · estado calculado de un documento con vigencia)
-- p_vencimiento NULL → 'vigente' (documento sin vencimiento).
-- Vencido si la fecha ya pasó; por_vencer si faltan umbral días o menos (PARAMETROS_SSOMA.umbral_por_vencer_dias, por defecto 30).
-- ============================================================
DROP FUNCTION IF EXISTS FN_EstadoVigenciaSsoma;

DELIMITER $$

CREATE FUNCTION FN_EstadoVigenciaSsoma(p_vencimiento DATE)
RETURNS VARCHAR(20) CHARSET utf8mb4
READS SQL DATA
BEGIN
    DECLARE v_umbral INT;

    IF p_vencimiento IS NULL THEN RETURN 'vigente'; END IF;
    IF p_vencimiento < CURDATE() THEN RETURN 'vencido'; END IF;

    SELECT IFNULL(MAX(Num2), 30) INTO v_umbral
    FROM   tabla_maestra
    WHERE  Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'umbral_por_vencer_dias';

    RETURN IF(DATEDIFF(p_vencimiento, CURDATE()) <= v_umbral, 'por_vencer', 'vigente');
END$$

DELIMITER ;
