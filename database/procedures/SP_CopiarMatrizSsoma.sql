-- ============================================================
-- SP_CopiarMatrizSsoma  (M10 SSOMA · HU-47 Matriz Cliente × Servicio · escritura)
-- «Copiar configuración de otro cliente»: el destino queda igual que el origen.
--   · Cada celda configurada del origen se crea o reemplaza en el destino con los mismos requisitos.
--   · Las celdas del destino que el origen no tiene configuradas se vacían y quedan sin configurar.
-- Reglas: origen y destino distintos y existentes; el origen debe tener al menos una celda configurada.
-- Historial del destino: 'copio' por cada celda copiada o vaciada (detalle con el cliente origen). Acción ssoma_catalogo_gestionar.
-- Resultados: 1 mensaje · 2 resumen (celdas_copiadas, celdas_vaciadas).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CopiarMatrizSsoma;

DELIMITER $$

CREATE PROCEDURE SP_CopiarMatrizSsoma(
    IN p_id_usuario         BIGINT,
    IN p_id_cliente_origen  BIGINT,
    IN p_id_cliente_destino BIGINT
)
proc: BEGIN
    DECLARE v_origen   VARCHAR(200);
    DECLARE v_copiadas INT DEFAULT 0;
    DECLARE v_vaciadas INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_catalogo_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para configurar la matriz SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF IFNULL(p_id_cliente_origen, 0) = IFNULL(p_id_cliente_destino, 0) THEN
        SELECT 1 AS IdTipoMensaje, 'El cliente origen y el destino deben ser distintos.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(razon_social) INTO v_origen FROM cliente WHERE id_cliente = p_id_cliente_origen AND eliminado_en IS NULL;
    IF v_origen IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Cliente origen no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM cliente WHERE id_cliente = p_id_cliente_destino AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Cliente destino no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ssoma_celda_matriz WHERE id_cliente = p_id_cliente_origen AND configurada = 1) THEN
        SELECT 1 AS IdTipoMensaje, 'El cliente origen no tiene celdas configuradas.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    -- Celdas del destino que el origen no tiene configuradas → se vacían
    INSERT INTO ssoma_celda_matriz_historial (id_celda, accion, id_requisito, detalle, id_usuario)
    SELECT d.id_celda, 'copio', NULL, LEFT(CONCAT('Vaciada al copiar la configuración de ', v_origen), 300), p_id_usuario
    FROM   ssoma_celda_matriz d
    WHERE  d.id_cliente = p_id_cliente_destino AND d.configurada = 1
      AND  NOT EXISTS (SELECT 1 FROM ssoma_celda_matriz o
                       WHERE o.id_cliente = p_id_cliente_origen AND o.configurada = 1 AND o.id_tipo_servicio = d.id_tipo_servicio);
    SET v_vaciadas = ROW_COUNT();

    -- Se borran todos los requisitos del destino (se vuelven a copiar abajo)
    DELETE cr FROM ssoma_celda_matriz_requisito cr
    JOIN   ssoma_celda_matriz d ON d.id_celda = cr.id_celda
    WHERE  d.id_cliente = p_id_cliente_destino;

    UPDATE ssoma_celda_matriz d
    LEFT JOIN ssoma_celda_matriz o
           ON o.id_cliente = p_id_cliente_origen AND o.configurada = 1 AND o.id_tipo_servicio = d.id_tipo_servicio
    SET    d.configurada = 0, d.modificado_por = p_id_usuario, d.modificado_en = NOW()
    WHERE  d.id_cliente = p_id_cliente_destino AND d.configurada = 1 AND o.id_celda IS NULL;

    -- Celdas configuradas del origen → se crean o reemplazan en el destino
    INSERT INTO ssoma_celda_matriz (id_cliente, id_tipo_servicio, configurada, creado_por)
    SELECT p_id_cliente_destino, o.id_tipo_servicio, 1, p_id_usuario
    FROM   ssoma_celda_matriz o
    WHERE  o.id_cliente = p_id_cliente_origen AND o.configurada = 1
    ON DUPLICATE KEY UPDATE configurada = 1, modificado_por = p_id_usuario, modificado_en = NOW();

    INSERT INTO ssoma_celda_matriz_requisito (id_celda, id_requisito)
    SELECT d.id_celda, cr.id_requisito
    FROM   ssoma_celda_matriz o
    JOIN   ssoma_celda_matriz_requisito cr ON cr.id_celda = o.id_celda
    JOIN   ssoma_celda_matriz d ON d.id_cliente = p_id_cliente_destino AND d.id_tipo_servicio = o.id_tipo_servicio
    WHERE  o.id_cliente = p_id_cliente_origen AND o.configurada = 1;

    INSERT INTO ssoma_celda_matriz_historial (id_celda, accion, id_requisito, detalle, id_usuario)
    SELECT d.id_celda, 'copio', NULL,
           LEFT(CONCAT('Copiada de ', v_origen, ' (', (SELECT COUNT(*) FROM ssoma_celda_matriz_requisito x WHERE x.id_celda = d.id_celda), ' requisitos)'), 300),
           p_id_usuario
    FROM   ssoma_celda_matriz d
    JOIN   ssoma_celda_matriz o ON o.id_cliente = p_id_cliente_origen AND o.configurada = 1 AND o.id_tipo_servicio = d.id_tipo_servicio
    WHERE  d.id_cliente = p_id_cliente_destino;
    SET v_copiadas = ROW_COUNT();

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Configuración copiada de ', v_origen, '.') AS Mensaje;
    SELECT v_copiadas AS celdas_copiadas, v_vaciadas AS celdas_vaciadas;
END$$

DELIMITER ;
