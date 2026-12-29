-- M18 Evaluaciones (HU-102) Registra o edita una evaluación y opcionalmente la emite.
--   p_id_evaluacion = 0 crea (número EV-####-AAAA, correlativo que reinicia cada año); > 0 edita (solo en borrador o programada:
--   en ejecución ya la abrió el técnico en la app).
--   p_emitir = 1 deja la evaluación en 'programada' (la ficha ya programa: fecha + técnicos; NO pasa por Mód 8). Una programada que se
--   edita sigue programada. p_emitir = 0 sobre una nueva o un borrador = borrador.
--   Para programar: RQ elegible, sede del cliente, al menos 1 equipo, técnico responsable y fecha desde hoy.
--   RQ elegible: área Servicio Técnico (catálogo 64), no anulado ni cerrado, sin otra evaluación activa.
--   Equipos: del cliente del RQ, activos, sin otra evaluación activa. p_ids_equipos = arreglo JSON de id_equipo.
--   Técnicos: usuarios activos de Servicio Técnico (sin asistentes); el apoyo es opcional y distinto del responsable.
--   Estado operativo: al quedar programada, los equipos sin movimiento pasan a 'evaluacion'; los que se quitan vuelven a NULL.
--   Notifica al quedar programada (técnicos y Jefe de Servicio Técnico) y, en una programada, a los técnicos nuevos.
-- id_servicio queda NULL (lo usará la app móvil). Resultados: 1 mensaje, 2 evaluación guardada.
DROP PROCEDURE IF EXISTS SP_GuardarEvaluacion;

DELIMITER $$

