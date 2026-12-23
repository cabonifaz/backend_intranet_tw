-- ============================================================
-- SP_AvisarFirmaPendienteSalidaMovil  (App Mobile — apoyo, NO es un endpoint · lo llama SP_RegistrarMarcacionJornadaMovil)
-- El técnico puede marcar su salida de planta aunque el cliente no haya firmado (sin señal, o el cliente ya no está en planta y se le entregará el link / QR).
-- Cuando esa salida concluye el servicio (o la visita) y la conformidad del cliente en la constancia sigue SIN firmar, o quedan responsables de informes sin
-- firmar, avisa a Jefatura (quienes aprueban las órdenes de esa área: SP_ArmarAprobadoresOsMovil; si no hay, los administradores):
--   notificación «Firma del cliente pendiente · OS-…» (módulo control_campo, tipo firma_pendiente, prioridad alta) con la hora REAL de la salida y si se marcó sin señal
--   (al sincronizar la cola del teléfono). No duplica: mientras la anterior siga sin leer no se crea otra para la misma OS / visita.
-- Nunca hace fallar la marcación: ante cualquier error termina en silencio y la marcación sigue.
-- p_id_programacion: la visita (programación parcial) o NULL.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AvisarFirmaPendienteSalidaMovil;

DELIMITER $$

CREATE PROCEDURE SP_AvisarFirmaPendienteSalidaMovil(
    IN p_id_usuario      BIGINT,
    IN p_id_os           BIGINT,
    IN p_id_programacion BIGINT,
    IN p_marcado_utc     DATETIME,
    IN p_sin_conexion    TINYINT
)
proc: BEGIN
    DECLARE v_num      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico  VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;
    DECLARE v_firmo    TINYINT DEFAULT 0;
    DECLARE v_clave    VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_faltan   TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    END;

    SELECT os.numero INTO v_num FROM orden_servicio os WHERE os.id_os = p_id_os LIMIT 1;
    IF v_num IS NULL THEN LEAVE proc; END IF;

    SET v_firmo = IF(EXISTS (SELECT 1 FROM os_constancia k
                             WHERE k.id_os = p_id_os AND k.clave_visita = IFNULL(p_id_programacion, 0) AND k.firmado_en IS NOT NULL), 1, 0);

    CALL SP_ArmarFirmasOsMovil(p_id_os, p_id_programacion, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    IF v_firmo = 1 AND IFNULL(v_ok, 0) >= IFNULL(v_resp, 0) THEN LEAVE proc; END IF;   -- nada pendiente

    SET v_clave = CONCAT('firma_pendiente:', p_id_os, ':', IFNULL(p_id_programacion, 0));
    IF EXISTS (SELECT 1 FROM notificacion n WHERE n.clave_alerta = v_clave AND IFNULL(n.leido, 0) = 0) THEN LEAVE proc; END IF;

    SELECT TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_tecnico FROM usuario WHERE id_usuario = p_id_usuario;
    SET v_faltan = CONCAT(IF(v_firmo = 0, 'la conformidad del cliente en la constancia', ''),
                          IF(v_firmo = 0 AND IFNULL(v_resp, 0) > IFNULL(v_ok, 0), ' y ', ''),
                          IF(IFNULL(v_resp, 0) > IFNULL(v_ok, 0), CONCAT(IFNULL(v_resp, 0) - IFNULL(v_ok, 0), ' firma(s) de responsable de informes'), ''));

    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    CALL SP_ArmarAprobadoresOsMovil(p_id_os);
    IF (SELECT COUNT(*) FROM tmp_aprobadores WHERE id_usuario <> p_id_usuario) = 0 THEN
        INSERT IGNORE INTO tmp_aprobadores (id_usuario)
        SELECT u.id_usuario FROM usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.rol_sistema IN ('administrador', 'admin');
    END IF;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por, modulo_origen, tipo_origen, prioridad_origen, clave_alerta)
    SELECT a.id_usuario, 5,
           CONCAT('Firma del cliente pendiente: ', v_num),
           LEFT(CONCAT(v_tecnico, ' salió de planta a las ', TIME_FORMAT(CONVERT_TZ(p_marcado_utc, '+00:00', '-05:00'), '%H:%i'),
                       IF(IFNULL(p_sin_conexion, 0) = 1, ' (sin señal)', ''), ' y de ', v_num, ' falta ', v_faltan,
                       '. El cliente puede firmar desde su link o QR, o en formato físico.'), 3000),
           'orden_servicio', p_id_os, NOW(), p_id_usuario, 'control_campo', 'firma_pendiente', 'alta', v_clave
    FROM   tmp_aprobadores a
    WHERE  a.id_usuario <> p_id_usuario;
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_os, 'salida_con_firma_pendiente', NULL, NULL,
            LEFT(CONCAT(v_tecnico, ' salió de planta con firma pendiente en ', v_num, ': falta ', v_faltan, '.'), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'id_programacion', p_id_programacion, 'sin_conexion', IFNULL(p_sin_conexion, 0), 'cliente_firmo', v_firmo));
END$$

DELIMITER ;
