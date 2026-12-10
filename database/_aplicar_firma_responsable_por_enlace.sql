-- Link y QR para que el responsable firme sus informes. Ejecutar TODO en DBeaver (Alt+X) sobre total_weight_stg ANTES de publicar el backend.
-- Requiere haber ejecutado _aplicar_firma_por_enlace.sql. Incluye la migración 145 y 5 procedimientos. Idempotente.

-- ============================================================
-- Migración 145 — El enlace de firma también sirve para que un RESPONSABLE firme sus informes.
--   os_firma_enlace.clave: NULL = conformidad de la constancia (todo el servicio) · con valor = solo los informes de ese responsable. IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_firma_enlace' AND COLUMN_NAME = 'clave'),
    'ALTER TABLE os_firma_enlace ADD COLUMN clave CHAR(32) NULL AFTER id_os', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- ============================================================
-- SP_ValidarEnlaceFirma  (apoyo, NO es un endpoint)
-- La regla, UNA sola vez, de cuándo un enlace de firma da acceso: existe, no se usó, no venció, la orden no está anulada, el servicio no está cerrado y falta
--   la firma que pide: la del cliente en la constancia (clave NULL) o la del responsable de esos informes (clave).
--   p_id_os queda NULL si no da acceso. p_id_usuario = el técnico que creó el enlace.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ValidarEnlaceFirma;

DELIMITER $$

CREATE PROCEDURE SP_ValidarEnlaceFirma(
    IN  p_token      VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin,
    OUT p_id_os      BIGINT,
    OUT p_id_usuario BIGINT,
    OUT p_clave      VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    SET p_id_os = NULL, p_id_usuario = NULL, p_clave = NULL;
    SELECT e.id_os, e.creado_por, e.clave INTO p_id_os, p_id_usuario, p_clave
    FROM   os_firma_enlace e
    JOIN   orden_servicio os ON os.id_os = e.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
    WHERE  e.token = p_token AND e.usado_en IS NULL AND e.vence_en > UTC_TIMESTAMP()
      AND  NOT EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = e.id_os AND (k.cerrada_en IS NOT NULL OR (e.clave IS NULL AND k.firmado_en IS NOT NULL)))
      AND  NOT EXISTS (SELECT 1 FROM os_firma_responsable f WHERE f.id_os = e.id_os AND f.clave = e.clave AND f.modo IN ('dispositivo', 'fisico'))
    LIMIT 1;
END$$

DELIMITER ;

-- ============================================================
-- SP_CrearEnlaceFirmaMovil  (App Mobile — "Enviar link o QR al cliente")
-- Devuelve el enlace vigente de la OS o crea uno con p_token (30 días). Solo el técnico del servicio, con TODOS los informes generados y sin firma del cliente.
-- Resultados: 1 mensaje · 2 (solo éxito) token, vence_en (hora de Lima), numero_os.
-- Requiere las migraciones 105 y 144.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CrearEnlaceFirmaMovil;

DELIMITER $$

CREATE PROCEDURE SP_CrearEnlaceFirmaMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_token      VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin
)
proc: BEGIN
    DECLARE v_msg   VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_token VARCHAR(43)  CHARACTER SET ascii COLLATE ascii_bin DEFAULT NULL;
    DECLARE v_hasta DATETIME DEFAULT NULL;
    DECLARE v_lock  BIGINT DEFAULT NULL;
    DECLARE v_ahora DATETIME DEFAULT UTC_TIMESTAMP();
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;
    SELECT os.id_os INTO v_lock FROM orden_servicio os WHERE os.id_os = p_id_os FOR UPDATE;
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    IF EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = p_id_os AND (k.firmado_en IS NOT NULL OR k.cerrada_en IS NOT NULL)) THEN
        SET v_msg = 'El cliente ya firmó la constancia: el enlace ya no se puede usar.';
    ELSEIF v_inf = 0 OR v_comp < v_inf THEN
        SET v_msg = 'Primero completa los informes de todos los equipos del servicio (incluido «Quién atiende en planta»).';
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT e.token, e.vence_en INTO v_token, v_hasta FROM os_firma_enlace e
    WHERE  e.id_os = p_id_os AND e.clave IS NULL AND e.usado_en IS NULL AND e.vence_en > v_ahora ORDER BY e.id_enlace DESC LIMIT 1;
    IF v_token IS NULL THEN
        SET v_token = p_token, v_hasta = v_ahora + INTERVAL 30 DAY;
        INSERT INTO os_firma_enlace (id_os, token, creado_por, creado_en, vence_en) VALUES (p_id_os, v_token, p_id_usuario, v_ahora, v_hasta);
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_constancia', p_id_os, 'enlace_firma_creado', NULL, 'pendiente', CONCAT('Enlace de firma para el cliente creado · ', v_num), p_id_usuario, NOW(),
                JSON_OBJECT('id_os', p_id_os));
    END IF;
    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_token AS token, CONVERT_TZ(v_hasta, '+00:00', '-05:00') AS vence_en, v_num AS numero_os;
