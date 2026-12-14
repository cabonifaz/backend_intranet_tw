-- ============================================================
-- SP_GuardarRequisitoSsoma  (M10 SSOMA · HU-46 Catálogo de requisitos · escritura)
-- p_id_requisito = 0 → crea (POST); > 0 → edita (PATCH): los parámetros NULL no cambian el campo. p_descripcion '' la borra.
-- Reglas (tipo 1 → HTTP 400; con el prefijo «[409] » → HTTP 409):
--   · nombre obligatorio (hasta 200), sin repetir entre los requisitos no eliminados (sin distinguir mayúsculas ni tildes)
--   · tipo personal | proyecto | empresa; área ssoma | contabilidad; proyecto y empresa solo con área ssoma
--   · con vigencia: vigencia_meses de 1 a 120; sin vigencia: vigencia_meses queda NULL
--   · estado activo | inactivo
--   · [409] no se puede cambiar el tipo ni el área si el requisito está en uso (en alguna celda de la matriz)
-- Historial: una fila por campo que cambió (en el alta, una fila 'alta'). Acción ssoma_catalogo_gestionar.
-- #4487 (11/12/2026): el requisito SCTR (es_sctr = 1) es especial: sigue siendo de tipo personal y con vigencia (la da la póliza).
--   Se puede cambiar nombre, área, descripción y estado. Se devuelve es_sctr.
-- Resultados: 1 mensaje · 2 el requisito guardado (mismas columnas que SP_ListarRequisitosSsoma).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarRequisitoSsoma;

DELIMITER $$

