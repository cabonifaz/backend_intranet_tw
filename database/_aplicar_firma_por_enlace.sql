-- Firma del cliente por enlace y QR. Ejecutar TODO en DBeaver (Alt+X) sobre total_weight_stg ANTES de publicar el backend.
-- Incluye la migración 144 y 7 procedimientos. Idempotente.

-- ============================================================
-- Migración 144 — Enlace (URL y QR) para que el cliente firme la conformidad del servicio.
--   Un enlace deja de servir cuando el cliente firma (por el medio que sea), cuando vence (30 días) o si la orden se anula. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS os_firma_enlace (
    id_enlace    BIGINT      NOT NULL AUTO_INCREMENT,
    id_os        BIGINT      NOT NULL,
    token        CHAR(43)    CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    creado_por   BIGINT      NOT NULL,
    creado_en    DATETIME    NOT NULL,
    vence_en     DATETIME    NOT NULL,
    usado_en     DATETIME    NULL,
    usado_ip     VARCHAR(45) NULL,
    PRIMARY KEY (id_enlace),
    UNIQUE KEY ux_enlace_token (token),
    KEY ix_enlace_os (id_os)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ============================================================
-- SP_CubrirFirmasConConstancia  (apoyo, NO es un endpoint)
-- Una sola firma del cliente vale para todo: copia la firma de la constancia (trazos o formato físico) a los responsables de los informes que aún no firmaron,
--   para que no haya que firmar informe por informe. No toca las firmas registradas una por una. Se llama dentro de la transacción del que firma.
-- Requiere la migración 105.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CubrirFirmasConConstancia;

DELIMITER $$

CREATE PROCEDURE SP_CubrirFirmasConConstancia(
    IN p_id_os BIGINT
)
proc: BEGIN
    DECLARE v_marca VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT 'Cubierto por la firma de la constancia';
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    INSERT INTO os_firma_responsable (id_os, clave, nombre, cargo, telefono, modo, trazos, hash_firma, nombre_firmante, ruta_foto, motivo, firmado_en, firmado_por, creado_por)
    SELECT p_id_os, r.clave, r.nombre, r.cargo, r.telefono, IF(k.trazos IS NULL, 'fisico', 'dispositivo'), k.trazos, k.hash_firma, k.firmante_nombre, NULL, v_marca,
           k.firmado_en, k.firmado_por, k.firmado_por
    FROM   tmp_fm_resp r
    JOIN   os_constancia k ON k.id_os = p_id_os AND k.firmado_en IS NOT NULL
    LEFT JOIN os_firma_responsable f ON f.id_os = p_id_os AND f.clave = r.clave
    WHERE  r.firmado = 0 OR f.motivo = v_marca
    ON DUPLICATE KEY UPDATE os_firma_responsable.modo = VALUES(modo), os_firma_responsable.trazos = VALUES(trazos), os_firma_responsable.hash_firma = VALUES(hash_firma),
                            os_firma_responsable.nombre_firmante = VALUES(nombre_firmante), os_firma_responsable.ruta_foto = NULL, os_firma_responsable.motivo = v_marca,
                            os_firma_responsable.firmado_en = VALUES(firmado_en), os_firma_responsable.firmado_por = VALUES(firmado_por),
                            os_firma_responsable.version = os_firma_responsable.version + 1;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
END$$

DELIMITER ;

-- ============================================================
-- SP_GuardarConstanciaMovil  (App Mobile HU-17 — firma del cliente, formato físico y "Generar constancia")
-- Una fila por OS (os_constancia). El estado de los informes lo arma SP_ArmarFirmasOsMovil (una sola vez). Se necesita al menos un informe completo.
--   p_accion = firma   : firma del cliente por dispositivo (p_trazos ≤ 30 000 caracteres + p_hash SHA-256) y p_nombre (quien firmó, 3 a 150).
--              fisico  : foto del formato en papel (p_ruta_foto, guardada por el caso de uso) y p_nombre (quien firmó). Es OPCIONAL: se suma a la firma del cliente.
--              generar : "Generar constancia": exige la firma del cliente; deja la constancia generada (una sola vez).
--   Con el servicio ya cerrado no se cambia nada. Orden de bloqueos: orden_servicio → constancia. Auditoría: auditoria_evento (entidad os_constancia).
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) generada, listo (todos los informes completos y los responsables resueltos),
--   cierre_listo (listo + firmada + generada y sin cerrar: el caso de uso genera el PDF y registra el cierre), ruta_foto_anterior.
-- La firma del cliente cubre también los informes (SP_CubrirFirmasConConstancia); por dispositivo exige que estén generados los de todos los equipos.
-- Requiere la migración 105 y la de la HU-15.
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
    IN p_ruta_foto  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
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

    START TRANSACTION;
    SELECT os.id_os INTO v_lock FROM orden_servicio os WHERE os.id_os = p_id_os FOR UPDATE;

    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
    IF v_comp = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Aún no hay informes técnicos generados en este servicio.' AS Mensaje; LEAVE proc;
    ELSEIF p_accion = 'firma' AND v_comp < v_inf THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La firma del cliente vale para todos los informes: primero genera los que faltan (', v_inf - v_comp, ').') AS Mensaje; LEAVE proc;
    END IF;

    INSERT IGNORE INTO os_constancia (id_os, creado_por) VALUES (p_id_os, p_id_usuario);
    SELECT k.firmado_en, k.generada_en, k.cerrada_en, k.ruta_foto INTO v_firmada, v_gen, v_cierre, v_foto_ant FROM os_constancia k WHERE k.id_os = p_id_os FOR UPDATE;
    IF v_cierre IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El servicio ya está cerrado: la constancia no se puede cambiar.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_accion = 'firma' THEN
        UPDATE os_constancia SET modo = 'dispositivo', firmante_nombre = p_nombre, trazos = p_trazos, hash_firma = p_hash, firmado_en = v_ahora, firmado_por = p_id_usuario,
               modificado_por = p_id_usuario WHERE id_os = p_id_os;
        SET v_firmada = v_ahora, v_texto = CONCAT('Firma del cliente (', p_nombre, ') por dispositivo.');
    ELSEIF p_accion = 'fisico' THEN
        UPDATE os_constancia SET ruta_foto = p_ruta_foto, firmante_nombre = p_nombre, firmado_en = IFNULL(firmado_en, v_ahora), firmado_por = IFNULL(firmado_por, p_id_usuario),
               modo = IF(trazos IS NULL, 'fisico', modo), modificado_por = p_id_usuario WHERE id_os = p_id_os;
        SET v_firmada = IFNULL(v_firmada, v_ahora), v_texto = CONCAT('Formato físico de la constancia firmado por ', p_nombre, '.');
    ELSE
        IF v_firmada IS NULL THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Primero el cliente debe firmar la constancia.' AS Mensaje; LEAVE proc;
        END IF;
        IF v_gen IS NULL THEN
            UPDATE os_constancia SET generada_en = v_ahora, generada_por = p_id_usuario, modificado_por = p_id_usuario WHERE id_os = p_id_os;
            SET v_gen = v_ahora;
        END IF;
        SET v_texto = 'Constancia de servicio generada.';
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('os_constancia', p_id_os, CONCAT('constancia_', p_accion), NULL, p_accion, LEFT(CONCAT(v_texto, ' ', v_num), 900), p_id_usuario, NOW(),
            JSON_OBJECT('id_os', p_id_os, 'hash', p_hash, 'firmante', p_nombre));

    -- Una sola firma del cliente cubre los informes pendientes
    CALL SP_CubrirFirmasConConstancia(p_id_os);
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    SET v_cierre_listo = IF(v_listo = 1 AND v_firmada IS NOT NULL AND v_gen IS NOT NULL, 1, 0);
    COMMIT;

    SELECT 2 AS IdTipoMensaje, v_texto AS Mensaje;
    SELECT IF(v_gen IS NULL, 0, 1) AS generada, v_listo AS listo, v_cierre_listo AS cierre_listo, IF(p_accion = 'fisico', v_foto_ant, NULL) AS ruta_foto_anterior;
