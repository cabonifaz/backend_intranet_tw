-- ============================================================
-- SP_GuardarEnsayosEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 3 · escritura)
-- Ensayos y Calibración del equipo evaluado: pesaje (linealidad) y excentricidad. La app envía SOLO la carga (L) y la indicación (I); aquí se calcula el error
-- (E = I − L), el EMP (SP_EmpEnsayoMovil) y la conformidad (|E| ≤ EMP): nunca se confía en lo que la app mostró. Misma lógica que SP_GuardarEnsayosMovil.
--   - Acceso: SP_ContextoEvaluacionEquipoMovil + variables ambientales guardadas. El equipo debe tener clase de exactitud y e para poder evaluarse.
--   - p_json = {"pesaje":[{"carga":..,"indicacion":..}], "excentricidad":[{"carga":..,"lecturas":[..]}], "posiciones":n (opcional)}. Cada guardado REEMPLAZA las lecturas.
--   - Error crítico = una lectura fuera del EMP. Se guarda igual (borrador); para FINALIZAR hay que corregirlo o aceptarlo con un motivo (3 a 300 caracteres).
--   - p_finalizar = 1 exige pesaje y excentricidad completos; guardar de nuevo sin finalizar reabre la etapa. Con el informe ya generado no se modifica nada.
--   - No hay OS: el aviso por error crítico no se envía (el motivo queda en el informe para Jefatura).
-- Resultados: 1 mensaje; 2 (id_informe_eval, criticos, finalizado).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarEnsayosEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarEnsayosEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_forma         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_json          LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_motivo        VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_finalizar     TINYINT,
    IN p_tipo_equipo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_cantidad_celdas INT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_forma    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo     VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_motivo   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pos_req  INT;
    DECLARE v_pos_json INT DEFAULT 0;
    DECLARE v_dec      INT DEFAULT NULL;
    DECLARE v_n        INT DEFAULT 0;
    DECLARE v_i        INT DEFAULT 0;
    DECLARE v_fila     BIGINT;
    DECLARE v_carga    DECIMAL(14,4);
    DECLARE v_emp      DECIMAL(14,4);
    DECLARE v_n_pes    INT DEFAULT 0;
    DECLARE v_n_ecc    INT DEFAULT 0;
    DECLARE v_incompl  INT DEFAULT 0;
    DECLARE v_invalid  INT DEFAULT 0;
    DECLARE v_criticos INT DEFAULT 0;
    DECLARE v_err_max  DECIMAL(14,4) DEFAULT NULL;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_vars     TINYINT DEFAULT 0;
    DECLARE v_final    TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_forma = LOWER(TRIM(IFNULL(p_forma, 'rectangular')));
    IF v_forma NOT IN ('rectangular', 'circular', 'triangular') THEN
        SELECT 1 AS IdTipoMensaje, 'La forma del plato no es válida.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_tipo = NULLIF(LOWER(TRIM(IFNULL(p_tipo_equipo, ''))), '');
    IF v_tipo IS NOT NULL AND v_tipo NOT IN ('laboratorio', 'sobremesa', 'unicelda', 'plataforma', 'camiones', 'determinadora', 'otros') THEN
        SELECT 1 AS IdTipoMensaje, 'El tipo de equipo no es válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_cantidad_celdas IS NOT NULL AND (p_cantidad_celdas < 1 OR p_cantidad_celdas > 12) THEN
        SELECT 1 AS IdTipoMensaje, 'La cantidad de celdas debe estar entre 1 y 12.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_pos_req = IF(v_forma = 'triangular', 4, 5);
    IF p_json IS NULL OR NOT JSON_VALID(p_json) OR CHAR_LENGTH(p_json) > 30000 THEN
        SELECT 1 AS IdTipoMensaje, 'Las lecturas enviadas no son válidas.' AS Mensaje; LEAVE proc;
    END IF;
    IF JSON_EXTRACT(p_json, '$.posiciones') IS NOT NULL AND JSON_TYPE(JSON_EXTRACT(p_json, '$.posiciones')) <> 'NULL' THEN
        SET v_pos_json = IFNULL(CAST(JSON_UNQUOTE(JSON_EXTRACT(p_json, '$.posiciones')) AS SIGNED), 0);
        IF v_pos_json < 1 OR v_pos_json > 12 THEN
            SELECT 1 AS IdTipoMensaje, 'Las posiciones de excentricidad deben estar entre 1 y 12.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_pos_req = v_pos_json;
    END IF;
    SET v_motivo = NULLIF(TRIM(IFNULL(p_motivo, '')), '');
    IF v_motivo IS NOT NULL AND (CHAR_LENGTH(v_motivo) < 3 OR CHAR_LENGTH(v_motivo) > 300) THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo debe tener entre 3 y 300 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NULL AND (v_clase IS NULL OR v_e IS NULL OR v_e <= 0) THEN
        SET v_msg = 'El equipo no tiene clase de exactitud o división e registradas: complétalas en la ficha del equipo para evaluar el ensayo.';
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;
    SELECT IF(i.temperatura_c IS NOT NULL AND i.humedad_pct IS NOT NULL, 1, 0) INTO v_vars FROM evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;
    IF v_vars = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Primero registra las variables ambientales: Ensayos y Calibración se habilita al guardarlas.' AS Mensaje; LEAVE proc;
    END IF;

    -- ── Lecturas que llegan ─────────────────────────────────────────────────────────────────────
    DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
    CREATE TEMPORARY TABLE tmp_ens_ev_filas (
        id INT NOT NULL AUTO_INCREMENT, tipo VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, grupo INT NULL, pos INT NULL,
        carga DECIMAL(14,4) NULL, ind DECIMAL(14,4) NULL, emp DECIMAL(14,4) NULL, err DECIMAL(14,4) NULL, res VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        PRIMARY KEY (id));

    INSERT INTO tmp_ens_ev_filas (tipo, grupo, pos, carga, ind)
    SELECT 'pesaje', NULL, jt.n, jt.carga, jt.ind
    FROM   JSON_TABLE(p_json, '$.pesaje[*]' COLUMNS (
               n FOR ORDINALITY,
               carga DECIMAL(14,4) PATH '$.carga'      NULL ON EMPTY NULL ON ERROR,
               ind   DECIMAL(14,4) PATH '$.indicacion' NULL ON EMPTY NULL ON ERROR)) jt;

    INSERT INTO tmp_ens_ev_filas (tipo, grupo, pos, carga, ind)
    SELECT 'excentricidad', jt.g, jt.pos, jt.carga, jt.ind
    FROM   JSON_TABLE(p_json, '$.excentricidad[*]' COLUMNS (
               g FOR ORDINALITY,
               carga DECIMAL(14,4) PATH '$.carga' NULL ON EMPTY NULL ON ERROR,
               NESTED PATH '$.lecturas[*]' COLUMNS (
                   pos FOR ORDINALITY,
                   ind DECIMAL(14,4) PATH '$' NULL ON EMPTY NULL ON ERROR))) jt
    WHERE  jt.pos IS NOT NULL;

    SELECT COUNT(*) INTO v_n FROM tmp_ens_ev_filas;
    SELECT COUNT(*) INTO v_n_pes FROM tmp_ens_ev_filas WHERE tipo = 'pesaje';
    SELECT COUNT(DISTINCT grupo) INTO v_n_ecc FROM tmp_ens_ev_filas WHERE tipo = 'excentricidad';

    SELECT COUNT(*) INTO v_invalid
    FROM   tmp_ens_ev_filas
    WHERE  carga IS NULL OR carga <= 0 OR carga > 100000000 OR (ind IS NOT NULL AND (ind < 0 OR ind > 100000000))
        OR (tipo = 'pesaje' AND pos > 12) OR (tipo = 'excentricidad' AND (grupo > 10 OR pos > v_pos_req));
    IF v_n = 0 OR v_n_pes > 12 OR v_n_ecc > 10 OR v_invalid > 0 THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
        SELECT 1 AS IdTipoMensaje,
               IF(v_n = 0, 'No hay lecturas para guardar.',
                  'Revisa las lecturas: cada carga debe ser mayor que 0, las indicaciones no pueden ser negativas y no se aceptan más de 12 cargas de pesaje, 10 de excentricidad ni posiciones fuera del plato.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- La indicación I admite como máximo los decimales de d y e del equipo
    SET v_dec = IF(v_e IS NULL AND v_d IS NULL, NULL,
                   GREATEST(IF(v_e IS NULL, 0, CHAR_LENGTH(SUBSTRING_INDEX(TRIM(TRAILING '0' FROM CAST(v_e AS CHAR)), '.', -1))),
                     IF(v_d IS NULL, 0, CHAR_LENGTH(SUBSTRING_INDEX(TRIM(TRAILING '0' FROM CAST(v_d AS CHAR)), '.', -1)))));
    IF v_dec IS NOT NULL AND (SELECT COUNT(*) FROM tmp_ens_ev_filas WHERE ind IS NOT NULL AND ind <> TRUNCATE(ind, v_dec)) > 0 THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
        SELECT 1 AS IdTipoMensaje, IF(v_dec = 0, 'La división de verificación del equipo es un número entero: la indicación "I" no admite decimales.',
                      CONCAT('La indicación "I" admite hasta ', v_dec, IF(v_dec = 1, ' decimal', ' decimales'), ' (los que tienen d y e del equipo).')) AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── EMP, error y conformidad: aquí, una sola vez ───────────────────────────────────────────
    WHILE v_i < v_n DO
        SELECT id, carga INTO v_fila, v_carga FROM tmp_ens_ev_filas ORDER BY id LIMIT 1 OFFSET v_i;
        CALL SP_EmpEnsayoMovil(v_clase, v_e, v_carga, v_emp);
        UPDATE tmp_ens_ev_filas SET emp = v_emp WHERE id = v_fila;
        SET v_i = v_i + 1;
    END WHILE;
    UPDATE tmp_ens_ev_filas
    SET    err = IF(ind IS NULL, NULL, ind - carga),
           res = IF(ind IS NULL OR emp IS NULL, NULL, IF(ABS(ind - carga) <= emp, 'conforme', 'no_conforme'));

    SELECT COUNT(*) INTO v_criticos FROM tmp_ens_ev_filas WHERE res = 'no_conforme';
    SELECT MAX(ABS(err)) INTO v_err_max FROM tmp_ens_ev_filas WHERE tipo = 'pesaje';

    -- Completitud (para finalizar): todo con indicación y cada carga de excentricidad con todas sus posiciones
    SELECT COUNT(*) INTO v_incompl FROM tmp_ens_ev_filas WHERE ind IS NULL;
    IF v_n_pes = 0 OR v_n_ecc = 0 THEN SET v_incompl = v_incompl + 1; END IF;
    SELECT COUNT(*) INTO v_invalid
    FROM  (SELECT grupo, COUNT(*) AS c FROM tmp_ens_ev_filas WHERE tipo = 'excentricidad' GROUP BY grupo HAVING COUNT(*) <> v_pos_req) x;
    SET v_incompl = v_incompl + v_invalid;

    IF p_finalizar = 1 THEN
        IF v_incompl > 0 THEN
            ROLLBACK;
            DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
            SELECT 1 AS IdTipoMensaje, 'Completa todas las lecturas de pesaje y de excentricidad (todas las posiciones de cada carga) antes de finalizar el ensayo.' AS Mensaje;
            LEAVE proc;
        END IF;
        IF v_criticos > 0 AND v_motivo IS NULL THEN
            ROLLBACK;
            DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
            SELECT 1 AS IdTipoMensaje, 'Hay un error crítico: corrige la lectura, repite el ensayo o usa "Guardar de todas formas" con un motivo.' AS Mensaje;
            LEAVE proc;
        END IF;
        SET v_final = 1;
    END IF;

    UPDATE evaluacion_equipo_ensayo
    SET    eliminado_en = NOW(), eliminado_por = p_id_usuario
    WHERE  id_informe_eval = v_informe AND eliminado_en IS NULL;

    INSERT INTO evaluacion_equipo_ensayo (id_informe_eval, tipo, grupo, orden, carga, lectura, error, tolerancia, resultado, critico, creado_por)
    SELECT v_informe, t.tipo, t.grupo, t.pos, t.carga, t.ind, t.err, t.emp, t.res, IF(t.res = 'no_conforme', 1, 0), p_id_usuario
    FROM   tmp_ens_ev_filas t
    ORDER BY t.id;

    UPDATE evaluacion_equipo_informe
    SET    forma_plato = v_forma,
           tipo_equipo = IFNULL(v_tipo, tipo_equipo),
           cantidad_celdas = IF(v_tipo IS NULL, cantidad_celdas, IF(v_tipo = 'camiones', p_cantidad_celdas, NULL)),
           error_critico_motivo = IF(v_criticos > 0, v_motivo, NULL),
           criticos = v_criticos,
           ensayos_finalizado_en = IF(v_final = 1, NOW(), NULL),
           ensayos_por_recalcular = 0,
           error_maximo = v_err_max,
           id_tecnico = p_id_usuario,
           modificado_por = p_id_usuario
    WHERE  id_informe_eval = v_informe;
    CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('evaluacion_equipo', v_informe, IF(v_final = 1, 'finalizar_ensayos', 'guardar_ensayos'), NULL, IF(v_final = 1, 'finalizado', 'borrador'),
            LEFT(CONCAT(IF(v_final = 1, 'Ensayos finalizados', 'Ensayos guardados'), ' de ', v_nombre, ' (', v_numero, '): ', v_n_pes, ' cargas de pesaje, ', v_n_ecc,
                        ' de excentricidad, ', v_criticos, ' fuera del EMP', IF(v_criticos > 0 AND v_motivo IS NOT NULL, CONCAT('. Motivo: ', v_motivo), '')), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo, 'criticos', v_criticos, 'clase', v_clase, 'e', v_e));

    COMMIT;
    DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;

    SELECT 2 AS IdTipoMensaje,
           IF(v_final = 1, 'Ensayo finalizado.', IF(v_criticos > 0 AND v_motivo IS NOT NULL, 'Ensayo guardado con error crítico.', 'Ensayo guardado.')) AS Mensaje;
    SELECT v_informe AS id_informe_eval, v_criticos AS criticos, v_final AS finalizado;
END$$

DELIMITER ;
