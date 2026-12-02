-- ============================================================
-- SP_RevalidarSsoma  (M10 SSOMA · motor de validación · USO DEL SISTEMA)
-- Re-evalúa las OS/OM con registro SSOMA en pendiente_ssoma, habilitada_ssoma o enviada_cliente (las demás no cambian)
-- y que sigan activas (no anuladas, finalizadas ni eliminadas). Lo llama el back después de cada acción que afecta la validación
-- (la acción ya validó su permiso) y el job diario de vencimientos.
-- p_alcance:
--   os        → p_id = id_os
--   celda     → p_id = id_cliente, p_id2 = id_tipo_servicio  (guardar celda de la matriz, homologación)
--   cliente   → p_id = id_cliente                            (copiar matriz)
--   requisito → p_id = id_requisito: OS cuya celda configurada exige ese requisito (doc técnico, doc TW, cambio en el catálogo)
--   todas     → todas (carga inicial, job diario)
-- Resultados: 1 mensaje · 2 OS cuyo estado cambió o quedaron con alerta (id_os, numero, estado_anterior, estado_nuevo, alerta)
--             · 3 resumen (n_evaluadas, n_cambios, n_alertas).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RevalidarSsoma;

DELIMITER $$

CREATE PROCEDURE SP_RevalidarSsoma(
    IN p_id_usuario BIGINT,
    IN p_alcance    VARCHAR(20),
    IN p_id         BIGINT,
    IN p_id2        BIGINT,
    IN p_causa      VARCHAR(30)
)
proc: BEGIN
    DECLARE v_fin     TINYINT DEFAULT 0;
    DECLARE v_id_os   BIGINT;
    DECLARE v_ant     VARCHAR(30);
    DECLARE v_nue     VARCHAR(30);
    DECLARE v_alerta  TINYINT;
    DECLARE v_n       INT DEFAULT 0;

    DECLARE cur CURSOR FOR SELECT id_os FROM tmp_ssoma_reval ORDER BY id_os;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_fin = 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_reval;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_cambios;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF p_alcance NOT IN ('os', 'celda', 'cliente', 'requisito', 'todas') THEN
        SELECT 1 AS IdTipoMensaje, 'Alcance de re-validación no válido.' AS Mensaje; LEAVE proc;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_reval;
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_cambios;
    CREATE TEMPORARY TABLE tmp_ssoma_reval (id_os BIGINT NOT NULL PRIMARY KEY);
    CREATE TEMPORARY TABLE tmp_ssoma_cambios (id_os BIGINT NOT NULL PRIMARY KEY, estado_anterior VARCHAR(30), estado_nuevo VARCHAR(30), alerta TINYINT);

    INSERT INTO tmp_ssoma_reval (id_os)
    SELECT v.id_os
    FROM   ssoma_validacion_os v
    JOIN   orden_servicio os ON os.id_os = v.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
    WHERE  v.estado_ssoma IN ('pendiente_ssoma', 'habilitada_ssoma', 'enviada_cliente')
      AND  (   p_alcance = 'todas'
            OR (p_alcance = 'os'      AND v.id_os = p_id)
            OR (p_alcance = 'celda'   AND os.id_cliente = p_id AND os.id_tipo_servicio = p_id2)
            OR (p_alcance = 'cliente' AND os.id_cliente = p_id)
            OR (p_alcance = 'requisito' AND EXISTS (
                    SELECT 1 FROM ssoma_celda_matriz m
                    JOIN   ssoma_celda_matriz_requisito cr ON cr.id_celda = m.id_celda AND cr.id_requisito = p_id
                    WHERE  m.id_cliente = os.id_cliente AND m.id_tipo_servicio = os.id_tipo_servicio AND m.configurada = 1)));

    START TRANSACTION;

    OPEN cur;
    leer: LOOP
        FETCH cur INTO v_id_os;
        IF v_fin = 1 THEN LEAVE leer; END IF;
        SET v_n = v_n + 1;
        CALL SP_EvaluarSsomaOsInterno(v_id_os, p_causa, p_id_usuario, v_ant, v_nue, v_alerta);
        IF v_ant <> v_nue OR v_alerta = 1 THEN
            INSERT INTO tmp_ssoma_cambios VALUES (v_id_os, v_ant, v_nue, v_alerta);
        END IF;
    END LOOP;
    CLOSE cur;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT(v_n, ' orden(es) re-evaluada(s).') AS Mensaje;

    SELECT c.id_os, os.numero, os.tipo, c.estado_anterior, c.estado_nuevo, c.alerta
    FROM   tmp_ssoma_cambios c
    JOIN   orden_servicio os ON os.id_os = c.id_os
    ORDER BY c.id_os;

    -- (una tabla temporal no puede abrirse dos veces en la misma consulta: un solo SELECT con SUM)
    SELECT v_n AS n_evaluadas,
           IFNULL(SUM(estado_anterior <> estado_nuevo), 0) AS n_cambios,
           IFNULL(SUM(alerta = 1), 0) AS n_alertas
    FROM   tmp_ssoma_cambios;

    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_reval;
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_cambios;
END$$

DELIMITER ;