END$$

DELIMITER ;

-- ============================================================
-- SP_ValidarEnlaceFirma  (apoyo, NO es un endpoint)
-- La regla, UNA sola vez, de cuándo un enlace de firma da acceso: existe, no se usó, no venció, la orden no está anulada y el cliente aún no firmó.
--   p_id_os queda NULL si no da acceso. p_id_usuario = el técnico que creó el enlace.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ValidarEnlaceFirma;

DELIMITER $$

CREATE PROCEDURE SP_ValidarEnlaceFirma(
    IN  p_token      VARCHAR(43) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_id_os      BIGINT,
    OUT p_id_usuario BIGINT
)
BEGIN
    SET p_id_os = NULL, p_id_usuario = NULL;
    SELECT e.id_os, e.creado_por INTO p_id_os, p_id_usuario
    FROM   os_firma_enlace e
    JOIN   orden_servicio os ON os.id_os = e.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
    WHERE  e.token = p_token AND e.usado_en IS NULL AND e.vence_en > UTC_TIMESTAMP()
      AND  NOT EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = e.id_os AND (k.firmado_en IS NOT NULL OR k.cerrada_en IS NOT NULL))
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
    IN p_token      VARCHAR(43) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg   VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_token VARCHAR(43)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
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
    WHERE  e.id_os = p_id_os AND e.usado_en IS NULL AND e.vence_en > v_ahora ORDER BY e.id_enlace DESC LIMIT 1;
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
-- SP_ObtenerFirmaPublica  (página pública de firma — sin sesión: el acceso lo da el enlace)
-- Resultados: 1 mensaje · 2 (solo éxito) id_os, id_usuario (técnico del enlace; no se envía al navegador), numero_os, cliente, contacto_nombre ·
--   3 informes (id_os_equipo, numero_informe, equipo, codigo_equipo).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerFirmaPublica;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerFirmaPublica(
    IN p_token VARCHAR(43) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE p_id_os BIGINT DEFAULT NULL;
    DECLARE v_usuario BIGINT DEFAULT NULL;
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

    CALL SP_ValidarEnlaceFirma(p_token, p_id_os, v_usuario);
    IF p_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Este enlace ya no está disponible.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT os.id_os, v_usuario AS id_usuario, os.numero AS numero_os, COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social) AS cliente, cc.nombres AS contacto_nombre
    FROM   orden_servicio os
    LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN contacto_cliente cc ON cc.id_contacto = os.id_contacto AND cc.SoftDelete = 0
    WHERE  os.id_os = p_id_os;
    SELECT i.id_os_equipo, i.numero_informe, i.equipo, i.codigo_equipo FROM tmp_fm_inf i WHERE i.completo = 1 ORDER BY i.n;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
