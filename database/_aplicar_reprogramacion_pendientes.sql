-- Reprogramación de los objetivos pendientes de una visita en la MISMA OS / OM: tabla nueva (migración 161), 7 SP nuevos y 6 SP existentes (aprobaciones, menú de Jefatura, bandeja de Programación Operativa y avisos de aprobación del Centro de Notificaciones de la intranet). Idempotente. Ejecutar con Alt+X en DBeaver ANTES de desplegar el backend. No cambia ninguna firma. No requiere PROGRAMACION_PARCIAL: para el resto de las órdenes la programación de la intranet no cambia.

-- ============================================================
-- Migración 161 — Reprogramación de los objetivos pendientes de una visita, en la MISMA OS / OM (App Mobile)
--   Al cerrar la jornada el técnico propone una nueva fecha para los objetivos que quedaron sin concluir; Jefatura la aprueba (Aprobaciones) y esos
--   objetivos salen de la visita de hoy (conservan todo lo avanzado) para que Programación agende la nueva visita de la misma orden. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS reprogramacion_os_solicitud (
    id_solicitud       BIGINT       NOT NULL AUTO_INCREMENT,
    id_os              BIGINT       NOT NULL,
    id_programacion    BIGINT       NOT NULL,                        -- la visita de la que salen los objetivos pendientes
    id_tecnico         BIGINT       NOT NULL,
    fecha_propuesta    DATE         NOT NULL,
    hora_inicio        TIME         NOT NULL,
    hora_fin           TIME         NOT NULL,
    motivo             VARCHAR(500) NOT NULL,
    objetivos          INT          NOT NULL DEFAULT 0,              -- de la visita, al momento de pedirlo
    pendientes         INT          NOT NULL DEFAULT 0,
    estado             ENUM('pendiente','aprobada','rechazada') NOT NULL DEFAULT 'pendiente',
    area_destino       VARCHAR(30)  NULL,
    solicitado_en      DATETIME     NULL,
    id_jefe            BIGINT       NULL,
    resuelto_en        DATETIME     NULL,
    comentario         VARCHAR(500) NULL,
    -- AUDITORÍA
    creado_en          DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por         BIGINT       NULL,
    modificado_en      DATETIME     NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por     BIGINT       NULL,
    eliminado_en       DATETIME     NULL,
    eliminado_por      BIGINT       NULL,
    PRIMARY KEY (id_solicitud),
    KEY ix_reprog_os_solicitud (id_os, estado),
    KEY ix_reprog_os_estado (estado, solicitado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

SELECT 'Migración 161 (debe ser 1)' AS verificacion, COUNT(*) AS valor FROM information_schema.TABLES
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'reprogramacion_os_solicitud';



-- ============================================================
-- SP_ResolverVisitaReprogramacionMovil  (App Mobile — reprogramación de pendientes · apoyo, NO es un endpoint)
-- Resuelve la programación (visita) de la que salen los objetivos pendientes, SIN depender del parámetro PROGRAMACION_PARCIAL:
--   · OS por visitas (FN_OsPorVisitas = 1): la visita del técnico (SP_ResolverProgramacionTecnicoMovil: la de hoy, la próxima o la última).
--   · OS por OS (lo normal hoy): su programación vigente = la última no cancelada.
--   p_prog (OUT): NULL si no hay; p_mensaje (OUT): el porqué. No valida permisos ni escribe nada.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverVisitaReprogramacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverVisitaReprogramacionMovil(
    IN  p_id_usuario BIGINT,
    IN  p_id_os      BIGINT,
    OUT p_prog       BIGINT,
    OUT p_mensaje    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    SET p_prog = NULL, p_mensaje = NULL;
    IF FN_OsPorVisitas(p_id_os) = 1 THEN
        CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 0, 0, p_prog, p_mensaje);
    ELSE
        SELECT MAX(pr.id_programacion) INTO p_prog
        FROM   programacion pr
        WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL;
    END IF;
    IF p_prog IS NULL AND p_mensaje IS NULL THEN
        SET p_mensaje = 'No se encontró la programación de este servicio.';
    END IF;
END$$

DELIMITER ;


-- ============================================================
-- SP_ArmarPendientesVisitaMovil  (App Mobile — reprogramación de pendientes · apoyo, NO es un endpoint)
-- Arma en la tabla temporal tmp_rp_pend los objetivos de UNA visita (programación) que siguen sin informe técnico generado: los equipos de programacion_equipo
-- de esa programación (id_os_equipo, id_equipo, código). Quien la llame debe terminar con DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend.
--   p_n_obj  (OUT): equipos elegidos para la visita.
--   p_n_pend (OUT): los que siguen sin informe generado.
-- Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ArmarPendientesVisitaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ArmarPendientesVisitaMovil(
    IN  p_id_os           BIGINT,
    IN  p_id_programacion BIGINT,
    OUT p_n_obj           INT,
    OUT p_n_pend          INT
)
BEGIN
    DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
    CREATE TEMPORARY TABLE tmp_rp_pend (
        id_os_equipo BIGINT NOT NULL,
        id_equipo    BIGINT NOT NULL,
        codigo       VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        PRIMARY KEY (id_os_equipo)
    ) ENGINE=InnoDB;

    SELECT COUNT(DISTINCT oe.id) INTO p_n_obj
    FROM   os_equipo oe
    JOIN   programacion_equipo pe ON pe.id_equipo = oe.id_equipo AND pe.id_programacion = p_id_programacion AND pe.eliminado_en IS NULL
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL;

    INSERT IGNORE INTO tmp_rp_pend (id_os_equipo, id_equipo, codigo)
    SELECT oe.id, oe.id_equipo, COALESCE(NULLIF(ec.codigo_cliente, ''), ec.codigo_tw)
    FROM   os_equipo oe
    JOIN   programacion_equipo pe ON pe.id_equipo = oe.id_equipo AND pe.id_programacion = p_id_programacion AND pe.eliminado_en IS NULL
    LEFT JOIN equipo_cliente ec   ON ec.id_equipo = oe.id_equipo
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  NOT EXISTS (SELECT 1 FROM informe_tecnico it
                       WHERE  it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.generado_en IS NOT NULL AND it.eliminado_en IS NULL);

    SELECT COUNT(*) INTO p_n_pend FROM tmp_rp_pend;
END$$

DELIMITER ;


-- ============================================================
-- SP_ObtenerReprogramacionMovil  (App Mobile — "Reprogramar lo pendiente" de la OS / OM · solo lectura)
-- Para la OS del técnico: ¿puede reprogramar los objetivos que quedaron sin concluir en su visita? y la última solicitud (si hay).
--   disponible = 1 solo si: la OS no está cerrada, su visita (SP_ResolverVisitaReprogramacionMovil; funciona con o sin PROGRAMACION_PARCIAL)
--   tiene equipos elegidos, no está cerrada y le quedan objetivos sin informe generado. Si no, motivo_no_disponible dice por qué.
-- Resultados: 1 mensaje; 2 (numero_os, estado_os, disponible, motivo_no_disponible, objetivos, pendientes, codigos, estado, fecha_propuesta, hora_inicio, hora_fin, motivo, comentario).
--   estado: NULL | pendiente | aprobada | rechazada (la última solicitud de la OS).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerReprogramacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerReprogramacionMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado_os VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_pmsg   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_no     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_prog   BIGINT DEFAULT NULL;
    DECLARE v_obj    INT DEFAULT 0;
    DECLARE v_pend   INT DEFAULT 0;
    DECLARE v_disp   TINYINT DEFAULT 0;
    DECLARE v_codigos VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sol    BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    SELECT os.estado INTO v_estado_os FROM orden_servicio os WHERE os.id_os = p_id_os;

    IF v_estado_os = 'finalizada' THEN
        SET v_no = CONCAT(v_num, ' ya está cerrada.');
    ELSE
        CALL SP_ResolverVisitaReprogramacionMovil(p_id_usuario, p_id_os, v_prog, v_pmsg);
        IF v_prog IS NULL THEN
            SET v_no = IFNULL(v_pmsg, 'No se encontró tu visita de este servicio.');
        ELSEIF EXISTS (SELECT 1 FROM programacion pr WHERE pr.id_programacion = v_prog AND pr.cerrada_en IS NOT NULL) THEN
            SET v_no = 'Esta visita ya está cerrada.';
        ELSE
            CALL SP_ArmarPendientesVisitaMovil(p_id_os, v_prog, v_obj, v_pend);
            IF v_obj = 0 THEN
                SET v_no = 'Esta visita no tiene equipos elegidos en la programación: avisa a Programación.';
            ELSEIF v_pend = 0 THEN
                SET v_no = 'No quedan objetivos pendientes en esta visita.';
            ELSE
                SET v_disp = 1;
                SELECT LEFT(GROUP_CONCAT(t.codigo ORDER BY t.id_os_equipo SEPARATOR ', '), 500) INTO v_codigos FROM tmp_rp_pend t;
            END IF;
            DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
        END IF;
    END IF;

    SELECT MAX(s.id_solicitud) INTO v_sol FROM reprogramacion_os_solicitud s WHERE s.id_os = p_id_os AND s.eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT v_num AS numero_os, v_estado_os AS estado_os, v_disp AS disponible, v_no AS motivo_no_disponible, v_obj AS objetivos, v_pend AS pendientes, v_codigos AS codigos,
           s.estado, s.fecha_propuesta, TIME_FORMAT(s.hora_inicio, '%H:%i') AS hora_inicio, TIME_FORMAT(s.hora_fin, '%H:%i') AS hora_fin, s.motivo, s.comentario
    FROM   (SELECT 1 AS x) u
    LEFT JOIN reprogramacion_os_solicitud s ON s.id_solicitud = v_sol;
END$$

DELIMITER ;


-- ============================================================
-- SP_SolicitarReprogramacionMovil  (App Mobile — el técnico propone reprogramar los objetivos que quedaron sin concluir en su visita · escritura)
--   - El técnico sale del token; la OS debe ser suya y no estar cerrada ni anulada, (funciona con o sin el parámetro PROGRAMACION_PARCIAL).
--   - Se reprograma la visita del técnico (SP_ResolverVisitaReprogramacionMovil): los equipos elegidos de esa visita que siguen sin informe generado. La nueva fecha va
--     DENTRO de la misma OS / OM (no se crea otra orden). Fecha posterior a hoy (Lima), hora fin posterior a la de inicio, motivo de 3 a 500 caracteres.
--   - Aquí NO se mueve nada: queda la solicitud 'pendiente' y se avisa al encargado del área (SP_ArmarAprobadoresOsMovil; si no hay, a los administradores).
--     Los objetivos salen de la visita en SP_ResolverReprogramacionMovil. Una sola solicitud pendiente por OS. Lo avanzado en los equipos no se toca.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_SolicitarReprogramacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_SolicitarReprogramacionMovil(
    IN p_id_usuario  BIGINT,
    IN p_id_os       BIGINT,
    IN p_fecha       DATE,
    IN p_hora_inicio TIME,
    IN p_hora_fin    TIME,
    IN p_motivo      VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg     VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_pmsg    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_motivo  VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_codigos VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_prog    BIGINT DEFAULT NULL;
    DECLARE v_obj     INT DEFAULT 0;
    DECLARE v_pend    INT DEFAULT 0;
    DECLARE v_sol     BIGINT DEFAULT NULL;
    DECLARE v_destinos INT DEFAULT 0;
    DECLARE v_hoy     DATE;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    SET v_motivo = TRIM(IFNULL(p_motivo, ''));
    IF CHAR_LENGTH(v_motivo) < 3 THEN
        SELECT 1 AS IdTipoMensaje, 'Indica por qué reprogramas lo que quedó pendiente.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_motivo) > 500 THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo puede tener hasta 500 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha IS NULL OR p_hora_inicio IS NULL OR p_hora_fin IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Indica la fecha y el horario propuestos.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_fecha <= v_hoy THEN
        SELECT 1 AS IdTipoMensaje, 'La nueva fecha debe ser posterior a hoy.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_hora_fin <= p_hora_inicio THEN
        SELECT 1 AS IdTipoMensaje, 'La hora de fin debe ser posterior a la de inicio.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.estado INTO v_estado FROM orden_servicio os WHERE os.id_os = p_id_os FOR UPDATE;
    IF v_estado = 'finalizada' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_num, ' ya está cerrada.') AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM reprogramacion_os_solicitud s WHERE s.id_os = p_id_os AND s.estado = 'pendiente' AND s.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La reprogramación de ', v_num, ' ya está esperando la aprobación de Jefatura.') AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ResolverVisitaReprogramacionMovil(p_id_usuario, p_id_os, v_prog, v_pmsg);
    IF v_prog IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, IFNULL(v_pmsg, 'No se encontró tu visita de este servicio.') AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM programacion pr WHERE pr.id_programacion = v_prog AND pr.cerrada_en IS NOT NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta visita ya está cerrada.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarPendientesVisitaMovil(p_id_os, v_prog, v_obj, v_pend);
    SELECT LEFT(GROUP_CONCAT(t.codigo ORDER BY t.id_os_equipo SEPARATOR ', '), 500) INTO v_codigos FROM tmp_rp_pend t;
    DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
    IF v_obj = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta visita no tiene equipos elegidos en la programación: avisa a Programación.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_pend = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'No quedan objetivos pendientes en esta visita: cierra el servicio con las firmas y la constancia.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_area = (SELECT asr.area_usuario
                  FROM   orden_servicio os
                  JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                  JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                  JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                  WHERE  os.id_os = p_id_os LIMIT 1);
    SELECT TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_tecnico FROM usuario WHERE id_usuario = p_id_usuario;

    INSERT INTO reprogramacion_os_solicitud (id_os, id_programacion, id_tecnico, fecha_propuesta, hora_inicio, hora_fin, motivo, objetivos, pendientes, estado, area_destino, solicitado_en, creado_por)
    VALUES (p_id_os, v_prog, p_id_usuario, p_fecha, p_hora_inicio, p_hora_fin, v_motivo, v_obj, v_pend, 'pendiente', v_area, NOW(), p_id_usuario);
    SET v_sol = LAST_INSERT_ID();

    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    CALL SP_ArmarAprobadoresOsMovil(p_id_os);
    IF (SELECT COUNT(*) FROM tmp_aprobadores WHERE id_usuario <> p_id_usuario) = 0 THEN
        INSERT IGNORE INTO tmp_aprobadores (id_usuario)
        SELECT u.id_usuario FROM usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.rol_sistema IN ('administrador', 'admin');
    END IF;
    -- Para el Centro de Notificaciones de la intranet: tipo «aprobación pendiente» y la clave que permite aprobar desde la notificación (SP_ResolverAprobacionNotificacion)
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por, modulo_origen, tipo_origen, prioridad_origen, clave_alerta)
    SELECT a.id_usuario, 5,
           CONCAT('Reprogramación por aprobar: ', v_num),
           LEFT(CONCAT(v_tecnico, ' propone reprogramar ', v_pend, ' de ', v_obj, ' objetivo(s) de ', v_num, IF(v_codigos IS NULL, '', CONCAT(' (', v_codigos, ')')),
                       ' para el ', DATE_FORMAT(p_fecha, '%d/%m/%Y'), ' de ', TIME_FORMAT(p_hora_inicio, '%H:%i'), ' a ', TIME_FORMAT(p_hora_fin, '%H:%i'), '. Motivo: ', v_motivo), 3000),
           'orden_servicio', p_id_os, NOW(), p_id_usuario, 'programacion', 'aprobacion_pendiente', 'alta', CONCAT('aprobacion:reprogramacion:', v_sol)
    FROM   tmp_aprobadores a
    WHERE  a.id_usuario <> p_id_usuario;
    SET v_destinos = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (p_id_usuario, 5, 'Solicitud de reprogramación enviada', CONCAT(v_num, ' · esperando a Jefatura'), 'orden_servicio', p_id_os, NOW(), p_id_usuario);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_os, 'solicitar_reprogramacion_pendientes', v_estado, NULL,
            LEFT(CONCAT('El técnico propone reprogramar ', v_pend, ' de ', v_obj, ' objetivo(s) de ', v_num, ' para el ', DATE_FORMAT(p_fecha, '%d/%m/%Y')), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_solicitud', v_sol, 'id_programacion', v_prog, 'fecha', p_fecha, 'motivo', v_motivo, 'notificados', v_destinos));
    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_destinos > 0,
              CONCAT('Solicitud enviada a Jefatura: lo pendiente de ', v_num, ' se reprogramará cuando la aprueben.'),
              'Solicitud registrada, pero no hay un encargado activo para avisar: comunícalo a tu jefe.') AS Mensaje;
END$$

DELIMITER ;


