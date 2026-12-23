-- ============================================================
-- SP_AsignarCorrelativoMovil  (App Mobile HU-34 — "Asignar correlativo" del Jefe de Metrología)
-- El Jefe de Metrología (o supervisor / administrador del área: SP_ResolverJefaturaMovil = metrologia) asigna el correlativo a un ticket solicitado.
--   p_correlativo OBLIGATORIO: lo escribe a mano el Jefe de Metrología (el sistema NO sugiere ni genera ninguno; vacío → regla de negocio).
--     Formato LIBRE (hasta 20 caracteres; la empresa lo genera en otro sistema) y no estar ya emitido (asignado, reservado o usado).
--     Si tiene el formato CC-####-AAAA debe ser del AÑO ACTUAL (Lima), de 0001 a 9999, y si es mayor que el último emitido la secuencia salta a ese número.
--   Orden de bloqueos: ticket → fila del año de la secuencia → correlativo (índices únicos como red de seguridad ante cualquier carrera).
--   Avisa al técnico ("Correlativo asignado · TK… · BAL-… · Metrología asignó el correlativo CC-…") y deja auditoría (auditoria_evento, ticket_metrologia).
--   Responsable (el que sale en los PDF y en la cabecera del informe) OBLIGATORIO, de una de dos formas: p_id_responsable = una persona elegida de la lista (usuario activo del área
--     Metrología, el técnico solicitante o quien asigna; se le avisa) o p_responsable_texto = un nombre escrito a mano (texto libre, 1 a 100 caracteres; no es un usuario ni recibe avisos).
--     Si vienen los dos gana la persona elegida. La app solo le señala como sugerencia al técnico solicitante.
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) id_ticket, numero, estado, correlativo, asignado_en (hora de Lima), asignado_por, tecnico,
--   siguiente_sugerido (el que sigue ahora).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AsignarCorrelativoMovil;

DELIMITER $$

