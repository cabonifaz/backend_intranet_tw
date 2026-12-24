-- ============================================================
-- SP_GuardarCertificadoOmEquipo  (M17 · HU-101 Subir o reemplazar el certificado de un equipo · validación y escritura)
-- p_numero_candidato: el nombre del archivo sin extensión (lo extrae la API). Reglas (opción A, estricta, validada con el cliente):
--   · el N° es el correlativo que emitió Metrología (formato libre, hasta 20 caracteres);
--   · el técnico ya cerró los ensayos y guardó el N° de certificado del equipo en la app; el candidato debe ser idéntico;
--   · el N° no está usado en el certificado de otro equipo.
-- p_reemplazar = 0 (subir): el equipo no debe tener certificado.
-- p_reemplazar = 1 (reemplazar, pedido 18/12/2026): el equipo debe tener certificado. Sin versionado: se actualiza el MISMO
--   registro (archivo, N°, tipo, subido por/en) y se limpia el envío al cliente (enviado_al_cliente_en/por, enviado_a, id del correo)
--   para que el Jefe lo reenvíe. La API borra el archivo anterior con ruta_anterior.
-- p_solo_validar = 1: solo valida (la API lo llama antes de guardar el archivo y para la validación en vivo del front).
-- p_solo_validar = 0: registra el certificado (el equipo queda Finalizado en M17) y, por si quedó asignado, marca el ticket de
--   correlativo como despachado. p_id_tipo_certificado: TIPO_CERTIFICADO_MET; sin tipo, el del ticket de correlativo.
-- Acción emision_certificados_gestionar.
-- Resultados: 1 mensaje · 2 (solo al guardar) id_certificado_om, id_os_equipo, numero_certificado, id_tipo_certificado,
--             n_equipos, n_subidos (avance de la OM), reemplazado, ruta_anterior.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarCertificadoOmEquipo;

DELIMITER $$

