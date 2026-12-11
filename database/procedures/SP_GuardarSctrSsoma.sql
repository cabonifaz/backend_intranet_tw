-- ============================================================
-- SP_GuardarSctrSsoma  (#4487 M10 SSOMA · Pólizas SCTR · escritura)
-- p_id_sctr = 0 → crea la póliza; > 0 → la edita. p_solo_validar = 1 → solo valida (la API lo llama antes de guardar el archivo).
-- p_ids_tecnicos: JSON [ids] con la lista COMPLETA de técnicos de la póliza: el SP calcula el diff (vincula los nuevos y
--   desvincula los que ya no están; desvincular no borra, deja desvinculado_en).
-- Archivo: obligatorio al crear; al editar es opcional (NULL = se mantiene el actual).
-- Reglas: proveedor obligatorio (hasta 200), N° de póliza opcional (hasta 60), fechas obligatorias con fin >= inicio, de 1 a 300
--   técnicos activos de Servicio Técnico o Metrología, observaciones hasta 500. No se edita una póliza anulada.
-- Después de guardar proyecta la póliza en el expediente de los técnicos afectados (SP_ProyectarSctrTecnicos).
-- Historial: alta · edicion (campos cambiados) · documento · tecnico_vinculado · tecnico_desvinculado.
-- Acción ssoma_expediente_gestionar.
-- Resultados: 1 mensaje · 2 (id_sctr, id_requisito_sctr, n_tecnicos, vinculados, desvinculados, estado). Con p_solo_validar = 1, solo el mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarSctrSsoma;

DELIMITER $$

CREATE PROCEDURE SP_GuardarSctrSsoma(
    IN p_id_usuario     BIGINT,
    IN p_id_sctr        BIGINT,
    IN p_proveedor      VARCHAR(250)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_numero_poliza  VARCHAR(100)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_fecha_inicio   DATE,
    IN p_fecha_fin      DATE,
    IN p_ids_tecnicos   JSON,
    IN p_observaciones  VARCHAR(600)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ruta           VARCHAR(500)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre_archivo VARCHAR(255)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_contenido VARCHAR(100)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tamano_bytes   BIGINT,
    IN p_solo_validar   TINYINT
)
proc: BEGIN
    DECLARE v_id         BIGINT;
    DECLARE v_proveedor  VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero     VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_obs        VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_n          INT DEFAULT 0;
    DECLARE v_validos    INT DEFAULT 0;
    DECLARE v_vinc       INT DEFAULT 0;
    DECLARE v_desv       INT DEFAULT 0;
    DECLARE v_req        BIGINT;
    DECLARE v_con_arch   TINYINT DEFAULT 0;
    -- Valores anteriores (edición)
    DECLARE v_existe     INT DEFAULT 0;
    DECLARE a_anulada    TINYINT;
    DECLARE a_proveedor  VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE a_numero     VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE a_inicio     DATE;
    DECLARE a_fin        DATE;
    DECLARE a_obs        VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE a_archivo    VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_in;
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_proy;
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_mejor;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para gestionar las pólizas SCTR.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_proveedor = NULLIF(TRIM(IFNULL(p_proveedor, '')), '');
    SET v_numero    = NULLIF(TRIM(IFNULL(p_numero_poliza, '')), '');
    SET v_obs       = NULLIF(TRIM(IFNULL(p_observaciones, '')), '');
    SET v_con_arch  = IF(NULLIF(TRIM(IFNULL(p_ruta, '')), '') IS NULL, 0, 1);

    IF IFNULL(p_id_sctr, 0) > 0 THEN
        SELECT COUNT(*), MAX(anulada), MAX(proveedor), MAX(numero_poliza), MAX(fecha_inicio), MAX(fecha_fin), MAX(observaciones), MAX(nombre_archivo)
        INTO   v_existe, a_anulada, a_proveedor, a_numero, a_inicio, a_fin, a_obs, a_archivo
        FROM   ssoma_sctr WHERE id_sctr = p_id_sctr;
        IF v_existe = 0 THEN
            SELECT 1 AS IdTipoMensaje, 'Póliza SCTR no encontrada.' AS Mensaje; LEAVE proc;
        END IF;
        IF a_anulada = 1 THEN
            SELECT 1 AS IdTipoMensaje, 'La póliza está anulada: no se puede editar.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    IF v_proveedor IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el proveedor (aseguradora).' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_proveedor) > 200 THEN
        SELECT 1 AS IdTipoMensaje, 'El proveedor puede tener hasta 200 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_numero, '')) > 60 THEN
        SELECT 1 AS IdTipoMensaje, 'El número de póliza puede tener hasta 60 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_obs, '')) > 500 THEN
        SELECT 1 AS IdTipoMensaje, 'Las observaciones pueden tener hasta 500 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha_inicio IS NULL OR p_fecha_fin IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Indica la fecha de inicio y la fecha de fin de la póliza.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha_fin < p_fecha_inicio THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha de fin no puede ser anterior a la fecha de inicio.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_ids_tecnicos IS NULL OR JSON_TYPE(p_ids_tecnicos) <> 'ARRAY' THEN
        SELECT 1 AS IdTipoMensaje, 'Envía la lista de técnicos de la póliza.' AS Mensaje; LEAVE proc;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_in;
    CREATE TEMPORARY TABLE tmp_sctr_in (id_tecnico BIGINT NOT NULL, PRIMARY KEY (id_tecnico));
    INSERT IGNORE INTO tmp_sctr_in (id_tecnico)
    SELECT jt.id FROM JSON_TABLE(p_ids_tecnicos, '$[*]' COLUMNS (id BIGINT PATH '$')) jt
    WHERE jt.id IS NOT NULL AND jt.id > 0;

    SELECT COUNT(*) INTO v_n FROM tmp_sctr_in;
    IF v_n = 0 OR v_n > 300 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_in;
        SELECT 1 AS IdTipoMensaje, IF(v_n = 0, 'Vincula al menos un técnico a la póliza.', 'Una póliza admite hasta 300 técnicos.') AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_validos
    FROM   tmp_sctr_in t
    JOIN   usuario u ON u.id_usuario = t.id_tecnico AND u.eliminado_en IS NULL AND u.estado = 'activo'
                    AND u.area IN ('servicio_tecnico', 'metrologia');
    IF v_validos < v_n THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_in;
        SELECT 1 AS IdTipoMensaje, 'Uno o más técnicos no están activos o no pertenecen a Servicio Técnico o Metrología.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF IFNULL(p_id_sctr, 0) = 0 AND v_con_arch = 0 AND IFNULL(p_solo_validar, 0) = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_in;
        SELECT 1 AS IdTipoMensaje, 'Adjunta el documento de sustento de la póliza.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_solo_validar, 0) = 1 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_sctr_in;
        SELECT 2 AS IdTipoMensaje, 'Validación correcta.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    IF IFNULL(p_id_sctr, 0) = 0 THEN
        INSERT INTO ssoma_sctr (proveedor, numero_poliza, fecha_inicio, fecha_fin, ruta_archivo, nombre_archivo, tipo_contenido,
                                tamano_bytes, observaciones, creado_por)
        VALUES (v_proveedor, v_numero, p_fecha_inicio, p_fecha_fin, p_ruta, p_nombre_archivo, p_tipo_contenido,
                IFNULL(p_tamano_bytes, 0), v_obs, p_id_usuario);
        SET v_id = LAST_INSERT_ID();

        INSERT INTO ssoma_sctr_historial (id_sctr, evento, detalle, id_usuario)
        VALUES (v_id, 'alta', LEFT(CONCAT(v_proveedor, IFNULL(CONCAT(' N° ', v_numero), ''), ' · del ',
                                          DATE_FORMAT(p_fecha_inicio, '%d/%m/%Y'), ' al ', DATE_FORMAT(p_fecha_fin, '%d/%m/%Y'),
                                          ' · documento ', p_nombre_archivo), 1000), p_id_usuario);
    ELSE
        SET v_id = p_id_sctr;
        SELECT id_sctr INTO v_id FROM ssoma_sctr WHERE id_sctr = p_id_sctr FOR UPDATE;

        UPDATE ssoma_sctr
        SET    proveedor = v_proveedor, numero_poliza = v_numero, fecha_inicio = p_fecha_inicio, fecha_fin = p_fecha_fin,
               observaciones = v_obs,
               ruta_archivo   = IF(v_con_arch = 1, p_ruta, ruta_archivo),
               nombre_archivo = IF(v_con_arch = 1, p_nombre_archivo, nombre_archivo),
               tipo_contenido = IF(v_con_arch = 1, p_tipo_contenido, tipo_contenido),
               tamano_bytes   = IF(v_con_arch = 1, IFNULL(p_tamano_bytes, 0), tamano_bytes),
               modificado_por = p_id_usuario, modificado_en = NOW()
        WHERE  id_sctr = v_id;

        INSERT INTO ssoma_sctr_historial (id_sctr, evento, detalle, id_usuario)
        SELECT v_id, c.evento, LEFT(c.detalle, 1000), p_id_usuario
        FROM (
            SELECT 'edicion' AS evento, CONCAT('Proveedor: ', a_proveedor, ' → ', v_proveedor) AS detalle, NOT (a_proveedor <=> v_proveedor) AS cambio UNION ALL
            SELECT 'edicion', CONCAT('N° de póliza: ', IFNULL(a_numero, '—'), ' → ', IFNULL(v_numero, '—')), NOT (a_numero <=> v_numero) UNION ALL
            SELECT 'edicion', CONCAT('Fecha de inicio: ', DATE_FORMAT(a_inicio, '%d/%m/%Y'), ' → ', DATE_FORMAT(p_fecha_inicio, '%d/%m/%Y')), NOT (a_inicio <=> p_fecha_inicio) UNION ALL
            SELECT 'edicion', CONCAT('Fecha de fin: ', DATE_FORMAT(a_fin, '%d/%m/%Y'), ' → ', DATE_FORMAT(p_fecha_fin, '%d/%m/%Y')), NOT (a_fin <=> p_fecha_fin) UNION ALL
            SELECT 'edicion', 'Observaciones actualizadas', NOT (a_obs <=> v_obs) UNION ALL
            SELECT 'documento', CONCAT('Documento: ', a_archivo, ' → ', IFNULL(p_nombre_archivo, '')), v_con_arch = 1
        ) c
        WHERE c.cambio = 1;
    END IF;

    -- Técnicos a recalcular: los que tenía + los nuevos (antes de tocar los vínculos)
    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_proy;
    CREATE TEMPORARY TABLE tmp_sctr_proy (id_tecnico BIGINT NOT NULL, PRIMARY KEY (id_tecnico));
    INSERT IGNORE INTO tmp_sctr_proy (id_tecnico)
    SELECT id_tecnico FROM ssoma_sctr_tecnico WHERE id_sctr = v_id AND desvinculado_en IS NULL;
    INSERT IGNORE INTO tmp_sctr_proy (id_tecnico) SELECT id_tecnico FROM tmp_sctr_in;

    -- Desvincular los que ya no están
    INSERT INTO ssoma_sctr_historial (id_sctr, evento, id_tecnico, detalle, id_usuario)
    SELECT v_id, 'tecnico_desvinculado', v.id_tecnico, TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), p_id_usuario
    FROM   ssoma_sctr_tecnico v
    LEFT JOIN usuario u ON u.id_usuario = v.id_tecnico
    WHERE  v.id_sctr = v_id AND v.desvinculado_en IS NULL
      AND  NOT EXISTS (SELECT 1 FROM tmp_sctr_in t WHERE t.id_tecnico = v.id_tecnico);
    SET v_desv = ROW_COUNT();

    UPDATE ssoma_sctr_tecnico v
    LEFT JOIN tmp_sctr_in t ON t.id_tecnico = v.id_tecnico
    SET    v.desvinculado_en = NOW(), v.desvinculado_por = p_id_usuario
    WHERE  v.id_sctr = v_id AND v.desvinculado_en IS NULL AND t.id_tecnico IS NULL;

    -- Vincular los nuevos
    INSERT INTO ssoma_sctr_historial (id_sctr, evento, id_tecnico, detalle, id_usuario)
    SELECT v_id, 'tecnico_vinculado', t.id_tecnico, TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), p_id_usuario
    FROM   tmp_sctr_in t
    LEFT JOIN usuario u ON u.id_usuario = t.id_tecnico
    WHERE  NOT EXISTS (SELECT 1 FROM ssoma_sctr_tecnico v WHERE v.id_sctr = v_id AND v.id_tecnico = t.id_tecnico AND v.desvinculado_en IS NULL);
    SET v_vinc = ROW_COUNT();

    INSERT INTO ssoma_sctr_tecnico (id_sctr, id_tecnico, vinculado_por)
    SELECT v_id, t.id_tecnico, p_id_usuario
    FROM   tmp_sctr_in t
    WHERE  NOT EXISTS (SELECT 1 FROM ssoma_sctr_tecnico v WHERE v.id_sctr = v_id AND v.id_tecnico = t.id_tecnico AND v.desvinculado_en IS NULL);

    CALL SP_ProyectarSctrTecnicos(p_id_usuario);

    COMMIT;

    SELECT MIN(id_requisito) INTO v_req FROM ssoma_requisito WHERE es_sctr = 1 AND eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, IF(IFNULL(p_id_sctr, 0) = 0, 'Póliza SCTR registrada.', 'Póliza SCTR actualizada.') AS Mensaje;
    SELECT v_id AS id_sctr, v_req AS id_requisito_sctr, v_n AS n_tecnicos, v_vinc AS vinculados, v_desv AS desvinculados,
           CASE FN_EstadoVigenciaSsoma(p_fecha_fin) WHEN 'vencido' THEN 'vencida' ELSE FN_EstadoVigenciaSsoma(p_fecha_fin) END AS estado;

    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_in;
    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_proy;
END$$

DELIMITER ;
