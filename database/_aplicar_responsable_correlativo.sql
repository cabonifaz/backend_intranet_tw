SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- Responsable del correlativo (elegido de la lista o escrito a mano) y correlativo de texto libre: columnas nuevas (migraciones 160 y 162), SP_EditarCorrelativoMovil (nuevo) y los SP que muestran al responsable. Idempotente. Ejecutar COMPLETO con Alt+X en DBeaver, en una sola ventana, ANTES de desplegar el backend. SP_AsignarCorrelativoMovil y SP_EditarCorrelativoMovil ganan el parámetro p_responsable_texto (se recrean con DROP).

-- ============================================================
-- 160 · Responsable del correlativo
--   ticket_metrologia.id_responsable: el metrólogo que figura como responsable en los PDF del documento (informe técnico, hoja de cabecera, certificado).
--   Al asignar el correlativo queda el técnico solicitante; Jefatura de Metrología puede cambiarlo (SP_EditarCorrelativoMovil) mientras el correlativo no se use.
--   NULL = el técnico solicitante (tickets anteriores). IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'id_responsable'),
    'ALTER TABLE ticket_metrologia ADD COLUMN id_responsable BIGINT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 160 · columna creada (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'id_responsable';

-- ============================================================
-- 162 · Responsable del correlativo escrito a mano
--   ticket_metrologia.responsable_texto: nombre libre (hasta 100 caracteres) cuando Jefatura de Metrología escribe un responsable que no es un usuario de la lista.
--   Si tiene valor, id_responsable queda NULL y ese texto es el que sale en los PDF y en la cabecera del informe. NULL = el responsable es la persona de id_responsable
--   (o el técnico solicitante en los tickets anteriores). IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'responsable_texto'),
    'ALTER TABLE ticket_metrologia ADD COLUMN responsable_texto VARCHAR(100) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SELECT 'Migración 162 · columna creada (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'responsable_texto';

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

-- ============================================================
-- SP_EditarCorrelativoMovil  (App Mobile HU-34 — corregir el correlativo y el responsable antes de emitir el documento)
-- El Jefe de Metrología (SP_ResolverJefaturaMovil = metrologia) corrige el correlativo y/o el metrólogo responsable de un ticket ya ASIGNADO.
--   Solo mientras el correlativo no se haya usado: ticket en estado «asignado» (no «despachado»), sin informe del equipo con ese N° de certificado y sin certificado subido.
--   p_correlativo NULL / vacío = no se cambia el número. Si viene: formato LIBRE (hasta 20 caracteres; la empresa lo genera en otro sistema), no emitido antes (asignado, reservado o usado).
--     Texto libre (desde una letra hasta 20 caracteres): no se valida año ni número y no toca ninguna secuencia; solo no se repite el mismo texto.
--   p_id_responsable NULL = no se cambia. Si viene: usuario activo del área Metrología (técnico, sin jefaturas ni asistentes), el técnico solicitante o quien edita.
--   Avisa al técnico solicitante y deja auditoría. El responsable es el que sale en los PDF del cliente y en la cabecera del informe.
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) id_ticket, numero, estado, correlativo, id_responsable, responsable, tecnico.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EditarCorrelativoMovil;

DELIMITER $$