END$$

DELIMITER ;

-- ============================================================
-- SP_FirmarEnlaceCliente  (página pública de firma)
-- El cliente firma desde el enlace: queda firmada y generada la constancia, la firma cubre los informes, el enlace deja de servir y se avisa a los técnicos
--   del servicio. Después el caso de uso genera el PDF y cierra el servicio (igual que desde la app).
-- Resultados: 1 mensaje · 2 (solo éxito) id_os, id_usuario (técnico del enlace).
-- Requiere las migraciones 105 y 144.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_FirmarEnlaceCliente;

DELIMITER $$

CREATE PROCEDURE SP_FirmarEnlaceCliente(
    IN p_token  VARCHAR(43)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_trazos MEDIUMTEXT   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_hash   VARCHAR(64)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ip     VARCHAR(45)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE p_id_os BIGINT DEFAULT NULL;
    DECLARE v_usuario BIGINT DEFAULT NULL;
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
    CALL SP_ValidarEnlaceFirma(p_token, p_id_os, v_usuario);
    IF p_id_os IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Este enlace ya no está disponible.' AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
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

-- ============================================================
-- SP_ObtenerServiciosProgramadosMovil  (App Mobile HU-03 — Agenda de servicios)
-- Lista de servicios (OS) del técnico que inició sesión, para la app de campo.
--   p_filtro   : 'todos' | 'hoy' | 'pendientes' | 'en_ejecucion'   (vacío = todos)
--   p_busqueda : texto libre sobre N° de OS, RQ, OM o cliente     (vacío = sin filtro)
-- Mismo universo que el menú (HU-02): OS vigentes desde hoy (o en curso) donde el
-- técnico es principal o integra el personal (os_personal).
-- Estado general de la tarjeta:
--   BLOQUEADO : OS bloqueada, expediente con bloqueo sin resolver o SSOMA bloqueado.
--   PENDIENTE : el cliente aún NO confirmó la programación, o está programado para una fecha posterior a hoy. Se ve completo (solo BLOQUEADO deshabilita el detalle).
--   LISTO     : el cliente aceptó (os.confirmacion_cliente) y llegó el día programado (hoy o antes: servicio en curso o atrasado).
--   (SSOMA se muestra aparte en la tarjeta; no cambia LISTO/PENDIENTE.)
-- "Hoy" = fecha de Lima (UTC-5), calculada desde UTC; es la misma regla de SP_ObtenerSalidaHabilitadaMovil.
-- La regla de BLOQUEADO está también en SP_ObtenerBloqueoServicioMovil (la usa el detalle): si se cambia, cambiar las dos.
-- Datos de la programación operativa (intranet, HU-36/38): horario inicio–fin, tipo de servicio, cantidad de técnicos y
--   objetivos = equipos que se confirmaron en la programación vigente (sin selección, todos los equipos de la OS).
-- alerta_predictiva: texto de la alerta sin resolver de mayor prioridad (máx. 120 caracteres); alertas_predictivas, la cantidad.
--   No se listan los servicios ya CERRADOS (constancia firmada y cerrada: os_constancia.cerrada_en), aunque la OS siga programada/en curso en el sistema.
-- pendiente_conformidad = todos los objetivos con informe generado y el servicio sin cerrar (falta la firma del cliente); se listan aunque haya pasado la fecha
--   o la orden figure finalizada, mientras tengan informes de los últimos 30 días.
-- Solo lectura. Usa CTE (sin tablas temporales).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerServiciosProgramadosMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerServiciosProgramadosMovil(
    IN p_id_usuario BIGINT,
    IN p_filtro     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_filtro   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_busqueda VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_hoy      DATE;

    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_hoy      = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    SET v_filtro   = LOWER(TRIM(IFNULL(p_filtro, '')));
    SET v_busqueda = NULLIF(TRIM(IFNULL(p_busqueda, '')), '');

    IF v_filtro NOT IN ('', 'todos', 'hoy', 'pendientes', 'en_ejecucion') THEN
        SELECT 1 AS IdTipoMensaje, 'Filtro no válido. Use todos, hoy, pendientes o en_ejecucion.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    WITH os_tecnico AS (
        SELECT os.*,
               IF(os.estado <> 'finalizada' AND (os.fecha_ejecucion >= v_hoy OR os.estado IN ('en_ruta', 'en_ejecucion', 'pausada')), 1, 0) AS vigente
        FROM   orden_servicio os
        WHERE  os.eliminado_en IS NULL
          AND  os.estado IN ('programada', 'en_ruta', 'en_ejecucion', 'pausada', 'reprogramada', 'bloqueada', 'finalizada')
          AND  NOT EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = os.id_os AND k.cerrada_en IS NOT NULL)
          -- Vigentes, y además las que tienen informes recientes: pueden estar esperando la conformidad del cliente aunque ya pasó su fecha
          AND  ((os.estado <> 'finalizada' AND (os.fecha_ejecucion >= v_hoy OR os.estado IN ('en_ruta', 'en_ejecucion', 'pausada')))
                OR EXISTS (SELECT 1 FROM informe_tecnico ir WHERE ir.id_os = os.id_os AND ir.eliminado_en IS NULL
                             AND ir.generado_en >= UTC_TIMESTAMP() - INTERVAL 30 DAY))
          AND  (os.id_tecnico_principal = p_id_usuario
                OR EXISTS (SELECT 1 FROM os_personal op
                           WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
    ),
    -- Objetivos: equipos de la OS confirmados en la programación vigente; sin selección (o sin programación), todos.
    objetivos AS (
        SELECT oe.id_os, oe.id_equipo
        FROM   os_equipo oe
        JOIN   os_tecnico o ON o.id_os = oe.id_os
        WHERE  oe.eliminado_en IS NULL
          AND  (NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                            JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
                            WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                              AND  pe.eliminado_en IS NULL)
                OR EXISTS (SELECT 1 FROM programacion_equipo pe
                           JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
                           WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                             AND  pe.eliminado_en IS NULL AND pe.id_equipo = oe.id_equipo))
    ),
    detalle AS (
        SELECT os.id_os,
               os.numero                                                   AS numero_os,
               rq.numero                                                   AS numero_rq,
               (SELECT om.numero FROM orden_metrologia om
                WHERE  om.id_os = os.id_os AND om.eliminado_en IS NULL
                ORDER BY om.id_om LIMIT 1)                                 AS numero_om,
               COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social)    AS cliente,
               os.fecha_ejecucion,
               TIME_FORMAT(os.hora_inicio, '%H:%i')                        AS hora_inicio,
               TIME_FORMAT(os.hora_fin_estimada, '%H:%i')                  AS hora_fin,
               os.estado                                                   AS estado_os,
               s.nombre                                                    AS sede,
               (SELECT t.String1 FROM tabla_maestra t
                WHERE  t.Descripcion = 'TIPO_SERVICIO' AND t.IdEmpresa = 1 AND t.Num1 = os.id_tipo_servicio
                ORDER BY t.IdMaestro DESC LIMIT 1)                         AS tipo_servicio,
               TRIM(CONCAT(IFNULL(tp.nombre, ''), ' ', IFNULL(tp.apellido, ''))) AS responsable,
               (SELECT COUNT(*) FROM os_personal op
                WHERE  op.id_os = os.id_os AND op.eliminado_en IS NULL)
               + IF(os.id_tecnico_principal IS NOT NULL
                    AND NOT EXISTS (SELECT 1 FROM os_personal op
                                    WHERE  op.id_os = os.id_os AND op.id_usuario = os.id_tecnico_principal
                                      AND  op.eliminado_en IS NULL), 1, 0) AS n_tecnicos,
               (SELECT COUNT(*) FROM objetivos ob WHERE ob.id_os = os.id_os) AS objetivos_total,
               (SELECT COUNT(DISTINCT ob.id_equipo) FROM objetivos ob
                JOIN   informe_tecnico it
                       ON it.id_os = os.id_os AND it.id_equipo = ob.id_equipo AND it.eliminado_en IS NULL
                      AND it.estado IN ('pendiente_revision', 'en_revision', 'aprobado')
                WHERE  ob.id_os = os.id_os)                                 AS objetivos_completados,
               os.confirmacion_cliente                                     AS cliente_confirmado,
               os.vigente                                                  AS vigente,
               -- Trabajo terminado (informe generado en TODOS los objetivos) y la orden sigue sin cerrar: falta la conformidad del cliente
               IF(EXISTS (SELECT 1 FROM objetivos ob WHERE ob.id_os = os.id_os)
                  AND NOT EXISTS (SELECT 1 FROM objetivos ob WHERE ob.id_os = os.id_os
                                    AND NOT EXISTS (SELECT 1 FROM informe_tecnico ig WHERE ig.id_os = os.id_os AND ig.id_equipo = ob.id_equipo
                                                      AND ig.eliminado_en IS NULL AND ig.generado_en IS NOT NULL)), 1, 0) AS pendiente_conformidad,
               -- SSOMA: el del técnico en esta OS; si no figura en os_personal, el peor del equipo
               COALESCE(
                   (SELECT op.estado_ssoma FROM os_personal op
                    WHERE  op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL LIMIT 1),
                   (SELECT CASE WHEN SUM(op.estado_ssoma = 'bloqueado') > 0 THEN 'bloqueado'
                                WHEN SUM(op.estado_ssoma = 'pendiente') > 0 THEN 'pendiente'
                                WHEN COUNT(*) > 0 THEN 'habilitado' END
                    FROM   os_personal op WHERE op.id_os = os.id_os AND op.eliminado_en IS NULL),
                   'pendiente')                                            AS estado_ssoma,
               (SELECT COUNT(*) FROM alerta_predictiva ap
                WHERE  ap.id_os = os.id_os AND ap.resuelta = 0 AND ap.eliminado_en IS NULL) AS alertas_predictivas,
               (SELECT LEFT(ap.descripcion, 120) FROM alerta_predictiva ap
                WHERE  ap.id_os = os.id_os AND ap.resuelta = 0 AND ap.eliminado_en IS NULL
                ORDER BY ap.id_prioridad DESC, ap.fecha_generacion DESC LIMIT 1) AS alerta_predictiva,
               (SELECT eb.descripcion FROM expediente_bloqueador eb
                WHERE  eb.id_expediente = os.id_expediente AND eb.resuelto = 0
                  AND  eb.clase = 'bloqueo' AND eb.eliminado_en IS NULL
                ORDER BY eb.id_bloqueador LIMIT 1)                         AS bloqueo_expediente
        FROM   os_tecnico os
        LEFT JOIN cliente            c  ON c.id_cliente      = os.id_cliente
        LEFT JOIN sede_cliente       s  ON s.id_sede         = os.id_sede
        LEFT JOIN usuario            tp ON tp.id_usuario     = os.id_tecnico_principal
        LEFT JOIN expediente_digital ed ON ed.id_expediente  = os.id_expediente
        LEFT JOIN requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
    ),
    con_estado AS (
        SELECT d.*,
               CASE
                   WHEN d.estado_os = 'bloqueada' OR d.bloqueo_expediente IS NOT NULL OR d.estado_ssoma = 'bloqueado'
                       THEN 'BLOQUEADO'
                   WHEN IFNULL(d.cliente_confirmado, 0) = 0
                       THEN 'PENDIENTE'
                   WHEN d.fecha_ejecucion <= v_hoy
                       THEN 'LISTO'
                   ELSE 'PENDIENTE'
               END AS estado_general,
               CASE
                   WHEN d.bloqueo_expediente IS NOT NULL THEN d.bloqueo_expediente
                   WHEN d.estado_ssoma = 'bloqueado'     THEN 'SSOMA bloqueado'
                   WHEN d.estado_os = 'bloqueada'        THEN 'Servicio bloqueado'
               END AS motivo_bloqueo
        FROM   detalle d
    )
    SELECT id_os, numero_os, numero_rq, numero_om, cliente, fecha_ejecucion, hora_inicio, estado_os,
           sede, responsable, objetivos_total, objetivos_completados, cliente_confirmado, estado_ssoma,
           alertas_predictivas, estado_general, motivo_bloqueo, hora_fin, tipo_servicio, n_tecnicos, alerta_predictiva, pendiente_conformidad
    FROM   con_estado
    WHERE  (vigente = 1 OR pendiente_conformidad = 1)
      AND  (v_filtro IN ('', 'todos')
            OR (v_filtro = 'hoy'          AND fecha_ejecucion = v_hoy)
            OR (v_filtro = 'pendientes'   AND estado_general = 'PENDIENTE')
            OR (v_filtro = 'en_ejecucion' AND estado_os IN ('en_ruta', 'en_ejecucion', 'pausada')))
      AND  (v_busqueda IS NULL
            OR numero_os LIKE CONCAT('%', v_busqueda, '%')
            OR numero_rq LIKE CONCAT('%', v_busqueda, '%')
            OR numero_om LIKE CONCAT('%', v_busqueda, '%')
            OR cliente   LIKE CONCAT('%', v_busqueda, '%'))
    ORDER BY (estado_os IN ('en_ruta', 'en_ejecucion', 'pausada')) DESC, fecha_ejecucion, hora_inicio;
END$$

DELIMITER ;

SELECT 'Firma por enlace (debe ser 7 y 1)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME IN ('SP_CubrirFirmasConConstancia', 'SP_GuardarConstanciaMovil', 'SP_ValidarEnlaceFirma', 'SP_CrearEnlaceFirmaMovil', 'SP_ObtenerFirmaPublica', 'SP_FirmarEnlaceCliente', 'SP_ObtenerServiciosProgramadosMovil')) AS procedimientos,
       (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'os_firma_enlace') AS tabla;