-- ============================================================
-- SP_ResolverReprogramacionMovil  (App Mobile — Jefatura aprueba o rechaza reprogramar los objetivos pendientes de una visita · escritura)
--   Solo el encargado del área de la RQ o la supervisión general (SP_ResolverAprobadorMovil). Rechazar exige un motivo.
--   Al aprobar, los objetivos de la visita que siguen sin informe generado SALEN de esa visita (programacion_equipo.eliminado_en) y quedan como equipos pendientes por programar de la
--   MISMA orden: conservan todo lo avanzado (informe, ensayos, fotos; los que estaban en proceso quedan pausados). Así la visita de hoy puede cerrarse con sus firmas y constancia, y
--   Programación agenda la nueva visita de la orden (SP_CrearProgramacion, con sus reglas de horario y SSOMA) tomando como referencia la fecha propuesta por el técnico, que va en el aviso.
--   No cierra la orden ni crea otra OS. Se notifica al técnico, al personal de la OS y a Programación (usuarios de Operaciones con prog_bandeja; si no hay, al encargado del área).
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverReprogramacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverReprogramacionMovil(
    IN p_id_jefe      BIGINT,
    IN p_id_solicitud BIGINT,
    IN p_aprobar      TINYINT,
    IN p_comentario   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_jefe      VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_area_jefe VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_general   TINYINT DEFAULT 0;
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_numero    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado_os VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_principal BIGINT DEFAULT NULL;
    DECLARE v_area_os   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico   BIGINT DEFAULT NULL;
    DECLARE v_prog      BIGINT DEFAULT NULL;
    DECLARE v_fecha     DATE DEFAULT NULL;
    DECLARE v_ini       TIME DEFAULT NULL;
    DECLARE v_fin       TIME DEFAULT NULL;
    DECLARE v_com       VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_codigos   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nom_tec   VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cliente   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aprobar   TINYINT DEFAULT 0;
    DECLARE v_obj       INT DEFAULT 0;
    DECLARE v_pend      INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_dest;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_aprobar = IF(IFNULL(p_aprobar, 0) = 1, 1, 0);
    SET v_com     = NULLIF(TRIM(IFNULL(p_comentario, '')), '');

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_jefe
    FROM   usuario u WHERE u.id_usuario = p_id_jefe AND u.eliminado_en IS NULL AND u.estado = 'activo';
    IF v_jefe IS NOT NULL THEN
        CALL SP_ResolverAprobadorMovil(p_id_jefe, v_area_jefe, v_general);
        SET v_general = IFNULL(v_general, 0);
    END IF;
    IF v_jefe IS NULL OR (v_area_jefe IS NULL AND v_general = 0) THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el encargado del área puede resolver la reprogramación.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_aprobar = 0 AND (v_com IS NULL OR CHAR_LENGTH(v_com) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo por el que no autorizas la reprogramación.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(s.id_os) INTO v_id_os FROM reprogramacion_os_solicitud s WHERE s.id_solicitud = p_id_solicitud AND s.eliminado_en IS NULL;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'No se encontró la solicitud de reprogramación.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.numero, os.estado, os.id_tecnico_principal INTO v_numero, v_estado_os, v_principal
    FROM   orden_servicio os WHERE os.id_os = v_id_os AND os.eliminado_en IS NULL
    FOR UPDATE;
    IF v_numero IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT s.estado, s.id_tecnico, s.id_programacion, s.fecha_propuesta, s.hora_inicio, s.hora_fin
    INTO   v_estado, v_tecnico, v_prog, v_fecha, v_ini, v_fin
    FROM   reprogramacion_os_solicitud s WHERE s.id_solicitud = p_id_solicitud AND s.eliminado_en IS NULL
    FOR UPDATE;
    IF v_estado <> 'pendiente' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta solicitud ya la resolvió otra persona.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_area_os = (SELECT asr.area_usuario
                     FROM   orden_servicio os
                     JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                     JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                     JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                     WHERE  os.id_os = v_id_os LIMIT 1);
    IF v_general = 0 AND v_area_os IS NOT NULL AND v_area_os <> v_area_jefe THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta orden no es de tu área: lo autoriza el encargado del área indicada en la RQ.' AS Mensaje; LEAVE proc;
    END IF;

    IF v_aprobar = 1 THEN
        IF v_estado_os IN ('anulada', 'finalizada') THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT('La orden está ', v_estado_os, ': rechaza la solicitud.') AS Mensaje; LEAVE proc;
        END IF;

        -- Lo que sigue pendiente HOY en la visita (puede haber cambiado desde que el técnico lo pidió)
        CALL SP_ArmarPendientesVisitaMovil(v_id_os, v_prog, v_obj, v_pend);
        IF v_pend = 0 THEN
            DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Ya no quedan objetivos pendientes en la visita: rechaza la solicitud.' AS Mensaje; LEAVE proc;
        END IF;
        SELECT LEFT(GROUP_CONCAT(t.codigo ORDER BY t.id_os_equipo SEPARATOR ', '), 500) INTO v_codigos FROM tmp_rp_pend t;

        -- Los que estaban en proceso quedan pausados (retoman al empezar la nueva visita; no se pierde lo avanzado)
        UPDATE os_equipo SET pausado = 1
        WHERE  id IN (SELECT t.id_os_equipo FROM tmp_rp_pend t) AND estado_ejecucion = 'en_proceso' AND pausado = 0 AND eliminado_en IS NULL;

        -- Salen de la visita: quedan como equipos pendientes por programar de la misma OS
        UPDATE programacion_equipo
        SET    eliminado_en = NOW(), eliminado_por = p_id_jefe
        WHERE  id_programacion = v_prog AND eliminado_en IS NULL
          AND  id_equipo IN (SELECT t.id_equipo FROM tmp_rp_pend t);
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_pend;
    END IF;

    UPDATE reprogramacion_os_solicitud
    SET    estado = IF(v_aprobar = 1, 'aprobada', 'rechazada'), id_jefe = p_id_jefe, resuelto_en = NOW(), comentario = v_com, modificado_por = p_id_jefe
    WHERE  id_solicitud = p_id_solicitud;

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nom_tec FROM usuario u WHERE u.id_usuario = v_tecnico;
    SELECT COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) INTO v_cliente
    FROM   orden_servicio os LEFT JOIN cliente cl ON cl.id_cliente = os.id_cliente WHERE os.id_os = v_id_os;

    -- Aviso al técnico y al personal de la OS
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT d.id_usuario, 5,
           IF(v_aprobar = 1, 'Reprogramación aprobada', 'Reprogramación rechazada'),
           LEFT(CONCAT(v_numero, ' · ', v_jefe,
                       IF(v_aprobar = 1,
                          CONCAT(' aprobó reprogramar lo pendiente (', IFNULL(v_codigos, ''), ') para el ', DATE_FORMAT(v_fecha, '%d/%m/%Y'), '. Ya puedes cerrar la visita de hoy; Programación agendará la nueva visita en la misma orden.'),
                          ' no aprobó la reprogramación: los objetivos siguen en tu visita.'),
                       IF(v_com IS NULL, '', CONCAT(IF(v_aprobar = 1, ' Comentario: ', ' Motivo: '), v_com))), 3000),
           'orden_servicio', v_id_os, NOW(), p_id_jefe
    FROM (
        SELECT v_tecnico AS id_usuario FROM DUAL
        UNION
        SELECT v_principal FROM DUAL WHERE v_principal IS NOT NULL
        UNION
        SELECT op.id_usuario FROM os_personal op WHERE op.id_os = v_id_os AND op.eliminado_en IS NULL
    ) d;

    -- Aprobada: aviso a Programación para que agende la nueva visita (Operaciones con prog_bandeja; si no hay, el encargado del área)
    IF v_aprobar = 1 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_dest;
        CREATE TEMPORARY TABLE tmp_rp_dest (id_usuario BIGINT NOT NULL, PRIMARY KEY (id_usuario));
        INSERT IGNORE INTO tmp_rp_dest (id_usuario)
        SELECT u.id_usuario
        FROM   usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_jefe AND u.area = 'operaciones'
          AND  FN_PermisoAccion(u.id_usuario, 'prog_bandeja') = 1;
        IF NOT EXISTS (SELECT 1 FROM tmp_rp_dest) THEN
            DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
            CALL SP_ArmarAprobadoresOsMovil(v_id_os);
            INSERT IGNORE INTO tmp_rp_dest (id_usuario) SELECT a.id_usuario FROM tmp_aprobadores a WHERE a.id_usuario <> p_id_jefe;
            DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        END IF;
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        SELECT d.id_usuario, 5, CONCAT('Programar nueva visita: ', v_numero),
               LEFT(CONCAT(v_numero, IF(v_cliente IS NULL, '', CONCAT(' de ', v_cliente)), ': ', IFNULL(v_nom_tec, 'el técnico'), ' dejó ', v_pend, IF(v_pend = 1, ' objetivo pendiente (', ' objetivos pendientes ('),
                           IFNULL(v_codigos, ''), '). Quedan por programar en la misma orden; el técnico propone el ', DATE_FORMAT(v_fecha, '%d/%m/%Y'), ' de ', TIME_FORMAT(v_ini, '%H:%i'), ' a ',
                           TIME_FORMAT(v_fin, '%H:%i'), '. Aprobó ', v_jefe, '.'), 3000),
               'orden_servicio', v_id_os, NOW(), p_id_jefe
        FROM   tmp_rp_dest d;
        DROP TEMPORARY TABLE IF EXISTS tmp_rp_dest;
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', v_id_os, IF(v_aprobar = 1, 'aprobar_reprogramacion_pendientes', 'rechazar_reprogramacion_pendientes'), v_estado_os, v_estado_os,
            LEFT(CONCAT(v_jefe, IF(v_aprobar = 1, ' aprobó', ' no aprobó'), ' reprogramar los objetivos pendientes de ', v_numero), 300),
            p_id_jefe, NOW(), JSON_OBJECT('id_solicitud', p_id_solicitud, 'id_programacion', v_prog, 'fecha', v_fecha, 'comentario', v_com));

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_aprobar = 1, 'Reprogramación aprobada: los objetivos pendientes salieron de la visita y quedan por programar en la misma orden.', 'Reprogramación no autorizada.') AS Mensaje;
END$$

DELIMITER ;


-- ============================================================
-- SP_SolicitarCierreOsMovil  (App Mobile — el técnico pide cerrar por completo una OS / OM con objetivos sin terminar · escritura)
--   - El técnico sale del token; la OS debe ser suya, no estar finalizada ni anulada y tener al menos un objetivo sin informe generado.
--   - Aquí NO se cierra nada: queda la solicitud 'pendiente' y se avisa al encargado del área (regla Área + Rol; si no hay, a los administradores).
--     La orden se finaliza en SP_ResolverCierreOsMovil. Una sola solicitud pendiente por OS.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_SolicitarCierreOsMovil;

DELIMITER $$

CREATE PROCEDURE SP_SolicitarCierreOsMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_motivo     VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg     VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_motivo  VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;
    DECLARE v_sin     INT DEFAULT 0;
    DECLARE v_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sol     BIGINT DEFAULT NULL;
    DECLARE v_destinos INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_motivo = TRIM(IFNULL(p_motivo, ''));
    IF CHAR_LENGTH(v_motivo) < 3 THEN
        SELECT 1 AS IdTipoMensaje, 'Indica por qué quieres cerrar la orden sin terminar los objetivos.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_motivo) > 500 THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo puede tener hasta 500 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.estado INTO v_estado FROM orden_servicio os WHERE os.id_os = p_id_os FOR UPDATE;
    IF v_estado = 'finalizada' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_num, ' ya está cerrada.') AS Mensaje; LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM cierre_os_solicitud s WHERE s.id_os = p_id_os AND s.estado = 'pendiente' AND s.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('El cierre de ', v_num, ' ya está esperando la aprobación de Jefatura.') AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarFirmasOsMovil(p_id_os, NULL, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    SELECT COUNT(*) INTO v_sin FROM tmp_fm_inf WHERE id_informe IS NULL;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
    IF v_sin = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Todos los objetivos están terminados: cierra el servicio con las firmas y la constancia.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_area = (SELECT asr.area_usuario
                  FROM   orden_servicio os
                  JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                  JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                  JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                  WHERE  os.id_os = p_id_os LIMIT 1);
    SELECT TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_tecnico FROM usuario WHERE id_usuario = p_id_usuario;

    INSERT INTO cierre_os_solicitud (id_os, id_tecnico, motivo, objetivos, sin_terminar, firmados, estado, area_destino, solicitado_en, creado_por)
    VALUES (p_id_os, p_id_usuario, v_motivo, v_inf, v_sin, v_firm, 'pendiente', v_area, NOW(), p_id_usuario);
    SET v_sol = LAST_INSERT_ID();

    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    CALL SP_ArmarAprobadoresOsMovil(p_id_os);
    IF (SELECT COUNT(*) FROM tmp_aprobadores WHERE id_usuario <> p_id_usuario) = 0 THEN
        INSERT IGNORE INTO tmp_aprobadores (id_usuario)
        SELECT u.id_usuario FROM usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.rol_sistema IN ('administrador', 'admin');
    END IF;
    -- Para el Centro de Notificaciones de la intranet: tipo «aprobación pendiente» y la clave que permite aprobar desde la notificación (SP_ResolverAprobacionNotificacion)
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por, modulo_origen, tipo_origen, prioridad_origen, clave_alerta)
    SELECT a.id_usuario, 5,
           CONCAT('Cierre de orden por aprobar: ', v_num),
           LEFT(CONCAT(v_tecnico, ' pide cerrar ', v_num, ' con ', v_sin, ' de ', v_inf, ' objetivo(s) sin terminar. Motivo: ', v_motivo), 3000),
           'orden_servicio', p_id_os, NOW(), p_id_usuario, 'control_campo', 'aprobacion_pendiente', 'alta', CONCAT('aprobacion:cierre:', v_sol)
    FROM   tmp_aprobadores a
    WHERE  a.id_usuario <> p_id_usuario;
    SET v_destinos = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (p_id_usuario, 5, 'Solicitud de cierre enviada', CONCAT(v_num, ' · esperando a Jefatura'), 'orden_servicio', p_id_os, NOW(), p_id_usuario);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_os, 'solicitar_cierre_os', v_estado, NULL,
            LEFT(CONCAT('El técnico pide cerrar ', v_num, ' con ', v_sin, ' de ', v_inf, ' objetivo(s) sin terminar'), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_solicitud', v_sol, 'motivo', v_motivo, 'notificados', v_destinos));
    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_destinos > 0,
              CONCAT('Solicitud enviada a Jefatura: ', v_num, ' se cerrará cuando la aprueben.'),
              'Solicitud registrada, pero no hay un encargado activo para avisar: comunícalo a tu jefe.') AS Mensaje;
END$$

DELIMITER ;


