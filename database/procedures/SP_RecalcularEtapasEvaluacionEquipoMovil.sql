-- ============================================================
-- SP_RecalcularEtapasEvaluacionEquipoMovil  (App Mobile M18 — apoyo, NO es un endpoint)
-- ÚNICO lugar donde se decide si cada etapa del Informe de Evaluación de un equipo está conforme; lo llaman los SP que escriben y lo leen la lista, el
-- trabajo del equipo y el cierre del equipo (columnas etapa_* y etapas_conformes de evaluacion_equipo_informe).
--   variables : temperatura y humedad guardadas.
--   fotos     : las 4 tomas obligatorias (equipo, indicador, plataforma, placa). La falla encontrada («adicional») es opcional. SIN foto del informe.
--   ensayos   : variables guardadas y ensayo finalizado (pesaje y excentricidad completos; un error crítico exige su motivo).
--   cabecera  : detalle del resultado (mínimo 10 caracteres) y resumen del resultado (visible en el presupuesto).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RecalcularEtapasEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_RecalcularEtapasEvaluacionEquipoMovil(
    IN p_id_informe BIGINT
)
BEGIN
    DECLARE v_ev    BIGINT;
    DECLARE v_eq    BIGINT;
    DECLARE v_var   TINYINT DEFAULT 0;
    DECLARE v_fotos TINYINT DEFAULT 0;
    DECLARE v_ens   TINYINT DEFAULT 0;
    DECLARE v_cab   TINYINT DEFAULT 0;

    SELECT i.id_evaluacion, i.id_equipo,
           IF(i.temperatura_c IS NOT NULL AND i.humedad_pct IS NOT NULL, 1, 0),
           IF(i.temperatura_c IS NOT NULL AND i.humedad_pct IS NOT NULL AND i.ensayos_finalizado_en IS NOT NULL, 1, 0),
           IF(CHAR_LENGTH(TRIM(IFNULL(i.detalle_resultado, ''))) >= 10 AND CHAR_LENGTH(TRIM(IFNULL(i.resumen_resultado, ''))) >= 1, 1, 0)
    INTO   v_ev, v_eq, v_var, v_ens, v_cab
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_informe_eval = p_id_informe;

    IF v_ev IS NOT NULL THEN
        SELECT IF(COUNT(DISTINCT f.codigo) = 4, 1, 0) INTO v_fotos
        FROM   evaluacion_equipo_foto f
        WHERE  f.id_evaluacion = v_ev AND f.id_equipo = v_eq AND f.eliminado_en IS NULL
          AND  f.codigo IN ('equipo', 'indicador', 'plataforma', 'placa');

        UPDATE evaluacion_equipo_informe
        SET    etapa_variables = v_var, etapa_fotos = v_fotos, etapa_ensayos = v_ens, etapa_cabecera = v_cab,
               etapas_conformes = v_var + v_fotos + v_ens + v_cab
        WHERE  id_informe_eval = p_id_informe;
    END IF;
END$$

DELIMITER ;