CREATE PROCEDURE SP_EditarCorrelativoMovil(
    IN p_id_usuario      BIGINT,
    IN p_id_ticket       BIGINT,
    IN p_correlativo     VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_responsable  BIGINT,
    IN p_responsable_texto VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_area        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sede        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_general TINYINT DEFAULT 0;
    DECLARE v_cod_in      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado      VARCHAR(12)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_numero_tk   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_corr_ant    VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_corr     BIGINT DEFAULT NULL;
    DECLARE v_id_os       BIGINT DEFAULT NULL;
    DECLARE v_id_eq       BIGINT DEFAULT NULL;
    DECLARE v_tecnico     BIGINT DEFAULT NULL;
    DECLARE v_resp_ant    BIGINT DEFAULT NULL;
    DECLARE v_txt_ant     VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_txt_in      VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_txt         VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_resp        BIGINT DEFAULT NULL;
    DECLARE v_anio        SMALLINT;
    DECLARE v_num         INT DEFAULT NULL;
    DECLARE v_cod         VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ultimo      INT DEFAULT 0;
    DECLARE v_cambia_cod  TINYINT DEFAULT 0;
    DECLARE v_cambia_resp TINYINT DEFAULT 0;
    DECLARE v_ok_resp     INT DEFAULT 0;
    DECLARE v_usado       INT DEFAULT 0;
    DECLARE v_cod_eq      VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre_jf   VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre_tec  VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre_ant  VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre_resp VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cambios     VARCHAR(400) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT '';

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
        SELECT 1 AS IdTipoMensaje, 'Ese correlativo acaba de ser emitido: elige otro.' AS Mensaje;
    END;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_ticket, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Ticket no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_ResolverJefaturaMovil(p_id_usuario, v_area, v_sede, v_aut_area, v_aut_general);
    IF v_area IS NULL OR v_area <> 'metrologia' THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el área de Metrología puede corregir correlativos.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_txt_in = IF(IFNULL(p_id_responsable, 0) > 0, NULL, NULLIF(TRIM(IFNULL(p_responsable_texto, '')), ''));
    IF CHAR_LENGTH(v_txt_in) > 100 THEN
        SELECT 1 AS IdTipoMensaje, 'El responsable puede tener hasta 100 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_cod_in = NULLIF(UPPER(TRIM(IFNULL(p_correlativo, ''))), '');
    IF v_cod_in IS NOT NULL THEN
        IF CHAR_LENGTH(v_cod_in) > 20 THEN
            SELECT 1 AS IdTipoMensaje, 'El correlativo puede tener hasta 20 caracteres.' AS Mensaje; LEAVE proc;
        END IF;
        -- Texto libre: cualquier nombre, desde una letra hasta 20 caracteres (la empresa lo genera en otro sistema). No sigue ninguna secuencia ni formato.
    END IF;

    START TRANSACTION;

    SELECT t.estado, t.numero, t.correlativo_asignado, t.id_correlativo, t.id_os, t.id_equipo, t.id_tecnico_solicitante, COALESCE(t.id_responsable, t.id_tecnico_solicitante), NULLIF(TRIM(t.responsable_texto), '')
    INTO   v_estado, v_numero_tk, v_corr_ant, v_id_corr, v_id_os, v_id_eq, v_tecnico, v_resp_ant, v_txt_ant
    FROM   ticket_metrologia t
    WHERE  t.id_ticket_met = p_id_ticket AND t.eliminado_en IS NULL
    FOR UPDATE;
    IF v_estado IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ticket no encontrado.' AS Mensaje; LEAVE proc;
    ELSEIF v_estado <> 'asignado' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje,
               IF(v_estado = 'despachado', CONCAT(v_numero_tk, ' ya se usó en el certificado del equipo: no se puede corregir.'),
                  CONCAT(v_numero_tk, ' aún no tiene correlativo asignado: asígnalo primero.')) AS Mensaje;
        LEAVE proc;
    END IF;

    -- «Antes de emitir el documento»: ni el informe del equipo ni un certificado subido deben llevar ya ese número
    SELECT (SELECT COUNT(*) FROM informe_tecnico it WHERE it.id_os = v_id_os AND it.id_equipo = v_id_eq AND it.eliminado_en IS NULL AND it.numero_certificado = v_corr_ant)
         + (SELECT COUNT(*) FROM certificado_om_equipo c WHERE c.id_os = v_id_os AND c.id_equipo = v_id_eq AND c.eliminado_en IS NULL AND c.numero_certificado = v_corr_ant)
    INTO   v_usado;
    IF v_usado > 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('El correlativo ', v_corr_ant, ' ya está en el informe o certificado del equipo: no se puede corregir.') AS Mensaje; LEAVE proc;
    END IF;

    -- Responsable
    -- Con un responsable escrito a mano el id no cuenta (no es un usuario)
    IF v_txt_ant IS NOT NULL THEN SET v_resp_ant = NULL; END IF;
    SET v_resp = IF(IFNULL(p_id_responsable, 0) > 0, p_id_responsable, v_resp_ant);
    SET v_txt  = IF(IFNULL(p_id_responsable, 0) > 0, NULL, v_txt_ant);
    IF v_txt_in IS NOT NULL AND v_txt_in <> IFNULL(v_txt_ant, '') THEN
        -- Responsable escrito a mano (no es un usuario: no se valida ni recibe avisos)
        SET v_resp = NULL, v_txt = v_txt_in, v_cambia_resp = 1;
    ELSEIF IFNULL(p_id_responsable, 0) > 0 AND (p_id_responsable <> IFNULL(v_resp_ant, 0) OR v_txt_ant IS NOT NULL) THEN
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
        SET v_cambia_resp = 1;
    END IF;

    -- Número
    IF v_cod_in IS NOT NULL AND v_cod_in <> IFNULL(v_corr_ant, '') THEN
        SET v_cod = v_cod_in;
        -- Texto libre: no toca ninguna secuencia; año 0 y un número interno consecutivo (solo para los índices únicos). No se repite el mismo texto.
        SET v_anio = 0;
        IF EXISTS (SELECT 1 FROM correlativo_metrologia c WHERE c.codigo = v_cod AND c.id_correlativo <> IFNULL(v_id_corr, 0)) THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT('El correlativo ', v_cod, ' ya está asignado, reservado o usado.') AS Mensaje; LEAVE proc;
        END IF;
        SELECT IFNULL(MAX(c.numero), 0) + 1 INTO v_num FROM correlativo_metrologia c WHERE c.anio = 0;
        UPDATE correlativo_metrologia SET anio = v_anio, numero = v_num, codigo = v_cod, modificado_por = p_id_usuario WHERE id_correlativo = v_id_corr;
        SET v_cambia_cod = 1;
    ELSE
        SET v_cod = v_corr_ant;
    END IF;

    IF v_cambia_cod = 0 AND v_cambia_resp = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'No hay cambios que guardar.' AS Mensaje; LEAVE proc;
    END IF;

    UPDATE ticket_metrologia
    SET    correlativo_asignado = v_cod, id_responsable = v_resp, responsable_texto = v_txt, modificado_por = p_id_usuario
    WHERE  id_ticket_met = p_id_ticket;

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre_jf   FROM usuario u WHERE u.id_usuario = p_id_usuario LIMIT 1;
    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre_tec  FROM usuario u WHERE u.id_usuario = v_tecnico LIMIT 1;
    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre_ant  FROM usuario u WHERE u.id_usuario = v_resp_ant LIMIT 1;
    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre_resp FROM usuario u WHERE u.id_usuario = v_resp LIMIT 1;
    SET v_nombre_ant  = IFNULL(v_txt_ant, v_nombre_ant);
    SET v_nombre_resp = IFNULL(v_txt, v_nombre_resp);
    SELECT COALESCE(ec.codigo_cliente, ec.codigo_tw) INTO v_cod_eq FROM equipo_cliente ec WHERE ec.id_equipo = v_id_eq LIMIT 1;

    IF v_cambia_cod = 1 THEN SET v_cambios = CONCAT('correlativo ', IFNULL(v_corr_ant, ''), ' → ', v_cod); END IF;
    IF v_cambia_resp = 1 THEN
        SET v_cambios = CONCAT(v_cambios, IF(v_cambios = '', '', ' · '), 'responsable ', IFNULL(v_nombre_ant, '—'), ' → ', IFNULL(v_nombre_resp, '—'));
    END IF;

    -- Avisa al técnico del ticket (y al nuevo responsable si es otra persona)
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT d.id_usuario, 5, 'Correlativo corregido', LEFT(CONCAT(v_numero_tk, ' · ', IFNULL(v_cod_eq, ''), ' · Metrología corrigió: ', v_cambios, '.'), 500),
           'ticket_metrologia', p_id_ticket, NOW(), p_id_usuario
    FROM  (SELECT v_tecnico AS id_usuario UNION SELECT v_resp) d
    WHERE  d.id_usuario IS NOT NULL AND d.id_usuario <> p_id_usuario;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('ticket_metrologia', p_id_ticket, 'editar_correlativo', 'asignado', 'asignado',
            LEFT(CONCAT(v_nombre_jf, ' corrigió el ticket ', v_numero_tk, ': ', v_cambios, '.'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('ticket', v_numero_tk, 'correlativo_anterior', v_corr_ant, 'correlativo', v_cod, 'id_responsable_anterior', v_resp_ant, 'id_responsable', v_resp));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Correlativo actualizado · ', v_cambios) AS Mensaje;
    SELECT p_id_ticket AS id_ticket, v_numero_tk AS numero, 'asignado' AS estado, v_cod AS correlativo, v_resp AS id_responsable, v_nombre_resp AS responsable, v_nombre_tec AS tecnico;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerCorrelativosJefaturaMovil  (App Mobile HU-34 — "Correlativos · Solicitudes de los técnicos" del Jefe de Metrología · solo lectura)
-- Solo para el área de Metrología (la misma regla del menú de Jefatura: SP_ResolverJefaturaMovil); los demás reciben un mensaje.
-- Resultados: 1 mensaje · 2 KPIs (1 fila) · 3 tickets (con id_responsable / responsable: el que sale en los PDF) · 4 reserva por técnico · 5 metrólogos que pueden ser responsables.
--   KPIs: pendientes = tickets solicitados · asignados_hoy = tickets asignados (o ya usados) HOY (hora de Lima) · reservados = correlativos de la reserva diaria
--         aún libres · siguiente_sugerido = el siguiente CC-####-AAAA de la secuencia única (SP_SiguienteCorrelativoMovil, sin consumirlo) · reserva_diaria = cuántos
--         recibe cada técnico (parámetro CORRELATIVO_RESERVA_DIARIA).
--   Tickets: primero los pendientes (los más recientes arriba) y luego los asignados hoy. Equipo = código del cliente (o COD TW) y capacidad; tipo de certificado;
--         patrón = patron_ensayo del informe técnico (HU-10 aún no lo llena: queda vacío); resultado = Conforme / No conforme de los ensayos (HU-10);
--         minutos = antigüedad de la solicitud; correlativo / asignado_en / asignado_por cuando ya se asignó (hora de Lima); anticipado = 1 si el técnico lo pidió en ruta.
--   Reserva: por cada técnico de Metrología (SP_ArmarTecnicosMetrologiaMovil) con correlativos reservados o usados por confirmar: libres, codigos_libres
--         ("CC-1721-2026 · CC-1722-2026"), usados y usados_texto ("CC-1718-2026 usado · por confirmar").
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCorrelativosJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCorrelativosJefaturaMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_area        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sede        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_general TINYINT DEFAULT 0;
    DECLARE v_hoy         DATE;
    DECLARE v_num         INT;
    DECLARE v_cod         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_anio        SMALLINT;
    DECLARE v_reserva     INT DEFAULT 2;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ResolverJefaturaMovil(p_id_usuario, v_area, v_sede, v_aut_area, v_aut_general);
    IF v_area IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_area <> 'metrologia' THEN
        SELECT 1 AS IdTipoMensaje, 'Correlativos se habilita solo para el área de Metrología.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    CALL SP_SiguienteCorrelativoMovil(0, v_num, v_cod, v_anio);
    SELECT IFNULL(MAX(m.Num2), 2) INTO v_reserva
    FROM   tabla_maestra m WHERE m.Descripcion = 'PARAMETRO_PROGRAMACION' AND m.String2 = 'CORRELATIVO_RESERVA_DIARIA' AND m.eliminado_en IS NULL;
    IF v_reserva < 0 OR v_reserva > 10 THEN SET v_reserva = 2; END IF;
    CALL SP_ArmarTecnicosMetrologiaMovil();
    -- Capacidad de los equipos de los tickets que se listan, siempre en kg
    CALL SP_PrepararPesosEquipos();
    INSERT IGNORE INTO tmp_pesos_equipo (id_equipo)
    SELECT t.id_equipo FROM ticket_metrologia t
    WHERE  t.eliminado_en IS NULL AND t.id_equipo IS NOT NULL
      AND  (t.estado = 'solicitado'
            OR (t.estado IN ('asignado', 'despachado') AND DATE(CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00')) = v_hoy));
    CALL SP_CalcularPesosEquipos();

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 KPIs
    SELECT (SELECT COUNT(*) FROM ticket_metrologia t WHERE t.eliminado_en IS NULL AND t.estado = 'solicitado')                                   AS pendientes,
           (SELECT COUNT(*) FROM ticket_metrologia t
            WHERE  t.eliminado_en IS NULL AND t.estado IN ('asignado', 'despachado')
              AND  DATE(CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00')) = v_hoy)                                                             AS asignados_hoy,
           (SELECT COUNT(*) FROM correlativo_metrologia c WHERE c.eliminado_en IS NULL AND c.estado = 'reservado')                             AS reservados,
           v_cod                                                                                                                                 AS siguiente_sugerido,
           v_reserva                                                                                                                             AS reserva_diaria;

    -- 3 Tickets: pendientes y asignados hoy
    SELECT t.id_ticket_met AS id_ticket, t.numero AS numero, t.estado AS estado,
           TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))) AS tecnico,
           os.numero AS numero_os,
           COALESCE(NULLIF(TRIM(su.descripcion), ''), ec.clasificacion) AS equipo,
           COALESCE(ec.codigo_cliente, ec.codigo_tw) AS codigo_equipo, pe.capacidad AS capacidad,
           COALESCE(NULLIF(t.tipo_certificado_otro, ''), tc.String1) AS tipo_certificado, t.notas AS observacion,
           (SELECT NULLIF(TRIM(it.patron_ensayo), '') FROM informe_tecnico it
            WHERE it.id_os = t.id_os AND it.id_equipo = t.id_equipo AND it.eliminado_en IS NULL ORDER BY it.id_informe DESC LIMIT 1) AS patron,
           (SELECT IF(it.ensayos_finalizado_en IS NULL, NULL, IF(it.resultado_global = 'fuera' OR it.error_critico_motivo IS NOT NULL, 'No conforme', 'Conforme'))
            FROM informe_tecnico it
            WHERE it.id_os = t.id_os AND it.id_equipo = t.id_equipo AND it.eliminado_en IS NULL ORDER BY it.id_informe DESC LIMIT 1) AS resultado,
           CONVERT_TZ(t.fecha_solicitud, '+00:00', '-05:00') AS solicitado_en,
           GREATEST(0, TIMESTAMPDIFF(MINUTE, t.fecha_solicitud, UTC_TIMESTAMP())) AS minutos,
           t.correlativo_asignado AS correlativo,
           CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00') AS asignado_en,
           TRIM(CONCAT(IFNULL(uj.nombre, ''), ' ', IFNULL(uj.apellido, ''))) AS asignado_por,
           IFNULL(t.anticipado, 0) AS anticipado,
           IF(NULLIF(TRIM(t.responsable_texto), '') IS NULL, COALESCE(t.id_responsable, t.id_tecnico_solicitante), NULL) AS id_responsable,
           COALESCE(NULLIF(TRIM(t.responsable_texto), ''), TRIM(CONCAT(IFNULL(ur.nombre, ''), ' ', IFNULL(ur.apellido, '')))) AS responsable,
           IF(NULLIF(TRIM(t.responsable_texto), '') IS NULL, 0, 1) AS responsable_libre
    FROM   ticket_metrologia t
    JOIN   orden_servicio os ON os.id_os = t.id_os
    LEFT JOIN equipo_cliente ec ON ec.id_equipo = t.id_equipo
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro
    LEFT JOIN tmp_pesos_equipo pe ON pe.id_equipo = t.id_equipo
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    LEFT JOIN usuario ut ON ut.id_usuario = t.id_tecnico_solicitante
    LEFT JOIN usuario uj ON uj.id_usuario = t.id_metrologo_asignado
    LEFT JOIN usuario ur ON ur.id_usuario = COALESCE(t.id_responsable, t.id_tecnico_solicitante)
    WHERE  t.eliminado_en IS NULL
      AND  (t.estado = 'solicitado'
            OR (t.estado IN ('asignado', 'despachado') AND DATE(CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00')) = v_hoy))
    ORDER BY IF(t.estado = 'solicitado', 0, 1), t.fecha_solicitud DESC, t.id_ticket_met DESC
    LIMIT 60;

    -- 4 Reserva por técnico
    SELECT x.id_usuario AS id_usuario, x.nombre AS tecnico,
           SUM(x.estado = 'reservado') AS libres,
           IFNULL(GROUP_CONCAT(IF(x.estado = 'reservado', x.codigo, NULL) ORDER BY x.anio, x.numero SEPARATOR ' · '), '') AS codigos_libres,
           SUM(x.estado = 'usado') AS usados,
           IFNULL(GROUP_CONCAT(IF(x.estado = 'usado', CONCAT(x.codigo, ' usado · por confirmar'), NULL) ORDER BY x.anio, x.numero SEPARATOR ' · '), '') AS usados_texto
    FROM  (SELECT tt.id_usuario, tt.nombre, c.estado, c.codigo, c.anio, c.numero
           FROM   tmp_tm_tec tt
           JOIN   correlativo_metrologia c ON c.id_tecnico = tt.id_usuario AND c.estado IN ('reservado', 'usado') AND c.eliminado_en IS NULL
                                                    AND (c.estado = 'reservado' OR c.usado_en >= UTC_TIMESTAMP() - INTERVAL 7 DAY)) x
    GROUP BY x.id_usuario, x.nombre
    ORDER BY x.nombre
    LIMIT 50;

    -- 5 Metrólogos que pueden figurar como responsable del correlativo
    SELECT tt.id_usuario AS id_usuario, tt.nombre AS nombre FROM tmp_tm_tec tt ORDER BY tt.nombre LIMIT 100;

    DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerCabeceraInformeMovil  (App Mobile HU-15 — Cabecera del informe: Datos · Detalle Serv. · Observación y pruebas · solo lectura)
-- Todo lo que muestran las 3 pestañas de la cabecera del informe del equipo (informe_tecnico y sus hijas, migraciones 93 / 100 / 104). El técnico sale del token; el
-- contexto (OS suya, Hard Stop de llegada, equipo iniciado) lo valida SP_ContextoEquipoMovil, UNA sola vez; el tipo de orden OS / OM, SP_TipoOrdenMovil.
--   Datos: N° de informe (NNNN-AAAA al generar; antes NULL), RQ, orden, cliente (empresa, dirección, contacto), equipo (marca, modelo, serie, código, capacidad, d, e,
--     COD TW, ubicación, clase), datos del informe (propuesta, comercial, técnico, fecha, horas, tipo de servicio) y "Quién atiende en planta" (lo guardado o, si no hay,
--     el contacto de la OS).
--   formato = diseño de la hoja del PDF según el trabajo del equipo: preventivo o calibración → 'mantenimiento'; cualquier otro → 'servicio'. El trabajo sale del tipo
--     de intervención del equipo en la OS; si no lo tiene, del concepto del servicio; si no, del tipo de servicio de la OS.
--   En una OM la hoja es el certificado: N° y tipo de certificado, temperatura y humedad (última medición), patrón y método (columnas cert_*).
--   puede_editar = el equipo está EN EJECUCIÓN y el informe aún no se generó (HU-16). Sin informe todavía, todo sale vacío: se crea al primer guardado.
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 checklist de Detalle Serv. (catálogo CHECKLIST_SERVICIO del tipo OS / OM, con lo marcado) · 4 recomendaciones ·
--   5 fallas · 6 fotos de las fallas · 7 pruebas de las fallas · 8 ensayos de HU-10 (Pruebas generales, formato resumido) · 9 opciones (tipos de equipo, clasificación y
--   componente de las fallas).
--   p_previo = 1 (HU-18, descarga por adelantado con señal): usa SP_ContextoEquipoPrevioMovil (sin el Hard Stop de la llegada ni el de "equipo iniciado"); puede_editar sale 0 mientras el
--   equipo no esté en ejecución. 0 = el comportamiento de siempre.
--   p_previo = 2: solo lo usa SP_ObtenerCabeceraInformeJefaturaMovil, que ya validó el alcance del jefe (aquí no se vuelve a pedir que la OS sea de p_id_usuario).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCabeceraInformeMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCabeceraInformeMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_previo       TINYINT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_eq    BIGINT DEFAULT NULL;
    DECLARE v_estado   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hab      TINYINT DEFAULT 0;
    DECLARE v_numero   INT DEFAULT NULL;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_servicio VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo     VARCHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT 'OS';
    DECLARE v_rq       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_gen      DATETIME DEFAULT NULL;
    DECLARE v_cap      VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_d        VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif    VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ti_cod   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ti_nom   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_concepto VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ts_cod   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ts_nom   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_trab_cod VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_previo, 0) = 2 THEN
        SELECT oe.id_equipo, os.numero INTO v_id_eq, v_num_os
        FROM   os_equipo oe JOIN orden_servicio os ON os.id_os = oe.id_os
        WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL;
        IF v_id_eq IS NULL THEN
            SET v_msg = 'El equipo no forma parte de este servicio.';
        END IF;
    ELSEIF IFNULL(p_previo, 0) = 1 THEN
        CALL SP_ContextoEquipoPrevioMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_estado, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    ELSE
        CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_estado, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    END IF;
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_TipoOrdenMovil(p_id_os, v_tipo, v_rq);

    SELECT it.id_informe, it.generado_en INTO v_informe, v_gen
    FROM   informe_tecnico it
    WHERE  it.id_os = p_id_os AND it.id_equipo = v_id_eq AND it.eliminado_en IS NULL
    ORDER BY it.id_informe DESC LIMIT 1;

    -- Capacidad, d y e del equipo, siempre en kg
    CALL SP_PesosEquipo(v_id_eq, v_cap, v_d, v_verif);

    -- Trabajo del equipo y, con él, el diseño de la hoja
    SELECT ti.String2, ti.String1,
           (SELECT LEFT(oc.descripcion, 300) FROM os_concepto oc
            LEFT JOIN os_concepto_equipo oce ON oce.id_os_concepto = oc.id AND oce.eliminado_en IS NULL
            WHERE oc.id_os = oe.id_os AND oc.eliminado_en IS NULL
              AND (oce.id_os_equipo = oe.id
                   OR NOT EXISTS (SELECT 1 FROM os_concepto_equipo z WHERE z.id_os_concepto = oc.id AND z.eliminado_en IS NULL))
            ORDER BY (oce.id_os_equipo = oe.id) DESC, IFNULL(oc.orden, oc.id), oc.id LIMIT 1),
           tsv.String2, tsv.String1
    INTO   v_ti_cod, v_ti_nom, v_concepto, v_ts_cod, v_ts_nom
    FROM   os_equipo oe
    JOIN   orden_servicio osv        ON osv.id_os = oe.id_os
    LEFT JOIN tabla_maestra ti       ON ti.Descripcion = 'TIPO_INTERVENCION_EQUIPO' AND ti.IdEmpresa = 1 AND ti.Num1 = oe.id_tipo_intervencion
    LEFT JOIN tabla_maestra tsv      ON tsv.Descripcion = 'TIPO_SERVICIO' AND tsv.IdEmpresa = 1 AND tsv.Num1 = osv.id_tipo_servicio
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os;
    SET v_trab_cod = COALESCE(v_ti_cod,
                              CASE WHEN v_concepto LIKE '%correctivo%' THEN 'MANTENIMIENTO_CORR'
                                   WHEN v_concepto LIKE '%preventivo%' OR v_concepto LIKE '%calibraci%' THEN 'MANTENIMIENTO_PREV' END,
                              v_ts_cod);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Cabecera: Datos, Detalle Serv. (JSON), Diagnóstico final
    SELECT p_id_os AS id_os, v_num_os AS numero_os, v_tipo AS tipo_orden, v_rq AS numero_rq,
           v_informe AS id_informe, it.numero_informe, IF(v_gen IS NULL, 0, 1) AS generado,
           IF(v_estado = 'en_ejecucion' AND v_hab = 1 AND v_gen IS NULL, 1, 0) AS puede_editar,
           c.razon_social AS empresa, c.ruc AS ruc, sc.direccion_exacta AS direccion,
           co.nombres AS contacto, co.cargo AS contacto_cargo, NULLIF(TRIM(co.telefono_movil), '') AS contacto_telefono, NULLIF(TRIM(co.correo), '') AS contacto_correo,
           ec.marca, ec.modelo, NULLIF(TRIM(ec.num_serie), '') AS num_serie, NULLIF(ec.codigo_cliente, '') AS codigo_cliente, ec.codigo_tw,
           v_cap AS capacidad_max, v_d AS d, IF(ec.division_verif_igual = 1, v_d, v_verif) AS e,
           NULLIF(ec.ubicacion_especifica, '') AS ubicacion, ec.clase_exactitud AS clase, ec.clasificacion AS tipo_equipo,
           pr.numero AS propuesta, NULLIF(TRIM(CONCAT(IFNULL(ucom.nombre, ''), ' ', IFNULL(ucom.apellido, ''))), '') AS comercial,
           -- Con correlativo asignado, el responsable que se registró en él; si no, quien abre la cabecera
           COALESCE((SELECT COALESCE(NULLIF(TRIM(tkr.responsable_texto), ''), NULLIF(TRIM(CONCAT(IFNULL(urc.nombre, ''), ' ', IFNULL(urc.apellido, ''))), ''))
            FROM ticket_metrologia tkr LEFT JOIN usuario urc ON urc.id_usuario = COALESCE(tkr.id_responsable, tkr.id_tecnico_solicitante)
            WHERE tkr.id_os = p_id_os AND tkr.id_equipo = v_id_eq AND tkr.estado IN ('asignado', 'despachado') AND tkr.eliminado_en IS NULL
            ORDER BY tkr.id_ticket_met DESC LIMIT 1),
                    NULLIF(TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))), '')) AS tecnico,
           os.fecha_ejecucion AS fecha,
           TIME_FORMAT(COALESCE(os.hora_llegada_real, os.hora_inicio), '%H:%i') AS hora_inicio,
           TIME_FORMAT(COALESCE(os.hora_fin_real, os.hora_fin_estimada), '%H:%i') AS hora_fin,
           ts.String1 AS tipo_servicio,
           COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), co.nombres)                  AS responsable_nombre,
           COALESCE(NULLIF(TRIM(it.responsable_cargo), ''), co.cargo)                     AS responsable_cargo,
           COALESCE(NULLIF(TRIM(it.responsable_telefono), ''), NULLIF(TRIM(co.telefono_movil), '')) AS responsable_telefono,
           it.detalle_servicio, it.comentario_pruebas, IFNULL(it.sin_recomendaciones, 0) AS sin_recomendaciones, IFNULL(it.sin_fallas, 0) AS sin_fallas,
           it.severidad_general, it.estado_equipo_final,
           IFNULL(it.rev_jefatura, 0) AS rev_jefatura, IFNULL(it.requiere_precotizacion, 0) AS requiere_precotizacion,
           IFNULL(it.segunda_visita, 0) AS segunda_visita, IFNULL(it.aplica_garantia, 0) AS aplica_garantia, it.cabecera_guardada_en AS guardada_en,
           it.error_critico_motivo AS error_critico, it.ensayos_finalizado_en AS ensayos_finalizados_en,
           it.diagnostico_principal AS diagnostico_texto, it.diagnostico_origen, it.diagnostico_conformidad, it.diagnostico_huella,
           IF(v_trab_cod IN ('CALIBRACION', 'MANTENIMIENTO_PREV'), 'mantenimiento', 'servicio') AS formato,
           v_trab_cod AS trabajo_codigo, LEFT(COALESCE(v_ti_nom, v_concepto, v_ts_nom), 100) AS trabajo,
           NULLIF(TRIM(it.numero_certificado), '') AS cert_numero,
           IF(v_tipo = 'OM', (SELECT COALESCE(NULLIF(tk.tipo_certificado_otro, ''), tc.String1) FROM ticket_metrologia tk
                              JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = tk.id_tipo_certificado
                              WHERE tk.id_os = p_id_os AND tk.id_equipo = v_id_eq AND tk.estado IN ('asignado', 'despachado')
                              ORDER BY tk.id_ticket_met DESC LIMIT 1), NULL) AS cert_tipo,
           IF(v_tipo = 'OM', (SELECT va.temperatura_c FROM variable_ambiental va WHERE va.id_os = p_id_os AND va.id_equipo = v_id_eq
                              ORDER BY va.registrado_en DESC, va.id_variable DESC LIMIT 1), NULL) AS cert_temperatura,
           IF(v_tipo = 'OM', (SELECT va.humedad_pct FROM variable_ambiental va WHERE va.id_os = p_id_os AND va.id_equipo = v_id_eq
                              ORDER BY va.registrado_en DESC, va.id_variable DESC LIMIT 1), NULL) AS cert_humedad,
           it.patron_ensayo AS cert_patron, it.normativa AS cert_metodo
    FROM   orden_servicio os
    JOIN   equipo_cliente ec          ON ec.id_equipo = v_id_eq
    LEFT JOIN informe_tecnico it      ON it.id_informe = v_informe
    LEFT JOIN cliente c               ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente sc         ON sc.id_sede = os.id_sede
    LEFT JOIN contacto_cliente co     ON co.id_contacto = os.id_contacto
    LEFT JOIN expediente_digital ed   ON ed.id_expediente = os.id_expediente
    LEFT JOIN propuesta_comercial pr  ON pr.id_propuesta = COALESCE(os.id_propuesta, ed.id_propuesta)
    LEFT JOIN usuario ucom            ON ucom.id_usuario = pr.id_creador
    LEFT JOIN usuario ut              ON ut.id_usuario = p_id_usuario
    LEFT JOIN tabla_maestra ts        ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = os.id_tipo_servicio
    WHERE  os.id_os = p_id_os;

    -- 3. Checklist de Detalle Serv.: el del tipo de orden (OS / OM), con lo marcado
    SELECT m.String2 AS codigo, m.String1 AS titulo, m.Num1 AS orden,
           IF(EXISTS (SELECT 1 FROM informe_procedimiento ip
                      WHERE ip.id_informe = v_informe AND ip.codigo = m.String2 AND ip.realizado = 1 AND ip.eliminado_en IS NULL), 1, 0) AS marcado
    FROM   tabla_maestra m
    WHERE  m.Descripcion = 'CHECKLIST_SERVICIO' AND m.IdEmpresa = 1 AND m.String3 = v_tipo AND m.eliminado_en IS NULL
    ORDER BY m.Num1;

    -- 4. Recomendaciones inmediatas
    SELECT r.id_recomendacion, r.codigo, r.titulo, r.descripcion, r.prioridad, r.plazo
    FROM   informe_recomendacion r
    WHERE  r.id_informe = v_informe AND r.origen = 'tecnico' AND r.eliminado_en IS NULL
    ORDER BY r.orden, r.id_recomendacion;

    -- 5. Fallas
    SELECT o.id_observacion, o.codigo, o.orden, o.clasificacion, o.componente, IF(o.componente IS NULL, NULL, o.titulo) AS componente_nombre, o.detalle_extra AS clasificacion_nombre,
           o.descripcion, o.nivel_afectacion
    FROM   informe_observacion o
    WHERE  o.id_informe = v_informe AND o.origen = 'tecnico' AND o.eliminado_en IS NULL
    ORDER BY o.orden, o.id_observacion;

    -- 6. Fotos de las fallas
    SELECT f.id_observacion, f.id_evidencia
    FROM   evidencia_fotografica f
    WHERE  f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'falla' AND f.eliminado_en IS NULL AND f.id_observacion IS NOT NULL
      AND  EXISTS (SELECT 1 FROM informe_observacion o WHERE o.id_observacion = f.id_observacion AND o.id_informe = v_informe AND o.eliminado_en IS NULL)
    ORDER BY f.id_observacion, f.id_evidencia;

    -- 7. Pruebas que justifican cada falla
    SELECT p.id_observacion, p.tipo, p.orden, p.posicion, p.carga, p.indicacion, p.error, p.emp, p.resultado
    FROM   informe_observacion_prueba p
    JOIN   informe_observacion o ON o.id_observacion = p.id_observacion
    WHERE  o.id_informe = v_informe AND o.origen = 'tecnico' AND o.eliminado_en IS NULL AND p.eliminado_en IS NULL
    ORDER BY o.orden, p.tipo, p.orden, p.id_prueba;

    -- 8. Pruebas generales (formato resumido): lo que guardó Ensayos y Calibración (HU-10)
    SELECT en.tipo, IFNULL(en.grupo, 0) AS grupo, en.orden, en.punto, en.carga, en.lectura, en.error, en.tolerancia, en.resultado, en.critico
    FROM   informe_ensayo en
    WHERE  en.id_informe = v_informe AND en.origen = 'tecnico' AND en.eliminado_en IS NULL
    ORDER BY (en.tipo = 'excentricidad'), en.grupo, en.orden, en.id_ensayo;

    -- 9. Opciones de las listas
    SELECT 'tipo_equipo' AS lista, m.String2 AS codigo, m.String1 AS nombre, NULL AS padre
    FROM   tabla_maestra m WHERE m.Descripcion = 'CLASIFICACION_EQUIPO' AND m.IdEmpresa = 1 AND m.eliminado_en IS NULL
    UNION ALL
    SELECT 'clasificacion', m.String2, m.String1, NULL
    FROM   tabla_maestra m WHERE m.Descripcion = 'CLASIFICACION_FALLA' AND m.IdEmpresa = 1 AND m.eliminado_en IS NULL
    UNION ALL
    SELECT 'componente', m.String2, m.String1, m.String3
    FROM   tabla_maestra m WHERE m.Descripcion = 'COMPONENTE_FALLA' AND m.IdEmpresa = 1 AND m.eliminado_en IS NULL
    ORDER BY lista, nombre;
END$$

DELIMITER ;

-- HU-57 (Sprint 5) Revisión Técnica: modal "Detalle del Servicio Técnico" y pantalla de edición (HU-58).
-- Acceso: rt_bandeja (y el informe debe estar en el alcance del usuario, ver SP_ArmarBaseInformes).
-- Resultados:
--   1 mensaje
--   2 cabecera: Resumen (tarjetas, información general, validaciones —incluida la rendición de viáticos de la OS: rendicion_estado
--     abierta | cerrada | sin_programacion, rendicion_saldo, rendicion_tipo reembolso | devolucion | cuadrado, gastos_por_revisar—,
--     diagnóstico, trazabilidad), resultado global de los
--     ensayos, descripción complementaria, precotización (cabecera) y acciones permitidas
--   3 procedimiento ejecutado · 4 ensayos · 5 observaciones · 6 recomendaciones · 7 fotos · 8 ítems de la precotización
--   9 historial reciente (5 últimos eventos; el completo está en SP_ObtenerHistorialInforme)
-- Informe Complementario (23/11/2026): el informe del técnico es INMUTABLE (puede_editar y puede_registrar_precotizacion quedan siempre en 0).
--   La cabecera trae id_informe_complementario / tiene_complementario / estado_complementario y puede_generar_complementario.
--   Los ítems de precotización (resultado 8) son los de la precotización vigente: la del complementario o, si es anterior al cambio, la del original.
-- PDF del informe del técnico (24/11/2026): también lo usa GET /informes/{id}/pdf. Acceso con SP_ArmarBaseInformeAcceso: rt_bandeja con el informe en su
--   alcance, o precot_ver (Comercial) si una precotización del informe o de su complementario está en su alcance (solo lectura, sin acciones).
--   url_pdf: el que dejó la app o, si no hay, el endpoint del PDF. La cabecera trae además lo que el técnico cargó en la app: N° de informe, quién
--   atendió en planta, detalle del servicio (JSON), comentario de las pruebas y diagnóstico final.
-- HU-55 (24/11/2026, requiere la migración 127): via (app · intranet) y, solo con via = 'intranet', id_registrado_por, registrado_por (nombre de quien lo
--   registró en nombre del técnico) y fecha_registro (primera vez, hora de Lima).
DROP PROCEDURE IF EXISTS SP_ObtenerDetalleInformeTecnico;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDetalleInformeTecnico(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT
)
proc: BEGIN
    DECLARE v_editar  TINYINT DEFAULT 0;
    DECLARE v_revisar TINYINT DEFAULT 0;
    DECLARE v_existe  INT DEFAULT 0;
    DECLARE v_id_os       BIGINT;
    DECLARE v_prog        BIGINT;
    DECLARE v_id_rend     BIGINT;
    DECLARE v_rend_estado VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_rend_saldo  DECIMAL(12,2);
    DECLARE v_rend_tipo   VARCHAR(12)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_gastos_rev  INT DEFAULT 0;
    DECLARE v_acceso      VARCHAR(10)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 AND FN_PermisoAccion(p_id_usuario, 'precot_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformeAcceso(p_id_usuario, p_id_informe, v_acceso);
    -- Comercial solo lee: sin acciones
    SET v_editar  = IF(v_acceso = 'rt', FN_PermisoAccion(p_id_usuario, 'rt_editar'), 0);
    SET v_revisar = IF(v_acceso = 'rt', FN_PermisoAccion(p_id_usuario, 'rt_revisar'), 0);
    SELECT COUNT(*) INTO v_existe FROM tmp_rt_base;
    IF v_existe = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Rendición de viáticos de la OS (Resumen de Validaciones): abierta | cerrada | sin_programacion, saldo, tipo y gastos por revisar
    SELECT MAX(id_os) INTO v_id_os FROM tmp_rt_base;
    SELECT MAX(id_programacion) INTO v_prog
    FROM programacion WHERE id_os = v_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;
    IF v_prog IS NULL THEN
        SET v_rend_estado = 'sin_programacion';
    ELSE
        SELECT MAX(id_rendicion) INTO v_id_rend FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL;
        IF v_id_rend IS NOT NULL THEN
            SELECT 'cerrada', saldo, tipo_saldo INTO v_rend_estado, v_rend_saldo, v_rend_tipo
            FROM programacion_rendicion WHERE id_rendicion = v_id_rend;
        ELSE
            SELECT IFNULL(SUM(IF(g.tipo = 'gasto_solicitado' AND g.estado <> 'rechazado' AND g.fuera_rendicion = 0, g.monto, 0)), 0)
                 - IFNULL(SUM(IF(g.tipo = 'viatico_asignado', g.monto, 0)), 0)
              INTO v_rend_saldo
            FROM gasto_viatico g
            WHERE g.eliminado_en IS NULL AND g.tipo IN ('viatico_asignado', 'gasto_solicitado')
              AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = v_id_os));
            SET v_rend_estado = 'abierta';
            SET v_rend_tipo = CASE WHEN v_rend_saldo > 0 THEN 'reembolso' WHEN v_rend_saldo < 0 THEN 'devolucion' ELSE 'cuadrado' END;
        END IF;
    END IF;
    SELECT COUNT(*) INTO v_gastos_rev
    FROM gasto_viatico
    WHERE id_os = v_id_os AND tipo = 'gasto_solicitado' AND estado IN ('pendiente', 'observado') AND eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Cabecera
    SELECT b.id_informe, b.numero_informe, b.version, b.estado, b.grupo_estado,
           CASE b.grupo_estado
               WHEN 'pendiente_revision'          THEN CASE b.estado WHEN 'en_revision' THEN 'En revisión' WHEN 'observado' THEN 'Observado'
                                                                     ELSE 'Pendiente de revisión' END
               WHEN 'revisado_sin_complementario' THEN 'Revisado'
               ELSE 'Revisado con complementario' END                  AS estado_label,
           COALESCE(b.url_pdf, CONCAT('/api/servicio-tecnico/informes/', b.id_informe, '/pdf')) AS url_pdf,
           b.id_os, b.numero_os, b.tipo_os,
           b.id_cliente, b.razon_social, b.ruc, b.id_sede, b.sede,
           b.id_equipo, b.equipo, b.codigo_tw, b.numero_serie, b.marca, b.modelo, b.tipo_equipo,
           b.id_tipo_servicio, b.tipo_servicio,
           b.id_tecnico, b.tecnico,
           (SELECT COALESCE(NULLIF(TRIM(tkr.responsable_texto), ''), NULLIF(TRIM(CONCAT(IFNULL(urc.nombre, ''), ' ', IFNULL(urc.apellido, ''))), ''))
            FROM ticket_metrologia tkr LEFT JOIN usuario urc ON urc.id_usuario = COALESCE(tkr.id_responsable, tkr.id_tecnico_solicitante)
            WHERE tkr.id_os = b.id_os AND tkr.id_equipo = b.id_equipo AND tkr.estado IN ('asignado', 'despachado') AND tkr.eliminado_en IS NULL
            ORDER BY tkr.id_ticket_met DESC LIMIT 1) AS responsable_correlativo,
           b.fecha_ejecucion, b.hora_inicio, b.hora_fin, b.duracion_min,
           b.id_propuesta, b.numero_propuesta, b.version_propuesta,
           b.id_requerimiento, b.numero_rq, b.contacto,
           b.diagnostico,
           -- Validaciones
           b.n_fotos, b.n_fotos_validas, b.n_ensayos, b.n_ensayos_sin_resultado, b.n_ensayos_no_conformes,
           b.n_observaciones, b.n_recomendaciones, b.n_pasos, b.n_pasos_realizados,
           IF(b.n_pasos = 0, NULL, ROUND(100 * b.n_pasos_realizados / b.n_pasos, 0)) AS porcentaje_procedimiento,
           CASE WHEN b.n_ensayos = 0 THEN 'sin_registro'
                WHEN b.n_ensayos_sin_resultado > 0 THEN 'incompletos'
                ELSE 'completos' END                                   AS estado_ensayos,
           CASE WHEN b.id_propuesta_derivada IS NOT NULL THEN 'convertida'
                WHEN IFNULL(b.n_items_precot, 0) > 0 THEN 'precotizacion_enviada'
                ELSE 'no_aplica' END                                   AS oportunidad_comercial,
           v_rend_estado AS rendicion_estado, v_rend_saldo AS rendicion_saldo, v_rend_tipo AS rendicion_tipo, v_gastos_rev AS gastos_por_revisar,
           -- Resultado global de los ensayos
           it.normativa, it.patron_ensayo, it.tolerancia_excentricidad, it.resultado_global,
           it.error_maximo, it.error_maximo_detalle, it.incertidumbre, it.factor_k, it.decision_tecnica,
           it.descripcion_complementaria,
           -- Lo que cargó el técnico en la cabecera del informe de la app
           it.numero_informe                                            AS numero_informe_tecnico,
           it.generado_en                                               AS informe_generado_en,
           COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), ct.nombres) AS responsable_nombre,
           COALESCE(NULLIF(TRIM(it.responsable_cargo), ''), ct.cargo)    AS responsable_cargo,
           COALESCE(NULLIF(TRIM(it.responsable_telefono), ''), NULLIF(TRIM(ct.telefono_movil), '')) AS responsable_telefono,
           it.detalle_servicio, it.comentario_pruebas, it.severidad_general, it.estado_equipo_final,
           IFNULL(it.rev_jefatura, 0) AS rev_jefatura, IFNULL(it.requiere_precotizacion, 0) AS requiere_precotizacion,
           IFNULL(it.segunda_visita, 0) AS segunda_visita, IFNULL(it.aplica_garantia, 0) AS aplica_garantia,
           it.error_critico_motivo AS error_critico,
           -- HU-55 (migración 127): registrado desde la intranet en nombre del técnico. registrado_en está en UTC → hora de Lima
           it.via,
           IF(it.via = 'intranet', it.id_registrado_por, NULL)          AS id_registrado_por,
           IF(it.via = 'intranet', NULLIF(TRIM(CONCAT(IFNULL(urg.nombre, ''), ' ', IFNULL(urg.apellido, ''))), ''), NULL) AS registrado_por,
           IF(it.via = 'intranet' AND it.registrado_en IS NOT NULL, CONVERT_TZ(it.registrado_en, '+00:00', '-05:00'), NULL) AS fecha_registro,
           -- Trazabilidad
           b.fecha_envio_revision, b.fecha_inicio_revision, b.fecha_revision, b.id_revisor, b.revisor, b.nota_revision,
           b.horas_espera, b.sla_horas, b.sla_vencido,
           b.id_precotizacion, b.numero_precot, b.estado_precot, b.fecha_precot, b.autor_precot, b.n_items_precot,
           pc.nota_supervisor                                          AS nota_precotizacion,
           b.id_propuesta_derivada, b.numero_propuesta_derivada, b.version_propuesta_derivada, b.estado_propuesta_derivada,
           -- Informe complementario
           b.id_complementario                                          AS id_informe_complementario,
           b.numero_complementario                                      AS numero_complementario,
           b.estado_complementario,
           (b.estado_complementario = 'complementario')                 AS tiene_complementario,
           -- Acciones (el informe del técnico es inmutable: se corrige con un complementario)
           0                                                            AS puede_editar,
           0                                                            AS puede_registrar_precotizacion,
           (v_editar = 1 AND b.estado NOT IN ('revisado', 'aprobado') AND b.id_complementario IS NULL)  AS puede_generar_complementario,
           (v_revisar = 1 AND b.estado NOT IN ('revisado', 'aprobado')
            AND IFNULL(b.estado_complementario, '') <> 'borrador')                                        AS puede_registrar_revision,
           CASE WHEN b.estado IN ('revisado', 'aprobado') THEN NULL
                WHEN b.estado_complementario = 'borrador'
                    THEN 'Tienes un informe complementario sin guardar. Guárdalo o descártalo antes de marcar el informe como revisado.'
                ELSE NULL END                                          AS mensaje_bloqueo,
           CASE WHEN b.estado IN ('revisado', 'aprobado') THEN NULL
                WHEN b.estado_complementario = 'borrador' THEN 'continuar_complementario'
                ELSE 'registrar_revision' END                          AS accion_principal
    FROM tmp_rt_base b
    JOIN informe_tecnico it       ON it.id_informe = b.id_informe
    LEFT JOIN orden_servicio os   ON os.id_os = b.id_os
    LEFT JOIN contacto_cliente ct ON ct.id_contacto = os.id_contacto
    LEFT JOIN usuario urg         ON urg.id_usuario = it.id_registrado_por
    LEFT JOIN precotizacion pc    ON pc.id_precotizacion = b.id_precotizacion;

    -- 3. Procedimiento ejecutado
    SELECT ip.id_paso, ip.orden, ip.titulo, ip.detalle, ip.realizado, ip.nota, ip.origen
    FROM informe_procedimiento ip
    WHERE ip.id_informe = p_id_informe AND ip.eliminado_en IS NULL
    ORDER BY ip.orden, ip.id_paso;

    -- 4. Ensayos
    SELECT en.id_ensayo, en.tipo, en.orden, en.punto, en.nota_punto, en.carga, en.lectura, en.error, en.tolerancia,
           en.resultado,
           CASE en.resultado WHEN 'conforme'    THEN IF(en.tipo = 'pesaje', 'Dentro', 'Conforme')
                             WHEN 'no_conforme' THEN IF(en.tipo = 'pesaje', 'Fuera', 'No conforme') END AS resultado_label,
           en.origen
    FROM informe_ensayo en
    WHERE en.id_informe = p_id_informe AND en.eliminado_en IS NULL
    ORDER BY (en.tipo = 'excentricidad'), en.orden, en.id_ensayo;

    -- 5. Observaciones
    SELECT o.id_observacion, o.codigo, o.orden, o.titulo, o.descripcion, o.ubicacion, o.detalle_extra,
           o.nivel_afectacion, o.id_evidencia, f.url_archivo AS url_foto, o.origen
    FROM informe_observacion o
    LEFT JOIN evidencia_fotografica f ON f.id_evidencia = o.id_evidencia AND f.eliminado_en IS NULL
    WHERE o.id_informe = p_id_informe AND o.eliminado_en IS NULL
    ORDER BY o.orden, o.id_observacion;

    -- 6. Recomendaciones
    SELECT r.id_recomendacion, r.codigo, r.orden, r.titulo, r.descripcion, r.prioridad, r.plazo,
           r.id_observacion, o.codigo AS codigo_observacion, r.origen
    FROM informe_recomendacion r
    LEFT JOIN informe_observacion o ON o.id_observacion = r.id_observacion AND o.eliminado_en IS NULL
    WHERE r.id_informe = p_id_informe AND r.eliminado_en IS NULL
    ORDER BY r.orden, r.id_recomendacion;

    -- 7. Fotos (subidas desde la app; solo lectura)
    --    etapa / etapa_nombre / etapa_descripcion: la etapa del registro fotográfico de la app (placa, inicial, prueba…) con el mismo nombre y
    --    descripción que muestra el móvil (SP_CatalogoEvidenciasMovil). descripcion = el comentario opcional que el técnico escribe en la foto.
    CALL SP_CatalogoEvidenciasMovil();
    SELECT f.id_evidencia, f.url_archivo, f.descripcion,
           f.codigo                                           AS etapa,
           COALESCE(ce.nombre, IF(f.codigo = 'falla', 'Falla', NULL), CASE f.codigo WHEN 'adicional' THEN CONCAT('Foto adicional ', f.pagina) WHEN 'video_adicional' THEN CONCAT('Video adicional ', f.pagina) END) AS etapa_nombre,
           COALESCE(ce.descripcion, CASE f.codigo WHEN 'adicional' THEN 'Foto extra del servicio (opcional)' WHEN 'video_adicional' THEN 'Video extra del servicio (opcional)' END) AS etapa_descripcion,
           tf.String2                                         AS momento,
           IF(f.es_video = 1, IF(f.codigo = 'video_adicional', 'Video adicional', 'Video de encendido'), tf.String1) AS momento_label,
           CONVERT_TZ(f.timestamp_captura, '+00:00', '-05:00') AS fecha_captura,   -- hora de Lima
           f.latitud, f.longitud, (f.latitud IS NOT NULL AND f.longitud IS NOT NULL) AS georreferenciada,
           f.validacion_ia,
           f.es_video,
           IF(f.override_aprobado = 1, 1, 0)                  AS forzada,           -- HU-12: la IA la rechazó y el técnico la aceptó con un motivo
           f.motivo_forzado, f.motivo_rechazo_ia,
           NULLIF(TRIM(CONCAT(IFNULL(uf.nombre, ''), ' ', IFNULL(uf.apellido, ''))), '') AS forzada_por,
           IF(f.forzada_en IS NULL, NULL, CONVERT_TZ(f.forzada_en, '+00:00', '-05:00')) AS forzada_en,
           COALESCE(f.id_observacion, o.id_observacion)       AS id_observacion,
           COALESCE(ov.codigo, o.codigo)                      AS codigo_observacion
    FROM evidencia_fotografica f
    JOIN tmp_rt_base b ON b.id_informe = p_id_informe
    LEFT JOIN tabla_maestra tf ON tf.IdMaestro = 30 AND tf.IdEmpresa = 1 AND tf.Num1 = f.id_tipo_evidencia
    LEFT JOIN usuario uf ON uf.id_usuario = f.id_usuario_override
    LEFT JOIN informe_observacion ov ON ov.id_observacion = f.id_observacion AND ov.eliminado_en IS NULL
    LEFT JOIN informe_observacion o  ON o.id_evidencia = f.id_evidencia AND o.id_informe = p_id_informe AND o.eliminado_en IS NULL
    LEFT JOIN tmp_cat_evid ce        ON ce.codigo = f.codigo
    WHERE f.eliminado_en IS NULL AND f.id_tipo_evidencia NOT IN (6, 7)
      AND f.url_archivo NOT LIKE 'qr://%' AND IFNULL(f.vigente, 1) = 1   -- sin las lecturas del QR (no tienen archivo) ni los intentos descartados por retoma
      AND (f.id_informe = p_id_informe
           OR (f.id_informe IS NULL AND f.id_os = b.id_os AND (f.id_equipo = b.id_equipo OR f.id_equipo IS NULL)))
    ORDER BY f.timestamp_captura, f.id_evidencia;
    DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;

    -- 8. Ítems de la precotización
    SELECT pi.id_item, pi.orden, pi.concepto, pi.codigo, pi.id_suministro, pi.descripcion_tecnica, pi.cantidad, pi.unidad,
           pi.prioridad, pi.id_observacion, o.codigo AS codigo_observacion
    FROM precotizacion_item pi
    JOIN tmp_rt_base b ON b.id_precotizacion = pi.id_precotizacion
    LEFT JOIN informe_observacion o ON o.id_observacion = pi.id_observacion AND o.eliminado_en IS NULL
    WHERE pi.eliminado_en IS NULL
    ORDER BY pi.orden, pi.id_item;

    -- 9. Historial reciente
    SELECT a.id_auditoria, a.accion, a.descripcion, a.registrado_en AS fecha,
           IF(a.id_usuario IS NULL, 'Sistema', TRIM(CONCAT(u.nombre, ' ', u.apellido))) AS usuario
    FROM auditoria_evento a
    LEFT JOIN usuario u ON u.id_usuario = a.id_usuario
    WHERE a.entidad_tipo = 'informe_tecnico' AND a.id_entidad = p_id_informe
    ORDER BY a.registrado_en DESC, a.id_auditoria DESC
    LIMIT 5;

    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
