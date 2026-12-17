-- Flujo Operaciones antes de SSOMA (reunión con el cliente 14/12/2026, bloque 1) — Paso 1 de M8: pre-asignación.
-- Operaciones asigna los técnicos tentativos y la fecha tentativa (un día) a una o varias OS/OM emitidas y las envía a SSOMA,
-- que valida a ESOS técnicos (SP_EvaluarSsomaOsInterno). Una vez enviada ya no se cambian los técnicos: si SSOMA detecta un
-- técnico no habilitado, devuelve la OS a Operaciones (SP_DevolverPreasignacionSsoma) y se pre-asigna de nuevo.
-- Acceso: prog_gestionar (módulo operaciones).
--   p_ids_os: JSON [ids]. Una OS = pre-asignación individual; varias (hasta 20, mismo cliente) = pre-asignación masiva:
--     los mismos técnicos, fecha y franja para todas. Todo o nada: si una OS no cumple, no se guarda ninguna.
--   p_fecha: fecha tentativa (hoy en adelante). p_hora_inicio / p_hora_fin: franja horaria opcional (las dos o ninguna).
--   p_id_tecnico_principal: obligatorio. p_ids_apoyo: JSON [ids] opcional (hasta 10 técnicos en total).
-- Reglas: cada OS existe, está EMITIDA y no está en SSOMA (paso 1: nueva o devuelta por SSOMA); técnicos activos de Servicio
--   Técnico o Metrología, sin jefaturas ni asistentes.
-- Efectos por OS: la pre-asignación anterior vigente (si la hay) queda reemplazada; se guarda la nueva con sus técnicos; la OS
--   entra a SSOMA en pendiente_ssoma (evento os_recibida) y se evalúa al instante; auditoría y aviso al área SSOMA.
-- Resultados: 1 mensaje, 2 una fila por OS (id_os, numero, id_preasignacion, estado_ssoma).
DROP PROCEDURE IF EXISTS SP_PreAsignarOs;

DELIMITER $$