CREATE PROCEDURE SP_GuardarEvaluacion(
    IN p_id_usuario             BIGINT,
    IN p_id_evaluacion          BIGINT,
    IN p_id_rq                  BIGINT,
    IN p_id_sede                BIGINT,
    IN p_recojo_equipos         TINYINT,
    IN p_ids_equipos            JSON,
    IN p_fecha_evaluacion       DATE,
    IN p_id_tecnico_responsable BIGINT,
    IN p_id_tecnico_apoyo       BIGINT,
    IN p_observaciones          TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_emitir                 TINYINT
)
proc: BEGIN
    DECLARE v_id          BIGINT DEFAULT NULL;
    DECLARE v_estado_act  VARCHAR(20) DEFAULT NULL;
    DECLARE v_estado_new  VARCHAR(20) DEFAULT 'borrador';
    DECLARE v_resp_act    BIGINT DEFAULT NULL;
    DECLARE v_apoyo_act   BIGINT DEFAULT NULL;
    DECLARE v_cliente     BIGINT DEFAULT NULL;
    DECLARE v_numero      VARCHAR(20) DEFAULT NULL;
    DECLARE v_numero_rq   VARCHAR(20) DEFAULT NULL;
    DECLARE v_razon       VARCHAR(500) DEFAULT NULL;
    DECLARE v_sede_nombre VARCHAR(200) DEFAULT NULL;
    DECLARE v_corr        INT DEFAULT 0;
    DECLARE v_anio        INT DEFAULT 0;
    DECLARE v_n_json      INT DEFAULT 0;
    DECLARE v_n_validos   INT DEFAULT 0;
    DECLARE v_n_ocupados  INT DEFAULT 0;
    DECLARE v_emitida     TINYINT DEFAULT 0;
    DECLARE v_usuario     VARCHAR(200) DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para registrar evaluaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET p_id_evaluacion = IFNULL(p_id_evaluacion, 0);
    SET p_observaciones = NULLIF(TRIM(IFNULL(p_observaciones, '')), '');
    IF p_id_tecnico_apoyo IS NOT NULL AND p_id_tecnico_apoyo <= 0 THEN SET p_id_tecnico_apoyo = NULL; END IF;
    IF p_id_tecnico_responsable IS NOT NULL AND p_id_tecnico_responsable <= 0 THEN SET p_id_tecnico_responsable = NULL; END IF;

    -- Evaluación existente
    IF p_id_evaluacion > 0 THEN
        SELECT id_evaluacion, estado, id_tecnico_responsable, id_tecnico_apoyo, numero_evaluacion
          INTO v_id, v_estado_act, v_resp_act, v_apoyo_act, v_numero
        FROM evaluacion WHERE id_evaluacion = p_id_evaluacion AND eliminado_en IS NULL;
        IF v_id IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje;
            LEAVE proc;
        END IF;
        IF v_estado_act NOT IN ('borrador', 'programada') THEN
            SELECT 1 AS IdTipoMensaje, 'La evaluación ya no se puede editar: el técnico ya la inició o fue cerrada o anulada.' AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    SET v_estado_new = IF(IFNULL(p_emitir, 0) = 1 OR v_estado_act = 'programada', 'programada', 'borrador');

    -- RQ elegible
    SELECT r.id_cliente, r.numero, c.razon_social INTO v_cliente, v_numero_rq, v_razon
    FROM requerimiento r
    JOIN tabla_maestra ta ON ta.IdMaestro = 64 AND ta.IdEmpresa = 1 AND ta.Num1 = r.id_area AND ta.String2 = 'servicio_tecnico'
    LEFT JOIN cliente c   ON c.id_cliente = r.id_cliente
    WHERE r.id_requerimiento = p_id_rq AND r.SoftDelete = 0 AND r.estado NOT IN ('anulado', 'cerrado');
    IF v_cliente IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El RQ no existe, está anulado o cerrado, o no se deriva a Servicio Técnico.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM evaluacion ev
               WHERE ev.id_rq = p_id_rq AND ev.eliminado_en IS NULL AND ev.estado <> 'anulada'
                 AND ev.id_evaluacion <> p_id_evaluacion) THEN
        SELECT 1 AS IdTipoMensaje, CONCAT('El RQ ', v_numero_rq, ' ya tiene una evaluación activa.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Sede del cliente
    SELECT nombre INTO v_sede_nombre FROM sede_cliente
    WHERE id_sede = p_id_sede AND id_cliente = v_cliente AND SoftDelete = 0;
    IF v_sede_nombre IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Elige una sede del cliente del RQ.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Equipos
    DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
    CREATE TEMPORARY TABLE tmp_ev_eq (id_equipo BIGINT NOT NULL PRIMARY KEY) ENGINE=MEMORY;
    IF p_ids_equipos IS NOT NULL AND JSON_TYPE(p_ids_equipos) = 'ARRAY' THEN
        INSERT IGNORE INTO tmp_ev_eq (id_equipo)
        SELECT j.id FROM JSON_TABLE(p_ids_equipos, '$[*]' COLUMNS (id BIGINT PATH '$')) j WHERE j.id > 0;
    END IF;
    SELECT COUNT(*) INTO v_n_json FROM tmp_ev_eq;

    SELECT COUNT(*) INTO v_n_validos
    FROM tmp_ev_eq t
    JOIN equipo_cliente ec ON ec.id_equipo = t.id_equipo
    WHERE ec.id_cliente = v_cliente AND ec.SoftDelete = 0 AND ec.estado = 'activo';
    IF v_n_validos <> v_n_json THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
        SELECT 1 AS IdTipoMensaje, 'Uno o más equipos no son del cliente del RQ o no están activos.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_n_ocupados
    FROM tmp_ev_eq t
    WHERE EXISTS (SELECT 1 FROM evaluacion_equipo ee
                  JOIN evaluacion ev ON ev.id_evaluacion = ee.id_evaluacion
                  WHERE ee.id_equipo = t.id_equipo AND ee.eliminado_en IS NULL AND ev.eliminado_en IS NULL
                    AND ev.estado IN ('borrador', 'programada', 'en_ejecucion') AND ev.id_evaluacion <> p_id_evaluacion);
    IF v_n_ocupados > 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_n_ocupados, ' equipo(s) ya están en otra evaluación activa.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Técnicos
    IF p_id_tecnico_responsable IS NULL AND p_id_tecnico_apoyo IS NOT NULL THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
        SELECT 1 AS IdTipoMensaje, 'Elige primero el técnico responsable.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_id_tecnico_apoyo IS NOT NULL AND p_id_tecnico_apoyo = p_id_tecnico_responsable THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
        SELECT 1 AS IdTipoMensaje, 'El técnico de apoyo debe ser distinto del responsable.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF (p_id_tecnico_responsable IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM usuario u WHERE u.id_usuario = p_id_tecnico_responsable AND u.eliminado_en IS NULL AND u.estado = 'activo'
              AND u.area = 'servicio_tecnico' AND (u.cargo IS NULL OR u.cargo NOT LIKE 'asistente\_%')))
       OR (p_id_tecnico_apoyo IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM usuario u WHERE u.id_usuario = p_id_tecnico_apoyo AND u.eliminado_en IS NULL AND u.estado = 'activo'
              AND u.area = 'servicio_tecnico' AND (u.cargo IS NULL OR u.cargo NOT LIKE 'asistente\_%'))) THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
        SELECT 1 AS IdTipoMensaje, 'Los técnicos deben ser usuarios activos de Servicio Técnico.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Requisitos para programar
    IF v_estado_new = 'programada' THEN
        IF v_n_json = 0 THEN
            DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
            SELECT 1 AS IdTipoMensaje, 'Selecciona al menos un equipo para emitir la evaluación.' AS Mensaje;
            LEAVE proc;
        END IF;
        IF p_id_tecnico_responsable IS NULL THEN
            DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
            SELECT 1 AS IdTipoMensaje, 'Elige el técnico responsable para emitir la evaluación.' AS Mensaje;
            LEAVE proc;
        END IF;
        IF p_fecha_evaluacion IS NULL OR p_fecha_evaluacion < CURDATE() THEN
            DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;
            SELECT 1 AS IdTipoMensaje, 'La fecha de la evaluación es obligatoria y no puede ser anterior a hoy.' AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    SET v_emitida = IF(v_estado_new = 'programada' AND IFNULL(v_estado_act, 'borrador') = 'borrador', 1, 0);
    SELECT LEFT(TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))), 200) INTO v_usuario FROM usuario WHERE id_usuario = p_id_usuario;

    START TRANSACTION;

    IF v_id IS NULL THEN
        SET v_anio = YEAR(CURDATE());
        SELECT IFNULL(MAX(CAST(SUBSTRING_INDEX(SUBSTRING(numero_evaluacion, 4), '-', 1) AS UNSIGNED)), 0) + 1 INTO v_corr
        FROM evaluacion WHERE numero_evaluacion LIKE CONCAT('EV-%-', v_anio) FOR UPDATE;
        SET v_numero = CONCAT('EV-', LPAD(v_corr, 4, '0'), '-', v_anio);

        INSERT INTO evaluacion (numero_evaluacion, id_rq, id_cliente, id_sede, recojo_equipos, id_tecnico_responsable, id_tecnico_apoyo,
                                fecha_evaluacion, estado, observaciones_internas, emitido_en, emitido_por, creado_por)
        VALUES (v_numero, p_id_rq, v_cliente, p_id_sede, IF(IFNULL(p_recojo_equipos, 0) = 1, 1, 0), p_id_tecnico_responsable, p_id_tecnico_apoyo,
                p_fecha_evaluacion, v_estado_new, p_observaciones,
                IF(v_emitida = 1, NOW(), NULL), IF(v_emitida = 1, p_id_usuario, NULL), p_id_usuario);
        SET v_id = LAST_INSERT_ID();

        INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario)
        VALUES (v_id, 'registro', 'Evaluación registrada', CONCAT('Registrada sobre el RQ ', v_numero_rq, ' por ', IFNULL(v_usuario, 'el sistema'), '.'),
                NULL, 'borrador', p_id_usuario);
    ELSE
        -- Libera el estado operativo de los equipos actuales (se vuelve a marcar abajo si siguen y queda programada)
        IF v_estado_act = 'programada' THEN
        UPDATE equipo_cliente ec
        JOIN evaluacion_equipo ee ON ee.id_equipo = ec.id_equipo AND ee.id_evaluacion = v_id AND ee.eliminado_en IS NULL
        SET ec.estado_operativo = NULL, ec.UsuMod = LEFT(CONCAT('auto: evaluacion ', v_numero), 100), ec.FchMod = NOW()
        WHERE ec.estado_operativo = 'evaluacion'
          AND NOT EXISTS (SELECT 1 FROM evaluacion_equipo e2
                          JOIN evaluacion ev2 ON ev2.id_evaluacion = e2.id_evaluacion
                          WHERE e2.id_equipo = ec.id_equipo AND e2.eliminado_en IS NULL AND ev2.eliminado_en IS NULL
                            AND ev2.id_evaluacion <> v_id AND ev2.estado IN ('programada', 'en_ejecucion'));
        END IF;

        UPDATE evaluacion
        SET id_rq = p_id_rq, id_cliente = v_cliente, id_sede = p_id_sede, recojo_equipos = IF(IFNULL(p_recojo_equipos, 0) = 1, 1, 0),
            id_tecnico_responsable = p_id_tecnico_responsable, id_tecnico_apoyo = p_id_tecnico_apoyo,
            fecha_evaluacion = p_fecha_evaluacion, estado = v_estado_new, observaciones_internas = p_observaciones,
            emitido_en = IF(v_emitida = 1, NOW(), emitido_en), emitido_por = IF(v_emitida = 1, p_id_usuario, emitido_por),
            modificado_por = p_id_usuario
        WHERE id_evaluacion = v_id;

        INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario)
        VALUES (v_id, 'edicion', 'Evaluación editada', CONCAT('Datos de la ficha actualizados por ', IFNULL(v_usuario, 'el sistema'), '.'),
                v_estado_act, v_estado_act, p_id_usuario);
    END IF;

    -- Equipos: quita los que ya no van y agrega los nuevos
    UPDATE evaluacion_equipo ee
    LEFT JOIN tmp_ev_eq t ON t.id_equipo = ee.id_equipo
    SET ee.eliminado_en = NOW(), ee.eliminado_por = p_id_usuario
    WHERE ee.id_evaluacion = v_id AND ee.eliminado_en IS NULL AND t.id_equipo IS NULL;

    INSERT INTO evaluacion_equipo (id_evaluacion, id_equipo, creado_por)
    SELECT v_id, t.id_equipo, p_id_usuario
    FROM tmp_ev_eq t
    WHERE NOT EXISTS (SELECT 1 FROM evaluacion_equipo ee
                      WHERE ee.id_evaluacion = v_id AND ee.id_equipo = t.id_equipo AND ee.eliminado_en IS NULL);

    DROP TEMPORARY TABLE IF EXISTS tmp_ev_eq;

    IF v_estado_new = 'programada' THEN
        UPDATE equipo_cliente ec
        JOIN evaluacion_equipo ee ON ee.id_equipo = ec.id_equipo AND ee.id_evaluacion = v_id AND ee.eliminado_en IS NULL
        SET ec.estado_operativo = 'evaluacion', ec.UsuMod = LEFT(CONCAT('auto: evaluacion ', v_numero), 100), ec.FchMod = NOW()
        WHERE ec.estado_operativo IS NULL AND ec.SoftDelete = 0;
    END IF;

    IF v_emitida = 1 THEN
        INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario)
        VALUES (v_id, 'emision', 'Evaluación emitida y programada',
                CONCAT('Programada para el ', DATE_FORMAT(p_fecha_evaluacion, '%d/%m/%Y'), ' con ', v_n_json, ' equipo(s). Emitida por ',
                       IFNULL(v_usuario, 'el sistema'), '.'),
                'borrador', 'programada', p_id_usuario);

        -- Técnicos: nueva asignación
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                                  modulo_origen, tipo_origen, prioridad_origen)
        SELECT x.id_usuario, 5, CONCAT('Nueva evaluación asignada: ', v_numero),
               LEFT(CONCAT('Evaluación ', v_numero, ' de ', IFNULL(v_razon, 'el cliente'), ' en ', v_sede_nombre, ' para el ',
                           DATE_FORMAT(p_fecha_evaluacion, '%d/%m/%Y'), IF(IFNULL(p_recojo_equipos, 0) = 1, ' (recojo de equipos al laboratorio).', ' (in situ).')), 1000),
               'evaluacion', v_id, NOW(), p_id_usuario, 'evaluaciones', 'asignacion', 'normal'
        FROM (SELECT p_id_tecnico_responsable AS id_usuario UNION SELECT p_id_tecnico_apoyo) x
        WHERE x.id_usuario IS NOT NULL AND x.id_usuario <> p_id_usuario;

        -- Jefe de Servicio Técnico
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                                  modulo_origen, tipo_origen, prioridad_origen)
        SELECT u.id_usuario, 5, CONCAT('Evaluación programada: ', v_numero),
               LEFT(CONCAT(IFNULL(v_usuario, 'Se'), ' programó la evaluación ', v_numero, ' de ', IFNULL(v_razon, 'el cliente'), ' para el ',
                           DATE_FORMAT(p_fecha_evaluacion, '%d/%m/%Y'), '.'), 1000),
               'evaluacion', v_id, NOW(), p_id_usuario, 'evaluaciones', 'cambio_estado', 'normal'
        FROM usuario u
        WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.area = 'servicio_tecnico'
          AND u.rol_sistema IN ('supervisor', 'administrador')
          AND u.id_usuario <> p_id_usuario
          AND u.id_usuario <> IFNULL(p_id_tecnico_responsable, 0) AND u.id_usuario <> IFNULL(p_id_tecnico_apoyo, 0);
    ELSEIF v_estado_act = 'programada' THEN
        -- Programada editada: avisa a los técnicos que entran
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                                  modulo_origen, tipo_origen, prioridad_origen)
        SELECT x.id_usuario, 5, CONCAT('Nueva evaluación asignada: ', v_numero),
               LEFT(CONCAT('Te asignaron la evaluación ', v_numero, ' de ', IFNULL(v_razon, 'el cliente'), ' para el ',
                           DATE_FORMAT(p_fecha_evaluacion, '%d/%m/%Y'), '.'), 1000),
               'evaluacion', v_id, NOW(), p_id_usuario, 'evaluaciones', 'asignacion', 'normal'
        FROM (SELECT p_id_tecnico_responsable AS id_usuario UNION SELECT p_id_tecnico_apoyo) x
        WHERE x.id_usuario IS NOT NULL AND x.id_usuario <> p_id_usuario
          AND x.id_usuario <> IFNULL(v_resp_act, 0) AND x.id_usuario <> IFNULL(v_apoyo_act, 0);
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           CASE WHEN v_emitida = 1 THEN CONCAT('Evaluación ', v_numero, ' emitida y programada.')
                WHEN p_id_evaluacion > 0 THEN CONCAT('Evaluación ', v_numero, ' actualizada.')
                ELSE CONCAT('Evaluación ', v_numero, ' guardada como borrador.') END AS Mensaje;

    SELECT e.id_evaluacion, e.numero_evaluacion, e.estado, v_emitida AS emitida,
           e.id_tecnico_responsable, e.id_tecnico_apoyo, e.fecha_evaluacion
    FROM evaluacion e WHERE e.id_evaluacion = v_id;
END$$

DELIMITER ;