END$$

DELIMITER ;

-- ============================================================
-- SP_GuardarCertificadoMovil  (App Mobile HU-14 — "Correlativo y certificado" → Guardar; marca el correlativo como USADO)
-- Guarda el N° de certificado / constancia del equipo en su informe técnico (informe_tecnico.numero_certificado) y marca el correlativo como usado.
-- Solo se acepta un CORRELATIVO emitido para este técnico (el que emitió Metrología; el formato es libre):
--   · el que Metrología le ASIGNÓ en un ticket de este equipo (ticket asignado → pasa a despachado = usado, con su hora), o
--   · uno de SU reserva diaria libre (reservado → usado, "por confirmar" por Metrología).
--   Cualquier otro (inexistente, de otro técnico, de otro equipo, ya usado) se rechaza. Idempotente: guardar de nuevo el mismo certificado responde éxito; un equipo
--   que ya tiene otro certificado no se reemplaza.
--   Contexto (OS suya, Hard Stop, equipo en ejecución, ensayos finalizados) por SP_ContextoCorrelativoMovil. Se bloquea el informe y luego el correlativo.
--   Con esto la etapa 5 "Correlativo y certificado" del trabajo en el equipo (SP_ObtenerTrabajoEquipoMovil) pasa a conforme. Auditoría: auditoria_evento.
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) numero_certificado, origen (ticket · reserva), ticket.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarCertificadoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarCertificadoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_certificado  VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_eq    BIGINT DEFAULT NULL;
    DECLARE v_estado   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hab      TINYINT DEFAULT 0;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_final    DATETIME DEFAULT NULL;
    DECLARE v_cert_ant VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cert     VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_corr     BIGINT DEFAULT NULL;
    DECLARE v_c_estado VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_c_ticket BIGINT DEFAULT NULL;
    DECLARE v_c_tec    BIGINT DEFAULT NULL;
    DECLARE v_t_equipo BIGINT DEFAULT NULL;
    DECLARE v_t_tec    BIGINT DEFAULT NULL;
    DECLARE v_t_estado VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_t_num    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_origen   VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora    DATETIME;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_cert = UPPER(TRIM(IFNULL(p_certificado, '')));
    IF v_cert = '' OR CHAR_LENGTH(v_cert) > 20 THEN
        SELECT 1 AS IdTipoMensaje, 'El certificado debe ser el correlativo que asignó Metrología (hasta 20 caracteres).' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoCorrelativoMovil(p_id_usuario, p_id_os, p_id_os_equipo);
    SELECT c.mensaje, c.id_equipo, c.estado_equipo, c.habilitado, c.numero_os, c.id_informe, c.ens_final
    INTO   v_msg, v_id_eq, v_estado, v_hab, v_num_os, v_informe, v_final
    FROM   tmp_cc_ctx c LIMIT 1;
    DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx;

    IF v_msg IS NULL AND (v_hab = 0 OR v_estado <> 'en_ejecucion') THEN
        SET v_msg = IF(v_estado = 'pausado', 'El equipo está pausado: reanúdalo para guardar el certificado.',
                       IF(v_estado = 'completado', 'Este equipo ya está completado.', 'El servicio ya no está en curso.'));
    ELSEIF v_msg IS NULL AND (v_informe IS NULL OR v_final IS NULL) THEN
        SET v_msg = 'Primero finaliza los ensayos y la calibración del equipo.';
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT it.numero_certificado INTO v_cert_ant FROM informe_tecnico it WHERE it.id_informe = v_informe FOR UPDATE;
    IF v_cert_ant IS NOT NULL THEN
        ROLLBACK;
        IF v_cert_ant = v_cert THEN
            SELECT 2 AS IdTipoMensaje, 'El certificado ya estaba guardado.' AS Mensaje;
            SELECT v_cert AS numero_certificado, NULL AS origen, NULL AS ticket;
        ELSE
            SELECT 1 AS IdTipoMensaje, CONCAT('Este equipo ya tiene el certificado ', v_cert_ant, '.') AS Mensaje;
        END IF;
        LEAVE proc;
    END IF;

    SELECT c.id_correlativo, c.estado, c.id_ticket_met, c.id_tecnico INTO v_corr, v_c_estado, v_c_ticket, v_c_tec
    FROM   correlativo_metrologia c WHERE c.codigo = v_cert AND c.eliminado_en IS NULL FOR UPDATE;
    IF v_corr IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ese correlativo no existe. Usa el que te asignó Metrología o uno de tu reserva.' AS Mensaje; LEAVE proc;
    END IF;

    IF v_c_estado = 'asignado' AND v_c_ticket IS NOT NULL THEN
        SELECT t.id_equipo, t.id_tecnico_solicitante, t.estado, t.numero INTO v_t_equipo, v_t_tec, v_t_estado, v_t_num
        FROM   ticket_metrologia t WHERE t.id_ticket_met = v_c_ticket FOR UPDATE;
        IF v_t_tec <> p_id_usuario OR v_t_equipo <> v_id_eq THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Ese correlativo se asignó a otro técnico o a otro equipo.' AS Mensaje; LEAVE proc;
        ELSEIF v_t_estado <> 'asignado' THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Ese correlativo ya se usó.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_origen = 'ticket';
    ELSEIF v_c_estado = 'reservado' THEN
        IF v_c_tec <> p_id_usuario THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Ese correlativo está reservado a otro técnico.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_origen = 'reserva';
    ELSE
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ese correlativo ya se usó.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_ahora = UTC_TIMESTAMP();
    IF v_origen = 'ticket' THEN
        UPDATE ticket_metrologia SET estado = 'despachado', usado_en = v_ahora, modificado_por = p_id_usuario WHERE id_ticket_met = v_c_ticket;
        UPDATE correlativo_metrologia SET id_os = p_id_os, id_equipo = v_id_eq, usado_en = v_ahora, modificado_por = p_id_usuario WHERE id_correlativo = v_corr;
    ELSE
        UPDATE correlativo_metrologia SET estado = 'usado', id_os = p_id_os, id_equipo = v_id_eq, usado_en = v_ahora, modificado_por = p_id_usuario WHERE id_correlativo = v_corr;
    END IF;
    UPDATE informe_tecnico SET numero_certificado = v_cert, modificado_por = p_id_usuario WHERE id_informe = v_informe;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('informe_tecnico', v_informe, 'guardar_certificado', NULL, v_cert,
            LEFT(CONCAT('Certificado ', v_cert, ' vinculado al equipo de ', v_num_os, IF(v_origen = 'ticket', CONCAT(' (ticket ', v_t_num, ')'), ' (reserva del técnico, por confirmar)')), 900),
            p_id_usuario, NOW(), JSON_OBJECT('certificado', v_cert, 'origen', v_origen, 'id_correlativo', v_corr, 'id_ticket_met', v_c_ticket));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Certificado guardado: forma parte del informe técnico.' AS Mensaje;
    SELECT v_cert AS numero_certificado, v_origen AS origen, v_t_num AS ticket;
