-- Crear / editar requerimiento. Número: RQ-0003-2026 (correlativo-año).
-- Observaciones 31/10: fecha de requerimiento con hora (DATETIME), segundo contacto (p_id_contacto_secundario, del mismo
-- cliente y distinto del principal), "Proyecto entra al sistema de acreditación" (p_es_acreditacion → es_inacal) y solo
-- las áreas vigentes del catálogo 64 (Comercial, Servicio Técnico, Metrología).
-- #4 reunión con el cliente 14/12 (Área a derivar):
--   · acreditado (es_inacal) lo define el área: Metrología = 1 (auditado), cualquier otra = 0. p_es_acreditacion se ignora
--     (se conserva el parámetro para no romper al front mientras lo retira).
--   · correlativo del número RQ-NNNN-AAAA por área: Metrología desde 5000; las demás de 1 a 4999 (continúa la numeración
--     existente). Si al editar el área cambia de Metrología a otra (o al revés), la RQ toma un número del nuevo rango.
DROP PROCEDURE IF EXISTS SP_GuardarRequerimiento;
DELIMITER $$
CREATE PROCEDURE SP_GuardarRequerimiento(
    IN p_id_requerimiento BIGINT,
    IN p_id_cliente       BIGINT,
    IN p_id_sede          BIGINT,
    IN p_id_contacto      BIGINT,
    IN p_id_origen        INT,
    IN p_id_area          INT,
    IN p_id_prioridad     INT,
    IN p_fecha_necesidad  DATETIME,
    IN p_descripcion      TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_notificar_correo TINYINT,
    IN p_requiere_visita  TINYINT,
    IN p_cliente_deuda    TINYINT,
    IN p_id_usuario       BIGINT,
    IN p_id_contacto_secundario BIGINT,
    IN p_es_acreditacion  TINYINT
)
BEGIN
    DECLARE v_new_id       BIGINT;
    DECLARE v_numero       VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_responsable  VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cambios      TEXT         CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT '';

    DECLARE v_old_desc     TEXT         CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_old_prio     INT;
    DECLARE v_old_fecha    DATETIME;
    DECLARE v_old_contacto2 BIGINT;
    DECLARE v_old_acred    TINYINT;
    DECLARE v_old_origen   INT;
    DECLARE v_old_area     INT;
    DECLARE v_old_contacto BIGINT;
    DECLARE v_old_sede     BIGINT;
    DECLARE v_estado_actual VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_es_metro     TINYINT DEFAULT 0;
    DECLARE v_old_metro    TINYINT DEFAULT 0;
    DECLARE v_corr         INT DEFAULT NULL;
    DECLARE v_old_numero   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje,
               CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SELECT CONCAT(nombre, ' ', apellido) INTO v_responsable
    FROM usuario WHERE id_usuario = p_id_usuario LIMIT 1;

    SET p_id_contacto_secundario = NULLIF(p_id_contacto_secundario, 0);
    -- #4 (14/12): acreditado = área Metrología
    SELECT IF(COUNT(*) > 0, 1, 0) INTO v_es_metro
    FROM tabla_maestra WHERE IdMaestro = 64 AND IdEmpresa = 1 AND Num1 = p_id_area AND String2 = 'metrologia';
    SET p_es_acreditacion = v_es_metro;

    IF v_responsable IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El usuario ejecutor no existe en el sistema.' AS Mensaje;
    ELSEIF NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 64 AND IdEmpresa = 1 AND Num1 = p_id_area
                         AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Seleccione un área de servicio válida (Comercial, Servicio Técnico o Metrología).' AS Mensaje;
    ELSEIF p_id_contacto_secundario IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM contacto_cliente WHERE id_contacto = p_id_contacto_secundario
                         AND id_cliente = p_id_cliente AND SoftDelete = 0) THEN
        SELECT 1 AS IdTipoMensaje, 'El segundo contacto no pertenece al cliente.' AS Mensaje;
    ELSEIF p_id_contacto_secundario IS NOT NULL AND p_id_contacto_secundario <=> p_id_contacto THEN
        SELECT 1 AS IdTipoMensaje, 'El segundo contacto debe ser distinto del contacto principal.' AS Mensaje;
    ELSEIF p_id_requerimiento = 0 THEN
        START TRANSACTION;
        -- Correlativo por área (bloquea las RQ numeradas para que dos altas simultáneas no tomen el mismo número)
        SELECT IF(v_es_metro = 1,
                  GREATEST(4999, IFNULL(MAX(IF(CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED) >= 5000,
                                               CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED), NULL)), 0)) + 1,
                  IFNULL(MAX(IF(CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED) < 5000,
                                CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED), NULL)), 0) + 1)
        INTO   v_corr
        FROM   requerimiento
        WHERE  numero REGEXP '^RQ-[0-9]+-[0-9]{4}$'
        FOR UPDATE;
        IF v_es_metro = 0 AND v_corr > 4999 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Se agotó el correlativo de requerimientos no auditados (1 a 4999). Contacte a TI.' AS Mensaje;
        ELSE
        INSERT INTO requerimiento (
            numero,
            id_cliente, id_sede, id_contacto, id_contacto_secundario, es_inacal,
            id_origen, id_area, id_prioridad,
            descripcion, fecha_necesidad,
            notificar_correo, requiere_visita, cliente_deuda,
            estado, id_usuario_creador, id_responsable,
            fecha_creacion, creado_en, creado_por
        ) VALUES (
            'RQ-TEMP',
            p_id_cliente, p_id_sede, p_id_contacto, p_id_contacto_secundario, p_es_acreditacion,
            p_id_origen, p_id_area, p_id_prioridad,
            p_descripcion, p_fecha_necesidad,
            p_notificar_correo, p_requiere_visita, p_cliente_deuda,
            'nuevo', p_id_usuario, p_id_usuario,
            NOW(), NOW(), p_id_usuario
        );

        SET v_new_id = LAST_INSERT_ID();
        SET v_numero = CONCAT('RQ-', LPAD(v_corr, 4, '0'), '-', YEAR(NOW()));

        UPDATE requerimiento SET numero = v_numero
        WHERE id_requerimiento = v_new_id;
        COMMIT;

        INSERT INTO historial_requerimiento (
            id_requerimiento, tipo, tipo_label, icono,
            descripcion, usuario, fecha, creado_en, creado_por
        ) VALUES (
            v_new_id, 'creacion', 'Requerimiento creado', 'add_circle',
            CONCAT('Requerimiento ', v_numero, ' registrado. Estado inicial: Nueva.'),
            v_responsable, NOW(), NOW(), p_id_usuario
        );

        -- Expediente Digital: nace con el RQ (HU-29)
        CALL SP_CrearExpedienteRequerimiento(v_new_id, p_id_usuario);

        SELECT 2 AS IdTipoMensaje, 'Requerimiento creado exitosamente.' AS Mensaje;
        SELECT v_new_id AS id_requerimiento;
        END IF;

    ELSE
        SELECT estado INTO v_estado_actual
        FROM   requerimiento
        WHERE  id_requerimiento = p_id_requerimiento AND SoftDelete = 0
        LIMIT  1;

        IF v_estado_actual IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'El requerimiento no existe o fue eliminado.' AS Mensaje;
        ELSEIF v_estado_actual IN ('anulado', 'cerrado') THEN
            SELECT 1 AS IdTipoMensaje, 'No se puede editar un requerimiento anulado o cerrado.' AS Mensaje;
        ELSE
        SELECT descripcion, id_prioridad, fecha_necesidad, id_origen, id_area, id_contacto, id_sede,
               id_contacto_secundario, IFNULL(es_inacal, 0)
        INTO   v_old_desc, v_old_prio, v_old_fecha, v_old_origen, v_old_area, v_old_contacto, v_old_sede,
               v_old_contacto2, v_old_acred
        FROM   requerimiento
        WHERE  id_requerimiento = p_id_requerimiento AND SoftDelete = 0;

        -- #4 (14/12): si el área cruza entre Metrología y las demás, la RQ toma un número del nuevo rango
        SELECT IF(COUNT(*) > 0, 1, 0) INTO v_old_metro
        FROM tabla_maestra WHERE IdMaestro = 64 AND IdEmpresa = 1 AND Num1 = v_old_area AND String2 = 'metrologia';

        START TRANSACTION;
        IF v_old_metro <> v_es_metro THEN
            SELECT numero INTO v_old_numero FROM requerimiento WHERE id_requerimiento = p_id_requerimiento;
            SELECT IF(v_es_metro = 1,
                      GREATEST(4999, IFNULL(MAX(IF(CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED) >= 5000,
                                                   CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED), NULL)), 0)) + 1,
                      IFNULL(MAX(IF(CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED) < 5000,
                                    CAST(SUBSTRING_INDEX(SUBSTRING(numero, 4), '-', 1) AS UNSIGNED), NULL)), 0) + 1)
            INTO   v_corr
            FROM   requerimiento
            WHERE  numero REGEXP '^RQ-[0-9]+-[0-9]{4}$'
            FOR UPDATE;
            SET v_numero = CONCAT('RQ-', LPAD(v_corr, 4, '0'), '-',
                                  IFNULL(SUBSTRING_INDEX(v_old_numero, '-', -1), YEAR(NOW())));
            UPDATE requerimiento SET numero = v_numero WHERE id_requerimiento = p_id_requerimiento;
            SET v_cambios = CONCAT(v_cambios, 'Número: ', IFNULL(v_old_numero, '—'), ' → ', v_numero,
                                   IF(v_es_metro = 1, ' (auditado). ', ' (no auditado). '));
        END IF;

        UPDATE requerimiento SET
            id_cliente       = p_id_cliente,
            id_sede          = p_id_sede,
            id_contacto      = p_id_contacto,
            id_contacto_secundario = p_id_contacto_secundario,
            es_inacal        = p_es_acreditacion,
            id_origen        = p_id_origen,
            id_area          = p_id_area,
            id_prioridad     = p_id_prioridad,
            descripcion      = p_descripcion,
            fecha_necesidad  = p_fecha_necesidad,
            notificar_correo = p_notificar_correo,
            requiere_visita  = p_requiere_visita,
            cliente_deuda    = p_cliente_deuda,
            modificado_en    = NOW(),
            modificado_por   = p_id_usuario
        WHERE id_requerimiento = p_id_requerimiento AND SoftDelete = 0;

        IF v_old_prio != p_id_prioridad THEN
            SET v_cambios = CONCAT(v_cambios, 'Prioridad: ',
                IFNULL((SELECT String1 FROM tabla_maestra WHERE IdMaestro = 65 AND Num1 = v_old_prio    AND IdEmpresa = 1 LIMIT 1), '—'),
                ' → ',
                IFNULL((SELECT String1 FROM tabla_maestra WHERE IdMaestro = 65 AND Num1 = p_id_prioridad AND IdEmpresa = 1 LIMIT 1), '—'),
                '. ');
        END IF;

        IF v_old_origen != p_id_origen THEN
            SET v_cambios = CONCAT(v_cambios, 'Origen: ',
                IFNULL((SELECT String1 FROM tabla_maestra WHERE IdMaestro = 63 AND Num1 = v_old_origen AND IdEmpresa = 1 LIMIT 1), '—'),
                ' → ',
                IFNULL((SELECT String1 FROM tabla_maestra WHERE IdMaestro = 63 AND Num1 = p_id_origen  AND IdEmpresa = 1 LIMIT 1), '—'),
                '. ');
        END IF;

        IF v_old_area != p_id_area THEN
            SET v_cambios = CONCAT(v_cambios, 'Área: ',
                IFNULL((SELECT String1 FROM tabla_maestra WHERE IdMaestro = 64 AND Num1 = v_old_area AND IdEmpresa = 1 LIMIT 1), '—'),
                ' → ',
                IFNULL((SELECT String1 FROM tabla_maestra WHERE IdMaestro = 64 AND Num1 = p_id_area  AND IdEmpresa = 1 LIMIT 1), '—'),
                '. ');
        END IF;

        IF (v_old_fecha IS NULL AND p_fecha_necesidad IS NOT NULL)
           OR (v_old_fecha IS NOT NULL AND p_fecha_necesidad IS NULL)
           OR (v_old_fecha IS NOT NULL AND p_fecha_necesidad IS NOT NULL AND v_old_fecha != p_fecha_necesidad) THEN
            SET v_cambios = CONCAT(v_cambios, 'Fecha de requerimiento: ',
                IFNULL(DATE_FORMAT(v_old_fecha, '%d/%m/%Y %H:%i'), 'Sin fecha'), ' → ',
                IFNULL(DATE_FORMAT(p_fecha_necesidad, '%d/%m/%Y %H:%i'), 'Sin fecha'), '. ');
        END IF;

        IF v_old_desc != p_descripcion THEN
            SET v_cambios = CONCAT(v_cambios, 'Detalle del requerimiento actualizado. ');
        END IF;

        IF (v_old_sede IS NULL AND p_id_sede IS NOT NULL)
           OR (v_old_sede IS NOT NULL AND p_id_sede IS NULL)
           OR (v_old_sede IS NOT NULL AND p_id_sede IS NOT NULL AND v_old_sede != p_id_sede) THEN
            SET v_cambios = CONCAT(v_cambios, 'Sede modificada. ');
        END IF;

        IF (v_old_contacto IS NULL AND p_id_contacto IS NOT NULL)
           OR (v_old_contacto IS NOT NULL AND p_id_contacto IS NULL)
           OR (v_old_contacto IS NOT NULL AND p_id_contacto IS NOT NULL AND v_old_contacto != p_id_contacto) THEN
            SET v_cambios = CONCAT(v_cambios, 'Contacto modificado. ');
        END IF;

        IF NOT (v_old_contacto2 <=> p_id_contacto_secundario) THEN
            SET v_cambios = CONCAT(v_cambios, 'Segundo contacto modificado. ');
        END IF;

        IF v_old_acred <> p_es_acreditacion THEN
            SET v_cambios = CONCAT(v_cambios, IF(p_es_acreditacion = 1, 'Entra al sistema de acreditación. ',
                                                 'Ya no entra al sistema de acreditación. '));
        END IF;

        IF v_cambios = '' THEN
            SET v_cambios = 'Sin cambios detectados.';
        END IF;

        INSERT INTO historial_requerimiento (
            id_requerimiento, tipo, tipo_label, icono,
            descripcion, usuario, fecha, creado_en, creado_por
        ) VALUES (
            p_id_requerimiento, 'edicion', 'Requerimiento editado', 'edit',
            v_cambios,
            v_responsable, NOW(), NOW(), p_id_usuario
        );
        COMMIT;

        SELECT 2 AS IdTipoMensaje, 'Requerimiento actualizado exitosamente.' AS Mensaje;
        SELECT p_id_requerimiento AS id_requerimiento;
        END IF;
    END IF;
END$$
DELIMITER ;
