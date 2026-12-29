-- Constancia de servicio: se genera solo cuando el cliente ya firmó (enviar el link o QR no basta). Ejecutar en UNA ventana de DBeaver (Alt+X).
SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- ============================================================
-- SP_GuardarConstanciaMovil  (App Mobile HU-17 — firma del cliente, formato físico y "Generar constancia")
-- Una fila por OS o por visita (os_constancia). El estado de los informes lo arma SP_ArmarFirmasOsMovil (una sola vez). Se necesita al menos un informe completo.
--   p_accion = firma   : firma del cliente por dispositivo (p_trazos ≤ 30 000 caracteres + p_hash SHA-256) y p_nombre (quien firmó, 3 a 150).
--              fisico  : foto del formato en papel (p_ruta_foto, guardada por el caso de uso) y p_nombre (quien firmó). Es OPCIONAL: se suma a la firma del cliente.
--              generar : "Generar constancia": exige la firma del cliente YA confirmada (enviar el link o QR no basta; al firmar el cliente se habilita); deja la constancia generada (una sola vez).
--   Con el servicio ya cerrado no se cambia nada. Orden de bloqueos: orden_servicio → constancia. Auditoría: auditoria_evento (entidad os_constancia).
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) generada, listo (todos los informes completos y los responsables resueltos),
--   cierre_listo (listo + firmada + generada y sin cerrar: el caso de uso genera el PDF y registra el cierre), ruta_foto_anterior.
-- La firma del cliente cubre también los informes (SP_CubrirFirmasConConstancia); por dispositivo exige que estén generados los de todos los equipos.
-- p_id_programacion (programación parcial): obligatoria si la OS va por visitas: una constancia por visita (os_constancia.id_programacion),
--   que cubre solo los informes de esa visita. NULL en una OS por OS = como siempre.
-- Requiere la migración 105, la de la HU-15 y la 153.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarConstanciaMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarConstanciaMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_accion     VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_trazos     MEDIUMTEXT   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_hash       VARCHAR(64)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre     VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ruta_foto  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_prog   BIGINT DEFAULT NULL;
    DECLARE v_msg_v  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;
    DECLARE v_lock   BIGINT DEFAULT NULL;
    DECLARE v_firmada DATETIME DEFAULT NULL; DECLARE v_gen DATETIME DEFAULT NULL; DECLARE v_cierre DATETIME DEFAULT NULL;
    DECLARE v_foto_ant VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora  DATETIME DEFAULT UTC_TIMESTAMP();
    DECLARE v_texto  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cierre_listo TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET p_accion = LOWER(TRIM(IFNULL(p_accion, '')));
    SET p_nombre = NULLIF(TRIM(IFNULL(p_nombre, '')), '');
    IF p_accion NOT IN ('firma', 'fisico', 'generar') THEN
        SELECT 1 AS IdTipoMensaje, 'La acción de la constancia no es válida.' AS Mensaje; LEAVE proc;
    ELSEIF p_accion = 'firma' AND (p_trazos IS NULL OR CHAR_LENGTH(p_trazos) < 20 OR CHAR_LENGTH(p_trazos) > 30000 OR NOT JSON_VALID(p_trazos)
                                   OR IFNULL(p_hash, '') NOT REGEXP '^[0-9a-f]{64}$' OR p_nombre IS NULL OR CHAR_LENGTH(p_nombre) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'El cliente debe firmar e indicar su nombre.' AS Mensaje; LEAVE proc;
    ELSEIF p_accion = 'fisico' AND (NULLIF(TRIM(IFNULL(p_ruta_foto, '')), '') IS NULL OR p_nombre IS NULL OR CHAR_LENGTH(p_nombre) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Toma la foto del formato físico e indica el nombre de quien firmó.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    SET v_prog = p_id_programacion;
    CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 1, 1, v_prog, v_msg_v);
    IF v_msg_v IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg_v AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;
    SELECT os.id_os INTO v_lock FROM orden_servicio os WHERE os.id_os = p_id_os FOR UPDATE;

    CALL SP_ArmarFirmasOsMovil(p_id_os, v_prog, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
    IF v_comp = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Aún no hay informes técnicos generados en este servicio.' AS Mensaje; LEAVE proc;
    ELSEIF p_accion = 'firma' AND v_comp < v_inf THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La firma del cliente vale para todos los informes: primero genera los que faltan (', v_inf - v_comp, ').') AS Mensaje; LEAVE proc;
    END IF;

    INSERT IGNORE INTO os_constancia (id_os, id_programacion, creado_por) VALUES (p_id_os, v_prog, p_id_usuario);
    SELECT k.firmado_en, k.generada_en, k.cerrada_en, k.ruta_foto INTO v_firmada, v_gen, v_cierre, v_foto_ant
    FROM   os_constancia k WHERE k.id_os = p_id_os AND k.clave_visita = IFNULL(v_prog, 0) FOR UPDATE;
    IF v_cierre IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El servicio ya está cerrado: la constancia no se puede cambiar.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_accion = 'firma' THEN
        UPDATE os_constancia SET modo = 'dispositivo', firmante_nombre = p_nombre, trazos = p_trazos, hash_firma = p_hash, firmado_en = v_ahora, firmado_por = p_id_usuario,
               modificado_por = p_id_usuario WHERE id_os = p_id_os AND clave_visita = IFNULL(v_prog, 0);
        SET v_firmada = v_ahora, v_texto = CONCAT('Firma del cliente (', p_nombre, ') por dispositivo.');
    ELSEIF p_accion = 'fisico' THEN
        UPDATE os_constancia SET ruta_foto = p_ruta_foto, firmante_nombre = p_nombre, firmado_en = IFNULL(firmado_en, v_ahora), firmado_por = IFNULL(firmado_por, p_id_usuario),
               modo = IF(trazos IS NULL, 'fisico', modo), modificado_por = p_id_usuario WHERE id_os = p_id_os AND clave_visita = IFNULL(v_prog, 0);
        SET v_firmada = IFNULL(v_firmada, v_ahora), v_texto = CONCAT('Formato físico de la constancia firmado por ', p_nombre, '.');
    ELSE
        -- Solo se genera con la firma del cliente CONFIRMADA (en el teléfono, formato físico o desde su link o QR, que al firmar graba firmado_en).
        -- Enviar el link no basta: el sistema espera a que el cliente firme.
        IF v_firmada IS NULL THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, IF(EXISTS (SELECT 1 FROM os_firma_enlace e
                                                  WHERE e.id_os = p_id_os AND e.clave IS NULL AND (e.id_programacion <=> v_prog)
                                                    AND e.usado_en IS NULL AND e.vence_en > v_ahora),
                                          'El cliente aún no firma desde su link o QR: la constancia se podrá generar cuando firme.',
                                          'Primero el cliente debe firmar la constancia (en el teléfono, en formato físico o desde el link o QR).') AS Mensaje;
            LEAVE proc;
        END IF;
        IF v_gen IS NULL THEN
            UPDATE os_constancia SET generada_en = v_ahora, generada_por = p_id_usuario, modificado_por = p_id_usuario
            WHERE  id_os = p_id_os AND clave_visita = IFNULL(v_prog, 0);
            SET v_gen = v_ahora;
        END IF;
        SET v_texto = 'Constancia de servicio generada.';
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('os_constancia', p_id_os, CONCAT('constancia_', p_accion), NULL, p_accion, LEFT(CONCAT(v_texto, ' ', v_num), 900), p_id_usuario, NOW(),
            JSON_OBJECT('id_os', p_id_os, 'id_programacion', v_prog, 'hash', p_hash, 'firmante', p_nombre));

    -- Una sola firma del cliente cubre los informes pendientes (de la visita)
    CALL SP_CubrirFirmasConConstancia(p_id_os, v_prog);
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_prog, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    SET v_cierre_listo = IF(v_listo = 1 AND v_firmada IS NOT NULL AND v_gen IS NOT NULL, 1, 0);
    -- El cliente ya firmó: el aviso «Firma del cliente pendiente» a Jefatura (si se creó al salir de planta) deja de estar pendiente
    UPDATE notificacion SET leido = 1, fecha_lectura = IFNULL(fecha_lectura, NOW())
    WHERE  clave_alerta = CONCAT('firma_pendiente:', p_id_os, ':', IFNULL(v_prog, 0)) AND IFNULL(leido, 0) = 0
      AND  EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = p_id_os AND k.clave_visita = IFNULL(v_prog, 0) AND k.firmado_en IS NOT NULL);
    COMMIT;

    SELECT 2 AS IdTipoMensaje, v_texto AS Mensaje;
    SELECT IF(v_gen IS NULL, 0, 1) AS generada, v_listo AS listo, v_cierre_listo AS cierre_listo, IF(p_accion = 'fisico', v_foto_ant, NULL) AS ruta_foto_anterior;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerConstanciaMovil  (App Mobile HU-17 — "Constancia de servicio", "Falta una firma" y "Servicio cerrado" · solo lectura)
-- Datos de la constancia de una OS del técnico. El estado de firmas de los informes lo arma SP_ArmarFirmasOsMovil (una sola vez).
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 equipos intervenidos (los informes completos) · 4 responsables que faltan firmar.
--   Cabecera: cliente, dirección fiscal, contacto en planta (nombre, cargo, teléfono, correo), RQ, OS, fecha (Lima) y el resumen de informes (firmados de N) ·
--     la firma del cliente (modo, quién firmó, cuándo, trazos; foto = hay formato físico) · generada_en · cerrada_en · envío (en_espera | enviado | error |
--     desactivado | sin_correo, a qué correo y cuándo) · puede_generar (el cliente ya firmó —teléfono, formato físico o link/QR— y hay al menos un informe completo; enviar el link no basta) · envio_activo (parámetro
--     CONSTANCIA_ENVIO_CORREO = 1: el caso de uso envía la constancia al correo del contacto al cerrar el servicio).
--   Equipo: marca, modelo, serie, capacidad, d y e (división mínima y de verificación), ubicación, procedencia (variables ambientales HU-09) y el certificado
--     del informe (informe_tecnico.numero_certificado, HU-14).
-- p_id_programacion: visita (programación parcial); obligatoria si la OS va por visitas: constancia, equipos y enlace de esa visita.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerConstanciaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerConstanciaMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_prog  BIGINT DEFAULT NULL;
    DECLARE v_msg_v VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_msg   VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;
    DECLARE v_enlace TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_prog = p_id_programacion;
    CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 1, 1, v_prog, v_msg_v);
    IF v_msg_v IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg_v AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarFirmasOsMovil(p_id_os, v_prog, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    -- Capacidad, d y e de los equipos de la constancia, siempre en kg
    CALL SP_PrepararPesosEquipos();
    INSERT IGNORE INTO tmp_pesos_equipo (id_equipo) SELECT e.id_equipo FROM tmp_fm_inf e WHERE e.completo = 1 AND e.id_equipo IS NOT NULL;
    CALL SP_CalcularPesosEquipos();

    -- El cliente tiene un link o QR de conformidad que todavía sirve
    SET v_enlace = IF(EXISTS (SELECT 1 FROM os_firma_enlace e
                              WHERE e.id_os = p_id_os AND e.clave IS NULL AND (e.id_programacion <=> v_prog)
                                AND e.usado_en IS NULL AND e.vence_en > UTC_TIMESTAMP()), 1, 0);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT os.id_os AS id_os, v_num AS numero_os, COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social) AS cliente, c.direccion_fiscal AS direccion,
           cc.nombres AS contacto_nombre, cc.cargo AS contacto_cargo, NULLIF(TRIM(cc.telefono_movil), '') AS contacto_telefono, NULLIF(TRIM(cc.correo), '') AS contacto_correo,
           (SELECT rq.numero FROM expediente_digital ed JOIN requerimiento rq ON rq.id_requerimiento = ed.id_requerimiento WHERE ed.id_expediente = os.id_expediente LIMIT 1) AS numero_rq,
           DATE_FORMAT(CONVERT_TZ(UTC_TIMESTAMP(), '+00:00', '-05:00'), '%Y-%m-%d') AS fecha,
           v_inf AS informes, v_comp AS completos, v_firm AS firmados, v_resp AS responsables, v_ok AS resueltos,
           k.modo AS modo, k.firmante_nombre AS firmante, CONVERT_TZ(k.firmado_en, '+00:00', '-05:00') AS firmado_en, CAST(k.trazos AS CHAR) AS trazos,
           IF(k.ruta_foto IS NULL, 0, 1) AS tiene_foto,
           IF(k.firmado_en IS NULL, 0, 1) AS firmada, CONVERT_TZ(k.generada_en, '+00:00', '-05:00') AS generada_en, CONVERT_TZ(k.cerrada_en, '+00:00', '-05:00') AS cerrada_en,
           IFNULL(k.envio_estado, 'en_espera') AS envio_estado, k.envio_destino AS envio_destino, CONVERT_TZ(k.envio_en, '+00:00', '-05:00') AS envio_en, k.envio_detalle AS envio_detalle,
           IF(v_comp > 0 AND k.cerrada_en IS NULL AND k.firmado_en IS NOT NULL, 1, 0) AS puede_generar,
           v_enlace AS enlace_enviado, v_prog AS id_programacion,
           IF(IFNULL((SELECT MAX(m.Num2) FROM tabla_maestra m WHERE m.Descripcion = 'PARAMETRO_PROGRAMACION' AND m.String2 = 'CONSTANCIA_ENVIO_CORREO' AND m.eliminado_en IS NULL), 0) = 1, 1, 0) AS envio_activo
    FROM   orden_servicio os
    LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN contacto_cliente cc ON cc.id_contacto = os.id_contacto AND cc.SoftDelete = 0
    LEFT JOIN os_constancia k ON k.id_os = os.id_os AND k.clave_visita = IFNULL(v_prog, 0)
    WHERE  os.id_os = p_id_os;

    SELECT e.equipo AS equipo, ec.marca AS marca, ec.modelo AS modelo, NULLIF(TRIM(ec.num_serie), '') AS serie, p.capacidad AS capacidad,
           p.d AS d, p.verif AS e, NULLIF(ec.ubicacion_especifica, '') AS ubicacion, e.codigo_equipo AS codigo,
           (SELECT va.procedencia FROM variable_ambiental va WHERE va.id_os = p_id_os AND va.id_equipo = e.id_equipo AND va.eliminado_en IS NULL ORDER BY va.id_variable DESC LIMIT 1) AS procedencia,
           it.numero_certificado AS certificado
    FROM   tmp_fm_inf e
    JOIN   equipo_cliente ec ON ec.id_equipo = e.id_equipo
    LEFT JOIN tmp_pesos_equipo p ON p.id_equipo = e.id_equipo
    LEFT JOIN informe_tecnico it ON it.id_informe = e.id_informe
    WHERE  e.completo = 1
    ORDER BY e.n;

    SELECT r.nombre AS nombre, r.cargo AS cargo, r.informes AS informes
    FROM   tmp_fm_resp r WHERE r.resuelto = 0 ORDER BY r.nombre;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
    DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo;
END$$

DELIMITER ;