END$$

DELIMITER ;

-- ============================================================
-- SP_CrearEnlaceFirmaResponsableMovil  (App Mobile — "Enviar link" / "Generar QR" en la firma del responsable)
-- Devuelve el enlace vigente de ese responsable o crea uno con p_token (30 días). Con él firma SOLO sus informes desde su propio equipo.
-- Resultados: 1 mensaje · 2 (solo éxito) token, vence_en (hora de Lima), numero_os.
-- Requiere las migraciones 105, 144 y 145.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CrearEnlaceFirmaResponsableMovil;

DELIMITER $$

CREATE PROCEDURE SP_CrearEnlaceFirmaResponsableMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_clave      VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_token      VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_token  VARCHAR(43)  CHARACTER SET ascii COLLATE ascii_bin DEFAULT NULL;
    DECLARE v_nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_firmado TINYINT DEFAULT 0;
    DECLARE v_hasta  DATETIME DEFAULT NULL;
    DECLARE v_lock   BIGINT DEFAULT NULL;
    DECLARE v_ahora  DATETIME DEFAULT UTC_TIMESTAMP();
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;
    SELECT os.id_os INTO v_lock FROM orden_servicio os WHERE os.id_os = p_id_os FOR UPDATE;
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    SELECT r.nombre, r.firmado INTO v_nombre, v_firmado FROM tmp_fm_resp r WHERE r.clave = p_clave;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    IF v_nombre IS NULL THEN
        SET v_msg = 'Ese responsable no tiene informes generados en este servicio.';
    ELSEIF EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = p_id_os AND k.cerrada_en IS NOT NULL) THEN
        SET v_msg = 'El servicio ya está cerrado: el enlace ya no se puede usar.';
    ELSEIF v_firmado = 1 THEN
        SET v_msg = CONCAT(v_nombre, ' ya firmó sus informes.');
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT e.token, e.vence_en INTO v_token, v_hasta FROM os_firma_enlace e
    WHERE  e.id_os = p_id_os AND e.clave = p_clave AND e.usado_en IS NULL AND e.vence_en > v_ahora ORDER BY e.id_enlace DESC LIMIT 1;
    IF v_token IS NULL THEN
        SET v_token = p_token, v_hasta = v_ahora + INTERVAL 30 DAY;
        INSERT INTO os_firma_enlace (id_os, clave, token, creado_por, creado_en, vence_en) VALUES (p_id_os, p_clave, v_token, p_id_usuario, v_ahora, v_hasta);
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_firma_responsable', p_id_os, 'enlace_firma_creado', NULL, 'pendiente', LEFT(CONCAT('Enlace de firma para ', v_nombre, ' · ', v_num), 900), p_id_usuario, NOW(),
                JSON_OBJECT('id_os', p_id_os, 'clave', p_clave));
    END IF;
    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_token AS token, CONVERT_TZ(v_hasta, '+00:00', '-05:00') AS vence_en, v_num AS numero_os;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerFirmaPublica  (página pública de firma — sin sesión: el acceso lo da el enlace)
