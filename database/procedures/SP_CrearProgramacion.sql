-- HU-36 (Sprint 5) Programación de una OS/OM y asignación de recursos. Crea la Programación activa (PRG-AAAA-NNNN) en estado
-- pendiente_confirmacion y la refleja en la OS: técnico, fecha, horas, estado 'programada', confirmación del cliente en 0 y
-- personal (os_personal). Así la bandeja HU-35, el expediente y la agenda de la app móvil la leen de la OS.
-- Acceso: prog_gestionar (módulo operaciones).
--   p_id_tecnico_principal: obligatorio. p_ids_apoyo: JSON [ids] de técnicos de apoyo (opcional, hasta 9).
--   p_ids_equipos: JSON [ids de equipo] confirmados para esta programación; deben ser equipos de la OS. Vacío o NULL = todos
--     los equipos pendientes por programar (los que no están en otra programación activa de la OS).
-- Programación parcial (reunión con el cliente 14/12/2026), solo con el parámetro PROGRAMACION_PARCIAL = 1: una OS programada
--   con equipos pendientes se puede volver a programar con otros equipos (cada equipo en una sola programación activa). La OS
--   conserva la cabecera de su primera programación y su personal suma a los nuevos técnicos. Con el parámetro en 0 (defecto)
--   todo sigue como antes: una sola programación activa por OS.
-- Reglas (cada falla devuelve tipo 1 y no guarda nada):
--   · la OS existe y está EMITIDA, y no tiene otra programación activa (se serializa bloqueando la fila de la OS)
--   · fecha de hoy en adelante, hora fin posterior a la hora de inicio
--   · cada técnico es programable (activo, servicio técnico o metrología, sin jefaturas ni asistentes)
--   · concurrencia: la transacción bloquea primero a los técnicos (en orden) y luego la orden; dos programaciones que
--     comparten técnico se serializan y la segunda ve el horario que tomó la primera
--   · ningún técnico tiene otro servicio activo que se cruce con el horario (como principal o en el personal). Un servicio
--     del MISMO cliente el mismo día no cuenta como cruce: el técnico atiende varias OS del cliente en paralelo (11/12/2026)
--   · SSOMA (SP_EvaluarSsomaProgramacion, la misma regla del buscador): se comparan los requisitos del cliente / zona de la
--     orden con el último documento de cada técnico. Bloquea un requisito vencido, observado o que vence antes del servicio,
--     o un técnico bloqueado por SSOMA en otra orden activa; si SSOMA_EXIGIR_DOCUMENTO = 1 también bloquea la falta del
--     documento. Lo demás (por vencer, sin documento cuando no se exige, sin equivalencia) se devuelve como advertencia.
--     La evaluación se hace antes de abrir la transacción (solo lee y usa tablas temporales).
--   Sin funciones almacenadas: crearlas exige el privilegio SUPER cuando el registro binario está activo.
--   · la OC no es una validación: se puede programar con o sin OC
--   · flujo 14/12/2026 (Operaciones antes de SSOMA): si la OS tiene pre-asignación vigente, todos los técnicos deben ser de
--     los pre-asignados (los que SSOMA habilitó y el cliente aceptó); la fecha exacta sí puede ser otra que la tentativa
--   · #4519 (observación del cliente 18/12/2026): una OS con venta de suministros (clase Equipo, Instrumento o Pesa, en sus
--     conceptos o en los ítems de su propuesta) exige p_coordinacion_st = 1: el asistente confirmó con Servicio Técnico la
--     disponibilidad de los suministros. Queda en programacion.coordinacion_st_confirmada_en / _por (migración 165).
--   · #4520 (observación del cliente 18/12/2026, migración 169): p_equipos_minimos > 0 = programación por CANTIDAD MÍNIMA. No se
--     eligen equipos (p_ids_equipos se ignora): se valida 1 <= mínimo <= equipos disponibles (FN_EquipoPendienteProgramar) y se
--     guarda en programacion.equipos_minimos; programacion_equipo queda vacía y la llena la app cuando el técnico toma un equipo.
--     NULL o 0 = flujo anterior por equipos elegidos.
-- Resultados: 1 mensaje, 2 programación creada (con equipos_minimos), 3 advertencias (texto).
DROP PROCEDURE IF EXISTS SP_CrearProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_CrearProgramacion(
    IN p_id_usuario           BIGINT,
    IN p_id_os                BIGINT,
    IN p_fecha                DATE,
    IN p_hora_inicio          TIME,
    IN p_hora_fin             TIME,
    IN p_id_tecnico_principal BIGINT,
    IN p_ids_apoyo            JSON,
    IN p_ids_equipos          JSON,
    IN p_observaciones        VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_coordinacion_st      TINYINT,
    IN p_equipos_minimos      INT
)
proc: BEGIN
    DECLARE v_numero     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo       VARCHAR(5)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_cliente BIGINT       DEFAULT NULL;
    DECLARE v_id_sede    BIGINT       DEFAULT NULL;
    DECLARE v_cliente    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_codigo     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id         BIGINT       DEFAULT NULL;
    DECLARE v_n          INT          DEFAULT 0;
    DECLARE v_n_eq_os    INT          DEFAULT 0;
    DECLARE v_texto      VARCHAR(400) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_obs        VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ids_bloqueo JSON;
    DECLARE v_i          INT          DEFAULT 0;
    DECLARE v_bloqueado  BIGINT       DEFAULT NULL;
    DECLARE v_id_pre     BIGINT       DEFAULT NULL;
    DECLARE v_param      DECIMAL(18,6) DEFAULT 0;
    DECLARE v_parcial    TINYINT      DEFAULT 0;
    DECLARE v_otras      INT          DEFAULT 0;
    DECLARE v_venta      TINYINT      DEFAULT 0;
    DECLARE v_minimo     INT          DEFAULT NULL;
    DECLARE v_disp       INT          DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;   -- primero: la limpieza de abajo genera notas que reemplazan el diagnóstico
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 3 AS IdTipoMensaje,
               CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    -- ── Permiso y validaciones de forma ──────────────────────────────────
    IF FN_PermisoAccion(p_id_usuario, 'prog_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para programar servicios.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_fecha IS NULL OR p_hora_inicio IS NULL OR p_hora_fin IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Indica la fecha de ejecución, la hora de inicio y la hora fin estimada.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_fecha < CURDATE() THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha de ejecución no puede ser anterior a hoy.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_hora_fin <= p_hora_inicio THEN
        SELECT 1 AS IdTipoMensaje, 'La hora fin estimada debe ser posterior a la hora de inicio.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF IFNULL(p_id_tecnico_principal, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Selecciona al menos un técnico: el técnico principal es obligatorio.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF (p_ids_apoyo IS NOT NULL AND JSON_TYPE(p_ids_apoyo) <> 'ARRAY')
       OR (p_ids_equipos IS NOT NULL AND JSON_TYPE(p_ids_equipos) <> 'ARRAY') THEN
        SELECT 1 AS IdTipoMensaje, 'Los técnicos de apoyo y los equipos deben enviarse como listas de identificadores.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_obs = NULLIF(TRIM(IFNULL(p_observaciones, '')), '');
    SET v_minimo = IF(IFNULL(p_equipos_minimos, 0) > 0, p_equipos_minimos, NULL);
    IF IFNULL(p_equipos_minimos, 0) < 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La cantidad mínima de equipos no puede ser negativa.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Programación parcial (reunión con el cliente 14/12/2026), detrás del parámetro PROGRAMACION_PARCIAL (1 = activa)
    CALL SP_LeerParametroProgramacion('PROGRAMACION_PARCIAL', 0, v_param);
    SET v_parcial = IF(v_param = 1, 1, 0);
    -- #4520: la cantidad mínima es una forma de programación parcial (la app elige los equipos): requiere el parámetro en 1
    IF v_minimo IS NOT NULL AND v_parcial = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La programación por cantidad mínima de equipos requiere la programación parcial activa (PROGRAMACION_PARCIAL).' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Técnicos y equipos recibidos (sin repetidos) ─────────────────────
    DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
    CALL SP_LimpiarSsomaProgramacion();
    CREATE TEMPORARY TABLE tmp_prg_tec (
        id_usuario   BIGINT      NOT NULL,
        rol          VARCHAR(10) NOT NULL,
        estado_ssoma  VARCHAR(12)  NULL,
        motivo        VARCHAR(600) NULL,
        faltantes     VARCHAR(600) NULL,
        sin_verificar INT          NOT NULL DEFAULT 0,
        PRIMARY KEY (id_usuario)
    );
    CREATE TEMPORARY TABLE tmp_prg_eq (
        id_equipo BIGINT NOT NULL,
        PRIMARY KEY (id_equipo)
    );

    INSERT INTO tmp_prg_tec (id_usuario, rol) VALUES (p_id_tecnico_principal, 'principal');
    IF p_ids_apoyo IS NOT NULL THEN
        INSERT IGNORE INTO tmp_prg_tec (id_usuario, rol)
        SELECT jt.id, 'apoyo'
        FROM JSON_TABLE(p_ids_apoyo, '$[*]' COLUMNS (id BIGINT PATH '$')) jt
        WHERE jt.id IS NOT NULL AND jt.id > 0;
    END IF;
    IF p_ids_equipos IS NOT NULL AND v_minimo IS NULL THEN
        INSERT IGNORE INTO tmp_prg_eq (id_equipo)
        SELECT jt.id
        FROM JSON_TABLE(p_ids_equipos, '$[*]' COLUMNS (id BIGINT PATH '$')) jt
        WHERE jt.id IS NOT NULL AND jt.id > 0;
    END IF;

    SELECT COUNT(*) INTO v_n FROM tmp_prg_tec;
    IF v_n > 10 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, 'Una programación admite hasta 10 técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── La orden existe (se vuelve a leer con bloqueo dentro de la transacción) ──
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL) THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, 'La orden de servicio no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Técnicos programables ────────────────────────────────────────────
    SELECT COUNT(*) INTO v_n
    FROM tmp_prg_tec t
    WHERE NOT EXISTS (SELECT 1 FROM usuario u
                      WHERE u.id_usuario = t.id_usuario AND u.eliminado_en IS NULL AND u.estado = 'activo'
                        AND u.area IN ('servicio_tecnico', 'metrologia')
                        AND (u.cargo IS NULL OR (u.cargo NOT LIKE 'jefe\_%' AND u.cargo NOT LIKE 'asistente\_%')));
    IF v_n > 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, 'Uno o más técnicos no están activos o no pertenecen a Servicio Técnico o Metrología.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── SSOMA de los técnicos contra los requisitos del cliente / zona (solo lectura, antes de la transacción) ──
    CREATE TEMPORARY TABLE tmp_ssoma_in (id_usuario BIGINT NOT NULL, PRIMARY KEY (id_usuario));
    INSERT INTO tmp_ssoma_in (id_usuario) SELECT id_usuario FROM tmp_prg_tec;
    CALL SP_EvaluarSsomaProgramacion(p_id_os, p_fecha);

    UPDATE tmp_prg_tec t
    JOIN tmp_ssoma_res r ON r.id_usuario = t.id_usuario
    SET t.estado_ssoma  = r.estado,
        t.motivo        = LEFT(NULLIF(r.motivo_bloqueo, ''), 600),
        t.faltantes     = LEFT(r.faltantes, 600),
        t.sin_verificar = r.n_sin_verificar;

    -- Ids de los técnicos en orden, para bloquearlos al inicio de la transacción sin leer ninguna tabla antes
    SET v_ids_bloqueo = CAST(CONCAT('[', (SELECT GROUP_CONCAT(id_usuario ORDER BY id_usuario) FROM tmp_prg_tec), ']') AS JSON);

    START TRANSACTION;

    -- ── Concurrencia: lo PRIMERO de la transacción es bloquear a los técnicos, uno por uno y en orden de id ──
    -- Así dos programaciones que comparten un técnico se ejecutan una detrás de otra y la lectura de disponibilidad de la
    -- segunda ya ve lo que guardó la primera: en REPEATABLE READ la foto de datos se toma en la primera lectura normal de la
    -- transacción, y aquí esa lectura ocurre recién después de obtener estos bloqueos (la lista de ids se armó antes de la
    -- transacción para no leer ninguna tabla antes de bloquear). El orden fijo evita bloqueos cruzados.
    -- (Antes el bloqueo iba después de otras lecturas y dos órdenes distintas podían quedar con el mismo técnico y horario.)
    SET v_i = 0;
    WHILE v_i < JSON_LENGTH(v_ids_bloqueo) DO
        SELECT id_usuario INTO v_bloqueado
        FROM usuario
        WHERE id_usuario = CAST(JSON_EXTRACT(v_ids_bloqueo, CONCAT('$[', v_i, ']')) AS UNSIGNED)
        FOR UPDATE;
        SET v_i = v_i + 1;
    END WHILE;

    -- ── La OS: se bloquea la fila para que dos asistentes no la programen a la vez ──
    SELECT numero, estado, tipo, id_cliente, id_sede
    INTO   v_numero, v_estado, v_tipo, v_id_cliente, v_id_sede
    FROM   orden_servicio
    WHERE  id_os = p_id_os AND eliminado_en IS NULL
    FOR UPDATE;

    IF v_estado IS NULL THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, 'La orden de servicio no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF v_estado <> 'emitida' AND NOT (v_parcial = 1 AND v_estado IN ('programada', 'reprogramada')) THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, CONCAT('La orden ', v_numero, ' está ', v_estado,
                                          IF(v_parcial = 1, ': solo se programa una orden emitida o con equipos pendientes por programar.',
                                             ': solo se programa una orden emitida.')) AS Mensaje;
        LEAVE proc;
    END IF;

    -- M10 SSOMA (regla madre, PARAMETROS_SSOMA.exigir_aceptacion_programacion): solo con aceptación formal del cliente
    IF FN_SsomaPermiteProgramar(p_id_os) = 0 THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje,
               CONCAT('La orden ', v_numero, ' aún no tiene la aceptación del cliente en SSOMA (estado SSOMA: ',
                      IFNULL((SELECT REPLACE(estado_ssoma, '_', ' ') FROM ssoma_validacion_os WHERE id_os = p_id_os), 'sin registro'),
                      '). No se puede programar.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- #4519: una OS con venta de suministros exige la confirmación de Servicio Técnico
    SELECT IF(v_tipo = 'OS'
              AND (EXISTS (SELECT 1 FROM os_concepto oc JOIN suministros s ON s.id_suministro = oc.id_suministro
                           WHERE oc.id_os = p_id_os AND oc.eliminado_en IS NULL AND s.clase IN ('equipo', 'instrumento', 'pesa'))
                   OR EXISTS (SELECT 1 FROM orden_servicio o
                              JOIN propuesta_item i ON i.id_propuesta = o.id_propuesta AND i.eliminado_en IS NULL
                                                   AND IFNULL(i.es_espaciado, 0) = 0
                              JOIN suministros s ON s.id_suministro = i.id_catalogo_item AND s.clase IN ('equipo', 'instrumento', 'pesa')
                              WHERE o.id_os = p_id_os)), 1, 0)
      INTO v_venta;
    IF v_venta = 1 AND IFNULL(p_coordinacion_st, 0) <> 1 THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje,
               'Esta OS requiere confirmar la disponibilidad de suministros con Servicio Técnico antes de programar.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Flujo 14/12/2026 (paso 2 de M8): con pre-asignación, solo los técnicos tentativos que SSOMA habilitó y el cliente aceptó.
    -- Cambiar técnicos exige que SSOMA devuelva la OS a Operaciones y se pre-asigne de nuevo.
    SELECT MAX(id_preasignacion) INTO v_id_pre
    FROM os_preasignacion WHERE id_os = p_id_os AND estado = 'vigente' AND eliminado_en IS NULL;
    IF v_id_pre IS NOT NULL THEN
        SET v_texto = NULL;
        SELECT GROUP_CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)) ORDER BY u.nombre SEPARATOR ', ') INTO v_texto
        FROM tmp_prg_tec t
        JOIN usuario u ON u.id_usuario = t.id_usuario
        WHERE NOT EXISTS (SELECT 1 FROM os_preasignacion_tecnico pt
                          WHERE pt.id_preasignacion = v_id_pre AND pt.id_usuario = t.id_usuario AND pt.eliminado_en IS NULL);
        IF v_texto IS NOT NULL THEN
            ROLLBACK;
            DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
            DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
            DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
            CALL SP_LimpiarSsomaProgramacion();
            SELECT 1 AS IdTipoMensaje,
                   CONCAT('Solo se programa con los técnicos pre-asignados que SSOMA habilitó. No fueron pre-asignados: ', v_texto,
                          '. Para cambiarlos, SSOMA debe devolver la orden a Operaciones.') AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    SET v_codigo = NULL;
    SELECT codigo INTO v_codigo
    FROM programacion
    WHERE id_os = p_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL
    LIMIT 1;
    SELECT COUNT(*) INTO v_otras FROM programacion WHERE id_os = p_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;
    -- Con programación parcial una OS admite varias programaciones activas (con equipos distintos; se valida abajo).
    -- Una OS sin equipos sigue con una sola.
    IF v_codigo IS NOT NULL
       AND (v_parcial = 0 OR NOT EXISTS (SELECT 1 FROM os_equipo WHERE id_os = p_id_os AND eliminado_en IS NULL)) THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, CONCAT('La orden ', v_numero, ' ya tiene la programación activa ', v_codigo, '.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Equipos: deben ser de la OS ──────────────────────────────────────
    SELECT COUNT(*) INTO v_n_eq_os FROM os_equipo WHERE id_os = p_id_os AND eliminado_en IS NULL;

    SELECT COUNT(*) INTO v_n
    FROM tmp_prg_eq q
    WHERE NOT EXISTS (SELECT 1 FROM os_equipo oe
                      WHERE oe.id_os = p_id_os AND oe.id_equipo = q.id_equipo AND oe.eliminado_en IS NULL);
    IF v_n > 0 THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, 'Uno o más equipos no pertenecen a la orden.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Un equipo solo puede estar en una programación activa de la OS (programación parcial) y no puede estar ya ejecutado
    SET v_texto = NULL;
    SELECT CONCAT('El equipo ', IFNULL(ec.codigo_tw, q.id_equipo), ' ya está atendido o en otra programación activa de la orden.')
    INTO   v_texto
    FROM   tmp_prg_eq q
    LEFT JOIN equipo_cliente ec   ON ec.id_equipo = q.id_equipo
    WHERE  FN_EquipoPendienteProgramar(p_id_os, q.id_equipo) = 0
    LIMIT 1;
    IF v_texto IS NOT NULL THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, v_texto AS Mensaje;
        LEAVE proc;
    END IF;

    -- #4520: por cantidad mínima no se eligen equipos; el mínimo no puede superar los equipos disponibles
    IF v_minimo IS NOT NULL THEN
        SELECT COUNT(*) INTO v_disp FROM os_equipo oe
        WHERE oe.id_os = p_id_os AND oe.eliminado_en IS NULL AND FN_EquipoPendienteProgramar(p_id_os, oe.id_equipo) = 1;
        IF v_n_eq_os = 0 OR v_disp = 0 THEN
            ROLLBACK;
            DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
            DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
            DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
            CALL SP_LimpiarSsomaProgramacion();
            SELECT 1 AS IdTipoMensaje,
                   IF(v_n_eq_os = 0, 'La orden no tiene equipos: prográmala sin cantidad mínima.',
                      'Todos los equipos de la orden ya están atendidos o tomados en otra visita.') AS Mensaje;
            LEAVE proc;
        END IF;
        IF v_minimo > v_disp THEN
            ROLLBACK;
            DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
            DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
            DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
            CALL SP_LimpiarSsomaProgramacion();
            SELECT 1 AS IdTipoMensaje, CONCAT('La cantidad mínima no puede ser mayor que los equipos disponibles (', v_disp, ').') AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    -- Sin equipos elegidos (y sin mínimo) = todos los pendientes por programar (FN_EquipoPendienteProgramar)
    SELECT COUNT(*) INTO v_n FROM tmp_prg_eq;
    IF v_n = 0 AND v_minimo IS NULL THEN
        INSERT IGNORE INTO tmp_prg_eq (id_equipo)
        SELECT oe.id_equipo FROM os_equipo oe
        WHERE oe.id_os = p_id_os AND oe.eliminado_en IS NULL AND FN_EquipoPendienteProgramar(p_id_os, oe.id_equipo) = 1;
        SELECT COUNT(*) INTO v_n FROM tmp_prg_eq;
    END IF;
    IF v_n_eq_os > 0 AND v_n = 0 AND v_minimo IS NULL THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, 'Todos los equipos de la orden ya están programados.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Disponibilidad: ningún técnico con otro servicio que se cruce ────
    SET v_texto = NULL;
    SELECT CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)), ' ya tiene el servicio ', os2.numero, ' de ',
                  TIME_FORMAT(os2.hora_inicio, '%H:%i'), ' a ', TIME_FORMAT(os2.hora_fin_estimada, '%H:%i'), ' ese día.')
    INTO   v_texto
    FROM   tmp_prg_tec t
    JOIN   usuario u        ON u.id_usuario = t.id_usuario
    JOIN   orden_servicio os2 ON os2.eliminado_en IS NULL
                             AND os2.id_os <> p_id_os
                             AND os2.fecha_ejecucion = p_fecha
                             AND os2.estado IN ('programada', 'reprogramada', 'en_ruta', 'en_ejecucion', 'pausada', 'bloqueada')
                             AND os2.hora_inicio IS NOT NULL AND os2.hora_fin_estimada IS NOT NULL
                             AND os2.hora_inicio < p_hora_fin AND os2.hora_fin_estimada > p_hora_inicio
                             AND NOT (os2.id_cliente <=> v_id_cliente)
                             AND (os2.id_tecnico_principal = t.id_usuario
                                  OR EXISTS (SELECT 1 FROM os_personal pp
                                             WHERE pp.id_os = os2.id_os AND pp.id_usuario = t.id_usuario AND pp.eliminado_en IS NULL))
    ORDER BY os2.hora_inicio
    LIMIT 1;
    IF v_texto IS NOT NULL THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje, CONCAT('Solapamiento de horario: ', v_texto,
                                          ' Elige otro técnico o ajusta el horario.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── SSOMA: resultado de SP_EvaluarSsomaProgramacion ─────────────────
    SET v_texto = NULL;
    SELECT CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)),
                  IF(t.estado_ssoma = 'bloqueado',
                     CONCAT(' no tiene la habilitación SSOMA conforme', IFNULL(CONCAT(': ', t.motivo), ''), '.'),
                     CONCAT(' no tiene el documento SSOMA que exige el cliente: ', IFNULL(t.faltantes, 'requisitos del cliente'), '.')))
    INTO   v_texto
    FROM   tmp_prg_tec t
    JOIN   usuario u ON u.id_usuario = t.id_usuario
    WHERE  t.estado_ssoma IN ('bloqueado', 'pendiente')
    ORDER BY (t.rol = 'principal') DESC, u.nombre
    LIMIT 1;
    IF v_texto IS NOT NULL THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 1 AS IdTipoMensaje,
               CONCAT('Validación SSOMA: ', v_texto, ' Elige otro técnico o deriva el caso al área SSOMA.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Crear la programación ────────────────────────────────────────────
    SELECT CONCAT('PRG-', YEAR(CURDATE()), '-', LPAD(IFNULL(MAX(CAST(SUBSTRING(codigo, 10) AS UNSIGNED)), 0) + 1, 4, '0'))
    INTO   v_codigo
    FROM   programacion
    WHERE  codigo LIKE CONCAT('PRG-', YEAR(CURDATE()), '-%')
    FOR UPDATE;

    INSERT INTO programacion (codigo, id_os, estado, fecha_ejecucion, hora_inicio, hora_fin_estimada,
                              id_tecnico_principal, observaciones, creado_por,
                              coordinacion_st_confirmada_en, coordinacion_st_confirmada_por, equipos_minimos)
    VALUES (v_codigo, p_id_os, 'pendiente_confirmacion', p_fecha, p_hora_inicio, p_hora_fin,
            p_id_tecnico_principal, v_obs, p_id_usuario,
            IF(v_venta = 1, NOW(), NULL), IF(v_venta = 1, p_id_usuario, NULL), v_minimo);
    SET v_id = LAST_INSERT_ID();

    INSERT INTO programacion_tecnico (id_programacion, id_usuario, rol, estado_ssoma, creado_por)
    SELECT v_id, t.id_usuario, t.rol, IF(t.estado_ssoma IN ('por_vencer', 'incompleto'), t.estado_ssoma, 'conforme'), p_id_usuario
    FROM tmp_prg_tec t;

    INSERT INTO programacion_equipo (id_programacion, id_equipo, creado_por)
    SELECT v_id, q.id_equipo, p_id_usuario FROM tmp_prg_eq q;

    -- ── Reflejo en la OS (la leen la bandeja HU-35, el expediente y la app móvil) ──
    IF v_otras = 0 THEN
        UPDATE orden_servicio
        SET    estado                     = 'programada',
               id_tecnico_principal       = p_id_tecnico_principal,
               fecha_ejecucion            = p_fecha,
               hora_inicio                = p_hora_inicio,
               hora_fin_estimada          = p_hora_fin,
               confirmacion_cliente       = 0,
               id_canal_confirmacion      = NULL,
               id_contacto_confirma       = NULL,
               fecha_confirmacion_cliente = NULL,
               modificado_por             = p_id_usuario
        WHERE  id_os = p_id_os;

        -- Personal de la OS: se reemplaza por el de esta programación. Sin evidencia negativa de SSOMA queda habilitado.
        UPDATE os_personal
        SET    eliminado_en = NOW(), eliminado_por = p_id_usuario
        WHERE  id_os = p_id_os AND eliminado_en IS NULL;

        INSERT INTO os_personal (id_os, id_usuario, rol_en_servicio, estado_ssoma, creado_por)
        SELECT p_id_os, t.id_usuario, IF(t.rol = 'principal', 'Técnico principal', 'Técnico de apoyo'), 'habilitado', p_id_usuario
        FROM tmp_prg_tec t;
    ELSE
        -- Programación parcial: la OS ya está programada y conserva su cabecera (la de su programación más próxima);
        -- el personal de la OS suma a los técnicos de esta programación que aún no estaban.
        INSERT INTO os_personal (id_os, id_usuario, rol_en_servicio, estado_ssoma, creado_por)
        SELECT p_id_os, t.id_usuario, 'Técnico de apoyo', 'habilitado', p_id_usuario
        FROM tmp_prg_tec t
        WHERE NOT EXISTS (SELECT 1 FROM os_personal pp WHERE pp.id_os = p_id_os AND pp.id_usuario = t.id_usuario AND pp.eliminado_en IS NULL);
    END IF;

    -- ── Auditoría y aviso a los técnicos ─────────────────────────────────
    SELECT razon_social INTO v_cliente FROM cliente WHERE id_cliente = v_id_cliente;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion,
                                  id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_os, 'programar_os', v_estado, IF(v_otras = 0, 'programada', v_estado),
            CONCAT(v_tipo, ' ', v_numero, ' programada (', v_codigo, ') el ', DATE_FORMAT(p_fecha, '%d/%m/%Y'), ' de ',
                   TIME_FORMAT(p_hora_inicio, '%H:%i'), ' a ', TIME_FORMAT(p_hora_fin, '%H:%i'), '. Pendiente de confirmación del cliente.'),
            p_id_usuario, NOW(),
            JSON_OBJECT('programacion', v_codigo, 'idProgramacion', v_id, 'idTecnicoPrincipal', p_id_tecnico_principal,
                        'tecnicos', (SELECT COUNT(*) FROM tmp_prg_tec), 'equipos', (SELECT COUNT(*) FROM tmp_prg_eq),
                        'equiposMinimos', v_minimo));

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT t.id_usuario, 5, CONCAT('Nueva programación: ', v_numero),
           CONCAT('Te asignaron la ', v_tipo, ' ', v_numero, IF(v_cliente IS NULL, '', CONCAT(' de ', v_cliente)),
                  ' el ', DATE_FORMAT(p_fecha, '%d/%m/%Y'), ' de ', TIME_FORMAT(p_hora_inicio, '%H:%i'), ' a ',
                  TIME_FORMAT(p_hora_fin, '%H:%i'), '. Queda pendiente de confirmación del cliente.'),
           'orden_servicio', p_id_os, NOW(), p_id_usuario
    FROM tmp_prg_tec t
    WHERE t.id_usuario <> p_id_usuario;

    COMMIT;

    -- 1. Header
    SELECT 2 AS IdTipoMensaje,
           CONCAT('Programación ', v_codigo, ' creada. Queda pendiente de confirmación del cliente.') AS Mensaje;

    -- 2. Programación creada
    SELECT v_id                                  AS id_programacion,
           v_codigo                              AS codigo,
           p_id_os                               AS id_os,
           v_numero                              AS numero_os,
           'pendiente_confirmacion'              AS estado,
           p_fecha                               AS fecha_ejecucion,
           TIME_FORMAT(p_hora_inicio, '%H:%i')   AS hora_inicio,
           TIME_FORMAT(p_hora_fin, '%H:%i')      AS hora_fin,
           v_minimo                              AS equipos_minimos;

    -- 3. Advertencias (no bloquean). Se arman con varias sentencias: MySQL no reabre una temporal en la misma consulta.
    DROP TEMPORARY TABLE IF EXISTS tmp_prg_adv;
    CREATE TEMPORARY TABLE tmp_prg_adv (orden INT NOT NULL, advertencia VARCHAR(800) NOT NULL);

    INSERT INTO tmp_prg_adv (orden, advertencia)
    SELECT 1, CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)),
                     ': la habilitación SSOMA vence en los próximos días; coordina su renovación con SSOMA.')
    FROM tmp_prg_tec t
    JOIN usuario u ON u.id_usuario = t.id_usuario
    WHERE t.estado_ssoma = 'por_vencer';

    INSERT INTO tmp_prg_adv (orden, advertencia)
    SELECT 2, CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)), ': no tiene cargado el documento de ', t.faltantes,
                     ' (lo pide el cliente). Coordínalo con SSOMA antes del servicio.')
    FROM tmp_prg_tec t
    JOIN usuario u ON u.id_usuario = t.id_usuario
    WHERE t.faltantes IS NOT NULL AND t.faltantes <> '';

    INSERT INTO tmp_prg_adv (orden, advertencia)
    SELECT 3, CONCAT(MAX(t.sin_verificar),
                     ' requisito(s) SSOMA del cliente no tienen un documento equivalente configurado: revísalos con SSOMA.')
    FROM tmp_prg_tec t
    HAVING MAX(t.sin_verificar) > 0;

    SELECT advertencia FROM tmp_prg_adv ORDER BY orden, advertencia;
    DROP TEMPORARY TABLE IF EXISTS tmp_prg_adv;

    DROP TEMPORARY TABLE IF EXISTS tmp_prg_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_prg_eq;
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
    CALL SP_LimpiarSsomaProgramacion();
END$$

DELIMITER ;
