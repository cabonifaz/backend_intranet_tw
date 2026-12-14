-- ============================================================
-- SP_AnularSctrSsoma  (#4487 M10 SSOMA · Pólizas SCTR · escritura)
-- Anula la póliza (borrado lógico: anulada = 1, con motivo y auditoría). Los vínculos con los técnicos se conservan como
-- histórico, pero la póliza deja de contar: se recalcula el documento SCTR de sus técnicos (SP_ProyectarSctrTecnicos), que
-- quedan faltantes salvo que tengan otra póliza vigente.
-- Motivo obligatorio (de 5 a 500 caracteres). Acción ssoma_expediente_gestionar.
-- Resultados: 1 mensaje · 2 (id_sctr, id_requisito_sctr, tecnicos_afectados).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AnularSctrSsoma;

DELIMITER $$

CREATE PROCEDURE SP_AnularSctrSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_sctr    BIGINT,
    IN p_motivo     VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_anulada TINYINT DEFAULT NULL;
    DECLARE v_motivo  VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_n       INT DEFAULT 0;
    DECLARE v_req     BIGINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_proy;
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_mejor;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar las pólizas SCTR.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_motivo = NULLIF(TRIM(IFNULL(p_motivo, '')), '');
    IF v_motivo IS NULL OR CHAR_LENGTH(v_motivo) < 5 OR CHAR_LENGTH(v_motivo) > 500 THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo de la anulación (de 5 a 500 caracteres).' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT anulada INTO v_anulada FROM ssoma_sctr WHERE id_sctr = p_id_sctr FOR UPDATE;
    IF v_anulada IS NULL THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Póliza SCTR no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_anulada = 1 THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'La póliza ya está anulada.' AS Mensaje; LEAVE proc;
    END IF;

    UPDATE ssoma_sctr
    SET    anulada = 1, motivo_anulacion = v_motivo, anulado_por = p_id_usuario, anulado_en = NOW(),
           modificado_por = p_id_usuario, modificado_en = NOW()
    WHERE  id_sctr = p_id_sctr;

    INSERT INTO ssoma_sctr_historial (id_sctr, evento, detalle, id_usuario)
    VALUES (p_id_sctr, 'anulacion', v_motivo, p_id_usuario);

    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_proy;
    CREATE TEMPORARY TABLE tmp_sctr_proy (id_tecnico BIGINT NOT NULL, PRIMARY KEY (id_tecnico));
    INSERT IGNORE INTO tmp_sctr_proy (id_tecnico)
    SELECT id_tecnico FROM ssoma_sctr_tecnico WHERE id_sctr = p_id_sctr AND desvinculado_en IS NULL;
    SELECT COUNT(*) INTO v_n FROM tmp_sctr_proy;

    CALL SP_ProyectarSctrTecnicos(p_id_usuario);

    COMMIT;

    SELECT MIN(id_requisito) INTO v_req FROM ssoma_requisito WHERE es_sctr = 1 AND eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'Póliza SCTR anulada.' AS Mensaje;
    SELECT p_id_sctr AS id_sctr, v_req AS id_requisito_sctr, v_n AS tecnicos_afectados;

    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_proy;
END$$

DELIMITER ;