-- ============================================================
-- SP_ObtenerAprobacionNotificacion  (Centro de Notificaciones de la intranet — "Aprobar" desde la notificación · solo lectura)
-- Para una notificación de tipo aprobacion_pendiente que dejó la app móvil (clave_alerta = 'aprobacion:<tipo>:<id>', tipo = reprogramacion | cierre) devuelve la solicitud
-- que sigue esperando una decisión y si ESTE usuario puede resolverla (encargado del área de la RQ o supervisión general, la misma regla de la app: SP_ResolverAprobadorMovil).
-- Solo una notificación del usuario del token (una ajena o sin aprobación responde «no encontrada»).
-- Resultados: 1 mensaje; 2 (tipo, id_solicitud, estado, puede_resolver, id_os, numero_os, tecnico, titulo, detalle, motivo, comentario, resuelto_por).  estado: pendiente | aprobada | rechazada.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerAprobacionNotificacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerAprobacionNotificacion(
    IN p_id_usuario      BIGINT,
    IN p_id_notificacion BIGINT
)
proc: BEGIN
    DECLARE v_clave     VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id        BIGINT DEFAULT NULL;
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_area_jefe VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_area_os   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_general   TINYINT DEFAULT 0;
    DECLARE v_puede     TINYINT DEFAULT 0;
    DECLARE v_no        VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT 'No se encontró la aprobación de esta notificación.';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SELECT n.clave_alerta INTO v_clave
    FROM   notificacion n
    WHERE  n.id_notificacion = p_id_notificacion AND n.id_usuario_destino = p_id_usuario AND n.eliminado_en IS NULL;
    IF v_clave IS NULL OR v_clave NOT LIKE 'aprobacion:%:%' THEN
        SELECT 1 AS IdTipoMensaje, v_no AS Mensaje; LEAVE proc;
    END IF;
    SET v_tipo = SUBSTRING_INDEX(SUBSTRING_INDEX(v_clave, ':', 2), ':', -1);
    SET v_id   = CAST(SUBSTRING_INDEX(v_clave, ':', -1) AS UNSIGNED);

    IF v_tipo = 'reprogramacion' THEN
        SELECT MAX(s.id_os) INTO v_id_os FROM reprogramacion_os_solicitud s WHERE s.id_solicitud = v_id AND s.eliminado_en IS NULL;
    ELSEIF v_tipo = 'cierre' THEN
        SELECT MAX(s.id_os) INTO v_id_os FROM cierre_os_solicitud s WHERE s.id_solicitud = v_id AND s.eliminado_en IS NULL;
    END IF;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, v_no AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ResolverAprobadorMovil(p_id_usuario, v_area_jefe, v_general);
    SET v_general = IFNULL(v_general, 0);
    SET v_area_os = (SELECT asr.area_usuario
                     FROM   orden_servicio os
                     JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                     JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                     JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                     WHERE  os.id_os = v_id_os LIMIT 1);
    SET v_puede = IF(v_general = 1 OR (v_area_jefe IS NOT NULL AND (v_area_os IS NULL OR v_area_os = v_area_jefe)), 1, 0);

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    IF v_tipo = 'reprogramacion' THEN
        SELECT 'reprogramacion' AS tipo, s.id_solicitud, s.estado, IF(s.estado = 'pendiente' AND v_puede = 1, 1, 0) AS puede_resolver, os.id_os, os.numero AS numero_os,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               'Reprogramar lo pendiente de la visita' AS titulo,
               CONCAT(s.pendientes, ' de ', s.objetivos, ' objetivo(s) quedan sin hacer · nueva fecha propuesta: ', DATE_FORMAT(s.fecha_propuesta, '%d/%m/%Y'), ' de ',
                      TIME_FORMAT(s.hora_inicio, '%H:%i'), ' a ', TIME_FORMAT(s.hora_fin, '%H:%i'), ' (misma orden).') AS detalle,
               s.motivo, s.comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por
        FROM   reprogramacion_os_solicitud s
        JOIN   orden_servicio os ON os.id_os = s.id_os
        LEFT JOIN usuario t ON t.id_usuario = s.id_tecnico
        LEFT JOIN usuario j ON j.id_usuario = s.id_jefe
        WHERE  s.id_solicitud = v_id;
    ELSE
        SELECT 'cierre' AS tipo, s.id_solicitud, s.estado, IF(s.estado = 'pendiente' AND v_puede = 1, 1, 0) AS puede_resolver, os.id_os, os.numero AS numero_os,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               'Cierre de orden con objetivos sin terminar' AS titulo,
               CONCAT(s.sin_terminar, ' de ', s.objetivos, ' objetivo(s) sin terminar · ', s.firmados, ' de ', s.objetivos, ' informe(s) firmado(s). Si se aprueba, la orden se cierra por completo.') AS detalle,
               s.motivo, s.comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por
        FROM   cierre_os_solicitud s
        JOIN   orden_servicio os ON os.id_os = s.id_os
        LEFT JOIN usuario t ON t.id_usuario = s.id_tecnico
        LEFT JOIN usuario j ON j.id_usuario = s.id_jefe
        WHERE  s.id_solicitud = v_id;
    END IF;
END$$

DELIMITER ;


-- ============================================================
-- SP_ResolverAprobacionNotificacion  (Centro de Notificaciones de la intranet — aprobar o rechazar desde la notificación · escritura)
-- Resuelve la solicitud a la que apunta la notificación (clave_alerta = 'aprobacion:<tipo>:<id>') con el MISMO procedimiento que usa la app móvil, así las reglas
-- (alcance Área + Rol, motivo obligatorio al rechazar, una sola resolución) y los avisos son idénticos:
--   reprogramacion → SP_ResolverReprogramacionMovil · cierre → SP_ResolverCierreOsMovil.
-- Una notificación ajena responde «no encontrada». Al resolverse la solicitud, la notificación queda leída. La respuesta es la de ese procedimiento (un mensaje).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverAprobacionNotificacion;

DELIMITER $$

CREATE PROCEDURE SP_ResolverAprobacionNotificacion(
    IN p_id_usuario      BIGINT,
    IN p_id_notificacion BIGINT,
    IN p_aprobar         TINYINT,
    IN p_comentario      VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_clave  VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id     BIGINT DEFAULT NULL;
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SELECT n.clave_alerta INTO v_clave
    FROM   notificacion n
    WHERE  n.id_notificacion = p_id_notificacion AND n.id_usuario_destino = p_id_usuario AND n.eliminado_en IS NULL;
    IF v_clave IS NULL OR v_clave NOT LIKE 'aprobacion:%:%' THEN
        SELECT 1 AS IdTipoMensaje, 'No se encontró la aprobación de esta notificación.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_tipo = SUBSTRING_INDEX(SUBSTRING_INDEX(v_clave, ':', 2), ':', -1);
    SET v_id   = CAST(SUBSTRING_INDEX(v_clave, ':', -1) AS UNSIGNED);

    IF v_tipo = 'reprogramacion' THEN
        CALL SP_ResolverReprogramacionMovil(p_id_usuario, v_id, p_aprobar, p_comentario);
        SELECT s.estado INTO v_estado FROM reprogramacion_os_solicitud s WHERE s.id_solicitud = v_id;
    ELSEIF v_tipo = 'cierre' THEN
        CALL SP_ResolverCierreOsMovil(p_id_usuario, v_id, p_aprobar, p_comentario);
        SELECT s.estado INTO v_estado FROM cierre_os_solicitud s WHERE s.id_solicitud = v_id;
    END IF;

    -- Ya resuelta (por este usuario o por otro): la notificación deja de estar pendiente de leer
    IF v_estado IS NOT NULL AND v_estado <> 'pendiente' THEN
        UPDATE notificacion SET leido = 1, fecha_lectura = IFNULL(fecha_lectura, NOW())
        WHERE  id_notificacion = p_id_notificacion AND id_usuario_destino = p_id_usuario AND leido = 0;
    END IF;
END$$

DELIMITER ;


-- ============================================================
-- SP_ObtenerAprobacionesExtraMovil  (App Mobile HU-31 — bandeja del jefe: evidencias forzadas, ensayos con error y gastos · lectura)
-- Se suma a las salidas y llegadas forzadas que ya arma ObtenerAprobacionesMovilCasoDeUso, con el MISMO formato de ítem:
--   tipo, id, titulo, numero_os, tecnico, cliente, detalle, fecha_ejecucion, hora_inicio, urgente, solicitada_en
--   evidencia: id = id_evidencia. Forzada (HU-12), vigente y sin revisar (migración 113). Ve: encargado del área de la RQ, supervisión general, administrador.
--   ensayo   : id = id_informe. Guardado con error crítico y sin revisar. Mismas personas que la evidencia. Urgente (el técnico espera para cerrar).
--   gasto    : id = id_gasto. Gasto rendido 'pendiente' de una programación confirmada con la rendición abierta. Solo quien revisa gastos
--              (prog_aprobar_reprogramacion: el Jefe de Operaciones).
-- Urgente = el servicio es de hoy (o, en el ensayo, siempre). Solo OS no anuladas. Máximo 200 filas. Requiere las migraciones 113 y 114.
-- Resultados: 1 mensaje · 2 ítems.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerAprobacionesExtraMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerAprobacionesExtraMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_area_jefe VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_general   TINYINT DEFAULT 0;
    DECLARE v_existe    TINYINT DEFAULT 0;
    DECLARE v_gastos    TINYINT DEFAULT 0;
    DECLARE v_hoy       DATE;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_apx;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);

    SELECT COUNT(*) INTO v_existe FROM usuario u
    WHERE  u.id_usuario = p_id_usuario AND u.eliminado_en IS NULL AND u.estado = 'activo';
    -- Regla Área + Rol (SP_ResolverAprobadorMovil): otras áreas con cualquier rol y Administradores ven todo; Supervisor de ST / Metrología, solo su área
    CALL SP_ResolverAprobadorMovil(p_id_usuario, v_area_jefe, v_general);

    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_general = IFNULL(v_general, 0);
    SET v_gastos  = FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion');

    DROP TEMPORARY TABLE IF EXISTS tmp_apx;
    CREATE TEMPORARY TABLE tmp_apx (
        tipo            VARCHAR(12)  NOT NULL,
        id              BIGINT       NOT NULL,
        titulo          VARCHAR(200) NOT NULL,
        numero_os       VARCHAR(20)  NULL,
        tecnico         VARCHAR(210) NULL,
        cliente         VARCHAR(300) NULL,
        detalle         VARCHAR(500) NULL,
        fecha_ejecucion DATE         NULL,
        hora_inicio     VARCHAR(5)   NULL,
        urgente         TINYINT      NOT NULL DEFAULT 0,
        solicitada_en   DATETIME     NULL
    ) DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

    -- Evidencias forzadas y ensayos con error: encargado del área de la RQ o supervisión general
    IF v_area_jefe IS NOT NULL OR v_general = 1 THEN
        INSERT INTO tmp_apx
        SELECT 'evidencia', f.id_evidencia,
               LEFT(CONCAT('Evidencia forzada: ', IFNULL(f.codigo, 'foto'), IF(IFNULL(f.pagina, 1) > 1, CONCAT(' (hoja ', f.pagina, ')'), '')), 200),
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT_WS(' · ', IF(ec.codigo_tw IS NULL, NULL, CONCAT('Equipo ', ec.codigo_tw)),
                              IF(f.motivo_forzado IS NULL, NULL, CONCAT('motivo: ', f.motivo_forzado))), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               IF(os.fecha_ejecucion = v_hoy, 1, 0),
               CONVERT_TZ(COALESCE(f.forzada_en, f.timestamp_captura), '+00:00', '-05:00')
        FROM evidencia_fotografica f
        JOIN orden_servicio os ON os.id_os = f.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
        LEFT JOIN cliente cl            ON cl.id_cliente = os.id_cliente
        LEFT JOIN equipo_cliente ec     ON ec.id_equipo = f.id_equipo
        LEFT JOIN usuario t             ON t.id_usuario = COALESCE(f.id_usuario_override, f.id_usuario)
        LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
        LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
        WHERE f.eliminado_en IS NULL AND f.override_aprobado = 1 AND f.vigente = 1 AND f.revision_jefe IS NULL
          AND (v_general = 1 OR asr.area_usuario IS NULL OR asr.area_usuario = v_area_jefe);

        INSERT INTO tmp_apx
        SELECT 'ensayo', it.id_informe,
               'Ensayo con error crítico',
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT_WS(' · ', IF(ec.codigo_tw IS NULL, NULL, CONCAT('Equipo ', ec.codigo_tw)),
                              CONCAT((SELECT COUNT(*) FROM informe_ensayo ie WHERE ie.id_informe = it.id_informe AND ie.critico = 1 AND ie.eliminado_en IS NULL),
                                     ' lectura(s) fuera del EMP'),
                              CONCAT('motivo: ', it.error_critico_motivo)), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               1,
               COALESCE(it.error_critico_notificado_en, it.ensayos_finalizado_en, it.modificado_en, it.creado_en)
        FROM informe_tecnico it
        JOIN orden_servicio os ON os.id_os = it.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
        LEFT JOIN cliente cl            ON cl.id_cliente = os.id_cliente
        LEFT JOIN equipo_cliente ec     ON ec.id_equipo = it.id_equipo
        LEFT JOIN usuario t             ON t.id_usuario = it.id_tecnico
        LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
        LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
        WHERE it.eliminado_en IS NULL AND it.error_critico_motivo IS NOT NULL AND it.error_critico_revision IS NULL
          AND (v_general = 1 OR asr.area_usuario IS NULL OR asr.area_usuario = v_area_jefe);

        -- Reemplazos de equipo pedidos desde campo: el técnico está esperando, siempre urgentes
        INSERT INTO tmp_apx
        SELECT 'reemplazo', r.id_solicitud,
               'Reemplazo de equipo',
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT('Cambiar ', IFNULL(ea.codigo_tw, 'equipo'), ' por ', IFNULL(en.codigo_tw, 'equipo')), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               1,
               r.solicitado_en
        FROM reemplazo_equipo_os r
        JOIN orden_servicio os ON os.id_os = r.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
        LEFT JOIN cliente cl            ON cl.id_cliente = os.id_cliente
        LEFT JOIN equipo_cliente ea     ON ea.id_equipo = r.id_equipo_anterior
        LEFT JOIN equipo_cliente en     ON en.id_equipo = r.id_equipo_nuevo
        LEFT JOIN usuario t             ON t.id_usuario = r.id_tecnico
        LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
        LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
        WHERE r.eliminado_en IS NULL AND r.estado = 'pendiente'
          AND (v_general = 1 OR asr.area_usuario IS NULL OR asr.area_usuario = v_area_jefe);

        -- Cierres de OS / OM con objetivos sin terminar: el técnico está esperando, siempre urgentes
        INSERT INTO tmp_apx
        SELECT 'cierre', s.id_solicitud,
               'Cierre de orden',
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT(s.sin_terminar, ' de ', s.objetivos, ' objetivo(s) sin terminar · motivo: ', s.motivo), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               1,
               s.solicitado_en
        FROM cierre_os_solicitud s
        JOIN orden_servicio os ON os.id_os = s.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
        LEFT JOIN cliente cl            ON cl.id_cliente = os.id_cliente
        LEFT JOIN usuario t             ON t.id_usuario = s.id_tecnico
        LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
        LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
        WHERE s.eliminado_en IS NULL AND s.estado = 'pendiente'
          AND (v_general = 1 OR asr.area_usuario IS NULL OR asr.area_usuario = v_area_jefe);

        -- Reprogramación de los objetivos pendientes de una visita (migración 161): el técnico está esperando, siempre urgentes
        INSERT INTO tmp_apx
        SELECT 'reprogramacion', s.id_solicitud,
               'Reprogramar lo pendiente',
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT(s.pendientes, ' de ', s.objetivos, ' objetivo(s) para el ', DATE_FORMAT(s.fecha_propuesta, '%d/%m/%Y'), ' · motivo: ', s.motivo), 500),
               s.fecha_propuesta, TIME_FORMAT(s.hora_inicio, '%H:%i'),
               1,
               s.solicitado_en
        FROM reprogramacion_os_solicitud s
        JOIN orden_servicio os ON os.id_os = s.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
        LEFT JOIN cliente cl            ON cl.id_cliente = os.id_cliente
        LEFT JOIN usuario t             ON t.id_usuario = s.id_tecnico
        LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
        LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
        WHERE s.eliminado_en IS NULL AND s.estado = 'pendiente'
          AND (v_general = 1 OR asr.area_usuario IS NULL OR asr.area_usuario = v_area_jefe);
    END IF;

    -- Gastos pendientes: solo quien revisa gastos
    IF v_gastos = 1 THEN
        INSERT INTO tmp_apx
        SELECT 'gasto', g.id_gasto,
               LEFT(CONCAT('Gasto: ', IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, g.concepto_texto, IFNULL(cg.String1, 'Concepto')),
                           ' S/ ', FORMAT(g.monto, 2)), 200),
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT_WS(' · ', CONCAT('GS-', LPAD(g.id_gasto, 6, '0')), IF(g.origen = 'reembolso', 'reembolso', NULL),
                              IF(NULLIF(TRIM(IFNULL(g.url_comprobante, '')), '') IS NULL, 'sin foto', NULL),
                              IF(g.coincide_ia = 0, CONCAT('la IA leyó S/ ', FORMAT(g.monto_ia, 2)), NULL)), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               IF(os.fecha_ejecucion = v_hoy, 1, 0),
               COALESCE(g.modificado_en, g.creado_en)
        FROM gasto_viatico g
        JOIN orden_servicio os ON os.id_os = g.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
        LEFT JOIN programacion pr ON pr.id_programacion = COALESCE(g.id_programacion,
                                     (SELECT MAX(p2.id_programacion) FROM programacion p2
                                      WHERE p2.id_os = g.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL))
                              AND pr.estado = 'confirmada' AND pr.eliminado_en IS NULL
        LEFT JOIN cliente cl       ON cl.id_cliente = os.id_cliente
        LEFT JOIN usuario t        ON t.id_usuario = g.id_usuario
        LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
        WHERE g.tipo = 'gasto_solicitado' AND g.estado = 'pendiente' AND g.eliminado_en IS NULL
          AND (g.fuera_rendicion = 1
               OR (pr.id_programacion IS NOT NULL
                   AND NOT EXISTS (SELECT 1 FROM programacion_rendicion r WHERE r.id_programacion = pr.id_programacion AND r.eliminado_en IS NULL)));
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT tipo, id, titulo, numero_os, tecnico, cliente, detalle, fecha_ejecucion, hora_inicio, urgente, solicitada_en
    FROM tmp_apx
    ORDER BY urgente DESC, solicitada_en DESC
    LIMIT 200;
    DROP TEMPORARY TABLE IF EXISTS tmp_apx;
END$$

DELIMITER ;