CREATE PROCEDURE SP_PreAsignarOs(
    IN p_id_usuario           BIGINT,
    IN p_ids_os               JSON,
    IN p_fecha                DATE,
    IN p_hora_inicio          TIME,
    IN p_hora_fin             TIME,
    IN p_id_tecnico_principal BIGINT,
    IN p_ids_apoyo            JSON,
    IN p_observaciones        VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_n        INT DEFAULT 0;
    DECLARE v_existen  INT DEFAULT 0;
    DECLARE v_clientes INT DEFAULT 0;
    DECLARE v_texto    VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_obs      VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_os    BIGINT;
    DECLARE v_id_pre   BIGINT;
    DECLARE v_ant      VARCHAR(30);
    DECLARE v_nue      VARCHAR(30);
    DECLARE v_alerta   TINYINT;
    DECLARE v_tecnicos VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para pre-asignar servicios.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_ids_os IS NULL OR JSON_TYPE(p_ids_os) <> 'ARRAY'
       OR (p_ids_apoyo IS NOT NULL AND JSON_TYPE(p_ids_apoyo) <> 'ARRAY') THEN
        SELECT 1 AS IdTipoMensaje, 'Las órdenes y los técnicos de apoyo deben enviarse como listas de identificadores.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_fecha IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Indica la fecha tentativa.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_fecha < CURDATE() THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha tentativa no puede ser anterior a hoy.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF (p_hora_inicio IS NULL) <> (p_hora_fin IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Indica la franja horaria completa (inicio y fin) o déjala vacía.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_hora_inicio IS NOT NULL AND p_hora_fin <= p_hora_inicio THEN
        SELECT 1 AS IdTipoMensaje, 'La hora fin de la franja debe ser posterior a la hora de inicio.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_tecnico_principal, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Selecciona el técnico principal.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_obs = NULLIF(TRIM(IFNULL(p_observaciones, '')), '');

    -- ── Órdenes y técnicos recibidos (sin repetidos) ─────────────────────
    DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
    DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
    CREATE TEMPORARY TABLE tmp_pre_os (n INT NOT NULL AUTO_INCREMENT, id_os BIGINT NOT NULL, estado_ssoma VARCHAR(30) NULL,
                                       PRIMARY KEY (n), UNIQUE KEY (id_os));
    CREATE TEMPORARY TABLE tmp_pre_tec (id_usuario BIGINT NOT NULL, rol VARCHAR(10) NOT NULL, PRIMARY KEY (id_usuario));

    INSERT IGNORE INTO tmp_pre_os (id_os)
    SELECT jt.id FROM JSON_TABLE(p_ids_os, '$[*]' COLUMNS (id BIGINT PATH '$')) jt WHERE jt.id IS NOT NULL AND jt.id > 0;
    INSERT INTO tmp_pre_tec (id_usuario, rol) VALUES (p_id_tecnico_principal, 'principal');
    IF p_ids_apoyo IS NOT NULL THEN
        INSERT IGNORE INTO tmp_pre_tec (id_usuario, rol)
        SELECT jt.id, 'apoyo' FROM JSON_TABLE(p_ids_apoyo, '$[*]' COLUMNS (id BIGINT PATH '$')) jt WHERE jt.id IS NOT NULL AND jt.id > 0;
    END IF;

    SELECT COUNT(*) INTO v_n FROM tmp_pre_os;
    IF v_n = 0 OR v_n > 20 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
        SELECT 1 AS IdTipoMensaje, IF(v_n = 0, 'Selecciona al menos una orden.', 'La pre-asignación masiva admite hasta 20 órdenes.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF (SELECT COUNT(*) FROM tmp_pre_tec) > 10 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
        SELECT 1 AS IdTipoMensaje, 'Una pre-asignación admite hasta 10 técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF EXISTS (SELECT 1 FROM tmp_pre_tec t
               WHERE NOT EXISTS (SELECT 1 FROM usuario u
                                 WHERE u.id_usuario = t.id_usuario AND u.eliminado_en IS NULL AND u.estado = 'activo'
                                   AND u.area IN ('servicio_tecnico', 'metrologia')
                                   AND (u.cargo IS NULL OR (u.cargo NOT LIKE 'jefe\_%' AND u.cargo NOT LIKE 'asistente\_%')))) THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
        SELECT 1 AS IdTipoMensaje, 'Uno o más técnicos no están activos o no pertenecen a Servicio Técnico o Metrología.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    -- Bloquea las órdenes (en orden de id) para que dos usuarios no las pre-asignen a la vez
    SELECT COUNT(*), COUNT(DISTINCT os.id_cliente) INTO v_existen, v_clientes
    FROM orden_servicio os
    JOIN tmp_pre_os t ON t.id_os = os.id_os
    WHERE os.eliminado_en IS NULL
    FOR UPDATE;

    IF v_existen < v_n THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
        SELECT 1 AS IdTipoMensaje, 'Una o más órdenes no existen.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_clientes > 1 THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
        SELECT 1 AS IdTipoMensaje, 'En la pre-asignación masiva todas las órdenes deben ser del mismo cliente.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_texto = NULL;
    SELECT CONCAT('La orden ', os.numero, ' está ', REPLACE(os.estado, '_', ' '), ': solo se pre-asigna una orden emitida.')
    INTO   v_texto
    FROM   tmp_pre_os t JOIN orden_servicio os ON os.id_os = t.id_os
    WHERE  os.estado <> 'emitida'
    ORDER BY os.id_os LIMIT 1;
    IF v_texto IS NULL THEN
        SELECT CONCAT('La orden ', os.numero, ' ya está en SSOMA (', REPLACE(v.estado_ssoma, '_', ' '),
                      '): sus técnicos solo cambian si SSOMA la devuelve a Operaciones.')
        INTO   v_texto
        FROM   tmp_pre_os t
        JOIN   orden_servicio os      ON os.id_os = t.id_os
        JOIN   ssoma_validacion_os v  ON v.id_os = t.id_os
        ORDER BY os.id_os LIMIT 1;
    END IF;
    IF v_texto IS NOT NULL THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
        DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
        SELECT 1 AS IdTipoMensaje, v_texto AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT GROUP_CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)) ORDER BY (t.rol = 'principal') DESC, u.nombre SEPARATOR ', ')
    INTO   v_tecnicos
    FROM   tmp_pre_tec t JOIN usuario u ON u.id_usuario = t.id_usuario;

    -- ── Una pre-asignación por orden y su entrada a SSOMA ────────────────
    SET v_n = 1;
    WHILE v_n <= (SELECT MAX(n) FROM tmp_pre_os) DO
        SET v_id_os = (SELECT id_os FROM tmp_pre_os WHERE n = v_n);

        UPDATE os_preasignacion SET estado = 'reemplazada', modificado_por = p_id_usuario
        WHERE id_os = v_id_os AND estado = 'vigente' AND eliminado_en IS NULL;

        INSERT INTO os_preasignacion (id_os, estado, fecha_tentativa, hora_inicio, hora_fin, observaciones, creado_por)
        VALUES (v_id_os, 'vigente', p_fecha, p_hora_inicio, p_hora_fin, v_obs, p_id_usuario);
        SET v_id_pre = LAST_INSERT_ID();

        INSERT INTO os_preasignacion_tecnico (id_preasignacion, id_usuario, rol, creado_por)
        SELECT v_id_pre, t.id_usuario, t.rol, p_id_usuario FROM tmp_pre_tec t;

        INSERT INTO ssoma_validacion_os (id_os, estado_ssoma) VALUES (v_id_os, 'pendiente_ssoma');
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (v_id_os, 'os_recibida', p_id_usuario,
                JSON_OBJECT('origen', 'preasignacion', 'idPreasignacion', v_id_pre, 'fechaTentativa', DATE_FORMAT(p_fecha, '%Y-%m-%d'),
                            'tecnicos', (SELECT JSON_ARRAYAGG(id_usuario) FROM tmp_pre_tec)));

        CALL SP_EvaluarSsomaOsInterno(v_id_os, 'emision', p_id_usuario, v_ant, v_nue, v_alerta);
        UPDATE tmp_pre_os SET estado_ssoma = v_nue WHERE n = v_n;

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion,
                                      id_usuario, registrado_en, metadata)
        SELECT 'orden_servicio', v_id_os, 'preasignar_os', 'emitida', 'emitida',
               LEFT(CONCAT(os.tipo, ' ', os.numero, ' pre-asignada para el ', DATE_FORMAT(p_fecha, '%d/%m/%Y'),
                           IF(p_hora_inicio IS NULL, '', CONCAT(' de ', TIME_FORMAT(p_hora_inicio, '%H:%i'), ' a ', TIME_FORMAT(p_hora_fin, '%H:%i'))),
                           ' con ', IFNULL(v_tecnicos, 'sus técnicos'), '. Pasa a SSOMA.'), 1000),
               p_id_usuario, NOW(), JSON_OBJECT('idPreasignacion', v_id_pre, 'masiva', v_existen > 1)
        FROM orden_servicio os WHERE os.id_os = v_id_os;

        SET v_n = v_n + 1;
    END WHILE;

    -- Aviso al área SSOMA: órdenes con técnicos tentativos por validar
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT u.id_usuario, 5,
           IF(v_existen = 1, CONCAT('OS por validar en SSOMA: ', MAX(os.numero)),
              CONCAT(v_existen, ' OS por validar en SSOMA')),
           LEFT(CONCAT('Operaciones pre-asignó ', GROUP_CONCAT(os.numero ORDER BY os.id_os SEPARATOR ', '), ' para el ',
                       DATE_FORMAT(p_fecha, '%d/%m/%Y'), ' con ', IFNULL(v_tecnicos, 'sus técnicos'),
                       '. Valida los documentos SSOMA de esos técnicos.'), 1000),
           'orden_servicio', MIN(os.id_os), NOW(), p_id_usuario
    FROM usuario u
    CROSS JOIN tmp_pre_os t
    JOIN orden_servicio os ON os.id_os = t.id_os
    WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.area = 'ssoma' AND u.id_usuario <> p_id_usuario
    GROUP BY u.id_usuario;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_existen = 1, 'Orden pre-asignada: pasó a SSOMA para validar a los técnicos.',
              CONCAT(v_existen, ' órdenes pre-asignadas: pasaron a SSOMA para validar a los técnicos.')) AS Mensaje;

    SELECT t.id_os, os.numero,
           (SELECT MAX(p.id_preasignacion) FROM os_preasignacion p WHERE p.id_os = t.id_os AND p.estado = 'vigente') AS id_preasignacion,
           t.estado_ssoma
    FROM tmp_pre_os t JOIN orden_servicio os ON os.id_os = t.id_os
    ORDER BY t.n;

    DROP TEMPORARY TABLE IF EXISTS tmp_pre_os;
    DROP TEMPORARY TABLE IF EXISTS tmp_pre_tec;
END$$

DELIMITER ;