-- tipo = conformidad (constancia: todos los informes) · informes (solo los del responsable del enlace).
-- Resultados: 1 mensaje · 2 (solo éxito) tipo, id_os, id_usuario (técnico del enlace; no se envía al navegador), numero_os, cliente, contacto_nombre ·
--   3 informes (id_os_equipo, numero_informe, equipo, codigo_equipo).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerFirmaPublica;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerFirmaPublica(
    IN p_token VARCHAR(43) CHARACTER SET ascii COLLATE ascii_bin
)
proc: BEGIN
    DECLARE p_id_os BIGINT DEFAULT NULL;
    DECLARE v_usuario BIGINT DEFAULT NULL;
    DECLARE v_clave VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_responsable VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ValidarEnlaceFirma(p_token, p_id_os, v_usuario, v_clave);
    IF p_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Este enlace ya no está disponible.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    SELECT r.nombre INTO v_responsable FROM tmp_fm_resp r WHERE r.clave = v_clave;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT IF(v_clave IS NULL, 'conformidad', 'informes') AS tipo, v_clave AS clave, os.id_os, v_usuario AS id_usuario, os.numero AS numero_os, COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social) AS cliente, IF(v_clave IS NULL, cc.nombres, v_responsable) AS contacto_nombre
    FROM   orden_servicio os
    LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN contacto_cliente cc ON cc.id_contacto = os.id_contacto AND cc.SoftDelete = 0
    WHERE  os.id_os = p_id_os;
    SELECT i.id_os_equipo, i.numero_informe, i.equipo, i.codigo_equipo FROM tmp_fm_inf i WHERE i.completo = 1 AND (v_clave IS NULL OR i.clave = v_clave) ORDER BY i.n;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
END$$

DELIMITER ;

-- ============================================================
-- SP_FirmarEnlaceCliente  (página pública de firma)
-- Enlace de un responsable (clave): firma solo sus informes. Enlace de conformidad: el cliente firma desde el enlace: queda firmada y generada la constancia, la firma cubre los informes, el enlace deja de servir y se avisa a los técnicos
--   del servicio. Después el caso de uso genera el PDF y cierra el servicio (igual que desde la app).
-- Resultados: 1 mensaje · 2 (solo éxito) id_os, id_usuario (técnico del enlace).
-- Requiere las migraciones 105 y 144.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_FirmarEnlaceCliente;

DELIMITER $$

