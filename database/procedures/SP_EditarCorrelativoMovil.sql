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