CREATE PROCEDURE SP_GuardarCertificadoOmEquipo(
    IN p_id_usuario          BIGINT,
    IN p_id_om               BIGINT,
    IN p_id_os_equipo        BIGINT,
    IN p_id_tipo_certificado INT,
    IN p_numero_candidato    VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ruta                VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre_archivo      VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_contenido      VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tamano_bytes        BIGINT,
    IN p_solo_validar        TINYINT,
    IN p_reemplazar          TINYINT
)
proc: BEGIN
    DECLARE v_id_equipo  BIGINT;
    DECLARE v_id_informe BIGINT;
    DECLARE v_num_app    VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_fin        DATETIME;
    DECLARE v_tipo       INT;
    DECLARE v_num        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id         BIGINT;
    DECLARE v_error      VARCHAR(400) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_reemplazar TINYINT DEFAULT 0;
    DECLARE v_tiene      TINYINT DEFAULT 0;
    DECLARE v_ruta_ant   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_ant    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para subir certificados.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_reemplazar = IF(IFNULL(p_reemplazar, 0) = 1, 1, 0);

    SELECT MAX(oe.id_equipo) INTO v_id_equipo
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.tipo = 'OM' AND os.eliminado_en IS NULL AND os.estado NOT IN ('borrador', 'anulada')
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_om AND oe.eliminado_en IS NULL;
    IF v_id_equipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El equipo no pertenece a la orden de metrología.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(id_informe) INTO v_id_informe
    FROM   informe_tecnico WHERE id_os = p_id_om AND id_equipo = v_id_equipo AND eliminado_en IS NULL;
    SELECT NULLIF(TRIM(MAX(numero_certificado)), ''), MAX(ensayos_finalizado_en) INTO v_num_app, v_fin
    FROM   informe_tecnico WHERE id_informe = IFNULL(v_id_informe, 0);

    SET v_num  = UPPER(TRIM(IFNULL(p_numero_candidato, '')));
    SET v_tipo = COALESCE(NULLIF(p_id_tipo_certificado, 0),
                          (SELECT tk.id_tipo_certificado FROM ticket_metrologia tk
                           WHERE tk.id_os = p_id_om AND tk.id_equipo = v_id_equipo AND tk.estado IN ('asignado', 'despachado')
                           ORDER BY tk.id_ticket_met DESC LIMIT 1));
    SET v_tiene = IF(EXISTS (SELECT 1 FROM certificado_om_equipo WHERE id_os_equipo = p_id_os_equipo AND eliminado_en IS NULL), 1, 0);

    IF v_reemplazar = 0 AND v_tiene = 1 THEN
        SET v_error = 'El equipo ya tiene su certificado subido: usa Reemplazar para subir el archivo corregido.';
    ELSEIF v_reemplazar = 1 AND v_tiene = 0 THEN
        SET v_error = 'El equipo aún no tiene certificado subido: súbelo primero.';
    ELSEIF v_num = '' OR CHAR_LENGTH(v_num) > 20 THEN
        SET v_error = CONCAT('El nombre del archivo debe ser el N° de certificado asignado al equipo (llegó «',
                             LEFT(IFNULL(p_numero_candidato, ''), 60), '»).');
    ELSEIF v_fin IS NULL OR v_num_app IS NULL THEN
        SET v_error = 'El técnico aún no cerró los ensayos del equipo en la app móvil.';
    ELSEIF UPPER(v_num_app) <> v_num THEN
        SET v_error = CONCAT('El N° del archivo (', v_num, ') no coincide con el N° asignado al equipo desde la app móvil (', v_num_app, ').');
    ELSEIF EXISTS (SELECT 1 FROM certificado_om_equipo WHERE numero_certificado = v_num AND id_os_equipo <> p_id_os_equipo AND eliminado_en IS NULL) THEN
        SET v_error = CONCAT('El N° ', v_num, ' ya está usado en el certificado de otro equipo.');
    ELSEIF v_tipo IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1
                                                AND Num1 = v_tipo) THEN
        SET v_error = 'El tipo de certificado no es válido.';
    ELSEIF IFNULL(p_solo_validar, 0) = 0 AND (NULLIF(TRIM(p_ruta), '') IS NULL OR NULLIF(TRIM(p_nombre_archivo), '') IS NULL) THEN
        SET v_error = 'Adjunta el archivo del certificado.';
    END IF;

    IF v_error IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_solo_validar, 0) = 1 THEN
        SELECT 2 AS IdTipoMensaje, CONCAT('El N° ', v_num, ' coincide con el asignado al equipo.') AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    -- Bloquea el equipo para que dos subidas a la vez no dejen dos certificados
    SELECT id INTO v_id FROM os_equipo WHERE id = p_id_os_equipo FOR UPDATE;
    SET v_id = NULL;
    SELECT MAX(id_certificado_om) INTO v_id FROM certificado_om_equipo WHERE id_os_equipo = p_id_os_equipo AND eliminado_en IS NULL;

    IF v_reemplazar = 0 AND v_id IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El equipo ya tiene su certificado subido: usa Reemplazar para subir el archivo corregido.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_reemplazar = 1 AND v_id IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El equipo aún no tiene certificado subido: súbelo primero.' AS Mensaje; LEAVE proc;
    END IF;

    IF v_reemplazar = 1 THEN
        SELECT ruta_archivo, numero_certificado INTO v_ruta_ant, v_num_ant FROM certificado_om_equipo WHERE id_certificado_om = v_id;

        UPDATE certificado_om_equipo
        SET    id_informe             = v_id_informe,
               id_tipo_certificado    = v_tipo,
               numero_certificado     = v_num,
               ruta_archivo           = TRIM(p_ruta),
               nombre_archivo         = TRIM(p_nombre_archivo),
               tipo_contenido         = IFNULL(NULLIF(TRIM(p_tipo_contenido), ''), 'application/octet-stream'),
               tamano_bytes           = IFNULL(p_tamano_bytes, 0),
               subido_por             = p_id_usuario,
               subido_en              = UTC_TIMESTAMP(),
               enviado_al_cliente_en  = NULL,
               enviado_al_cliente_por = NULL,
               enviado_a              = NULL,
               id_mensaje_correo      = NULL,
               modificado_por         = p_id_usuario
        WHERE  id_certificado_om = v_id;
    ELSE
        INSERT INTO certificado_om_equipo (id_os, id_os_equipo, id_equipo, id_informe, id_tipo_certificado, numero_certificado,
                                           ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes, subido_por, subido_en, creado_por)
        VALUES (p_id_om, p_id_os_equipo, v_id_equipo, v_id_informe, v_tipo, v_num, TRIM(p_ruta), TRIM(p_nombre_archivo),
                IFNULL(NULLIF(TRIM(p_tipo_contenido), ''), 'application/octet-stream'), IFNULL(p_tamano_bytes, 0), p_id_usuario,
                UTC_TIMESTAMP(), p_id_usuario);
        SET v_id = LAST_INSERT_ID();
    END IF;

    UPDATE ticket_metrologia SET estado = 'despachado', usado_en = IFNULL(usado_en, UTC_TIMESTAMP()), modificado_por = p_id_usuario
    WHERE  id_os = p_id_om AND id_equipo = v_id_equipo AND estado = 'asignado' AND correlativo_asignado = v_num;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_om, IF(v_reemplazar = 1, 'reemplazar_certificado_om', 'subir_certificado_om'), NULL, 'finalizado',
            IF(v_reemplazar = 1,
               CONCAT('Certificado ', v_num, ' reemplazado para el equipo (os_equipo ', p_id_os_equipo, '): queda pendiente de reenviar al cliente.'),
               CONCAT('Certificado ', v_num, ' subido para el equipo (os_equipo ', p_id_os_equipo, ').')),
            p_id_usuario, NOW(),
            JSON_OBJECT('idCertificadoOm', v_id, 'idOsEquipo', p_id_os_equipo, 'numeroCertificado', v_num, 'idTipoCertificado', v_tipo,
                        'reemplazado', v_reemplazar, 'numeroAnterior', v_num_ant));

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_reemplazar = 1, CONCAT('Certificado ', v_num, ' reemplazado: queda pendiente de reenviar al cliente.'),
                                CONCAT('Certificado ', v_num, ' subido: el equipo quedó Finalizado.')) AS Mensaje;
    SELECT v_id AS id_certificado_om, p_id_os_equipo AS id_os_equipo, v_num AS numero_certificado, v_tipo AS id_tipo_certificado,
           (SELECT COUNT(*) FROM os_equipo WHERE id_os = p_id_om AND eliminado_en IS NULL) AS n_equipos,
           (SELECT COUNT(*) FROM certificado_om_equipo WHERE id_os = p_id_om AND eliminado_en IS NULL) AS n_subidos,
           v_reemplazar AS reemplazado, v_ruta_ant AS ruta_anterior;
END$$

DELIMITER ;