CREATE PROCEDURE SP_GuardarRequisitoSsoma(
    IN p_id_usuario     BIGINT,
    IN p_id_requisito   BIGINT,
    IN p_nombre         VARCHAR(250)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo           VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_area           VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tiene_vigencia TINYINT,
    IN p_vigencia_meses INT,
    IN p_descripcion    VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_estado         VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_id       BIGINT;
    DECLARE v_nombre   VARCHAR(250)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo     VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area     VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_vig      TINYINT;
    DECLARE v_meses    INT;
    DECLARE v_desc     VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    -- Valores anteriores (edición)
    DECLARE a_nombre   VARCHAR(200)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE a_tipo     VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE a_area     VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE a_vig      TINYINT;
    DECLARE a_meses    INT;
    DECLARE a_desc     VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE a_estado   VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_existe   INT DEFAULT 0;
    DECLARE v_en_uso   INT DEFAULT 0;
    DECLARE a_sctr     TINYINT DEFAULT 0;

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

    IF IFNULL(p_id_requisito, 0) > 0 THEN
        SELECT COUNT(*), MAX(nombre), MAX(tipo), MAX(area_responsable), MAX(tiene_vigencia), MAX(vigencia_meses), MAX(descripcion), MAX(estado),
               IFNULL(MAX(es_sctr), 0)
        INTO   v_existe, a_nombre, a_tipo, a_area, a_vig, a_meses, a_desc, a_estado, a_sctr
        FROM   ssoma_requisito WHERE id_requisito = p_id_requisito AND eliminado_en IS NULL FOR UPDATE;
        IF v_existe = 0 THEN
            ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Requisito no encontrado.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    -- Valores finales: lo enviado o, en la edición, lo que ya tenía
    SET v_nombre = IFNULL(NULLIF(TRIM(p_nombre), ''), a_nombre);
    SET v_tipo   = IFNULL(NULLIF(LOWER(TRIM(p_tipo)), ''), a_tipo);
    SET v_area   = IFNULL(NULLIF(LOWER(TRIM(p_area)), ''), a_area);
    SET v_vig    = IFNULL(p_tiene_vigencia, IFNULL(a_vig, 0));
    SET v_meses  = IF(v_vig = 1, IFNULL(p_vigencia_meses, a_meses), NULL);
    SET v_desc   = IF(p_descripcion IS NULL, a_desc, NULLIF(TRIM(p_descripcion), ''));
    SET v_estado = IFNULL(NULLIF(LOWER(TRIM(p_estado)), ''), IFNULL(a_estado, 'activo'));

    IF v_nombre IS NULL THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'El nombre es obligatorio.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_nombre) > 200 THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'El nombre puede tener hasta 200 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_tipo IS NULL OR v_tipo NOT IN ('personal', 'proyecto', 'empresa') THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Tipo no válido: use personal, proyecto o empresa.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_area IS NULL OR v_area NOT IN ('ssoma', 'contabilidad') THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Área responsable no válida: use ssoma o contabilidad.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_tipo IN ('proyecto', 'empresa') AND v_area <> 'ssoma' THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Los requisitos de proyecto y de empresa son responsabilidad de SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_vig = 1 AND (v_meses IS NULL OR v_meses < 1 OR v_meses > 120) THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Indica la vigencia en meses (de 1 a 120).' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_desc, '')) > 1000 THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'La descripción puede tener hasta 1000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_estado NOT IN ('activo', 'inactivo') THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Estado no válido: use activo o inactivo.' AS Mensaje; LEAVE proc;
    END IF;
    IF a_sctr = 1 AND (v_tipo <> 'personal' OR v_vig <> 1) THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, '[409] El requisito SCTR se gestiona desde Pólizas SCTR: debe seguir siendo de tipo personal y con vigencia.' AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM ssoma_requisito WHERE eliminado_en IS NULL AND nombre = v_nombre AND id_requisito <> IFNULL(p_id_requisito, 0)) THEN
        ROLLBACK; SELECT 1 AS IdTipoMensaje, 'Ya existe un requisito con ese nombre.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_id_requisito, 0) > 0 AND (v_tipo <> a_tipo OR v_area <> a_area) THEN
        SELECT COUNT(*) INTO v_en_uso FROM ssoma_celda_matriz_requisito WHERE id_requisito = p_id_requisito;
        IF v_en_uso > 0 THEN
            ROLLBACK; SELECT 1 AS IdTipoMensaje, '[409] El requisito está en uso en la matriz: no se puede cambiar el tipo ni el área.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    IF IFNULL(p_id_requisito, 0) = 0 THEN
        INSERT INTO ssoma_requisito (nombre, tipo, area_responsable, tiene_vigencia, vigencia_meses, descripcion, estado, creado_por)
        VALUES (v_nombre, v_tipo, v_area, v_vig, v_meses, v_desc, v_estado, p_id_usuario);
        SET v_id = LAST_INSERT_ID();
        INSERT INTO ssoma_requisito_historial (id_requisito, campo, valor_anterior, valor_nuevo, id_usuario)
        VALUES (v_id, 'alta', NULL, v_nombre, p_id_usuario);
    ELSE
        SET v_id = p_id_requisito;
        UPDATE ssoma_requisito
        SET    nombre = v_nombre, tipo = v_tipo, area_responsable = v_area, tiene_vigencia = v_vig, vigencia_meses = v_meses,
               descripcion = v_desc, estado = v_estado, modificado_por = p_id_usuario, modificado_en = NOW()
        WHERE  id_requisito = v_id;

        INSERT INTO ssoma_requisito_historial (id_requisito, campo, valor_anterior, valor_nuevo, id_usuario)
        SELECT v_id, c.campo, c.anterior, c.nuevo, p_id_usuario
        FROM (
            SELECT 'nombre' AS campo, a_nombre AS anterior, v_nombre AS nuevo UNION ALL
            SELECT 'tipo', a_tipo, v_tipo UNION ALL
            SELECT 'area_responsable', a_area, v_area UNION ALL
            SELECT 'tiene_vigencia', IF(a_vig = 1, 'sí', 'no'), IF(v_vig = 1, 'sí', 'no') UNION ALL
            SELECT 'vigencia_meses', CAST(a_meses AS CHAR), CAST(v_meses AS CHAR) UNION ALL
            SELECT 'descripcion', a_desc, v_desc UNION ALL
            SELECT 'estado', a_estado, v_estado
        ) c
        WHERE NOT (c.anterior <=> c.nuevo);
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(IFNULL(p_id_requisito, 0) = 0, 'Requisito creado.', 'Requisito actualizado.') AS Mensaje;

    SELECT r.id_requisito, r.nombre, r.tipo, r.area_responsable, r.tiene_vigencia, r.vigencia_meses, r.descripcion, r.estado,
           (SELECT COUNT(*) FROM ssoma_celda_matriz_requisito cm WHERE cm.id_requisito = r.id_requisito) AS n_celdas,
           IF(EXISTS (SELECT 1 FROM ssoma_celda_matriz_requisito cm WHERE cm.id_requisito = r.id_requisito), 1, 0) AS en_uso,
           NULLIF(TRIM(CONCAT(IFNULL(uc.nombre, ''), ' ', IFNULL(uc.apellido, ''))), '') AS creado_por, r.creado_en,
           NULLIF(TRIM(CONCAT(IFNULL(um.nombre, ''), ' ', IFNULL(um.apellido, ''))), '') AS modificado_por, r.modificado_en,
           r.es_sctr
    FROM ssoma_requisito r
    LEFT JOIN usuario uc ON uc.id_usuario = r.creado_por
    LEFT JOIN usuario um ON um.id_usuario = r.modificado_por
    WHERE r.id_requisito = v_id;
END$$

DELIMITER ;
