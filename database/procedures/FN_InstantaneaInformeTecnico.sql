-- ============================================================
-- FN_InstantaneaInformeTecnico  (#4522 Versiones del informe técnico · lectura)
-- Foto JSON de lo editable del informe (lo mismo que cambia SP_GuardarInformeTecnico): resultado de los ensayos, descripción complementaria,
-- procedimiento, ensayos, observaciones y recomendaciones vigentes. La usan la versión 1 (lo que dejó el técnico, antes de la primera edición
-- del supervisor) y la versión 2 (después de cada guardado del supervisor). Cada elemento lleva su orden para que el front lo ordene.
-- ============================================================
DROP FUNCTION IF EXISTS FN_InstantaneaInformeTecnico;

DELIMITER $$

CREATE FUNCTION FN_InstantaneaInformeTecnico(p_id_informe BIGINT)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_json JSON;

    SELECT JSON_OBJECT(
               'idInforme',                 it.id_informe,
               'descripcionComplementaria', it.descripcion_complementaria,
               'resultado', JSON_OBJECT(
                   'normativa',               it.normativa,
                   'patronEnsayo',            it.patron_ensayo,
                   'toleranciaExcentricidad', it.tolerancia_excentricidad,
                   'resultadoGlobal',         it.resultado_global,
                   'errorMaximo',             it.error_maximo,
                   'errorMaximoDetalle',      it.error_maximo_detalle,
                   'incertidumbre',           it.incertidumbre,
                   'factorK',                 it.factor_k,
                   'decisionTecnica',         it.decision_tecnica),
               'procedimiento', IFNULL((
                   SELECT JSON_ARRAYAGG(JSON_OBJECT('id', p.id_paso, 'orden', p.orden, 'titulo', p.titulo, 'detalle', p.detalle,
                                                    'realizado', p.realizado, 'nota', p.nota, 'origen', p.origen))
                   FROM informe_procedimiento p WHERE p.id_informe = it.id_informe AND p.eliminado_en IS NULL), JSON_ARRAY()),
               'ensayos', IFNULL((
                   SELECT JSON_ARRAYAGG(JSON_OBJECT('id', e.id_ensayo, 'orden', e.orden, 'tipo', e.tipo, 'punto', e.punto,
                                                    'notaPunto', e.nota_punto, 'carga', e.carga, 'lectura', e.lectura, 'error', e.error,
                                                    'tolerancia', e.tolerancia, 'resultado', e.resultado, 'origen', e.origen))
                   FROM informe_ensayo e WHERE e.id_informe = it.id_informe AND e.eliminado_en IS NULL), JSON_ARRAY()),
               'observaciones', IFNULL((
                   SELECT JSON_ARRAYAGG(JSON_OBJECT('id', o.id_observacion, 'orden', o.orden, 'codigo', o.codigo, 'titulo', o.titulo,
                                                    'descripcion', o.descripcion, 'ubicacion', o.ubicacion, 'detalleExtra', o.detalle_extra,
                                                    'nivelAfectacion', o.nivel_afectacion, 'idEvidencia', o.id_evidencia, 'origen', o.origen))
                   FROM informe_observacion o WHERE o.id_informe = it.id_informe AND o.eliminado_en IS NULL), JSON_ARRAY()),
               'recomendaciones', IFNULL((
                   SELECT JSON_ARRAYAGG(JSON_OBJECT('id', r.id_recomendacion, 'orden', r.orden, 'codigo', r.codigo, 'titulo', r.titulo,
                                                    'descripcion', r.descripcion, 'prioridad', r.prioridad, 'plazo', r.plazo,
                                                    'idObservacion', r.id_observacion, 'origen', r.origen))
                   FROM informe_recomendacion r WHERE r.id_informe = it.id_informe AND r.eliminado_en IS NULL), JSON_ARRAY()))
    INTO v_json
    FROM informe_tecnico it
    WHERE it.id_informe = p_id_informe;

    RETURN v_json;
END$$

DELIMITER ;
