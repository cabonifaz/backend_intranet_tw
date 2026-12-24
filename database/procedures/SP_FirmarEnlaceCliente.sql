-- ============================================================
-- SP_FirmarEnlaceCliente  (página pública de firma)
-- Enlace de un responsable (clave): firma solo sus informes. Enlace de conformidad: el cliente firma desde el enlace: queda firmada y generada la constancia, la firma cubre los informes, el enlace deja de servir y se avisa a los técnicos
--   del servicio. Después el caso de uso genera el PDF y cierra el servicio (igual que desde la app).
-- Programación parcial: si el enlace es de una visita (os_firma_enlace.id_programacion) la firma va a la constancia de ESA visita, cubre solo
--   sus informes y deja sin uso solo los enlaces de esa visita. El caso de uso cierra esa visita (id_programacion en el resultado).
-- Resultados: 1 mensaje · 2 (solo éxito) id_os, id_usuario (técnico del enlace), id_programacion (NULL = por OS).
-- Requiere las migraciones 105, 144 y 153.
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
    DECLARE v_prog BIGINT DEFAULT NULL;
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
    CALL SP_ValidarEnlaceFirma(p_token, p_id_os, v_usuario, v_clave, v_prog);
    IF p_id_os IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Este enlace ya no está disponible.' AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_prog, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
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
        SELECT p_id_os AS id_os, v_usuario AS id_usuario, v_prog AS id_programacion;
        LEAVE proc;
    END IF;

    IF v_inf = 0 OR v_comp < v_inf THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Los informes del servicio se están actualizando. Vuelve a intentarlo más tarde.' AS Mensaje; LEAVE proc;
    END IF;

    INSERT IGNORE INTO os_constancia (id_os, id_programacion, creado_por) VALUES (p_id_os, v_prog, v_usuario);
    UPDATE os_constancia SET modo = 'dispositivo', firmante_nombre = p_nombre, trazos = p_trazos, hash_firma = p_hash, firmado_en = v_ahora, firmado_por = v_usuario,
           generada_en = v_ahora, generada_por = v_usuario, modificado_por = v_usuario WHERE id_os = p_id_os AND clave_visita = IFNULL(v_prog, 0);
    CALL SP_CubrirFirmasConConstancia(p_id_os, v_prog);
    -- Dejan de servir los enlaces de esa visita (los de otras visitas siguen)
    UPDATE os_firma_enlace SET usado_en = v_ahora, usado_ip = p_ip WHERE id_os = p_id_os AND (id_programacion <=> v_prog) AND usado_en IS NULL;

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
            v_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'id_programacion', v_prog, 'hash', p_hash, 'firmante', p_nombre, 'ip', p_ip));
    -- El cliente ya firmó: el aviso «Firma del cliente pendiente» a Jefatura (si se creó al salir de planta) deja de estar pendiente
    UPDATE notificacion SET leido = 1, fecha_lectura = IFNULL(fecha_lectura, NOW())
    WHERE  clave_alerta = CONCAT('firma_pendiente:', p_id_os, ':', IFNULL(v_prog, 0)) AND IFNULL(leido, 0) = 0
      AND  EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = p_id_os AND k.clave_visita = IFNULL(v_prog, 0) AND k.firmado_en IS NOT NULL);
    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Firma registrada. ¡Gracias!' AS Mensaje;
    SELECT p_id_os AS id_os, v_usuario AS id_usuario, v_prog AS id_programacion;
END$$

DELIMITER ;