-- ============================================================
-- SP_ObtenerAprobacionDetalleMovil  (App Mobile HU-31 — detalle de una evidencia forzada, un ensayo con error o un gasto para el jefe · lectura)
--   p_tipo: evidencia (id = id_evidencia) | ensayo (id = id_informe) | gasto (id = id_gasto).
--   Ver y resolver evidencia/ensayo: encargado del área de la RQ, supervisión general (Jefe/Coordinador de Operaciones, supervisor de Operaciones) o
--   administrador. Gasto: solo quien revisa gastos (prog_aprobar_reprogramacion). A quien no corresponde se le responde como si no existiera.
--   puede_resolver: sigue pendiente (gasto: pendiente u observado, programación confirmada y rendición abierta).
-- Resultados: 1 mensaje · 2 cabecera (1 fila; columnas que no aplican al tipo van en NULL) ·
--   3 líneas: gasto = reparto (id_viatico_linea, concepto, monto, asignado); ensayo = lecturas fuera del EMP (tipo, punto, carga, lectura, error, tolerancia);
--     evidencia = sin filas ·
--   4 fotos: orden, es_video, tiene_cuadro (gasto: sus fotos; evidencia: la toma; ensayo: sin filas). El archivo se pide por
--     GET api/movil/aprobaciones/evidencias/{id}/archivo[?cuadro=true] o GET api/movil/aprobaciones/gastos/{id}/fotos/{orden}.
--   Requiere las migraciones 113 y 114.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerAprobacionDetalleMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerAprobacionDetalleMovil(
    IN p_id_usuario BIGINT,
    IN p_tipo       VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id         BIGINT
)
proc: BEGIN
    DECLARE v_tipo      VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area_jefe VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_general   TINYINT DEFAULT 0;
    DECLARE v_id_os     BIGINT;
    DECLARE v_area_os   VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ve        TINYINT DEFAULT 0;
    DECLARE v_prog      BIGINT;
    DECLARE v_abierta   TINYINT DEFAULT 0;
    DECLARE v_pl_aplica TINYINT DEFAULT 0;
    DECLARE v_pl_os     BIGINT;
    DECLARE v_pl_eq     BIGINT;
    DECLARE v_pl_otro   BIGINT;
    DECLARE v_pl_serie  VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pl_marca  VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pl_modelo VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pl_cap    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pl_texto  VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_noexiste  VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
                        DEFAULT 'No se encontró la aprobación o no corresponde a tu área.';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_tipo = LOWER(TRIM(IFNULL(p_tipo, '')));
    IF v_tipo NOT IN ('evidencia', 'ensayo', 'gasto', 'reemplazo', 'cierre', 'reprogramacion') OR IFNULL(p_id, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, v_noexiste AS Mensaje;
        LEAVE proc;
    END IF;

    -- Regla Área + Rol (SP_ResolverAprobadorMovil)
    CALL SP_ResolverAprobadorMovil(p_id_usuario, v_area_jefe, v_general);
    SET v_general = IFNULL(v_general, 0);

    IF v_tipo = 'evidencia' THEN
        SELECT MAX(id_os) INTO v_id_os FROM evidencia_fotografica WHERE id_evidencia = p_id AND override_aprobado = 1 AND eliminado_en IS NULL;
    ELSEIF v_tipo = 'ensayo' THEN
        SELECT MAX(id_os) INTO v_id_os FROM informe_tecnico WHERE id_informe = p_id AND error_critico_motivo IS NOT NULL AND eliminado_en IS NULL;
    ELSEIF v_tipo = 'reemplazo' THEN
        SELECT MAX(id_os) INTO v_id_os FROM reemplazo_equipo_os WHERE id_solicitud = p_id AND eliminado_en IS NULL;
    ELSEIF v_tipo = 'cierre' THEN
        SELECT MAX(id_os) INTO v_id_os FROM cierre_os_solicitud WHERE id_solicitud = p_id AND eliminado_en IS NULL;
    ELSEIF v_tipo = 'reprogramacion' THEN
        SELECT MAX(id_os) INTO v_id_os FROM reprogramacion_os_solicitud WHERE id_solicitud = p_id AND eliminado_en IS NULL;
    ELSE
        SELECT MAX(id_os) INTO v_id_os FROM gasto_viatico WHERE id_gasto = p_id AND tipo = 'gasto_solicitado' AND eliminado_en IS NULL;
    END IF;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, v_noexiste AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT asr.area_usuario INTO v_area_os
    FROM orden_servicio os
    LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
    LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
    LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
    WHERE os.id_os = v_id_os;

    IF v_tipo = 'gasto' THEN
        -- HU-35: además del permiso, el servicio del gasto debe estar en el alcance Área + Rol del jefe (la misma regla de las demás aprobaciones y de SP_ArmarAlcanceViaticosMovil)
        SET v_ve = IF(FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion') = 1
                      AND (v_general = 1 OR (v_area_jefe IS NOT NULL AND (v_area_os IS NULL OR v_area_os = v_area_jefe))), 1, 0);
        SELECT COALESCE(g.id_programacion, (SELECT MAX(p2.id_programacion) FROM programacion p2
                                            WHERE p2.id_os = g.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL))
          INTO v_prog FROM gasto_viatico g WHERE g.id_gasto = p_id;
        SET v_abierta = IF(EXISTS (SELECT 1 FROM programacion WHERE id_programacion = v_prog AND estado = 'confirmada' AND eliminado_en IS NULL)
                           AND NOT EXISTS (SELECT 1 FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL), 1, 0);
        IF EXISTS (SELECT 1 FROM gasto_viatico WHERE id_gasto = p_id AND fuera_rendicion = 1) THEN SET v_abierta = 1; END IF;
    ELSE
        SET v_ve = IF(v_general = 1 OR (v_area_jefe IS NOT NULL AND (v_area_os IS NULL OR v_area_os = v_area_jefe)), 1, 0);
    END IF;
    IF v_ve = 0 THEN
        SELECT 1 AS IdTipoMensaje, v_noexiste AS Mensaje;
        LEAVE proc;
    END IF;

    -- Foto de placa de otro equipo: Jefatura ve qué cambiará antes de aprobar
    IF v_tipo = 'evidencia' AND EXISTS (SELECT 1 FROM evidencia_fotografica WHERE id_evidencia = p_id AND revision_jefe IS NULL) THEN
        CALL SP_EvaluarPlacaForzada(p_id, v_pl_aplica, v_pl_os, v_pl_eq, v_pl_otro, v_pl_serie, v_pl_marca, v_pl_modelo, v_pl_cap, v_pl_texto);
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    -- 2. Cabecera
    IF v_tipo = 'evidencia' THEN
        SELECT 'evidencia' AS tipo, f.id_evidencia AS id,
               CONCAT('Evidencia forzada: ', IFNULL(f.codigo, 'foto')) AS titulo,
               IFNULL(f.revision_jefe, 'pendiente') AS estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               CONVERT_TZ(COALESCE(f.forzada_en, f.timestamp_captura), '+00:00', '-05:00') AS solicitada_en,
               f.motivo_forzado AS motivo,
               CONCAT_WS(' · ', IF(ec.codigo_tw IS NULL, NULL, CONCAT('Equipo ', ec.codigo_tw)), IF(IFNULL(f.pagina, 1) > 1, CONCAT('hoja ', f.pagina), NULL), v_pl_texto) AS detalle,
               f.comentario_jefe AS comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, f.revisado_jefe_en AS resuelto_en,
               IF(f.revision_jefe IS NULL, 1, 0) AS puede_resolver,
               f.codigo AS codigo_evidencia, f.motivo_rechazo_ia, f.es_video, ec.codigo_tw AS equipo,
               CAST(NULL AS SIGNED) AS n_criticas,
               CAST(NULL AS CHAR(20)) AS codigo, CAST(NULL AS CHAR(10)) AS origen, CAST(NULL AS CHAR(100)) AS concepto,
               CAST(NULL AS DECIMAL(12,2)) AS monto, CAST(NULL AS DATE) AS fecha_gasto, CAST(NULL AS CHAR(300)) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(5)) AS hora_gasto, CAST(NULL AS CHAR(20)) AS codigo_programacion
        FROM evidencia_fotografica f
        JOIN orden_servicio os      ON os.id_os = f.id_os
        LEFT JOIN cliente cl        ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc   ON sc.id_sede = os.id_sede
        LEFT JOIN equipo_cliente ec ON ec.id_equipo = f.id_equipo
        LEFT JOIN usuario t         ON t.id_usuario = COALESCE(f.id_usuario_override, f.id_usuario)
        LEFT JOIN usuario j         ON j.id_usuario = f.revisado_jefe_por
        WHERE f.id_evidencia = p_id;

        SELECT CAST(NULL AS SIGNED) AS id_viatico_linea FROM DUAL WHERE 1 = 0;

        SELECT 1 AS orden, f.es_video, IF(NULLIF(TRIM(IFNULL(f.ruta_cuadro, '')), '') IS NULL, 0, 1) AS tiene_cuadro
        FROM evidencia_fotografica f
        WHERE f.id_evidencia = p_id AND NULLIF(TRIM(IFNULL(f.url_archivo, '')), '') IS NOT NULL;

    ELSEIF v_tipo = 'ensayo' THEN
        SELECT 'ensayo' AS tipo, it.id_informe AS id,
               'Ensayo con error crítico' AS titulo,
               IFNULL(it.error_critico_revision, 'pendiente') AS estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               COALESCE(it.error_critico_notificado_en, it.ensayos_finalizado_en, it.modificado_en, it.creado_en) AS solicitada_en,
               it.error_critico_motivo AS motivo,
               IF(ec.codigo_tw IS NULL, NULL, CONCAT('Equipo ', ec.codigo_tw)) AS detalle,
               it.error_critico_comentario AS comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, it.error_critico_revisado_en AS resuelto_en,
               IF(it.error_critico_revision IS NULL, 1, 0) AS puede_resolver,
               CAST(NULL AS CHAR(20)) AS codigo_evidencia, CAST(NULL AS CHAR(300)) AS motivo_rechazo_ia, CAST(NULL AS SIGNED) AS es_video,
               ec.codigo_tw AS equipo,
               (SELECT COUNT(*) FROM informe_ensayo ie WHERE ie.id_informe = it.id_informe AND ie.critico = 1 AND ie.eliminado_en IS NULL) AS n_criticas,
               CAST(NULL AS CHAR(20)) AS codigo, CAST(NULL AS CHAR(10)) AS origen, CAST(NULL AS CHAR(100)) AS concepto,
               CAST(NULL AS DECIMAL(12,2)) AS monto, CAST(NULL AS DATE) AS fecha_gasto, CAST(NULL AS CHAR(300)) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(5)) AS hora_gasto, CAST(NULL AS CHAR(20)) AS codigo_programacion
        FROM informe_tecnico it
        JOIN orden_servicio os      ON os.id_os = it.id_os
        LEFT JOIN cliente cl        ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc   ON sc.id_sede = os.id_sede
        LEFT JOIN equipo_cliente ec ON ec.id_equipo = it.id_equipo
        LEFT JOIN usuario t         ON t.id_usuario = it.id_tecnico
        LEFT JOIN usuario j         ON j.id_usuario = it.error_critico_revisado_por
        WHERE it.id_informe = p_id;

        SELECT ie.tipo, ie.punto, ie.carga, ie.lectura, ie.error, ie.tolerancia
        FROM informe_ensayo ie
        WHERE ie.id_informe = p_id AND ie.critico = 1 AND ie.eliminado_en IS NULL
        ORDER BY ie.tipo, ie.orden, ie.id_ensayo;

        SELECT CAST(NULL AS SIGNED) AS orden FROM DUAL WHERE 1 = 0;

    ELSEIF v_tipo = 'reemplazo' THEN
        SELECT 'reemplazo' AS tipo, r.id_solicitud AS id,
               'Reemplazo de equipo' AS titulo,
               r.estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               r.solicitado_en AS solicitada_en,
               CAST(NULL AS CHAR(300)) AS motivo,
               CONCAT_WS(' · ', CONCAT('Equipo actual: ', IFNULL(ea.codigo_tw, '—')),
                         NULLIF(TRIM(CONCAT(IFNULL(ea.marca, ''), ' ', IFNULL(ea.modelo, ''))), ''),
                         CONCAT('N/S ', NULLIF(TRIM(ea.num_serie), '')), NULLIF(TRIM(ea.ubicacion_especifica), '')) AS detalle,
               r.comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, r.resuelto_en,
               IF(r.estado = 'pendiente', 1, 0) AS puede_resolver,
               CAST(NULL AS CHAR(20)) AS codigo_evidencia, CAST(NULL AS CHAR(300)) AS motivo_rechazo_ia, CAST(NULL AS SIGNED) AS es_video,
               en.codigo_tw AS equipo, CAST(NULL AS SIGNED) AS n_criticas,
               ea.codigo_tw AS codigo, CAST(NULL AS CHAR(10)) AS origen, CAST(NULL AS CHAR(100)) AS concepto,
               CAST(NULL AS DECIMAL(12,2)) AS monto, CAST(NULL AS DATE) AS fecha_gasto,
               CONCAT_WS(' · ', CONCAT('Equipo escaneado: ', IFNULL(en.codigo_tw, '—')),
                         NULLIF(TRIM(CONCAT(IFNULL(en.marca, ''), ' ', IFNULL(en.modelo, ''))), ''),
                         CONCAT('N/S ', NULLIF(TRIM(en.num_serie), '')), NULLIF(TRIM(en.ubicacion_especifica), ''),
                         IF(r.estado = 'pendiente' AND EXISTS (SELECT 1 FROM os_equipo ox WHERE ox.id = r.id_os_equipo
                                    AND (IFNULL(ox.estado_ejecucion, 'pendiente') <> 'pendiente'
                                         OR EXISTS (SELECT 1 FROM os_equipo_ingreso ix WHERE ix.id_os_equipo = ox.id AND ix.eliminado_en IS NULL))),
                            'ATENCIÓN: el objetivo ya tiene trabajo registrado. Al aprobar se descarta y empieza de cero con el equipo escaneado.', NULL)) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(5)) AS hora_gasto, CAST(NULL AS CHAR(20)) AS codigo_programacion
        FROM reemplazo_equipo_os r
        JOIN orden_servicio os      ON os.id_os = r.id_os
        LEFT JOIN cliente cl        ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc   ON sc.id_sede = os.id_sede
        LEFT JOIN equipo_cliente ea ON ea.id_equipo = r.id_equipo_anterior
        LEFT JOIN equipo_cliente en ON en.id_equipo = r.id_equipo_nuevo
        LEFT JOIN usuario t         ON t.id_usuario = r.id_tecnico
        LEFT JOIN usuario j         ON j.id_usuario = r.id_jefe
        WHERE r.id_solicitud = p_id;

        SELECT CAST(NULL AS SIGNED) AS id_viatico_linea FROM DUAL WHERE 1 = 0;

        SELECT CAST(NULL AS SIGNED) AS orden FROM DUAL WHERE 1 = 0;

    ELSEIF v_tipo = 'cierre' THEN
        SELECT 'cierre' AS tipo, s.id_solicitud AS id,
               'Cierre de orden con objetivos sin terminar' AS titulo,
               s.estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               s.solicitado_en AS solicitada_en,
               s.motivo,
               CONCAT(s.sin_terminar, ' de ', s.objetivos, ' objetivo(s) sin terminar · ', s.firmados, ' de ', s.objetivos, ' informe(s) firmado(s).') AS detalle,
               s.comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, s.resuelto_en,
               IF(s.estado = 'pendiente', 1, 0) AS puede_resolver,
               CAST(NULL AS CHAR(20)) AS codigo_evidencia, CAST(NULL AS CHAR(300)) AS motivo_rechazo_ia, CAST(NULL AS SIGNED) AS es_video,
               CAST(NULL AS CHAR(30)) AS equipo, CAST(NULL AS SIGNED) AS n_criticas,
               CAST(NULL AS CHAR(20)) AS codigo, CAST(NULL AS CHAR(10)) AS origen, CAST(NULL AS CHAR(100)) AS concepto,
               CAST(NULL AS DECIMAL(12,2)) AS monto, CAST(NULL AS DATE) AS fecha_gasto,
               IF(s.estado = 'pendiente',
                  LEFT(CONCAT_WS(' ',
                       (SELECT CONCAT('Quedan sin hacer: ', GROUP_CONCAT(COALESCE(NULLIF(ec.codigo_cliente, ''), ec.codigo_tw) ORDER BY oe.id SEPARATOR ', '), '.')
                        FROM   os_equipo oe
                        JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
                        WHERE  oe.id_os = s.id_os AND oe.eliminado_en IS NULL
                          AND  EXISTS (SELECT 1 FROM vw_objetivo_visible vv WHERE vv.id_os_equipo = oe.id)
                          AND  NOT EXISTS (SELECT 1 FROM informe_tecnico it WHERE it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.generado_en IS NOT NULL AND it.eliminado_en IS NULL)),
                       'Si apruebas, la orden se cierra por completo (incluidas sus visitas) y el técnico no podrá retomarla.'), 1000),
                  NULL) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(5)) AS hora_gasto, CAST(NULL AS CHAR(20)) AS codigo_programacion
        FROM cierre_os_solicitud s
        JOIN orden_servicio os      ON os.id_os = s.id_os
        LEFT JOIN cliente cl        ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc   ON sc.id_sede = os.id_sede
        LEFT JOIN usuario t         ON t.id_usuario = s.id_tecnico
        LEFT JOIN usuario j         ON j.id_usuario = s.id_jefe
        WHERE s.id_solicitud = p_id;

        SELECT CAST(NULL AS SIGNED) AS id_viatico_linea FROM DUAL WHERE 1 = 0;

        SELECT CAST(NULL AS SIGNED) AS orden FROM DUAL WHERE 1 = 0;

    ELSEIF v_tipo = 'reprogramacion' THEN
        SELECT 'reprogramacion' AS tipo, s.id_solicitud AS id,
               'Reprogramar los objetivos pendientes de la visita' AS titulo,
               s.estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               s.fecha_propuesta AS fecha_ejecucion, TIME_FORMAT(s.hora_inicio, '%H:%i') AS hora_inicio,
               s.solicitado_en AS solicitada_en,
               s.motivo,
               CONCAT(s.pendientes, ' de ', s.objetivos, ' objetivo(s) de la visita quedan sin hacer · nueva fecha propuesta: ', DATE_FORMAT(s.fecha_propuesta, '%d/%m/%Y'), ' de ', TIME_FORMAT(s.hora_inicio, '%H:%i'), ' a ', TIME_FORMAT(s.hora_fin, '%H:%i'), ' (misma orden).') AS detalle,
               s.comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, s.resuelto_en,
               IF(s.estado = 'pendiente', 1, 0) AS puede_resolver,
               CAST(NULL AS CHAR(20)) AS codigo_evidencia, CAST(NULL AS CHAR(300)) AS motivo_rechazo_ia, CAST(NULL AS SIGNED) AS es_video,
               CAST(NULL AS CHAR(30)) AS equipo, CAST(NULL AS SIGNED) AS n_criticas,
               CAST(NULL AS CHAR(20)) AS codigo, CAST(NULL AS CHAR(10)) AS origen, CAST(NULL AS CHAR(100)) AS concepto,
               CAST(NULL AS DECIMAL(12,2)) AS monto, CAST(NULL AS DATE) AS fecha_gasto,
               IF(s.estado = 'pendiente',
                  LEFT(CONCAT_WS(' ',
                       (SELECT CONCAT('Quedan sin hacer: ', GROUP_CONCAT(COALESCE(NULLIF(ec.codigo_cliente, ''), ec.codigo_tw) ORDER BY oe.id SEPARATOR ', '), '.')
                        FROM   os_equipo oe
                        JOIN   programacion_equipo pe ON pe.id_equipo = oe.id_equipo AND pe.id_programacion = s.id_programacion AND pe.eliminado_en IS NULL
                        JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
                        WHERE  oe.id_os = s.id_os AND oe.eliminado_en IS NULL
                          AND  NOT EXISTS (SELECT 1 FROM informe_tecnico it WHERE it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.generado_en IS NOT NULL AND it.eliminado_en IS NULL)),
                       'Si apruebas, esos objetivos salen de la visita de hoy (conservan lo avanzado) para que Programación agende la nueva visita en la misma orden; el técnico podrá cerrar la visita de hoy.'), 1000),
                  NULL) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(5)) AS hora_gasto, CAST(NULL AS CHAR(20)) AS codigo_programacion
        FROM reprogramacion_os_solicitud s
        JOIN orden_servicio os      ON os.id_os = s.id_os
        LEFT JOIN cliente cl        ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc   ON sc.id_sede = os.id_sede
        LEFT JOIN usuario t         ON t.id_usuario = s.id_tecnico
        LEFT JOIN usuario j         ON j.id_usuario = s.id_jefe
        WHERE s.id_solicitud = p_id;

        SELECT CAST(NULL AS SIGNED) AS id_viatico_linea FROM DUAL WHERE 1 = 0;

        SELECT CAST(NULL AS SIGNED) AS orden FROM DUAL WHERE 1 = 0;

    ELSE
        SELECT 'gasto' AS tipo, g.id_gasto AS id,
               CONCAT('Gasto: ', IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, g.concepto_texto, IFNULL(cg.String1, 'Concepto'))) AS titulo,
               g.estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               COALESCE(g.modificado_en, g.creado_en) AS solicitada_en,
               g.motivo_sin_foto AS motivo,
               IF(g.coincide_ia = 0, CONCAT('La IA leyó S/ ', FORMAT(g.monto_ia, 2), ' en la boleta.'), NULL) AS detalle,
               g.comentario_revision AS comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, g.revisado_en AS resuelto_en,
               IF(v_abierta = 1 AND g.estado IN ('pendiente', 'observado'), 1, 0) AS puede_resolver,
               CAST(NULL AS CHAR(20)) AS codigo_evidencia, CAST(NULL AS CHAR(300)) AS motivo_rechazo_ia, CAST(NULL AS SIGNED) AS es_video,
               CAST(NULL AS CHAR(30)) AS equipo, CAST(NULL AS SIGNED) AS n_criticas,
               CONCAT('GS-', LPAD(g.id_gasto, 6, '0')) AS codigo, g.origen,
               IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, CONCAT('Otro: ', g.concepto_texto), IFNULL(cg.String1, 'Concepto')) AS concepto,
               g.monto, COALESCE(g.fecha_gasto, g.fecha_solicitud) AS fecha_gasto, TIME_FORMAT(g.hora_gasto, '%H:%i') AS hora_gasto, g.descripcion, g.motivo_sin_foto, g.monto_ia, g.coincide_ia,
               pr.codigo AS codigo_programacion
        FROM gasto_viatico g
        JOIN orden_servicio os     ON os.id_os = g.id_os
        LEFT JOIN cliente cl       ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc  ON sc.id_sede = os.id_sede
        LEFT JOIN usuario t        ON t.id_usuario = g.id_usuario
        LEFT JOIN usuario j        ON j.id_usuario = g.revisado_por
        LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
        LEFT JOIN programacion pr  ON pr.id_programacion = v_prog
        WHERE g.id_gasto = p_id;

        SELECT rp.id_viatico_linea, IFNULL(cg.String1, 'Viático') AS concepto, rp.monto, l.monto AS asignado
        FROM gasto_viatico_reparto rp
        LEFT JOIN gasto_viatico l   ON l.id_gasto = rp.id_viatico_linea
        LEFT JOIN tabla_maestra cg  ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = l.id_concepto
        WHERE rp.id_gasto = p_id AND rp.eliminado_en IS NULL
        ORDER BY rp.id_reparto;

        SELECT x.orden, 0 AS es_video, 0 AS tiene_cuadro
        FROM (SELECT f.orden FROM gasto_viatico_foto f WHERE f.id_gasto = p_id AND f.eliminado_en IS NULL
              UNION
              SELECT 1 FROM gasto_viatico g2
              WHERE g2.id_gasto = p_id AND NULLIF(TRIM(IFNULL(g2.url_comprobante, '')), '') IS NOT NULL
                AND NOT EXISTS (SELECT 1 FROM gasto_viatico_foto f2 WHERE f2.id_gasto = p_id AND f2.eliminado_en IS NULL)) x
        ORDER BY x.orden;
    END IF;