CREATE PROCEDURE SP_AsignarCorrelativoMovil(
    IN p_id_usuario  BIGINT,
    IN p_id_ticket   BIGINT,
    IN p_correlativo VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_responsable BIGINT,
    IN p_responsable_texto VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_area        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sede        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_general TINYINT DEFAULT 0;
    DECLARE v_resp_txt    VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cod_in      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado      VARCHAR(12)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_numero_tk   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_corr_ant    VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_os       BIGINT DEFAULT NULL;
    DECLARE v_id_eq       BIGINT DEFAULT NULL;
    DECLARE v_tecnico     BIGINT DEFAULT NULL;
    DECLARE v_anio        SMALLINT;
    DECLARE v_num         INT DEFAULT NULL;
    DECLARE v_cod         VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ultimo      INT DEFAULT 0;
    DECLARE v_id_corr     BIGINT;
    DECLARE v_cod_eq      VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre_jf   VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre_tec  VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora       DATETIME;
    DECLARE v_sig_num     INT;
    DECLARE v_sig_cod     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_sig_anio    SMALLINT;
    DECLARE v_ok_resp     INT DEFAULT 0;
    DECLARE v_nombre_resp VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ese correlativo acaba de ser emitido: vuelve a abrir la pantalla y toma el siguiente.' AS Mensaje;
    END;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_ticket, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Ticket no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_ResolverJefaturaMovil(p_id_usuario, v_area, v_sede, v_aut_area, v_aut_general);
    IF v_area IS NULL OR v_area <> 'metrologia' THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el área de Metrología puede asignar correlativos.' AS Mensaje; LEAVE proc;
    END IF;
    -- Responsable: una persona elegida de la lista o un texto libre (gana la persona)
    SET v_resp_txt = IF(IFNULL(p_id_responsable, 0) > 0, NULL, NULLIF(TRIM(IFNULL(p_responsable_texto, '')), ''));
    IF IFNULL(p_id_responsable, 0) <= 0 AND v_resp_txt IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Elige o escribe el responsable del correlativo.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_resp_txt) > 100 THEN
        SELECT 1 AS IdTipoMensaje, 'El responsable puede tener hasta 100 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_cod_in = NULLIF(UPPER(TRIM(IFNULL(p_correlativo, ''))), '');
    IF v_cod_in IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Escribe el correlativo.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_cod_in IS NOT NULL THEN
        IF CHAR_LENGTH(v_cod_in) > 20 THEN
            SELECT 1 AS IdTipoMensaje, 'El correlativo puede tener hasta 20 caracteres.' AS Mensaje; LEAVE proc;
        END IF;
        -- Texto libre: cualquier nombre, desde una letra hasta 20 caracteres (la empresa lo genera en otro sistema). No sigue ninguna secuencia ni formato.
    END IF;

    START TRANSACTION;

    SELECT t.estado, t.numero, t.correlativo_asignado, t.id_os, t.id_equipo, t.id_tecnico_solicitante
    INTO   v_estado, v_numero_tk, v_corr_ant, v_id_os, v_id_eq, v_tecnico
    FROM   ticket_metrologia t
    WHERE  t.id_ticket_met = p_id_ticket AND t.eliminado_en IS NULL
    FOR UPDATE;
    IF v_estado IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ticket no encontrado.' AS Mensaje; LEAVE proc;
    ELSEIF v_estado IN ('asignado', 'despachado') THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_numero_tk, ' ya tiene el correlativo ', IFNULL(v_corr_ant, ''), '.') AS Mensaje; LEAVE proc;
    ELSEIF v_estado <> 'solicitado' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_numero_tk, ' fue cancelado.') AS Mensaje; LEAVE proc;
    END IF;

    -- Responsable elegido de la lista: usuario activo del área Metrología, el técnico solicitante o quien asigna (el texto libre no se valida contra usuarios)
    IF v_resp_txt IS NULL THEN
        CALL SP_ArmarTecnicosMetrologiaMovil();
        SELECT COUNT(*) INTO v_ok_resp
        FROM   usuario u
        WHERE  u.id_usuario = p_id_responsable AND u.eliminado_en IS NULL AND u.estado = 'activo'
          AND (u.id_usuario IN (SELECT tt.id_usuario FROM tmp_tm_tec tt) OR u.id_usuario = v_tecnico OR u.id_usuario = p_id_usuario);
        DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
        IF v_ok_resp = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'El responsable debe ser un usuario activo del área de Metrología.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    -- Texto libre: no toca ninguna secuencia; se guarda con año 0 y un número interno consecutivo (solo para los índices únicos). No se repite el mismo texto.
    SET v_cod = v_cod_in, v_anio = 0;
    IF EXISTS (SELECT 1 FROM correlativo_metrologia c WHERE c.codigo = v_cod) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('El correlativo ', v_cod, ' ya está asignado, reservado o usado.') AS Mensaje; LEAVE proc;
    END IF;
    SELECT IFNULL(MAX(c.numero), 0) + 1 INTO v_num FROM correlativo_metrologia c WHERE c.anio = 0;

    SET v_ahora = UTC_TIMESTAMP();
    INSERT INTO correlativo_metrologia (anio, numero, codigo, estado, id_ticket_met, id_tecnico, id_os, id_equipo, creado_por)
    VALUES (v_anio, v_num, v_cod, 'asignado', p_id_ticket, v_tecnico, v_id_os, v_id_eq, p_id_usuario);
    SET v_id_corr = LAST_INSERT_ID();

    UPDATE ticket_metrologia
    SET    estado = 'asignado', correlativo_asignado = v_cod, id_correlativo = v_id_corr, id_metrologo_asignado = p_id_usuario,
           id_responsable = IF(v_resp_txt IS NULL, p_id_responsable, NULL), responsable_texto = v_resp_txt,
           fecha_asignacion = v_ahora, modificado_por = p_id_usuario
    WHERE  id_ticket_met = p_id_ticket;

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre_jf  FROM usuario u WHERE u.id_usuario = p_id_usuario LIMIT 1;
    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre_tec FROM usuario u WHERE u.id_usuario = v_tecnico LIMIT 1;
    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre_resp FROM usuario u WHERE u.id_usuario = p_id_responsable LIMIT 1;
    SET v_nombre_resp = IFNULL(v_resp_txt, v_nombre_resp);
    SELECT COALESCE(ec.codigo_cliente, ec.codigo_tw) INTO v_cod_eq FROM equipo_cliente ec WHERE ec.id_equipo = v_id_eq LIMIT 1;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (v_tecnico, 5, 'Correlativo asignado',
            LEFT(CONCAT(v_numero_tk, ' · ', IFNULL(v_cod_eq, ''), ' · Metrología asignó el correlativo ', v_cod, '.'), 500),
            'ticket_metrologia', p_id_ticket, NOW(), p_id_usuario);
    -- Si el responsable es otra persona, también se le avisa
    IF v_resp_txt IS NULL AND p_id_responsable <> v_tecnico THEN
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        VALUES (p_id_responsable, 5, 'Correlativo asignado',
                LEFT(CONCAT(v_numero_tk, ' · ', IFNULL(v_cod_eq, ''), ' · Metrología te asignó como responsable del correlativo ', v_cod, '.'), 500),
                'ticket_metrologia', p_id_ticket, NOW(), p_id_usuario);
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('ticket_metrologia', p_id_ticket, 'asignar_correlativo', 'solicitado', 'asignado',
            LEFT(CONCAT(v_nombre_jf, ' asignó el correlativo ', v_cod, ' al ticket ', v_numero_tk, ' de ', IFNULL(v_nombre_tec, ''), '.'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('ticket', v_numero_tk, 'correlativo', v_cod, 'id_correlativo', v_id_corr, 'sugerido', FALSE, 'id_tecnico', v_tecnico, 'id_responsable', IF(v_resp_txt IS NULL, p_id_responsable, NULL), 'responsable', v_nombre_resp, 'responsable_libre', v_resp_txt IS NOT NULL));

    COMMIT;

    CALL SP_SiguienteCorrelativoMovil(0, v_sig_num, v_sig_cod, v_sig_anio);
    SELECT 2 AS IdTipoMensaje, CONCAT('Correlativo asignado · ', IFNULL(v_nombre_tec, 'el técnico'), ' ya puede usarlo en su certificado') AS Mensaje;
    SELECT p_id_ticket AS id_ticket, v_numero_tk AS numero, 'asignado' AS estado, v_cod AS correlativo, CONVERT_TZ(v_ahora, '+00:00', '-05:00') AS asignado_en,
           v_nombre_jf AS asignado_por, v_nombre_tec AS tecnico, v_sig_cod AS siguiente_sugerido;
END$$

DELIMITER ;
