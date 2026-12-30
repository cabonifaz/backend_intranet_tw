-- Migración 174 — Previsualizar ensayos del Supervisor (Mód 12 Revisión Técnica).
-- Al editar el informe original, el Supervisor cambia sólo Carga (L) y Lectura (I) de cada ensayo;
-- el servidor recalcula Error (E = I − L), EMP (SP_EmpEnsayoMovil) y Conformidad (|E| ≤ EMP),
-- más resultadoGlobal (fuera si hay algún crítico) y errorMaximo del informe. Sin persistir.
-- Permiso: rt_editar.

DROP PROCEDURE IF EXISTS SP_PrevisualizarEnsayosInformeRt;

DELIMITER $$

CREATE PROCEDURE SP_PrevisualizarEnsayosInformeRt(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT,
    IN p_json       LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_id_equipo  BIGINT;
    DECLARE v_clase      VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_d_txt      VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_e_txt      VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_d          DECIMAL(14,4);
    DECLARE v_e          DECIMAL(14,4);
    DECLARE v_n          INT DEFAULT 0;
    DECLARE v_i          INT DEFAULT 0;
    DECLARE v_fila       INT;
    DECLARE v_carga      DECIMAL(14,4);
    DECLARE v_emp        DECIMAL(14,4);
    DECLARE v_criticos   INT DEFAULT 0;
    DECLARE v_err_max    DECIMAL(14,4) DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_prev_ens;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_editar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para editar informes.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_id_informe IS NULL OR p_id_informe <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Informe no indicado.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_json IS NULL OR NOT JSON_VALID(p_json) OR CHAR_LENGTH(p_json) > 50000 THEN
        SELECT 1 AS IdTipoMensaje, 'Las lecturas enviadas no son válidas.' AS Mensaje; LEAVE proc;
    END IF;

    -- Equipo del informe
    SELECT it.id_equipo INTO v_id_equipo
    FROM   informe_tecnico it
    WHERE  it.id_informe = p_id_informe AND it.eliminado_en IS NULL
    LIMIT 1;
    IF v_id_equipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o fue eliminado.' AS Mensaje; LEAVE proc;
    END IF;

    -- Clase de exactitud + e (división de verificación). Mismo parseo de SP_ContextoEnsayoMovil.
    SELECT UPPER(NULLIF(TRIM(ec.clase_exactitud), '')),
           ec.division_minima,
           IF(ec.division_verif_igual = 1, NULL, ec.division_verif)
    INTO   v_clase, v_d_txt, v_e_txt
    FROM   equipo_cliente ec WHERE ec.id_equipo = v_id_equipo;

    SET v_d = CAST(NULLIF(REGEXP_SUBSTR(
        IF(REGEXP_LIKE(TRIM(IFNULL(v_d_txt, '')), '^[0-9]+,[0-9]{1,2}([^0-9]|$)'),
           REPLACE(v_d_txt, ',', '.'),
           REPLACE(REPLACE(IFNULL(v_d_txt, ''), ',', ''), ' ', '')),
        '[0-9]+(\\.[0-9]+)?'), '') AS DECIMAL(14,4));
    SET v_e = CAST(NULLIF(REGEXP_SUBSTR(
        IF(REGEXP_LIKE(TRIM(IFNULL(v_e_txt, '')), '^[0-9]+,[0-9]{1,2}([^0-9]|$)'),
           REPLACE(v_e_txt, ',', '.'),
           REPLACE(REPLACE(IFNULL(v_e_txt, ''), ',', ''), ' ', '')),
        '[0-9]+(\\.[0-9]+)?'), '') AS DECIMAL(14,4));
    SET v_e = COALESCE(v_e, v_d);

    -- ── Filas que llegan ──────────────────────────────────────────────────
    DROP TEMPORARY TABLE IF EXISTS tmp_prev_ens;
    CREATE TEMPORARY TABLE tmp_prev_ens (
        id        INT NOT NULL AUTO_INCREMENT,
        id_ensayo BIGINT NULL,
        tipo      VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        punto     VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        carga     DECIMAL(14,4) NULL,
        lectura   DECIMAL(14,4) NULL,
        error     DECIMAL(14,4) NULL,
        emp       DECIMAL(14,4) NULL,
        resultado VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        critico   TINYINT DEFAULT 0,
        PRIMARY KEY (id)
    );

    INSERT INTO tmp_prev_ens (id_ensayo, tipo, punto, carga, lectura)
    SELECT jt.id_ensayo, jt.tipo, jt.punto, jt.carga, jt.lectura
    FROM   JSON_TABLE(p_json, '$.ensayos[*]' COLUMNS (
               id_ensayo BIGINT       PATH '$.idEnsayo' NULL ON EMPTY NULL ON ERROR,
               tipo      VARCHAR(15)  PATH '$.tipo'     NULL ON EMPTY NULL ON ERROR,
               punto     VARCHAR(60)  PATH '$.punto'    NULL ON EMPTY NULL ON ERROR,
               carga     DECIMAL(14,4) PATH '$.carga'    NULL ON EMPTY NULL ON ERROR,
               lectura   DECIMAL(14,4) PATH '$.lectura'  NULL ON EMPTY NULL ON ERROR
           )) jt;

    SELECT COUNT(*) INTO v_n FROM tmp_prev_ens;

    -- EMP, error y conformidad fila por fila
    WHILE v_i < v_n DO
        SELECT id, carga INTO v_fila, v_carga FROM tmp_prev_ens ORDER BY id LIMIT 1 OFFSET v_i;
        CALL SP_EmpEnsayoMovil(v_clase, v_e, v_carga, v_emp);
        UPDATE tmp_prev_ens SET emp = v_emp WHERE id = v_fila;
        SET v_i = v_i + 1;
    END WHILE;
    UPDATE tmp_prev_ens
    SET    error     = IF(lectura IS NULL OR carga IS NULL, NULL, lectura - carga),
           resultado = IF(lectura IS NULL OR carga IS NULL OR emp IS NULL, NULL,
                          IF(ABS(lectura - carga) <= emp, 'conforme', 'no_conforme')),
           critico   = IF(lectura IS NULL OR carga IS NULL OR emp IS NULL, 0,
                          IF(ABS(lectura - carga) > emp, 1, 0));

    SELECT COUNT(*) INTO v_criticos FROM tmp_prev_ens WHERE resultado = 'no_conforme';
    SELECT MAX(ABS(error)) INTO v_err_max FROM tmp_prev_ens WHERE tipo = 'pesaje';

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- Resultset 1: filas recalculadas (orden preserva el input)
    SELECT id_ensayo, tipo, punto, carga, lectura, error, emp AS tolerancia, resultado, critico
    FROM   tmp_prev_ens ORDER BY id;

    -- Resultset 2: resumen de cabecera
    SELECT IF(v_criticos > 0, 'fuera', 'dentro') AS resultado_global,
           v_err_max AS error_maximo,
           v_criticos AS criticos,
           v_clase AS clase_equipo,
           v_e AS e_equipo;

    DROP TEMPORARY TABLE IF EXISTS tmp_prev_ens;
END$$

DELIMITER ;