END$$

DELIMITER ;


-- ============================================================
-- SP_ObtenerMenuJefaturaMovil  (App Mobile HU-28 — Menú de Jefatura)
-- Resumen del día para quien tiene el menú de Jefatura en la app. Es UN SOLO menú para todos los jefes de área:
--   · cargo "Jefe de …" (CARGO_USUARIO jefe_*: Servicio Técnico, Metrología, Operaciones…), o
--   · rol SUPERVISOR / ADMINISTRADOR con un área definida (cualquier área, incluida Servicio Técnico).
-- Los técnicos, metrólogos y usuarios comunes reciben un mensaje y la app les muestra el menú de campo.
-- El área del jefe sale de su ficha (usuario.area) o, si no la tiene, del catálogo del cargo (CARGO_USUARIO.String3): SP_ResolverJefaturaMovil.
-- El alcance de los servicios (área de la RQ) lo arma SP_ArmarAlcanceJefaturaMovil; el Panel de Campo y el Seguimiento del servicio (HU-29 / HU-30)
-- usan los mismos dos procedimientos de apoyo.
--   - Servicio Técnico y Metrología: se filtra por el área de la RQ de cada servicio (orden_servicio → expediente_digital →
--     requerimiento.id_area → area_servicio_rq.area_usuario = área del jefe).
--   - Otras áreas (Operaciones, TI, Gerencia, Comercial…): no tienen área en la RQ, así que ven el resumen de TODOS los servicios.
-- Resultados:
--   1. Mensaje
--   2. Una fila: area_codigo (el área del usuario), area_nombre, sede, y los contadores de HOY (fecha de Lima, UTC-5):
--        programados      : servicios programados para hoy (en cualquier estado activo)
--        en_ruta          : de esos, en ruta
--        en_ejecucion     : de esos, en ejecución o pausados (ya están en planta)
--        con_demora       : de esos, con una demora registrada hoy
--        aprobaciones_pendientes : solicitudes de salida que ESTE usuario puede resolver. Misma regla que
--                           SP_ObtenerAutorizacionesSalida / SP_ResolverAutorizacionSalida: encargado del área (Jefe de Servicio
--                           Técnico o Jefe de Metrología, o supervisor de Metrología) → las de su área y las que la RQ no ubica en
--                           un área; supervisión general (Jefe/Coordinador de Operaciones, supervisor de Operaciones, administrador)
--                           → todas; el resto → 0.
--      Contadores de las tarjetas (HU-28, actualización). NULL = sin dato para este usuario (no tiene el permiso, el área no aplica o
--      la fuente no está disponible): la app no pinta contador. Cada uno se calcula en su propio bloque: si una fuente falla (p. ej. falta
--      una migración) solo ese contador queda NULL y el menú sigue funcionando.
--        alertas_criticas     : notificaciones CRÍTICAS sin leer ni archivar de este usuario (notificacion.prioridad = 'critica', la
--                               clasificación del Centro de Notificaciones HU-90, migración 102_centro_notificaciones: error crítico de ensayo,
--                               servicio detenido, alertas críticas de Control de Campo). Es lo mismo que filtra "Críticas" en Notificaciones.
--        informes_por_revisar : informes de servicio técnico enviados por los técnicos y pendientes de revisión (grupos pendiente_revision y
--                               pendiente_precotizacion de SP_ArmarBaseInformes, el MISMO cálculo de la bandeja de Revisión Técnica). Solo con rt_bandeja.
--        certificados_pendientes : órdenes de metrología en estado pendiente_certificado. Solo área Metrología.
--        tickets_correlativo  : tickets de metrología solicitados (ticket_metrologia.estado = 'solicitado'), pendientes de asignar correlativo.
--                               Solo área Metrología.
--        mi_equipo_total / mi_equipo_en_labores : el equipo de técnicos que ve este jefe y, de ellos, los que HOY están en su jornada según el Reloj marcador (HU-20: en labores, con tardanza o
--                               en refrigerio; no cuentan los que no marcaron o ya finalizaron). Es EL MISMO cálculo de «Mi equipo» (HU-36, SP_ArmarEquipoJefaturaMovil: regla Área + Rol; técnico =
--                               la regla de la bandeja de Programación, de campo), así que el menú y la pantalla muestran los mismos números (KPI en_jornada). Para todas las áreas con menú de Jefatura.
--        agenda_conflictos    : conflictos sobrevenidos de la Programación (HU-39, SP_ArmarConflictosProgramacion: el MISMO cálculo de la lista de
--                               conflictos) de los técnicos del alcance Área + Rol del jefe (SP_ArmarEquipoAgendaMovil, HU-37: el mismo número que el banner de «Agenda del Área»).
--                               Solo con prog_bandeja.
--        viaticos_por_revisar : gastos rendidos por los técnicos pendientes de revisión (gasto_viatico tipo gasto_solicitado, estado pendiente).
--                               Solo con prog_aprobar_reprogramacion (el Jefe de Operaciones, quien revisa los gastos: SP_RevisarGastoProgramacion) y solo los de servicios de su
--                               alcance Área + Rol (HU-35, SP_ArmarAlcanceViaticosMovil: el mismo número que los "por revisar" de Viáticos y gastos del equipo).
--      Sin fuente todavía (no hay contador): Recepción en Taller (no existe el módulo ni tabla) y Panel de Campo usa en_ruta.
-- Solo lectura. No usa funciones almacenadas propias (solo el FN_PermisoAccion que ya existe).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerMenuJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerMenuJefaturaMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_area VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sede VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hoy  DATE;
    DECLARE v_aut_area    VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_general TINYINT DEFAULT 0;
    DECLARE v_alertas      INT DEFAULT NULL;
    DECLARE v_informes     INT DEFAULT NULL;
    DECLARE v_certificados INT DEFAULT NULL;
    DECLARE v_tickets      INT DEFAULT NULL;
    DECLARE v_eq_total     INT DEFAULT NULL;
    DECLARE v_eq_labores   INT DEFAULT NULL;
    DECLARE v_conflictos   INT DEFAULT NULL;
    DECLARE v_gastos       INT DEFAULT NULL;
    DECLARE v_prog         INT DEFAULT 0;
    DECLARE v_ruta         INT DEFAULT 0;
    DECLARE v_ejec         INT DEFAULT 0;
    DECLARE v_dem          INT DEFAULT 0;

    -- Quién es el jefe y de qué área: la regla vive en SP_ResolverJefaturaMovil (la comparten el Panel de Campo y el Seguimiento del servicio)
    CALL SP_ResolverJefaturaMovil(p_id_usuario, v_area, v_sede, v_aut_area, v_aut_general);

    IF v_area IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);

    -- ── Contadores de las tarjetas: cada uno en su bloque; si la fuente falla queda NULL ─────────────────────────────────
    -- Alertas de Campo: críticas sin leer (la misma clasificación que el filtro "Críticas" de Notificaciones)
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION SET v_alertas = NULL;
        SELECT COUNT(*) INTO v_alertas
        FROM   notificacion n
        WHERE  n.id_usuario_destino = p_id_usuario AND n.eliminado_en IS NULL
          AND  n.archivado = 0 AND n.leido = 0 AND n.prioridad = 'critica';
    END;

    -- Informes pendientes de revisión: el cálculo compartido de la bandeja de Revisión Técnica
    BEGIN
        DECLARE v_tiene_inf TINYINT DEFAULT 0;
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
            DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
            SET v_informes = NULL;
        END;
        IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 1 THEN
            -- Con el alcance de la app (regla ÁREA + ROL) y sin los observados (esos esperan la corrección del técnico): los mismos de la pestaña "Por revisar" (HU-33)
            CALL SP_FijarAlcanceInformesMovil(p_id_usuario, v_tiene_inf);
            IF v_tiene_inf = 1 THEN
                CALL SP_ArmarBaseInformes(p_id_usuario, NULL);
                SELECT COUNT(*) INTO v_informes FROM tmp_rt_base
                WHERE grupo_estado IN ('pendiente_revision', 'pendiente_precotizacion') AND estado <> 'observado';
                DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
            END IF;
            SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        END IF;
    END;

    -- Metrología: certificados pendientes y tickets de correlativo solicitados
    IF v_area = 'metrologia' THEN
        BEGIN
            DECLARE EXIT HANDLER FOR SQLEXCEPTION SET v_certificados = NULL;
            SELECT COUNT(*) INTO v_certificados FROM orden_metrologia om WHERE om.eliminado_en IS NULL AND om.estado = 'pendiente_certificado';
        END;
        BEGIN
            DECLARE EXIT HANDLER FOR SQLEXCEPTION SET v_tickets = NULL;
            SELECT COUNT(*) INTO v_tickets FROM ticket_metrologia t WHERE t.eliminado_en IS NULL AND t.estado = 'solicitado';
        END;
    END IF;

    -- Mi Equipo (HU-36): los técnicos que ve el jefe y los que hoy están en su jornada. UNA sola fuente con la pantalla «Mi equipo»: SP_ArmarEquipoJefaturaMovil (modo liviano: solo el Reloj marcador)
    BEGIN
        DECLARE v_sin_eq TINYINT DEFAULT 0;
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            SET v_eq_total = NULL;
            SET v_eq_labores = NULL;
            DROP TEMPORARY TABLE IF EXISTS tmp_eq;
        END;
        CALL SP_ArmarEquipoJefaturaMovil(p_id_usuario, NULL, 0, v_sin_eq);
        IF v_sin_eq = 0 THEN
            SELECT COUNT(*), IFNULL(SUM(e.estado IN ('en_labores', 'tardanza', 'refrigerio')), 0)
            INTO   v_eq_total, v_eq_labores
            FROM   tmp_eq e;
        END IF;
        DROP TEMPORARY TABLE IF EXISTS tmp_eq;
    END;

    -- Agenda del Área (HU-37): conflictos sobrevenidos de la Programación (HU-39) de los técnicos del alcance Área + Rol del jefe (SP_ArmarEquipoAgendaMovil: el MISMO equipo de la agenda,
    -- incluidos los dados de baja); el número es el del banner de «Agenda del Área»
    BEGIN
        DECLARE v_sin_ag TINYINT DEFAULT 0;
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            CALL SP_LimpiarConflictosProgramacion();
            DROP TEMPORARY TABLE IF EXISTS tmp_eq;
            SET v_conflictos = NULL;
        END;
        IF FN_PermisoAccion(p_id_usuario, 'prog_bandeja') = 1 THEN
            CALL SP_ArmarEquipoAgendaMovil(p_id_usuario, NULL, v_sin_ag);
            IF v_sin_ag = 0 THEN
                CALL SP_ArmarConflictosProgramacion();
                SELECT COUNT(*) INTO v_conflictos
                FROM   tmp_cf c
                WHERE  c.id_usuario IN (SELECT e.id_usuario FROM tmp_eq e);
                CALL SP_LimpiarConflictosProgramacion();
            END IF;
            DROP TEMPORARY TABLE IF EXISTS tmp_eq;
        END IF;
    END;

    -- Viáticos y Gastos: gastos rendidos por revisar (solo quien los revisa y solo los de su alcance Área + Rol: SP_ArmarAlcanceViaticosMovil, el mismo de "Viáticos y gastos del
    -- equipo" y de la revisión de un gasto; el mismo número que los "por revisar" de esa pantalla)
    BEGIN
        DECLARE v_sin_vi TINYINT DEFAULT 0;
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            SET v_gastos = NULL;
            DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        END;
        IF FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion') = 1 THEN
            CALL SP_ArmarAlcanceViaticosMovil(p_id_usuario, NULL, v_sin_vi);
            IF v_sin_vi = 0 THEN
                SELECT COUNT(*) INTO v_gastos
                FROM   gasto_viatico g
                JOIN   tmp_vi_alc a ON a.id_os = g.id_os
                WHERE  g.eliminado_en IS NULL AND g.tipo = 'gasto_solicitado' AND g.estado = 'pendiente';
            END IF;
            DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        END IF;
    END;

    -- Resumen del día: los servicios del alcance del jefe (SP_ArmarAlcanceJefaturaMovil: área de la RQ para ST/Metrología; las demás áreas ven todo)
    CALL SP_ArmarAlcanceJefaturaMovil(v_area, NULL);
    SELECT COUNT(*),
           IFNULL(SUM(os.estado = 'en_ruta'), 0),
           IFNULL(SUM(os.estado IN ('en_ejecucion', 'pausada')), 0)
    INTO   v_prog, v_ruta, v_ejec
    FROM   orden_servicio os
    JOIN   tmp_jf_alc a ON a.id_os = os.id_os
    WHERE  os.estado IN ('programada', 'reprogramada', 'en_ruta', 'en_ejecucion', 'pausada', 'bloqueada');
    SELECT COUNT(DISTINCT d.id_os) INTO v_dem
    FROM   demora_registro d
    JOIN   tmp_jf_alc a ON a.id_os = d.id_os
    JOIN   orden_servicio os ON os.id_os = d.id_os
    WHERE  d.eliminado_en IS NULL AND DATE(d.fecha_registro) = v_hoy
      AND  os.estado IN ('programada', 'reprogramada', 'en_ruta', 'en_ejecucion', 'pausada', 'bloqueada');
    DROP TEMPORARY TABLE IF EXISTS tmp_jf_alc;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT v_area                                                           AS area_codigo,
           (SELECT t.String1 FROM tabla_maestra t
            WHERE  t.IdMaestro = 79 AND t.IdEmpresa = 1 AND t.String2 = v_area LIMIT 1) AS area_nombre,
           v_sede                                                           AS sede,
           v_prog                                                           AS programados,
           v_ruta                                                           AS en_ruta,
           v_ejec                                                           AS en_ejecucion,
           v_dem                                                            AS con_demora,
           (SELECT COUNT(*)
            FROM   autorizacion_salida_os a
            WHERE  a.eliminado_en IS NULL AND a.estado = 'pendiente'
              AND  (v_aut_general = 1
                    OR (v_aut_area IS NOT NULL AND (a.area_destino IS NULL OR a.area_destino = v_aut_area))))
           + (SELECT COUNT(*)
              FROM   llegada_forzada_os lf
              WHERE  lf.eliminado_en IS NULL AND lf.estado = 'pendiente'
                AND  (v_aut_general = 1
                      OR (v_aut_area IS NOT NULL AND (lf.area_destino IS NULL OR lf.area_destino = v_aut_area))))
           -- Reemplazos de equipo pedidos desde campo (migración 141)
           + (SELECT COUNT(*)
              FROM   reemplazo_equipo_os re
              JOIN   orden_servicio os ON os.id_os = re.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
              WHERE  re.eliminado_en IS NULL AND re.estado = 'pendiente'
                AND  (v_aut_general = 1
                      OR (v_aut_area IS NOT NULL AND (re.area_destino IS NULL OR re.area_destino = v_aut_area))))
           -- Cierres de OS / OM con objetivos sin terminar (migración 156)
           + (SELECT COUNT(*)
              FROM   cierre_os_solicitud ci
              JOIN   orden_servicio os ON os.id_os = ci.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
              WHERE  ci.eliminado_en IS NULL AND ci.estado = 'pendiente'
                AND  (v_aut_general = 1
                      OR (v_aut_area IS NOT NULL AND (ci.area_destino IS NULL OR ci.area_destino = v_aut_area))))
           -- Reprogramación de objetivos pendientes de una visita (migración 161)
           + (SELECT COUNT(*)
              FROM   reprogramacion_os_solicitud rp
              JOIN   orden_servicio os ON os.id_os = rp.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
              WHERE  rp.eliminado_en IS NULL AND rp.estado = 'pendiente'
                AND  (v_aut_general = 1
                      OR (v_aut_area IS NOT NULL AND (rp.area_destino IS NULL OR rp.area_destino = v_aut_area))))
           -- Evidencias forzadas y ensayos con error sin revisar (migración 113), por el área de la RQ
           + (SELECT COUNT(*)
              FROM   evidencia_fotografica f
              JOIN   orden_servicio os ON os.id_os = f.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
              LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
              LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
              LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
              WHERE  f.eliminado_en IS NULL AND f.override_aprobado = 1 AND f.vigente = 1 AND f.revision_jefe IS NULL
                AND  (v_aut_general = 1 OR (v_aut_area IS NOT NULL AND (asr.area_usuario IS NULL OR asr.area_usuario = v_aut_area))))
           + (SELECT COUNT(*)
              FROM   informe_tecnico it
              JOIN   orden_servicio os ON os.id_os = it.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
              LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
              LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
              LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
              WHERE  it.eliminado_en IS NULL AND it.error_critico_motivo IS NOT NULL AND it.error_critico_revision IS NULL
                AND  (v_aut_general = 1 OR (v_aut_area IS NOT NULL AND (asr.area_usuario IS NULL OR asr.area_usuario = v_aut_area))))
           -- Gastos pendientes: solo para quien los revisa (el mismo contador de la tarjeta Viáticos y Gastos)
           + IFNULL(v_gastos, 0)                                            AS aprobaciones_pendientes,
           v_alertas                                                        AS alertas_criticas,
           v_informes                                                       AS informes_por_revisar,
           v_certificados                                                   AS certificados_pendientes,
           v_tickets                                                        AS tickets_correlativo,
           v_eq_total                                                       AS mi_equipo_total,
           v_eq_labores                                                     AS mi_equipo_en_labores,
           v_conflictos                                                     AS agenda_conflictos,
           v_gastos                                                         AS viaticos_por_revisar;
END$$

DELIMITER ;


-- HU-35 (Sprint 5) Base común de la Programación Operativa. Ayuda interna: NO devuelve resultados. Solo lee datos.
-- La llaman SP_ObtenerResumenProgramacion, SP_ObtenerPendientesProgramacion y SP_ObtenerProgramadosProgramacion,
-- que al terminar ejecutan SP_LimpiarBaseProgramacion.
--   p_desde / p_hasta: ventana en la que también se incluyen los servicios FINALIZADOS (la semana del resumen), para que
--                      la carga y el calendario de días ya trabajados no queden en cero. NULL = sin finalizados (listas).
-- Tablas temporales de la sesión (MySQL no permite usar dos veces la misma temporal en una consulta, de ahí las copias):
--   tmp_prog_tecnicos : plantilla de técnicos: usuario activo de servicio técnico o metrología, sin jefaturas ni
--                       asistentes (un técnico sin cargo también cuenta). tipo_recurso: metrologo o tecnico.
--   tmp_prog_base     : una fila por OS/OM activa (de emitida a bloqueada, más las finalizadas de la ventana) con su
--                       sub-estado de programación, el técnico principal y los nombres del personal de apoyo
--   tmp_prog_asig     : una fila por OS/OM programada y persona asignada (principal o apoyo de os_personal): la carga,
--                       el calendario, la disponibilidad y los conflictos cuentan también al personal de apoyo
--   tmp_prog_a / _b   : copias de las asignaciones con horario, de hoy en adelante (para detectar solapamientos)
--   tmp_prog_conf_os  : OS/OM con algún asignado cuyo horario se cruza con otra suya el mismo día
--   tmp_prog_conf_ud  : técnico y día con horarios cruzados (para la matriz de carga)
-- sub_estado (excluyentes, en este orden de prioridad):
--   pendiente_reprogramacion  programada, sin confirmación del cliente y con una solicitud de reprogramación pendiente
--                             (os_reprogramacion). Si ya está confirmada, la solicitud no la saca de Programados.
--   pendiente_ssoma           programada y una validación SSOMA la bloquea: personal con SSOMA pendiente o bloqueado,
--                             última versión de un documento observada o vencida, documento que vence antes del día del
--                             servicio, o bloqueo SSOMA abierto en el expediente (ssoma_motivo dice cuál).
--                             También la emitida que M10 todavía no deja programar (FN_SsomaPermiteProgramar = 0: falta la
--                             aceptación del cliente), para que no aparezca como lista para programar (11/12/2026)
--   pendiente_preasignacion   (flujo 14/12/2026) emitida que todavía no está en SSOMA: Operaciones debe pre-asignar técnicos y
--                             fecha tentativa (paso 1). Incluye las que SSOMA devolvió (motivo_devolucion_ssoma).
--                             Va antes de pendiente_ssoma.
--   pendiente_programar       OS/OM emitida que todavía no tiene programación y que SSOMA deja programar. También una OS/OM con una reprogramación de
--                             pendientes aprobada desde la app (reprogramacion_pendiente = 1: equipos sin visita en la misma orden)
--   observada_programacion    (flujo 14/12/2026) programada, el cliente observó la fecha (pidió reprogramar) y aún no se corrige
--   pendiente_conf_cliente    programada internamente, falta la confirmación del cliente
--   (programación parcial: equipos_pendientes_programar > 0 con n_programaciones > 0 = "Pendiente parcial"; no es un
--    sub-estado propio, la lista de Pendientes la incluye si el parámetro PROGRAMACION_PARCIAL = 1)
--   programado                programada y confirmada por el cliente (lista para ejecutar)
--   en_curso                  en ruta, en ejecución, pausada o bloqueada
--   finalizado                finalizada (solo dentro de la ventana p_desde / p_hasta)
-- Requiere la migración 85.
DROP PROCEDURE IF EXISTS SP_ArmarBaseProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_ArmarBaseProgramacion(
    IN p_desde DATE,
    IN p_hasta DATE
)
BEGIN
    CALL SP_LimpiarBaseProgramacion();

    -- Plantilla de técnicos
    CREATE TEMPORARY TABLE tmp_prog_tecnicos AS
    SELECT u.id_usuario,
           TRIM(CONCAT(u.nombre, ' ', u.apellido))                                   AS nombre,
           COALESCE(c.String1, u.cargo, IF(u.area = 'metrologia', 'Metrología', 'Servicio Técnico')) AS cargo,
           u.area,
           IF(u.area = 'metrologia' OR IFNULL(u.cargo, '') LIKE 'metrologo%', 'metrologo', 'tecnico') AS tipo_recurso,
           u.sede_operativa,
           so.String1                                                                AS sede_operativa_nombre
    FROM usuario u
    LEFT JOIN tabla_maestra c  ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
    LEFT JOIN tabla_maestra so ON so.IdMaestro = 69 AND so.IdEmpresa = 1 AND so.String2 = u.sede_operativa
    WHERE u.eliminado_en IS NULL
      AND u.estado = 'activo'
      AND u.area IN ('servicio_tecnico', 'metrologia')
      AND (u.cargo IS NULL OR (u.cargo NOT LIKE 'jefe\_%' AND u.cargo NOT LIKE 'asistente\_%'));

    -- OS/OM activas con sus datos de programación
    CREATE TEMPORARY TABLE tmp_prog_raw AS
    SELECT os.id_os,
           os.tipo,
           os.numero,
           os.estado,
           os.id_expediente,
           os.id_cliente,
           c.razon_social,
           c.ruc,
           os.id_sede,
           sc.nombre                                                                    AS sede,
           NULLIF(TRIM(sc.region), '')                                                  AS zona,
           COALESCE(os.id_propuesta, e.id_propuesta)                                    AS id_propuesta,
           p.numero                                                                     AS numero_propuesta,
           p.version                                                                    AS version_propuesta,
           r.numero                                                                     AS numero_requerimiento,
           r.id_area                                                                    AS id_area,
           ar.String1                                                                   AS area,
           os.id_tipo_servicio,
           ts.String1                                                                   AS tipo_servicio,
           os.id_tecnico_principal                                                      AS id_tecnico,
           NULLIF(TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))), '') AS tecnico,
           (SELECT GROUP_CONCAT(DISTINCT TRIM(CONCAT(ua.nombre, ' ', ua.apellido)) ORDER BY ua.nombre SEPARATOR ', ')
            FROM os_personal pa
            JOIN usuario ua ON ua.id_usuario = pa.id_usuario
            WHERE pa.id_os = os.id_os AND pa.eliminado_en IS NULL
              AND pa.id_usuario <> IFNULL(os.id_tecnico_principal, 0))                  AS tecnicos_apoyo,
           (SELECT COUNT(DISTINCT pa2.id_usuario) FROM os_personal pa2
            WHERE pa2.id_os = os.id_os AND pa2.eliminado_en IS NULL
              AND pa2.id_usuario <> IFNULL(os.id_tecnico_principal, 0))
             + IF(os.id_tecnico_principal IS NULL, 0, 1)                                AS n_tecnicos,
           os.fecha_ejecucion,
           os.hora_inicio,
           os.hora_fin_estimada                                                         AS hora_fin,
           CASE WHEN os.hora_inicio IS NOT NULL AND os.hora_fin_estimada IS NOT NULL
                     AND os.hora_fin_estimada > os.hora_inicio
                THEN ROUND(TIME_TO_SEC(TIMEDIFF(os.hora_fin_estimada, os.hora_inicio)) / 3600, 2)
           END                                                                          AS horas,
           os.fecha_programada_desde,
           os.fecha_programada_hasta,
           os.confirmacion_cliente,
           os.fecha_confirmacion_cliente,
           COALESCE(os.fecha_emision, os.creado_en)                                     AS fecha_emision,
           (SELECT MAX(pr.id_programacion) FROM programacion pr
            WHERE pr.id_os = os.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL)  AS id_programacion,
           (SELECT MAX(pr.codigo) FROM programacion pr
            WHERE pr.id_os = os.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL)  AS codigo_programacion,
           (SELECT MAX(rp.id_reprogramacion) FROM os_reprogramacion rp
            WHERE rp.id_os = os.id_os AND rp.estado = 'pendiente' AND rp.eliminado_en IS NULL) AS id_reprogramacion_pendiente,
           -- Estado SSOMA de la OS en M10 (ssoma_validacion_os; NULL = sin registro)
           (SELECT MAX(sv.estado_ssoma) FROM ssoma_validacion_os sv WHERE sv.id_os = os.id_os)  AS estado_ssoma_os,
           -- Flujo 14/12/2026: pre-asignación vigente (paso 1) y, si SSOMA la devolvió, el motivo de la última devolución
           (SELECT MAX(pa.id_preasignacion) FROM os_preasignacion pa
            WHERE pa.id_os = os.id_os AND pa.estado = 'vigente' AND pa.eliminado_en IS NULL)        AS id_preasignacion,
           (SELECT pa.fecha_tentativa FROM os_preasignacion pa
            WHERE pa.id_os = os.id_os AND pa.estado = 'vigente' AND pa.eliminado_en IS NULL
            ORDER BY pa.id_preasignacion DESC LIMIT 1)                                     AS fecha_tentativa,
           (SELECT GROUP_CONCAT(TRIM(CONCAT(ux.nombre, ' ', ux.apellido)) ORDER BY (pt.rol = 'principal') DESC, ux.nombre SEPARATOR ', ')
            FROM os_preasignacion pa
            JOIN os_preasignacion_tecnico pt ON pt.id_preasignacion = pa.id_preasignacion AND pt.eliminado_en IS NULL
            JOIN usuario ux ON ux.id_usuario = pt.id_usuario
            WHERE pa.id_os = os.id_os AND pa.estado = 'vigente' AND pa.eliminado_en IS NULL)       AS tecnicos_tentativos,
           (SELECT pa.motivo_devolucion FROM os_preasignacion pa
            WHERE pa.id_os = os.id_os AND pa.estado = 'devuelta' AND pa.eliminado_en IS NULL
              AND NOT EXISTS (SELECT 1 FROM os_preasignacion pv WHERE pv.id_os = os.id_os AND pv.estado = 'vigente'
                                AND pv.eliminado_en IS NULL)
            ORDER BY pa.id_preasignacion DESC LIMIT 1)                                     AS motivo_devolucion_ssoma,
           -- Programación parcial (14/12/2026): equipos de la OS que no están en ninguna programación activa
           (SELECT COUNT(*) FROM os_equipo oe
            WHERE oe.id_os = os.id_os AND oe.eliminado_en IS NULL
              AND NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                              JOIN programacion px ON px.id_programacion = pe.id_programacion AND px.id_os = os.id_os
                                                  AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL
                              WHERE pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL)) AS equipos_pendientes_programar,
           (SELECT COUNT(*) FROM programacion px
            WHERE px.id_os = os.id_os AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL)   AS n_programaciones,
           -- El cliente observó la fecha (pidió reprogramar) y todavía no se corrigió: la respuesta es posterior al último cambio
           (SELECT IF(COUNT(*) > 0, 1, 0)
            FROM programacion pr
            JOIN programacion_confirmacion pc ON pc.id = (SELECT MAX(pc2.id) FROM programacion_confirmacion pc2
                                                          WHERE pc2.id_programacion = pr.id_programacion AND pc2.eliminado_en IS NULL)
            WHERE pr.id_os = os.id_os AND pr.estado = 'pendiente_confirmacion' AND pr.eliminado_en IS NULL
              AND pc.resultado = 'pidio_reprogramar'
              AND pc.fecha_registro >= IFNULL(pr.modificado_en, pr.creado_en))              AS observada_cliente,
           -- Motivo SSOMA (NULL = nada bloquea). Emitida: la regla madre de M10 (FN_SsomaPermiteProgramar, la misma que
           -- valida SP_CrearProgramacion). Programada: personal, documentos y bloqueos del expediente.
           CASE
           WHEN os.estado = 'emitida' THEN
              IF(FN_SsomaPermiteProgramar(os.id_os) = 1, NULL,
                 CONCAT('Falta la aceptación del cliente en SSOMA (estado SSOMA: ',
                        IFNULL((SELECT REPLACE(MAX(sv2.estado_ssoma), '_', ' ') FROM ssoma_validacion_os sv2 WHERE sv2.id_os = os.id_os),
                               'sin registro'), ')'))
           WHEN os.estado NOT IN ('programada', 'reprogramada') THEN NULL
           ELSE
              COALESCE(
                  (SELECT CONCAT('SSOMA ', pe.estado_ssoma, ': ', TRIM(CONCAT(up.nombre, ' ', up.apellido)))
                   FROM os_personal pe
                   JOIN usuario up ON up.id_usuario = pe.id_usuario
                   WHERE pe.id_os = os.id_os AND pe.eliminado_en IS NULL
                     AND pe.estado_ssoma IN ('pendiente', 'bloqueado')
                   ORDER BY (pe.estado_ssoma = 'bloqueado') DESC, pe.id
                   LIMIT 1),
                  (SELECT CONCAT(IFNULL(td.String1, 'Documento SSOMA'), ' ',
                                 CASE WHEN sd.estado = 'observado' THEN 'observado'
                                      WHEN sd.estado = 'vencido'   THEN 'vencido'
                                      ELSE CONCAT('vence el ', DATE_FORMAT(sd.fecha_vencimiento, '%d/%m/%Y'), ', antes del servicio')
                                 END,
                                 ': ', TRIM(CONCAT(ud.nombre, ' ', ud.apellido)))
                   FROM ssoma_documento sd
                   JOIN usuario ud            ON ud.id_usuario = sd.id_usuario
                   LEFT JOIN tabla_maestra td ON td.IdMaestro = 36 AND td.IdEmpresa = 1 AND td.Num1 = sd.id_requisito
                   WHERE sd.id_os = os.id_os AND sd.eliminado_en IS NULL
                     -- solo la última versión de cada documento (una renovación reemplaza a la vencida)
                     AND NOT EXISTS (SELECT 1 FROM ssoma_documento sn
                                     WHERE sn.id_os = sd.id_os AND sn.id_usuario = sd.id_usuario
                                       AND sn.id_requisito = sd.id_requisito AND sn.eliminado_en IS NULL
                                       AND (sn.version > sd.version
                                            OR (sn.version = sd.version AND sn.id_ssoma_doc > sd.id_ssoma_doc)))
                     AND (sd.estado IN ('observado', 'vencido')
                          OR (sd.estado IN ('aprobado', 'cargado') AND sd.fecha_vencimiento IS NOT NULL
                              AND os.fecha_ejecucion IS NOT NULL AND sd.fecha_vencimiento < os.fecha_ejecucion))
                   ORDER BY sd.id_ssoma_doc
                   LIMIT 1),
                  (SELECT CONCAT('Bloqueo SSOMA en el expediente: ', eb.descripcion)
                   FROM expediente_bloqueador eb
                   WHERE eb.id_expediente = os.id_expediente AND eb.tipo = 'ssoma'
                     AND eb.clase = 'bloqueo' AND eb.resuelto = 0 AND eb.eliminado_en IS NULL
                   ORDER BY eb.id_bloqueador
                   LIMIT 1))
           END                                                                          AS ssoma_motivo,
           (SELECT IFNULL(SUM(gv.monto), 0) FROM gasto_viatico gv
            WHERE gv.id_os = os.id_os AND gv.tipo = 'viatico_asignado'
              AND gv.estado <> 'rechazado' AND gv.eliminado_en IS NULL)                  AS viatico_monto,
           (SELECT COUNT(*) FROM gasto_viatico gv2
            WHERE gv2.id_os = os.id_os AND gv2.tipo = 'viatico_asignado'
              AND gv2.estado IN ('pendiente', 'observado') AND gv2.eliminado_en IS NULL)  AS viatico_pendientes,
           (SELECT IFNULL(SUM(gv4.monto), 0) FROM gasto_viatico gv4
            WHERE gv4.id_os = os.id_os AND gv4.tipo = 'viatico_asignado'
              AND gv4.estado IN ('pendiente', 'observado') AND gv4.eliminado_en IS NULL)  AS viatico_pendiente_monto,
           (SELECT mo.String2 FROM gasto_viatico gv3
            JOIN tabla_maestra mo ON mo.IdMaestro = 1 AND mo.IdEmpresa = 1 AND mo.Num1 = gv3.id_moneda
            WHERE gv3.id_os = os.id_os AND gv3.tipo = 'viatico_asignado'
              AND gv3.estado <> 'rechazado' AND gv3.eliminado_en IS NULL
            ORDER BY gv3.id_gasto
            LIMIT 1)                                                                    AS viatico_moneda
    FROM orden_servicio os
    LEFT JOIN cliente c            ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente sc      ON sc.id_sede = os.id_sede
    LEFT JOIN expediente_digital e ON e.id_expediente = os.id_expediente
    LEFT JOIN propuesta_comercial p ON p.id_propuesta = COALESCE(os.id_propuesta, e.id_propuesta)
    LEFT JOIN requerimiento r      ON r.id_requerimiento = COALESCE(os.id_requerimiento, p.id_requerimiento, e.id_requerimiento)
    LEFT JOIN tabla_maestra ar     ON ar.IdMaestro = 64 AND ar.IdEmpresa = 1 AND ar.Num1 = r.id_area
    LEFT JOIN tabla_maestra ts     ON ts.IdMaestro = 3  AND ts.IdEmpresa = 1 AND ts.Num1 = os.id_tipo_servicio
    LEFT JOIN usuario ut           ON ut.id_usuario = os.id_tecnico_principal
    WHERE os.eliminado_en IS NULL
      AND (os.estado IN ('emitida', 'programada', 'reprogramada', 'en_ruta', 'en_ejecucion', 'pausada', 'bloqueada')
           OR (os.estado = 'finalizada' AND p_desde IS NOT NULL AND p_hasta IS NOT NULL
               AND os.fecha_ejecucion BETWEEN p_desde AND p_hasta));

    CREATE TEMPORARY TABLE tmp_prog_base AS
    SELECT t.*,
           CASE
               -- Una solicitud del Asistente sobre una programación ya confirmada por el cliente NO la saca de Programados
               -- (el detalle muestra "Solicitud pendiente"); solo cuenta mientras falta la confirmación del cliente.
               WHEN t.id_reprogramacion_pendiente IS NOT NULL
                    AND t.estado IN ('programada', 'reprogramada')
                    AND t.confirmacion_cliente = 0                               THEN 'pendiente_reprogramacion'
               -- Reprogramación de pendientes aprobada por Jefatura (app móvil): los equipos que salieron de la visita esperan una nueva visita de la MISMA OS
               WHEN t.equipos_pendientes_programar > 0 AND t.estado <> 'finalizada'
                    AND EXISTS (SELECT 1 FROM reprogramacion_os_solicitud rp
                                WHERE rp.id_os = t.id_os AND rp.estado = 'aprobada' AND rp.eliminado_en IS NULL)
                                                                                 THEN 'pendiente_programar'
               -- Flujo 14/12/2026: emitida que no está en SSOMA = falta la pre-asignación de Operaciones (paso 1)
               WHEN t.estado = 'emitida' AND t.estado_ssoma_os IS NULL           THEN 'pendiente_preasignacion'
               WHEN t.ssoma_motivo IS NOT NULL                                   THEN 'pendiente_ssoma'
               WHEN t.estado = 'emitida'                                         THEN 'pendiente_programar'
               WHEN t.estado IN ('programada', 'reprogramada')
                    AND t.confirmacion_cliente = 0 AND t.observada_cliente = 1   THEN 'observada_programacion'
               WHEN t.estado IN ('programada', 'reprogramada')
                    AND t.confirmacion_cliente = 0                               THEN 'pendiente_conf_cliente'
               WHEN t.estado IN ('programada', 'reprogramada')                   THEN 'programado'
               WHEN t.estado = 'finalizada'                                      THEN 'finalizado'
               ELSE 'en_curso'
           END                                                                   AS sub_estado,
           0                                                                     AS en_conflicto,
           IF(t.equipos_pendientes_programar > 0 AND t.estado <> 'finalizada'
                    AND EXISTS (SELECT 1 FROM reprogramacion_os_solicitud rp
                                WHERE rp.id_os = t.id_os AND rp.estado = 'aprobada' AND rp.eliminado_en IS NULL), 1, 0)                                          AS reprogramacion_pendiente
    FROM tmp_prog_raw t;

    DROP TEMPORARY TABLE IF EXISTS tmp_prog_raw;

    -- Asignaciones de las órdenes ya programadas (las emitidas todavía no ocupan a nadie):
    -- técnico principal + personal de apoyo
    CREATE TEMPORARY TABLE tmp_prog_asig (
        id_os           BIGINT       NOT NULL,
        id_usuario      BIGINT       NOT NULL,
        rol             VARCHAR(10)  NOT NULL,
        nombre          VARCHAR(250) NULL,
        fecha_ejecucion DATE         NULL,
        hora_inicio     TIME         NULL,
        hora_fin        TIME         NULL,
        horas           DECIMAL(8,2) NULL,
        estado          VARCHAR(20)  NOT NULL,
        PRIMARY KEY (id_os, id_usuario),
        KEY (id_usuario, fecha_ejecucion)
    );

    INSERT IGNORE INTO tmp_prog_asig (id_os, id_usuario, rol, nombre, fecha_ejecucion, hora_inicio, hora_fin, horas, estado)
    SELECT b.id_os, b.id_tecnico, 'principal', b.tecnico, b.fecha_ejecucion, b.hora_inicio, b.hora_fin, b.horas, b.estado
    FROM tmp_prog_base b
    WHERE b.id_tecnico IS NOT NULL
      AND b.estado <> 'emitida';

    INSERT IGNORE INTO tmp_prog_asig (id_os, id_usuario, rol, nombre, fecha_ejecucion, hora_inicio, hora_fin, horas, estado)
    SELECT b.id_os, pe.id_usuario, 'apoyo', TRIM(CONCAT(u.nombre, ' ', u.apellido)),
           b.fecha_ejecucion, b.hora_inicio, b.hora_fin, b.horas, b.estado
    FROM tmp_prog_base b
    JOIN os_personal pe ON pe.id_os = b.id_os AND pe.eliminado_en IS NULL
    JOIN usuario u      ON u.id_usuario = pe.id_usuario
    WHERE b.estado <> 'emitida';

    -- Asignaciones con horario completo, de hoy en adelante y no finalizadas: base para detectar solapamientos
    CREATE TEMPORARY TABLE tmp_prog_a AS
    SELECT s.id_os, b.numero, b.id_cliente, s.id_usuario, s.nombre, s.fecha_ejecucion, s.hora_inicio, s.hora_fin
    FROM tmp_prog_asig s
    JOIN tmp_prog_base b ON b.id_os = s.id_os
    WHERE s.fecha_ejecucion IS NOT NULL
      AND s.hora_inicio IS NOT NULL
      AND s.hora_fin IS NOT NULL
      AND s.hora_fin > s.hora_inicio
      AND s.fecha_ejecucion >= CURDATE()
      AND s.estado IN ('programada', 'reprogramada', 'en_ruta', 'en_ejecucion', 'pausada', 'bloqueada');

    CREATE TEMPORARY TABLE tmp_prog_b AS
    SELECT * FROM tmp_prog_a;

    -- Misma persona, mismo día y horarios que se cruzan. Si las dos órdenes son del MISMO cliente no es conflicto: el técnico
    -- atiende varias OS del cliente en paralelo ese día (pedido de Operaciones 11/12/2026, misma regla de SP_CrearProgramacion).
    CREATE TEMPORARY TABLE tmp_prog_conf_os AS
    SELECT DISTINCT a.id_os
    FROM tmp_prog_a a
    JOIN tmp_prog_b b ON b.id_usuario = a.id_usuario
                     AND b.fecha_ejecucion = a.fecha_ejecucion
                     AND b.id_os <> a.id_os
                     AND NOT (b.id_cliente <=> a.id_cliente)
                     AND a.hora_inicio < b.hora_fin
                     AND b.hora_inicio < a.hora_fin;

    CREATE TEMPORARY TABLE tmp_prog_conf_ud AS
    SELECT DISTINCT a.id_usuario, a.fecha_ejecucion
    FROM tmp_prog_a a
    JOIN tmp_prog_b b ON b.id_usuario = a.id_usuario
                     AND b.fecha_ejecucion = a.fecha_ejecucion
                     AND b.id_os <> a.id_os
                     AND NOT (b.id_cliente <=> a.id_cliente)
                     AND a.hora_inicio < b.hora_fin
                     AND b.hora_inicio < a.hora_fin;

    UPDATE tmp_prog_base b
    JOIN tmp_prog_conf_os c ON c.id_os = b.id_os
    SET b.en_conflicto = 1;
