-- Salir de planta con la firma del cliente pendiente: permitido, y se avisa a Jefatura (notificación «Firma del cliente pendiente», con la hora real y si fue sin señal).
-- 1 SP nuevo (SP_AvisarFirmaPendienteSalidaMovil) y 1 existente (SP_RegistrarMarcacionJornadaMovil, misma firma). Idempotente.
-- Ejecutar con Alt+X en DBeaver sobre total_weight_stg ANTES de desplegar el backend. Primero el SP nuevo (lo llama el otro).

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

-- ============================================================
-- SP_RegistrarMarcacionJornadaMovil  (App Mobile HU-20 — «Reloj marcador»: marcar un paso de la jornada · escritura)
-- Marca inicio de labores, inicio/fin de refrigerio, salida de planta o fin de labores del técnico del token.
--   · Primero el «Inicio de labores». Desde ahí, refrigerio (opcional) y salida de planta en cualquier orden; durante el refrigerio solo se puede terminarlo;
--     «Fin de labores» exige la salida de planta. Una jornada finalizada no se reabre.
--   · Hora: la del teléfono (p_marcado_utc, UTC) cuando se marcó sin conexión; se valida: no puede ser del futuro (se usa la del servidor), ni de hace más
--     de 20 h, ni anterior a la marcación previa. Sin hora = la del servidor. El día es el de Lima.
--   · GPS obligatorio (rango válido, distinto de 0,0, precisión 0 a 5000 m). Lugar = la sede de cliente más cercana a 300 m o menos (si hay).
--   · Ingreso: «a tiempo» si marcó hasta JORNADA_TOLERANCIA_MIN minutos después del inicio programado; si no, «tardanza» con los minutos.
--   · Idempotente: la misma marcación del día ya registrada (reintento de la cola sin conexión) responde éxito con repetida = 1, sin duplicar.
--   · Salida de planta (HU-20): confirma que el técnico concluyó el servicio programado en ejecución. Si a sus equipos (los visibles en la app) les falta ejecutar alguno,
--     NO deja salir (regla de negocio); si están todos, la OS pasa a «finalizada» (evento de campo CIERRE, hora fin real, auditoría) y sale del Seguimiento Operativo (queda en
--     Revisión de Informes). Con otro servicio del día en ejecución la salida se puede marcar de nuevo (jornada_salida guarda cada salida; jornada_marcacion solo la primera).
--   · Salir con la firma del cliente pendiente se permite (sin señal, o el cliente ya no está en planta): SP_AvisarFirmaPendienteSalidaMovil avisa a Jefatura con la hora real.
--   · Cada marcación deja también una posición en ubicacion_tecnico: el técnico aparece de inmediato en el mapa del Seguimiento Operativo de la intranet.
--   · Programación parcial (FN_OsPorVisitas = 1): la salida de planta concluye la VISITA del día del técnico (no la OS): se exigen ejecutados
--     solo los equipos de esa visita, la visita pasa a finalizada (hora_fin_real), el evento CIERRE lleva su id_programacion y el estado de la
--     OS lo deriva SP_RecalcularEstadoOsProgramaciones (finalizada solo cuando terminan todas las visitas y no quedan equipos por programar).
-- Auditoría: auditoria_evento (jornada_marcacion). Se bloquea al usuario para serializar sus marcaciones.
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) marcación registrada y el estado siguiente.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarMarcacionJornadaMovil;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarMarcacionJornadaMovil(
    IN p_id_usuario   BIGINT,
    IN p_tipo         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_latitud      DECIMAL(10,7),
    IN p_longitud     DECIMAL(10,7),
    IN p_precision    DECIMAL(8,1),
    IN p_marcado_utc  DATETIME,
    IN p_sin_conexion TINYINT
)
proc: BEGIN
    DECLARE v_ahora_utc DATETIME;
    DECLARE v_marcado   DATETIME;
    DECLARE v_fecha     DATE;
    DECLARE v_n         INT;
    DECLARE v_estado    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_sig       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ultima    DATETIME;
    DECLARE v_estado2   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_sig2      VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_n2        INT;
    DECLARE v_visitas   TINYINT DEFAULT 0;
    DECLARE v_estado_rec VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ult2      DATETIME;
    DECLARE v_id_usr    BIGINT;
    DECLARE v_existente BIGINT DEFAULT NULL;
    DECLARE v_ini_min   DECIMAL(18,6);
    DECLARE v_tol       DECIMAL(18,6);
    DECLARE v_loc_min   INT;
    DECLARE v_dif       INT DEFAULT NULL;
    DECLARE v_punt      VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_lugar     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id        BIGINT;
    DECLARE v_nombre    VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_falta     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ini       TINYINT DEFAULT 0;
    DECLARE v_ri        TINYINT DEFAULT 0;
    DECLARE v_rf        TINYINT DEFAULT 0;
    DECLARE v_sal       TINYINT DEFAULT 0;
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_num_os    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_prog   BIGINT DEFAULT NULL;
    DECLARE v_n_prog    INT DEFAULT 0;
    DECLARE v_pend      INT DEFAULT 0;
    DECLARE v_tipo_cie  INT DEFAULT NULL;
    DECLARE v_cerro     TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0
       OR NOT EXISTS (SELECT 1 FROM usuario u WHERE u.id_usuario = p_id_usuario AND u.eliminado_en IS NULL AND u.estado = 'activo') THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF IFNULL(p_tipo, '') NOT IN ('inicio_labores', 'inicio_refrigerio', 'fin_refrigerio', 'salida_planta', 'fin_labores') THEN
        SELECT 1 AS IdTipoMensaje, 'La marcación no es válida.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_latitud IS NULL OR p_longitud IS NULL OR p_latitud NOT BETWEEN -90 AND 90 OR p_longitud NOT BETWEEN -180 AND 180
       OR (p_latitud = 0 AND p_longitud = 0) THEN
        SELECT 1 AS IdTipoMensaje, 'No se pudo tomar tu ubicación. Activa el GPS e inténtalo de nuevo.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_precision IS NOT NULL AND (p_precision < 0 OR p_precision > 5000) THEN
        SELECT 1 AS IdTipoMensaje, 'La precisión de la ubicación no es válida.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_nombre = CASE p_tipo WHEN 'inicio_labores' THEN 'Inicio de labores' WHEN 'inicio_refrigerio' THEN 'Inicio de refrigerio'
                               WHEN 'fin_refrigerio' THEN 'Fin de refrigerio' WHEN 'salida_planta' THEN 'Salida de planta' ELSE 'Fin de labores' END;

    -- Hora de la marcación (la del teléfono si es creíble)
    SET v_ahora_utc = UTC_TIMESTAMP();
    SET v_marcado   = v_ahora_utc;
    IF p_marcado_utc IS NOT NULL THEN
        IF p_marcado_utc < DATE_SUB(v_ahora_utc, INTERVAL 20 HOUR) THEN
            SELECT 1 AS IdTipoMensaje, 'La marcación es demasiado antigua y no se puede registrar.' AS Mensaje; LEAVE proc;
        END IF;
        IF p_marcado_utc <= DATE_ADD(v_ahora_utc, INTERVAL 2 MINUTE) THEN SET v_marcado = p_marcado_utc; END IF;
    END IF;
    SET v_fecha = DATE(CONVERT_TZ(v_marcado, '+00:00', '-05:00'));

    START TRANSACTION;
    SELECT u.id_usuario INTO v_id_usr FROM usuario u WHERE u.id_usuario = p_id_usuario FOR UPDATE;

    -- Reintento de una marcación ya registrada
    CALL SP_EstadoJornadaMovil(p_id_usuario, v_fecha, v_n, v_estado, v_sig, v_ultima);
    SELECT IFNULL(MAX(j.tipo = 'inicio_labores'), 0), IFNULL(MAX(j.tipo = 'inicio_refrigerio'), 0), IFNULL(MAX(j.tipo = 'fin_refrigerio'), 0), IFNULL(MAX(j.tipo = 'salida_planta'), 0)
    INTO   v_ini, v_ri, v_rf, v_sal
    FROM   jornada_marcacion j WHERE j.id_usuario = p_id_usuario AND j.fecha = v_fecha;
    SELECT j.id_marcacion INTO v_existente FROM jornada_marcacion j WHERE j.id_usuario = p_id_usuario AND j.fecha = v_fecha AND j.tipo = p_tipo LIMIT 1;
    -- Salida adicional (otro servicio del día): su repetición se reconoce por la hora marcada
    IF p_tipo = 'salida_planta' AND v_sal = 1 THEN
        SET v_existente = NULL;
        SELECT s.id_salida INTO v_existente FROM jornada_salida s WHERE s.id_usuario = p_id_usuario AND s.fecha = v_fecha AND s.marcado_utc = v_marcado LIMIT 1;
        IF v_existente IS NULL THEN
            SELECT j.id_marcacion INTO v_existente FROM jornada_marcacion j WHERE j.id_usuario = p_id_usuario AND j.fecha = v_fecha AND j.tipo = 'salida_planta' AND j.marcado_utc = v_marcado LIMIT 1;
        END IF;
    END IF;
    IF v_existente IS NOT NULL THEN
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, CONCAT(v_nombre, ' ya estaba registrada.') AS Mensaje;
        SELECT p_tipo AS tipo, 1 AS repetida, v_estado AS estado, v_sig AS siguiente, NULL AS hora, NULL AS lugar, NULL AS puntualidad, NULL AS minutos_diferencia;
        LEAVE proc;
    END IF;

    -- Qué se puede marcar ahora
    IF v_sig IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Tu jornada de hoy ya finalizó.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_falta = CASE
        WHEN p_tipo <> 'inicio_labores' AND v_ini = 0 THEN 'Inicio de labores'
        WHEN p_tipo = 'fin_refrigerio' AND v_ri = 0 THEN 'Inicio de refrigerio'
        WHEN p_tipo IN ('salida_planta', 'fin_labores') AND v_ri = 1 AND v_rf = 0 THEN 'Fin de refrigerio'
        WHEN p_tipo = 'fin_labores' AND v_sig = 'salida_planta' THEN 'Salida de planta'
        WHEN p_tipo = 'fin_labores' AND v_sal = 0 THEN 'Salida de planta' END;
    IF v_falta IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Primero marca «', v_falta, '».') AS Mensaje; LEAVE proc;
    END IF;
    IF p_tipo = 'salida_planta' AND v_sal = 1 AND v_sig <> 'salida_planta' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ya marcaste la salida de planta y no tienes otro servicio en ejecución.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_ultima IS NOT NULL AND v_marcado < v_ultima THEN SET v_marcado = v_ultima; END IF;

    -- Salida de planta: el servicio programado en ejecución debe tener todos sus equipos ejecutados
    IF p_tipo = 'salida_planta' THEN
        SELECT os.id_os, os.numero INTO v_id_os, v_num_os
        FROM   orden_servicio os
        WHERE  os.eliminado_en IS NULL AND os.estado = 'en_ejecucion'
          AND  (os.id_tecnico_principal = p_id_usuario
                OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
          AND  EXISTS (SELECT 1 FROM programacion pg WHERE pg.id_os = os.id_os AND pg.estado = 'confirmada' AND pg.eliminado_en IS NULL AND pg.fecha_ejecucion = v_fecha)
        ORDER BY os.id_os LIMIT 1;
        IF v_id_os IS NOT NULL THEN
            SET v_visitas = FN_OsPorVisitas(v_id_os);
            IF v_visitas = 1 THEN
                -- La visita de hoy del técnico que está en campo
                SET v_id_prog = (SELECT pg.id_programacion FROM programacion pg
                                 JOIN   programacion_tecnico pt ON pt.id_programacion = pg.id_programacion AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL
                                 WHERE  pg.id_os = v_id_os AND pg.estado <> 'cancelada' AND pg.eliminado_en IS NULL AND pg.fecha_ejecucion = v_fecha
                                   AND  pg.estado_campo IN ('en_ejecucion', 'en_ruta')
                                 ORDER BY (pg.estado_campo = 'en_ejecucion') DESC, pg.hora_inicio, pg.id_programacion LIMIT 1);
            END IF;
            IF v_id_prog IS NULL THEN
                SELECT MAX(pg.id_programacion) INTO v_id_prog FROM programacion pg
                WHERE  pg.id_os = v_id_os AND pg.estado = 'confirmada' AND pg.eliminado_en IS NULL AND pg.fecha_ejecucion = v_fecha;
            END IF;
            SELECT COUNT(*) INTO v_n_prog FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.eliminado_en IS NULL;
            -- mismos equipos que ve el técnico en la app (SP_ArmarObjetivosMovil); por visitas, solo los de la visita
            SELECT COUNT(*) INTO v_pend
            FROM   os_equipo oe
            WHERE  oe.id_os = v_id_os AND oe.eliminado_en IS NULL AND IFNULL(oe.estado_ejecucion, '') <> 'ejecutado'
              AND  (v_n_prog = 0 OR (oe.ingresado_en_campo = 1 AND v_visitas = 0)
                    OR EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL));
            IF v_pend > 0 THEN
                ROLLBACK;
                SELECT 1 AS IdTipoMensaje,
                       CONCAT('Aún falta ejecutar ', v_pend, IF(v_pend = 1, ' equipo', ' equipos'), ' del servicio ', v_num_os, '. Termina el trabajo antes de marcar la salida de planta.') AS Mensaje;
                LEAVE proc;
            END IF;
        END IF;
    END IF;

    -- Ingreso: a tiempo o tardanza
    IF p_tipo = 'inicio_labores' THEN
        CALL SP_LeerParametroProgramacion('JORNADA_INICIO_MIN',     465, v_ini_min);
        CALL SP_LeerParametroProgramacion('JORNADA_TOLERANCIA_MIN', 5,   v_tol);
        SET v_loc_min = HOUR(CONVERT_TZ(v_marcado, '+00:00', '-05:00')) * 60 + MINUTE(CONVERT_TZ(v_marcado, '+00:00', '-05:00'));
        SET v_dif   = v_loc_min - CAST(v_ini_min AS SIGNED);
        SET v_punt  = IF(v_dif <= v_tol, 'a_tiempo', 'tardanza');
        SET v_dif   = GREATEST(v_dif, 0);
    END IF;

    -- Lugar: la sede de cliente más cercana (300 m o menos)
    SELECT x.lugar INTO v_lugar
    FROM (SELECT LEFT(CONCAT(c.razon_social, IF(NULLIF(sc.nombre, '') IS NULL, '', CONCAT(' – ', sc.nombre))), 200) AS lugar,
                 6371000 * 2 * ASIN(SQRT(POW(SIN(RADIANS(sc.latitud - p_latitud) / 2), 2)
                              + COS(RADIANS(p_latitud)) * COS(RADIANS(sc.latitud)) * POW(SIN(RADIANS(sc.longitud - p_longitud) / 2), 2))) AS d
          FROM sede_cliente sc
          JOIN cliente c ON c.id_cliente = sc.id_cliente
          WHERE sc.SoftDelete = 0 AND sc.latitud IS NOT NULL AND sc.longitud IS NOT NULL) x
    WHERE x.d <= 300
    ORDER BY x.d
    LIMIT 1;

    IF p_tipo = 'salida_planta' AND v_sal = 1 THEN
        SET v_id = NULL;   -- salida adicional: la marcación del día ya existe (índice único); queda registrada en jornada_salida
    ELSE
        INSERT INTO jornada_marcacion (id_usuario, fecha, tipo, marcado_utc, latitud, longitud, precision_m, lugar, puntualidad, minutos_diferencia, sin_conexion)
        VALUES (p_id_usuario, v_fecha, p_tipo, v_marcado, p_latitud, p_longitud, IF(p_precision IS NULL, NULL, ROUND(p_precision)), v_lugar, v_punt, v_dif,
                IF(IFNULL(p_sin_conexion, 0) = 1, 1, 0));
        SET v_id = LAST_INSERT_ID();
    END IF;

    IF p_tipo = 'salida_planta' THEN
        INSERT INTO jornada_salida (id_usuario, fecha, id_os, marcado_utc, latitud, longitud, precision_m, lugar, sin_conexion)
        VALUES (p_id_usuario, v_fecha, v_id_os, v_marcado, p_latitud, p_longitud, IF(p_precision IS NULL, NULL, ROUND(p_precision)), v_lugar,
                IF(IFNULL(p_sin_conexion, 0) = 1, 1, 0));
        IF v_id IS NULL THEN SET v_id = LAST_INSERT_ID(); END IF;

        IF v_id_os IS NOT NULL THEN
            SELECT t.Num1 INTO v_tipo_cie FROM tabla_maestra t WHERE t.Descripcion = 'TIPO_EVENTO_CAMPO' AND t.IdEmpresa = 1 AND t.String2 = 'CIERRE' LIMIT 1;
            IF v_tipo_cie IS NOT NULL THEN
                INSERT INTO evento_campo (id_os, id_programacion, id_usuario, id_tipo_evento, timestamp_utc, latitud, longitud, sincronizado, notas, creado_por)
                VALUES (v_id_os, IF(v_visitas = 1, v_id_prog, NULL), p_id_usuario, v_tipo_cie, v_marcado, p_latitud, p_longitud, 1,
                        IF(v_visitas = 1, 'Salida de planta marcada en el Reloj marcador: el técnico concluyó la visita.',
                                          'Salida de planta marcada en el Reloj marcador: el técnico concluyó el servicio.'), p_id_usuario);
            END IF;
            IF v_visitas = 1 AND v_id_prog IS NOT NULL THEN
                UPDATE programacion
                SET    estado_campo = 'finalizada', hora_fin_real = TIME(CONVERT_TZ(v_marcado, '+00:00', '-05:00')), modificado_por = p_id_usuario
                WHERE  id_programacion = v_id_prog;
                CALL SP_RecalcularEstadoOsProgramaciones(v_id_os, p_id_usuario, v_estado_rec);
            ELSE
                UPDATE orden_servicio
                SET    estado = 'finalizada', hora_fin_real = TIME(CONVERT_TZ(v_marcado, '+00:00', '-05:00')), modificado_por = p_id_usuario, modificado_en = NOW()
                WHERE  id_os = v_id_os;
                SET v_estado_rec = 'finalizada';
            END IF;
            INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
            VALUES ('orden_servicio', v_id_os, 'cerrar_por_salida_planta', 'en_ejecucion', v_estado_rec,
                    LEFT(CONCAT('El técnico marcó la salida de planta a las ', TIME_FORMAT(CONVERT_TZ(v_marcado, '+00:00', '-05:00'), '%H:%i'),
                                IF(v_visitas = 1, ' y concluyó la visita del servicio ', ' y concluyó el servicio '), v_num_os, '.'), 900),
                    p_id_usuario, NOW(), JSON_OBJECT('id_os', v_id_os, 'fecha', DATE_FORMAT(v_fecha, '%Y-%m-%d'),
                                                     'id_programacion', IF(v_visitas = 1, v_id_prog, NULL)));
            SET v_cerro = 1;
            -- El técnico puede salir aunque el cliente no haya firmado: se avisa a Jefatura que la firma sigue pendiente (no puede hacer fallar la marcación)
            CALL SP_AvisarFirmaPendienteSalidaMovil(p_id_usuario, v_id_os, IF(v_visitas = 1, v_id_prog, NULL), v_marcado, IFNULL(p_sin_conexion, 0));
        END IF;
    END IF;

    -- La posición queda en el seguimiento: el técnico se ve en el mapa de la intranet apenas marca
    INSERT INTO ubicacion_tecnico (id_usuario, id_os, latitud, longitud, precision_m, direccion, timestamp_utc)
    VALUES (p_id_usuario, NULL, p_latitud, p_longitud, IF(p_precision IS NULL, NULL, ROUND(p_precision)), v_lugar, v_marcado);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('jornada_marcacion', v_id, CONCAT('marcar_', p_tipo), v_estado, NULL,
            LEFT(CONCAT(v_nombre, ' a las ', TIME_FORMAT(CONVERT_TZ(v_marcado, '+00:00', '-05:00'), '%H:%i'),
                        IF(v_punt = 'tardanza', CONCAT(' (tardanza de ', v_dif, ' min)'), ''), IF(IFNULL(p_sin_conexion, 0) = 1, ' · marcada sin conexión', ''), '.'), 300),
            p_id_usuario, NOW(), JSON_OBJECT('tipo', p_tipo, 'fecha', DATE_FORMAT(v_fecha, '%Y-%m-%d'), 'puntualidad', v_punt));

    COMMIT;

    CALL SP_EstadoJornadaMovil(p_id_usuario, v_fecha, v_n2, v_estado2, v_sig2, v_ult2);
    SELECT 2 AS IdTipoMensaje, CONCAT(v_nombre, ' registrado.',
                                      IF(v_cerro = 1,
                                         IF(v_visitas = 1 AND IFNULL(v_estado_rec, '') <> 'finalizada',
                                            CONCAT(' La visita del servicio ', v_num_os, ' quedó finalizada.'),
                                            CONCAT(' El servicio ', v_num_os, ' quedó finalizado.')), '')) AS Mensaje;
    SELECT p_tipo AS tipo, 0 AS repetida, v_estado2 AS estado, v_sig2 AS siguiente,
           TIME_FORMAT(CONVERT_TZ(v_marcado, '+00:00', '-05:00'), '%H:%i:%s') AS hora, v_lugar AS lugar, v_punt AS puntualidad, v_dif AS minutos_diferencia;
END$$

DELIMITER ;