END$$

DELIMITER ;

-- ============================================================
-- SP_GuardarCertificadoOmEquipo  (M17 · HU-101 Subir o reemplazar el certificado de un equipo · validación y escritura)
-- p_numero_candidato: el nombre del archivo sin extensión (lo extrae la API). Reglas (opción A, estricta, validada con el cliente):
--   · el N° es el correlativo que emitió Metrología (formato libre, hasta 20 caracteres);
--   · el técnico ya cerró los ensayos y guardó el N° de certificado del equipo en la app; el candidato debe ser idéntico;
--   · el N° no está usado en el certificado de otro equipo.
-- p_reemplazar = 0 (subir): el equipo no debe tener certificado.
-- p_reemplazar = 1 (reemplazar, pedido 18/12/2026): el equipo debe tener certificado. Sin versionado: se actualiza el MISMO
--   registro (archivo, N°, tipo, subido por/en) y se limpia el envío al cliente (enviado_al_cliente_en/por, enviado_a, id del correo)
--   para que el Jefe lo reenvíe. La API borra el archivo anterior con ruta_anterior.
-- p_solo_validar = 1: solo valida (la API lo llama antes de guardar el archivo y para la validación en vivo del front).
-- p_solo_validar = 0: registra el certificado (el equipo queda Finalizado en M17) y, por si quedó asignado, marca el ticket de
--   correlativo como despachado. p_id_tipo_certificado: TIPO_CERTIFICADO_MET; sin tipo, el del ticket de correlativo.
-- Acción emision_certificados_gestionar.
-- Resultados: 1 mensaje · 2 (solo al guardar) id_certificado_om, id_os_equipo, numero_certificado, id_tipo_certificado,
--             n_equipos, n_subidos (avance de la OM), reemplazado, ruta_anterior.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarCertificadoOmEquipo;