END$$

DELIMITER ;


-- HU-35 (Sprint 5) Bandeja de Programación Operativa — tab "Pendientes": programaciones que requieren acción de Operaciones.
-- Acceso: prog_bandeja (módulo operaciones). Solo lectura.
-- Sub-estado (ver la cabecera de SP_ArmarBaseProgramacion): pendiente_programar · pendiente_conf_cliente ·
--   pendiente_reprogramacion · pendiente_ssoma · pendiente_preasignacion y observada_programacion (flujo 14/12/2026:
--   Operaciones pre-asigna antes de SSOMA; puede_preasignar habilita la acción, también masiva con SP_PreAsignarOs).
-- Filtros (todos opcionales; los selects solo traen datos que existen en el sistema):
--   p_sub_estado: vacío o todos, o uno de los cuatro anteriores
--   p_tipo: vacío o todos, OS u OM · p_id_cliente · p_id_area (área del requerimiento, catálogo 64)
--   p_id_tecnico (técnico asignado: principal o de apoyo) · p_id_sede (sede / planta del cliente)
--   p_busqueda: N° OS/OM, N° de propuesta, cliente, RUC o técnico (principal o de apoyo)
--   p_exportar = 1: todas las filas hasta 5000, sin paginar (Exportar XLSX)
-- estado_ssoma: estado de la OS en M10 (ssoma_validacion_os; null = sin registro). Una emitida que M10 todavía no deja
--   programar (falta la aceptación del cliente) cae en pendiente_ssoma, no en pendiente_programar, y puede_programar = 0.
-- Acciones por fila según el estado y el rol: programar (HU-36, prog_gestionar), reprogramar / resolver reprogramación (HU-38,
--   prog_aprobar_reprogramacion), solicitar reprogramación (HU-38, prog_gestionar sin ser jefe), cancelar (anulación de la
--   OS/OM ya existente: os_anular y estado emitida, programada o reprogramada) y ver detalle (os_bandeja u os_bandeja_operaciones).
--   p_zona: región de la sede del cliente (texto exacto de las opciones del resultado 8)
-- Reprogramación de pendientes (app móvil, migración 161): una OS/OM con equipos que salieron de su visita por una reprogramación aprobada por Jefatura entra como
--   pendiente_programar (reprogramacion_pendiente = 1; fecha y horario = los propuestos por el técnico; equipos_por_programar = los equipos sin visita). Sin PROGRAMACION_PARCIAL
--   no se puede programar desde acá (puede_programar = 0): la OS ya tiene su programación activa.
-- Resultados: 1 mensaje, 2 filas, 3 total, 4 clientes, 5 áreas, 6 técnicos, 7 sedes, 8 zonas (4 a 8 son opciones de filtro),
--   9 cantidad por sub-estado con los demás filtros aplicados.
DROP PROCEDURE IF EXISTS SP_ObtenerPendientesProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerPendientesProgramacion(
    IN p_id_usuario BIGINT,
    IN p_sub_estado VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo       VARCHAR(5)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_cliente BIGINT,
    IN p_id_area    INT,
    IN p_id_tecnico BIGINT,
    IN p_id_sede    BIGINT,
    IN p_zona       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_pagina     INT,
    IN p_por_pagina INT,
    IN p_exportar   TINYINT
)
proc: BEGIN
    DECLARE v_gestionar  TINYINT DEFAULT 0;
    DECLARE v_aprobar    TINYINT DEFAULT 0;
    DECLARE v_detalle    TINYINT DEFAULT 0;
    DECLARE v_anular     TINYINT DEFAULT 0;
    DECLARE v_zona       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_por_pagina INT;
    DECLARE v_offset     INT;
    DECLARE v_sub        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo       VARCHAR(5)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_busqueda   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_param      DECIMAL(18,6) DEFAULT 0;
    DECLARE v_parcial    TINYINT DEFAULT 0;

    IF FN_PermisoAccion(p_id_usuario, 'prog_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la programación operativa.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_gestionar  = FN_PermisoAccion(p_id_usuario, 'prog_gestionar');
    SET v_aprobar    = FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion');
    -- "Ver detalle" abre el detalle de la OS/OM: requiere poder consultar órdenes (Comercial u Operaciones)
    SET v_detalle    = IF(FN_PermisoAccion(p_id_usuario, 'os_bandeja') = 1
                          OR FN_PermisoAccion(p_id_usuario, 'os_bandeja_operaciones') = 1, 1, 0);
    -- "Cancelar" es la anulación de la OS/OM (api/crm/ordenes-servicio/{id}/anular): mismo permiso y mismos estados
    SET v_anular     = FN_PermisoAccion(p_id_usuario, 'os_anular');
    SET v_por_pagina = IF(IFNULL(p_por_pagina, 0) < 1, 10, LEAST(p_por_pagina, 100));
    SET v_offset     = (GREATEST(IFNULL(p_pagina, 1), 1) - 1) * v_por_pagina;
    IF IFNULL(p_exportar, 0) = 1 THEN
        SET v_por_pagina = 5000, v_offset = 0;
    END IF;
    SET v_sub        = IF(IFNULL(p_sub_estado, '') = '', 'todos', LOWER(TRIM(p_sub_estado)));
    SET v_tipo       = UPPER(TRIM(IFNULL(p_tipo, '')));
    SET v_busqueda   = TRIM(IFNULL(p_busqueda, ''));
    SET v_zona       = TRIM(IFNULL(p_zona, ''));

    -- Programación parcial (14/12/2026), detrás del parámetro PROGRAMACION_PARCIAL (1 = activa)
    CALL SP_LeerParametroProgramacion('PROGRAMACION_PARCIAL', 0, v_param);
    SET v_parcial = IF(v_param = 1, 1, 0);

    CALL SP_ArmarBaseProgramacion(NULL, NULL);

    -- Filas con todos los filtros salvo el sub-estado (sirve para la lista y para los contadores por sub-estado).
    -- Tab Pendientes = sub-estados accionables por Operaciones: pendiente_preasignacion y pendiente_programar (fix 17-dic).
    -- Los demás viven en sus bandejas propias: pendiente_ssoma / observada_programacion (SSOMA), pendiente_conf_cliente (tab
    -- "Por confirmar cliente"), pendiente_reprogramacion (tab Programados). pendiente_conf_cliente solo entra cuando ese tab
    -- la pide (v_sub = 'pendiente_conf_cliente').
    -- pendiente_parcial: ya no se usa; una OS con equipos pendientes y programación esperando confirmación se ve en su tab
    -- "Por confirmar cliente". Si el cliente confirma y aún quedan equipos, la columna equipos_pendientes_programar se ve en
    -- la bandeja de Programados, no acá.
    CREATE TEMPORARY TABLE tmp_prog_conteo AS
    SELECT b.*,
           0 AS pendiente_parcial
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND (v_tipo IN ('', 'TODOS') OR b.tipo = v_tipo)
      AND (IFNULL(p_id_cliente, 0) = 0 OR b.id_cliente = p_id_cliente)
      AND (IFNULL(p_id_area, 0)    = 0 OR b.id_area    = p_id_area)
      AND (IFNULL(p_id_tecnico, 0) = 0
           OR b.id_tecnico = p_id_tecnico
           OR EXISTS (SELECT 1 FROM tmp_prog_asig s WHERE s.id_os = b.id_os AND s.id_usuario = p_id_tecnico))
      AND (IFNULL(p_id_sede, 0)    = 0 OR b.id_sede    = p_id_sede)
      AND (v_zona = '' OR b.zona = v_zona)
      AND (v_busqueda = ''
           OR b.numero           LIKE CONCAT('%', v_busqueda, '%')
           OR b.numero_propuesta LIKE CONCAT('%', v_busqueda, '%')
           OR b.razon_social     LIKE CONCAT('%', v_busqueda, '%')
           OR b.ruc              LIKE CONCAT('%', v_busqueda, '%')
           OR b.tecnico          LIKE CONCAT('%', v_busqueda, '%')
           OR b.tecnicos_apoyo   LIKE CONCAT('%', v_busqueda, '%'));

    CREATE TEMPORARY TABLE tmp_prog_lista AS
    SELECT c.*
    FROM tmp_prog_conteo c
    WHERE v_sub = 'todos' OR c.sub_estado = v_sub OR (v_sub = 'pendiente_parcial' AND c.pendiente_parcial = 1);

    -- 1. Header
    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Filas
    SELECT
        t.id_os, t.tipo, t.numero, t.estado,
        CASE t.estado
            WHEN 'emitida'  THEN 'Emitida'    WHEN 'programada' THEN 'Programada' WHEN 'reprogramada' THEN 'Reprogramada'
            ELSE t.estado
        END                                                                           AS estado_label,
        t.sub_estado,
        CASE t.sub_estado
            WHEN 'pendiente_programar'      THEN 'Pendiente por programar'
            WHEN 'pendiente_conf_cliente'   THEN 'Pendiente confirmación cliente'
            WHEN 'pendiente_reprogramacion' THEN 'Pendiente de reprogramación'
            WHEN 'pendiente_ssoma'          THEN 'Pendiente SSOMA'
            WHEN 'pendiente_preasignacion'  THEN 'Pendiente pre-asignación'
            WHEN 'observada_programacion'   THEN 'Observada por cliente (programación)'
            ELSE t.sub_estado
        END                                                                           AS sub_estado_label,
        -- Flujo 14/12/2026: pre-asignación (paso 1) y devolución de SSOMA
        t.id_preasignacion, t.fecha_tentativa, t.tecnicos_tentativos, t.motivo_devolucion_ssoma,
        -- Programación parcial (14/12/2026): badge "Pendiente parcial" cuando pendiente_parcial = 1
        t.equipos_pendientes_programar, t.n_programaciones, t.pendiente_parcial, v_parcial AS programacion_parcial_habilitada,
        t.id_expediente, t.id_cliente, t.razon_social, t.ruc, t.id_sede, t.sede, t.zona,
        t.id_propuesta, t.numero_propuesta, t.version_propuesta, t.numero_requerimiento, t.id_area, t.area,
        t.id_tecnico, t.tecnico, t.tecnicos_apoyo, t.n_tecnicos,
        t.id_tipo_servicio, t.tipo_servicio, t.ssoma_motivo, t.estado_ssoma_os AS estado_ssoma,
        t.id_programacion, t.codigo_programacion,
        IF(rp.id_solicitud IS NULL, t.fecha_ejecucion, rp.fecha_propuesta)           AS fecha_ejecucion,
        TIME_FORMAT(IF(rp.id_solicitud IS NULL, t.hora_inicio, rp.hora_inicio), '%H:%i') AS hora_inicio,
        TIME_FORMAT(IF(rp.id_solicitud IS NULL, t.hora_fin, rp.hora_fin), '%H:%i')    AS hora_fin,
        IF(rp.id_solicitud IS NULL, t.horas, ROUND(TIME_TO_SEC(TIMEDIFF(rp.hora_fin, rp.hora_inicio)) / 3600, 2)) AS horas,
        t.fecha_programada_desde, t.fecha_programada_hasta,
        t.confirmacion_cliente, t.fecha_confirmacion_cliente,
        t.en_conflicto,
        t.id_reprogramacion_pendiente,
        DATEDIFF(CURDATE(), DATE(t.fecha_emision))                                    AS dias_en_espera,
        t.viatico_monto,
        t.viatico_pendiente_monto                                                     AS viatico_pendiente,
        IFNULL(t.viatico_moneda, 'S/')                                                AS viatico_moneda,
        CASE WHEN t.viatico_monto = 0        THEN 'sin_asignar'
             WHEN t.viatico_pendientes > 0   THEN 'pendiente_deposito'
             ELSE 'depositado'
        END                                                                           AS viatico_estado,
        -- Acciones según sub-estado y rol
        -- Una OS con reprogramación de pendientes aprobada solo se programa desde acá con PROGRAMACION_PARCIAL = 1 (sin eso la OS ya tiene su programación activa)
        (v_gestionar = 1 AND ((t.sub_estado = 'pendiente_programar' AND (t.reprogramacion_pendiente = 0 OR v_parcial = 1)) OR t.pendiente_parcial = 1)) AS puede_programar,
        (v_gestionar = 1 AND t.sub_estado = 'pendiente_preasignacion')                AS puede_preasignar,
        (v_aprobar = 1 AND t.estado IN ('programada', 'reprogramada')
         AND t.id_reprogramacion_pendiente IS NULL)                                   AS puede_reprogramar,
        (v_gestionar = 1 AND v_aprobar = 0 AND t.estado IN ('programada', 'reprogramada')
         AND t.id_reprogramacion_pendiente IS NULL)                                   AS puede_solicitar_reprogramacion,
        (v_aprobar = 1 AND t.id_reprogramacion_pendiente IS NOT NULL)                 AS puede_resolver_reprogramacion,
        (v_anular = 1 AND t.estado IN ('emitida', 'programada', 'reprogramada'))      AS puede_cancelar,
        (v_detalle = 1)                                                               AS puede_ver_detalle,
        -- Reprogramación de pendientes pedida por el técnico en campo y aprobada por Jefatura (app móvil): la fecha y el horario de arriba son los PROPUESTOS por el técnico
        t.reprogramacion_pendiente,
        rp.motivo                                                                     AS reprogramacion_motivo,
        IF(t.reprogramacion_pendiente = 1,
           (SELECT GROUP_CONCAT(COALESCE(NULLIF(ec.codigo_cliente, ''), ec.codigo_tw) ORDER BY oe.id SEPARATOR ', ')
            FROM   os_equipo oe
            JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
            WHERE  oe.id_os = t.id_os AND oe.eliminado_en IS NULL
              AND  NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                               JOIN programacion px ON px.id_programacion = pe.id_programacion AND px.id_os = t.id_os AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL
                               WHERE pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL)),
           NULL)                                                                      AS equipos_por_programar
    FROM tmp_prog_lista t
    LEFT JOIN reprogramacion_os_solicitud rp
           ON rp.id_solicitud = (SELECT MAX(x.id_solicitud) FROM reprogramacion_os_solicitud x
                                 WHERE x.id_os = t.id_os AND x.estado = 'aprobada' AND x.eliminado_en IS NULL)
          AND t.reprogramacion_pendiente = 1
    ORDER BY FIELD(t.sub_estado, 'pendiente_reprogramacion', 'observada_programacion', 'pendiente_preasignacion',
                   'pendiente_ssoma', 'pendiente_programar', 'pendiente_conf_cliente'),
             COALESCE(t.fecha_ejecucion, t.fecha_programada_desde, DATE(t.fecha_emision)),
             t.id_os
    LIMIT v_por_pagina OFFSET v_offset;

    -- 3. Total
    SELECT COUNT(*) AS total FROM tmp_prog_lista;

    -- 4. Clientes con pendientes (filtro). Tab Pendientes = pre-asignar + programar; conf_cliente solo cuando es su tab.
    SELECT DISTINCT b.id_cliente AS id, b.razon_social AS nombre, b.ruc AS codigo
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND b.id_cliente IS NOT NULL AND b.razon_social IS NOT NULL
    ORDER BY nombre;

    -- 5. Áreas del requerimiento de los servicios pendientes (filtro).
    SELECT DISTINCT b.id_area AS id, b.area AS nombre, NULL AS codigo
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND b.id_area IS NOT NULL AND b.area IS NOT NULL
    ORDER BY nombre;

    -- 6. Técnicos (filtro)
    SELECT t.id_usuario AS id, t.nombre AS nombre, t.cargo AS codigo
    FROM tmp_prog_tecnicos t
    ORDER BY nombre;

    -- 7. Sedes / plantas de los clientes con pendientes (filtro; el código es el cliente)
    SELECT DISTINCT b.id_sede AS id, b.sede AS nombre, b.razon_social AS codigo
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND b.id_sede IS NOT NULL AND b.sede IS NOT NULL
    ORDER BY nombre;

    -- 8. Zonas (región de la sede del cliente) de los servicios pendientes (filtro)
    SELECT DISTINCT NULL AS id, b.zona AS nombre, b.zona AS codigo
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND b.zona IS NOT NULL
    ORDER BY nombre;

    -- 9. Cantidad por sub-estado con los demás filtros aplicados (chips del filtro de sub-estado)
    SELECT
        IFNULL(SUM(t.sub_estado = 'pendiente_programar'), 0)      AS pendiente_programar,
        IFNULL(SUM(t.sub_estado = 'pendiente_conf_cliente'), 0)   AS pendiente_conf_cliente,
        IFNULL(SUM(t.sub_estado = 'pendiente_reprogramacion'), 0) AS pendiente_reprogramacion,
        IFNULL(SUM(t.sub_estado = 'pendiente_ssoma'), 0)          AS pendiente_ssoma,
        IFNULL(SUM(t.sub_estado = 'pendiente_preasignacion'), 0)  AS pendiente_preasignacion,
        IFNULL(SUM(t.sub_estado = 'observada_programacion'), 0)   AS observada_programacion,
        -- Pendiente parcial: solo las que no cuentan ya en otro sub-estado de la lista (las programadas y confirmadas)
        IFNULL(SUM(t.pendiente_parcial = 1 AND t.sub_estado = 'programado'), 0) AS pendiente_parcial
    FROM tmp_prog_conteo t;

    CALL SP_LimpiarBaseProgramacion();
END$$

DELIMITER ;

