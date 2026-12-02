-- ============================================================
-- SP_GuardarCeldaMatrizSsoma  (M10 SSOMA · HU-47 Matriz Cliente × Servicio · escritura)
-- Reemplaza los requisitos de la celda (cliente + tipo de servicio) por la lista enviada y la deja configurada.
-- Lista vacía = celda configurada sin requisitos (el cliente no exige nada para ese servicio).
-- p_requisitos: arreglo JSON de id_requisito, p. ej. '[1,4,7]'.
-- Reglas: cliente y tipo de servicio existentes; cada requisito existe; solo se pueden AGREGAR requisitos activos
--         (uno inactivo que ya estaba marcado puede quedarse).
-- Historial: una fila 'agrego' / 'quito' por requisito. Acción ssoma_catalogo_gestionar.
-- La re-validación de las OS activas del cliente + servicio la hará el motor de validación (fase 5); aquí se devuelve cuántas son.
-- Resultados: 1 mensaje · 2 resumen (id_celda, agregados, quitados, n_os_activas).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarCeldaMatrizSsoma;

DELIMITER $$

CREATE PROCEDURE SP_GuardarCeldaMatrizSsoma(
    IN p_id_usuario       BIGINT,
    IN p_id_cliente       BIGINT,
    IN p_id_tipo_servicio BIGINT,
    IN p_requisitos       TEXT
)
proc: BEGIN
    DECLARE v_id_celda   BIGINT;
    DECLARE v_agregados  INT DEFAULT 0;
    DECLARE v_quitados   INT DEFAULT 0;
    DECLARE v_invalidos  INT DEFAULT 0;
    DECLARE v_inactivos  INT DEFAULT 0;
    DECLARE v_json       JSON;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para configurar la matriz SSOMA.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_requisitos IS NULL OR JSON_VALID(p_requisitos) = 0 OR JSON_TYPE(CAST(p_requisitos AS JSON)) <> 'ARRAY' THEN
        SELECT 1 AS IdTipoMensaje, 'Envía la lista de requisitos (puede ser vacía).' AS Mensaje; LEAVE proc;
    END IF;
    SET v_json = CAST(p_requisitos AS JSON);

    IF NOT EXISTS (SELECT 1 FROM cliente WHERE id_cliente = p_id_cliente AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Cliente no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'TIPO_SERVICIO' AND IdEmpresa = 1 AND Num1 = p_id_tipo_servicio) THEN
        SELECT 1 AS IdTipoMensaje, 'Tipo de servicio no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(id_celda) INTO v_id_celda
    FROM   ssoma_celda_matriz WHERE id_cliente = p_id_cliente AND id_tipo_servicio = p_id_tipo_servicio;

    SELECT COUNT(*) INTO v_invalidos
    FROM   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j
    LEFT JOIN ssoma_requisito r ON r.id_requisito = j.id AND r.eliminado_en IS NULL
    WHERE  r.id_requisito IS NULL;
    IF v_invalidos > 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Alguno de los requisitos enviados no existe.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_inactivos
    FROM   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j
    JOIN   ssoma_requisito r ON r.id_requisito = j.id AND r.estado = 'inactivo'
    WHERE  NOT EXISTS (SELECT 1 FROM ssoma_celda_matriz_requisito cr WHERE cr.id_celda = IFNULL(v_id_celda, 0) AND cr.id_requisito = j.id);
    IF v_inactivos > 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No se pueden agregar requisitos inactivos.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    IF v_id_celda IS NULL THEN
        INSERT INTO ssoma_celda_matriz (id_cliente, id_tipo_servicio, configurada, creado_por)
        VALUES (p_id_cliente, p_id_tipo_servicio, 1, p_id_usuario);
        SET v_id_celda = LAST_INSERT_ID();
    ELSE
        UPDATE ssoma_celda_matriz SET configurada = 1, modificado_por = p_id_usuario, modificado_en = NOW()
        WHERE  id_celda = v_id_celda;
    END IF;

    -- Quitados
    INSERT INTO ssoma_celda_matriz_historial (id_celda, accion, id_requisito, id_usuario)
    SELECT v_id_celda, 'quito', cr.id_requisito, p_id_usuario
    FROM   ssoma_celda_matriz_requisito cr
    WHERE  cr.id_celda = v_id_celda
      AND  cr.id_requisito NOT IN (SELECT j.id FROM JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j);
    SET v_quitados = ROW_COUNT();

    DELETE FROM ssoma_celda_matriz_requisito
    WHERE  id_celda = v_id_celda
      AND  id_requisito NOT IN (SELECT j.id FROM JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j);

    -- Agregados
    INSERT INTO ssoma_celda_matriz_historial (id_celda, accion, id_requisito, id_usuario)
    SELECT DISTINCT v_id_celda, 'agrego', j.id, p_id_usuario
    FROM   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j
    WHERE  NOT EXISTS (SELECT 1 FROM ssoma_celda_matriz_requisito cr WHERE cr.id_celda = v_id_celda AND cr.id_requisito = j.id);
    SET v_agregados = ROW_COUNT();

    INSERT IGNORE INTO ssoma_celda_matriz_requisito (id_celda, id_requisito)
    SELECT v_id_celda, j.id FROM JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_agregados + v_quitados = 0, 'Celda guardada sin cambios.', 'Celda guardada.') AS Mensaje;

    SELECT v_id_celda AS id_celda, v_agregados AS agregados, v_quitados AS quitados,
           (SELECT COUNT(*) FROM orden_servicio os
            WHERE os.id_cliente = p_id_cliente AND os.id_tipo_servicio = p_id_tipo_servicio AND os.eliminado_en IS NULL
              AND os.estado IN ('emitida', 'programada', 'en_ruta', 'en_ejecucion', 'pausada', 'reprogramada', 'bloqueada')) AS n_os_activas;
END$$

DELIMITER ;
