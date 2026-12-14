-- ============================================================
-- SP_EliminarRequisitoSsoma  (M10 SSOMA · HU-46 Catálogo de requisitos · escritura)
-- Borrado lógico (eliminado_en): el requisito desaparece del catálogo. Solo si NO está en uso; si lo está responde
-- «[409] El requisito está en uso. Solo puede inactivarse.» (HTTP 409) y se inactiva con PATCH estado = inactivo.
-- En uso = está en alguna celda de la matriz. (Las fases siguientes suman los expedientes del técnico, de TW y los documentos de proyecto.)
-- Acción ssoma_catalogo_gestionar. Resultados: 1 mensaje · 2 (id_requisito).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EliminarRequisitoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_EliminarRequisitoSsoma(
    IN p_id_usuario   BIGINT,
    IN p_id_requisito BIGINT
)
proc: BEGIN
    DECLARE v_nombre VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar el catálogo de requisitos SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT nombre INTO v_nombre FROM ssoma_requisito WHERE id_requisito = p_id_requisito AND eliminado_en IS NULL FOR UPDATE;
    IF v_nombre IS NULL THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Requisito no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    IF EXISTS (SELECT 1 FROM ssoma_requisito WHERE id_requisito = p_id_requisito AND es_sctr = 1) THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, '[409] El requisito SCTR se gestiona desde Pólizas SCTR: no se puede eliminar. Solo puede inactivarse.' AS Mensaje; LEAVE proc;
    END IF;

    IF EXISTS (SELECT 1 FROM ssoma_celda_matriz_requisito WHERE id_requisito = p_id_requisito) THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, '[409] El requisito está en uso. Solo puede inactivarse.' AS Mensaje; LEAVE proc;
    END IF;

    UPDATE ssoma_requisito SET eliminado_en = NOW(), modificado_por = p_id_usuario, modificado_en = NOW() WHERE id_requisito = p_id_requisito;
    INSERT INTO ssoma_requisito_historial (id_requisito, campo, valor_anterior, valor_nuevo, id_usuario)
    VALUES (p_id_requisito, 'eliminado', v_nombre, NULL, p_id_usuario);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Requisito eliminado.' AS Mensaje;
    SELECT p_id_requisito AS id_requisito;
END$$

DELIMITER ;