DELIMITER $$

CREATE PROCEDURE SP_GuardarCertificadoOmEquipo(
    IN p_id_usuario          BIGINT,
    IN p_id_om               BIGINT,
    IN p_id_os_equipo        BIGINT,
    IN p_id_tipo_certificado INT,
    IN p_numero_candidato    VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ruta                VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre_archivo      VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_contenido      VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tamano_bytes        BIGINT,
    IN p_solo_validar        TINYINT,
    IN p_reemplazar          TINYINT
)
proc: BEGIN
    DECLARE v_id_equipo  BIGINT;
    DECLARE v_id_informe BIGINT;
    DECLARE v_num_app    VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_fin        DATETIME;
    DECLARE v_tipo       INT;
    DECLARE v_num        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id         BIGINT;
    DECLARE v_error      VARCHAR(400) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_reemplazar TINYINT DEFAULT 0;
    DECLARE v_tiene      TINYINT DEFAULT 0;
    DECLARE v_ruta_ant   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_ant    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para subir certificados.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_reemplazar = IF(IFNULL(p_reemplazar, 0) = 1, 1, 0);

    SELECT MAX(oe.id_equipo) INTO v_id_equipo
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.tipo = 'OM' AND os.eliminado_en IS NULL AND os.estado NOT IN ('borrador', 'anulada')
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_om AND oe.eliminado_en IS NULL;
    IF v_id_equipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El equipo no pertenece a la orden de metrología.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(id_informe) INTO v_id_informe
    FROM   informe_tecnico WHERE id_os = p_id_om AND id_equipo = v_id_equipo AND eliminado_en IS NULL;
    SELECT NULLIF(TRIM(MAX(numero_certificado)), ''), MAX(ensayos_finalizado_en) INTO v_num_app, v_fin
    FROM   informe_tecnico WHERE id_informe = IFNULL(v_id_informe, 0);

    SET v_num  = UPPER(TRIM(IFNULL(p_numero_candidato, '')));
    SET v_tipo = COALESCE(NULLIF(p_id_tipo_certificado, 0),
                          (SELECT tk.id_tipo_certificado FROM ticket_metrologia tk
                           WHERE tk.id_os = p_id_om AND tk.id_equipo = v_id_equipo AND tk.estado IN ('asignado', 'despachado')
                           ORDER BY tk.id_ticket_met DESC LIMIT 1));
    SET v_tiene = IF(EXISTS (SELECT 1 FROM certificado_om_equipo WHERE id_os_equipo = p_id_os_equipo AND eliminado_en IS NULL), 1, 0);

    IF v_reemplazar = 0 AND v_tiene = 1 THEN
        SET v_error = 'El equipo ya tiene su certificado subido: usa Reemplazar para subir el archivo corregido.';
    ELSEIF v_reemplazar = 1 AND v_tiene = 0 THEN
        SET v_error = 'El equipo aún no tiene certificado subido: súbelo primero.';
    ELSEIF v_num = '' OR CHAR_LENGTH(v_num) > 20 THEN
        SET v_error = CONCAT('El nombre del archivo debe ser el N° de certificado asignado al equipo (llegó «',
                             LEFT(IFNULL(p_numero_candidato, ''), 60), '»).');
    ELSEIF v_fin IS NULL OR v_num_app IS NULL THEN
        SET v_error = 'El técnico aún no cerró los ensayos del equipo en la app móvil.';
    ELSEIF UPPER(v_num_app) <> v_num THEN
        SET v_error = CONCAT('El N° del archivo (', v_num, ') no coincide con el N° asignado al equipo desde la app móvil (', v_num_app, ').');
    ELSEIF EXISTS (SELECT 1 FROM certificado_om_equipo WHERE numero_certificado = v_num AND id_os_equipo <> p_id_os_equipo AND eliminado_en IS NULL) THEN
        SET v_error = CONCAT('El N° ', v_num, ' ya está usado en el certificado de otro equipo.');
    ELSEIF v_tipo IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1
                                                AND Num1 = v_tipo) THEN
        SET v_error = 'El tipo de certificado no es válido.';
    ELSEIF IFNULL(p_solo_validar, 0) = 0 AND (NULLIF(TRIM(p_ruta), '') IS NULL OR NULLIF(TRIM(p_nombre_archivo), '') IS NULL) THEN
        SET v_error = 'Adjunta el archivo del certificado.';
    END IF;

    IF v_error IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_solo_validar, 0) = 1 THEN
        SELECT 2 AS IdTipoMensaje, CONCAT('El N° ', v_num, ' coincide con el asignado al equipo.') AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    -- Bloquea el equipo para que dos subidas a la vez no dejen dos certificados
    SELECT id INTO v_id FROM os_equipo WHERE id = p_id_os_equipo FOR UPDATE;
    SET v_id = NULL;
    SELECT MAX(id_certificado_om) INTO v_id FROM certificado_om_equipo WHERE id_os_equipo = p_id_os_equipo AND eliminado_en IS NULL;

    IF v_reemplazar = 0 AND v_id IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El equipo ya tiene su certificado subido: usa Reemplazar para subir el archivo corregido.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_reemplazar = 1 AND v_id IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El equipo aún no tiene certificado subido: súbelo primero.' AS Mensaje; LEAVE proc;
    END IF;

    IF v_reemplazar = 1 THEN
        SELECT ruta_archivo, numero_certificado INTO v_ruta_ant, v_num_ant FROM certificado_om_equipo WHERE id_certificado_om = v_id;

        UPDATE certificado_om_equipo
        SET    id_informe             = v_id_informe,
               id_tipo_certificado    = v_tipo,
               numero_certificado     = v_num,
               ruta_archivo           = TRIM(p_ruta),
               nombre_archivo         = TRIM(p_nombre_archivo),
               tipo_contenido         = IFNULL(NULLIF(TRIM(p_tipo_contenido), ''), 'application/octet-stream'),
               tamano_bytes           = IFNULL(p_tamano_bytes, 0),
               subido_por             = p_id_usuario,
               subido_en              = UTC_TIMESTAMP(),
               enviado_al_cliente_en  = NULL,
               enviado_al_cliente_por = NULL,
               enviado_a              = NULL,
               id_mensaje_correo      = NULL,
               modificado_por         = p_id_usuario
        WHERE  id_certificado_om = v_id;
    ELSE
        INSERT INTO certificado_om_equipo (id_os, id_os_equipo, id_equipo, id_informe, id_tipo_certificado, numero_certificado,
                                           ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes, subido_por, subido_en, creado_por)
        VALUES (p_id_om, p_id_os_equipo, v_id_equipo, v_id_informe, v_tipo, v_num, TRIM(p_ruta), TRIM(p_nombre_archivo),
                IFNULL(NULLIF(TRIM(p_tipo_contenido), ''), 'application/octet-stream'), IFNULL(p_tamano_bytes, 0), p_id_usuario,
                UTC_TIMESTAMP(), p_id_usuario);
        SET v_id = LAST_INSERT_ID();
    END IF;

    UPDATE ticket_metrologia SET estado = 'despachado', usado_en = IFNULL(usado_en, UTC_TIMESTAMP()), modificado_por = p_id_usuario
    WHERE  id_os = p_id_om AND id_equipo = v_id_equipo AND estado = 'asignado' AND correlativo_asignado = v_num;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_om, IF(v_reemplazar = 1, 'reemplazar_certificado_om', 'subir_certificado_om'), NULL, 'finalizado',
            IF(v_reemplazar = 1,
               CONCAT('Certificado ', v_num, ' reemplazado para el equipo (os_equipo ', p_id_os_equipo, '): queda pendiente de reenviar al cliente.'),
               CONCAT('Certificado ', v_num, ' subido para el equipo (os_equipo ', p_id_os_equipo, ').')),
            p_id_usuario, NOW(),
            JSON_OBJECT('idCertificadoOm', v_id, 'idOsEquipo', p_id_os_equipo, 'numeroCertificado', v_num, 'idTipoCertificado', v_tipo,
                        'reemplazado', v_reemplazar, 'numeroAnterior', v_num_ant));

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_reemplazar = 1, CONCAT('Certificado ', v_num, ' reemplazado: queda pendiente de reenviar al cliente.'),
                                CONCAT('Certificado ', v_num, ' subido: el equipo quedó Finalizado.')) AS Mensaje;
    SELECT v_id AS id_certificado_om, p_id_os_equipo AS id_os_equipo, v_num AS numero_certificado, v_tipo AS id_tipo_certificado,
           (SELECT COUNT(*) FROM os_equipo WHERE id_os = p_id_om AND eliminado_en IS NULL) AS n_equipos,
           (SELECT COUNT(*) FROM certificado_om_equipo WHERE id_os = p_id_om AND eliminado_en IS NULL) AS n_subidos,
           v_reemplazar AS reemplazado, v_ruta_ant AS ruta_anterior;
END$$

DELIMITER ;