CREATE PROCEDURE SP_FirmarEnlaceCliente(
    IN p_token  VARCHAR(43)  CHARACTER SET ascii COLLATE ascii_bin,
    IN p_trazos MEDIUMTEXT   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_hash   VARCHAR(64)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ip     VARCHAR(45)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE p_id_os BIGINT DEFAULT NULL;
    DECLARE v_usuario BIGINT DEFAULT NULL;
    DECLARE v_clave VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_responsable VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cargo VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tel VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_lock BIGINT DEFAULT NULL;
    DECLARE v_num VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora DATETIME DEFAULT UTC_TIMESTAMP();
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET p_nombre = NULLIF(TRIM(IFNULL(p_nombre, '')), '');
    IF p_nombre IS NULL OR CHAR_LENGTH(p_nombre) < 3 OR p_trazos IS NULL OR CHAR_LENGTH(p_trazos) > 30000 OR NOT JSON_VALID(p_trazos)
       OR IFNULL(p_hash, '') NOT REGEXP '^[0-9a-f]{64}$' THEN
        SELECT 1 AS IdTipoMensaje, 'Escribe tu nombre y dibuja tu firma.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;
    -- Primero se bloquea la orden y recién entonces se valida el enlace: dos envíos a la vez no firman dos veces
    SELECT os.id_os, os.numero INTO v_lock, v_num FROM os_firma_enlace e JOIN orden_servicio os ON os.id_os = e.id_os WHERE e.token = p_token LIMIT 1 FOR UPDATE;
    CALL SP_ValidarEnlaceFirma(p_token, p_id_os, v_usuario, v_clave);
    IF p_id_os IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Este enlace ya no está disponible.' AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    SELECT r.nombre, r.cargo, r.telefono INTO v_responsable, v_cargo, v_tel FROM tmp_fm_resp r WHERE r.clave = v_clave;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    -- ── Firma de un responsable: solo sus informes; el servicio sigue esperando la conformidad ──
    IF v_clave IS NOT NULL THEN
        IF v_responsable IS NULL THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Los informes del servicio se están actualizando. Vuelve a intentarlo más tarde.' AS Mensaje; LEAVE proc;
        END IF;
        INSERT INTO os_firma_responsable (id_os, clave, nombre, cargo, telefono, modo, trazos, hash_firma, nombre_firmante, firmado_en, firmado_por, creado_por)
        VALUES (p_id_os, v_clave, v_responsable, v_cargo, v_tel, 'dispositivo', p_trazos, p_hash, p_nombre, v_ahora, v_usuario, v_usuario)
        ON DUPLICATE KEY UPDATE modo = VALUES(modo), trazos = VALUES(trazos), hash_firma = VALUES(hash_firma), nombre_firmante = VALUES(nombre_firmante),
                                ruta_foto = NULL, motivo = NULL, firmado_en = VALUES(firmado_en), firmado_por = VALUES(firmado_por), version = version + 1;
        UPDATE os_firma_enlace SET usado_en = v_ahora, usado_ip = p_ip WHERE token = p_token;
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        SELECT u.id_usuario, 5, LEFT(CONCAT('Informes firmados: ', v_num), 150),
               LEFT(CONCAT(p_nombre, ' firmó desde el enlace los informes de ', v_responsable, ' en ', v_num, '.'), 3000), 'orden_servicio', p_id_os, NOW(), v_usuario
        FROM   usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo'
          AND (u.id_usuario = v_usuario
               OR u.id_usuario = (SELECT os.id_tecnico_principal FROM orden_servicio os WHERE os.id_os = p_id_os)
               OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = p_id_os AND op.id_usuario = u.id_usuario AND op.eliminado_en IS NULL));
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_firma_responsable', p_id_os, 'firma_enlace', 'pendiente', 'dispositivo', LEFT(CONCAT('Firma de ', v_responsable, ' (', p_nombre, ') desde el enlace · ', v_num), 900),
                v_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'clave', v_clave, 'hash', p_hash, 'firmante', p_nombre, 'ip', p_ip));
        COMMIT;
        SELECT 2 AS IdTipoMensaje, 'Firma registrada. ¡Gracias!' AS Mensaje;
        SELECT p_id_os AS id_os, v_usuario AS id_usuario;
        LEAVE proc;
    END IF;

    IF v_inf = 0 OR v_comp < v_inf THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Los informes del servicio se están actualizando. Vuelve a intentarlo más tarde.' AS Mensaje; LEAVE proc;
    END IF;

    INSERT IGNORE INTO os_constancia (id_os, creado_por) VALUES (p_id_os, v_usuario);
    UPDATE os_constancia SET modo = 'dispositivo', firmante_nombre = p_nombre, trazos = p_trazos, hash_firma = p_hash, firmado_en = v_ahora, firmado_por = v_usuario,
           generada_en = v_ahora, generada_por = v_usuario, modificado_por = v_usuario WHERE id_os = p_id_os;
    CALL SP_CubrirFirmasConConstancia(p_id_os);
    UPDATE os_firma_enlace SET usado_en = v_ahora, usado_ip = p_ip WHERE id_os = p_id_os AND usado_en IS NULL;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT u.id_usuario, 5, LEFT(CONCAT('El cliente firmó la conformidad: ', v_num), 150),
           LEFT(CONCAT(p_nombre, ' firmó desde el enlace la constancia e informes de ', v_num, '. El servicio se cierra con esta firma.'), 3000),
           'orden_servicio', p_id_os, NOW(), v_usuario
    FROM   usuario u
    WHERE  u.eliminado_en IS NULL AND u.estado = 'activo'
      AND (u.id_usuario = v_usuario
           OR u.id_usuario = (SELECT os.id_tecnico_principal FROM orden_servicio os WHERE os.id_os = p_id_os)
           OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = p_id_os AND op.id_usuario = u.id_usuario AND op.eliminado_en IS NULL));

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('os_constancia', p_id_os, 'constancia_firma_enlace', 'pendiente', 'firma', LEFT(CONCAT('Firma del cliente (', p_nombre, ') desde el enlace · ', v_num), 900),
            v_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'hash', p_hash, 'firmante', p_nombre, 'ip', p_ip));
    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Firma registrada. ¡Gracias!' AS Mensaje;
    SELECT p_id_os AS id_os, v_usuario AS id_usuario;
END$$

DELIMITER ;

SELECT 'Link del responsable (debe ser 5 y 1)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME IN ('SP_ValidarEnlaceFirma', 'SP_CrearEnlaceFirmaMovil', 'SP_CrearEnlaceFirmaResponsableMovil', 'SP_ObtenerFirmaPublica', 'SP_FirmarEnlaceCliente')) AS procedimientos,
       (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_firma_enlace' AND COLUMN_NAME = 'clave') AS columna;
