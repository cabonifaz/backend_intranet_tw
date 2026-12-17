-- Tipos de certificado del correlativo (migración 157 + 12 procedimientos). Idempotente. Ejecutar completo con Alt+X en DBeaver, y desplegar el backend justo después.

-- ============================================================
-- 157 · Tipos de certificado del correlativo
--   1. ticket_metrologia.tipo_certificado_otro: el tipo que escribe el técnico cuando elige "Otro".
--   2. Catálogo TIPO_CERTIFICADO_MET: metrológico, calibración, temperatura, masa, volumen y Otro (Num2 = orden en la lista).
--      "Calibración con pesas" y "Constancia de verificación" se dan de baja (eliminado_en): ya no se pueden elegir, pero los tickets
--      y certificados que ya los tienen siguen mostrando su nombre.
--   IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'ticket_metrologia' AND COLUMN_NAME = 'tipo_certificado_otro'),
    'ALTER TABLE ticket_metrologia ADD COLUMN tipo_certificado_otro VARCHAR(100) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @id_cat  := (SELECT MAX(IdMaestro) FROM tabla_maestra WHERE Descripcion = 'TIPO_CERTIFICADO_MET');
SET @max_num := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1);

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2)
SELECT 1, @id_cat, 'TIPO_CERTIFICADO_MET', @max_num + v.n, v.orden, v.nombre, v.codigo
FROM (SELECT 1 AS n, 1 AS orden, 'Certificado metrológico'    AS nombre, 'certificado_metrologico' AS codigo
      UNION ALL SELECT 2, 3, 'Certificado de temperatura', 'certificado_temperatura'
      UNION ALL SELECT 3, 4, 'Certificado de masa',        'certificado_masa'
      UNION ALL SELECT 4, 5, 'Certificado de volumen',     'certificado_volumen'
      UNION ALL SELECT 5, 6, 'Otro',                       'otro') v
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.Descripcion = 'TIPO_CERTIFICADO_MET' AND t.IdEmpresa = 1 AND t.String2 = v.codigo);

UPDATE tabla_maestra SET Num2 = 2, eliminado_en = NULL
WHERE  Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1 AND String2 = 'certificado_calibracion';

UPDATE tabla_maestra SET eliminado_en = NOW()
WHERE  Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1 AND String2 IN ('calibracion_pesas', 'constancia_verificacion') AND eliminado_en IS NULL;

SELECT 'Migración 157 · tipos que verá el técnico (deben ser 6)' AS verificacion, GROUP_CONCAT(String1 ORDER BY COALESCE(Num2, Num1) SEPARATOR ' | ') AS valor
FROM   tabla_maestra WHERE Descripcion = 'TIPO_CERTIFICADO_MET' AND IdEmpresa = 1 AND eliminado_en IS NULL;

-- ============================================================
-- SP_ArmarBaseCertificadosOm  (M17 Emisión de Certificados · apoyo, NO es un endpoint)
-- Arma tmp_cert_eq: una fila por equipo de las OM emitidas (orden_servicio tipo OM, no borrador ni anulada) con su
-- informe técnico (el último del equipo en la OM), el N° de certificado que el técnico guardó desde la app, el certificado
-- subido en la intranet y el estado del equipo en M17:
--   finalizado = certificado subido · asignado = tiene metrólogo (el del informe, el que ejecutó o el técnico principal de la OM)
--   creado     = sin metrólogo.
--   calibrado  = ensayos cerrados en la app (ensayos_finalizado_en) · en_calibracion = iniciado y sin ensayos cerrados.
--   puede_subir = calibrado, con N° de certificado guardado en la app y sin certificado subido.
-- p_id_om: una OM (NULL = todas). Las horas quedan en UTC (cada SP las pasa a hora de Lima).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ArmarBaseCertificadosOm;

DELIMITER $$

CREATE PROCEDURE SP_ArmarBaseCertificadosOm(
    IN p_id_om BIGINT
)
BEGIN
    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
    CREATE TEMPORARY TABLE tmp_cert_eq (
        id_os                  BIGINT,
        id_os_equipo           BIGINT PRIMARY KEY,
        id_equipo              BIGINT,
        orden                  INT,
        codigo_tw              VARCHAR(30),
        nombre                 VARCHAR(300),
        tipo                   VARCHAR(150),
        marca                  VARCHAR(80),
        modelo                 VARCHAR(80),
        serie                  VARCHAR(80),
        alcance                VARCHAR(40),
        escala                 VARCHAR(100),
        puntos_calibracion     VARCHAR(200),
        id_informe             BIGINT NULL,
        numero_certificado_app VARCHAR(50) NULL,
        ensayos_finalizado_en  DATETIME NULL,
        resultado_global       VARCHAR(10) NULL,
        error_critico          TINYINT NOT NULL DEFAULT 0,
        id_metrologo           BIGINT NULL,
        metrologo              VARCHAR(220) NULL,
        iniciado_utc           DATETIME NULL,
        recibido_utc           DATETIME NULL,
        id_tipo_ticket         INT NULL,
        tipo_certificado_otro  VARCHAR(300) NULL,
        id_certificado_om      BIGINT NULL,
        numero_certificado     VARCHAR(20) NULL,
        id_tipo_certificado    INT NULL,
        nombre_archivo         VARCHAR(255) NULL,
        subido_en              DATETIME NULL,
        id_subido_por          BIGINT NULL,
        enviado_al_cliente_en  DATETIME NULL,
        estado                 VARCHAR(12) NOT NULL DEFAULT 'creado',
        calibrado              TINYINT NOT NULL DEFAULT 0,
        en_calibracion         TINYINT NOT NULL DEFAULT 0,
        puede_subir            TINYINT NOT NULL DEFAULT 0,
        motivo_bloqueo         VARCHAR(200) NULL,
        KEY ix_tmp_cert_os (id_os)
    ) DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

    INSERT INTO tmp_cert_eq (id_os, id_os_equipo, id_equipo, orden, codigo_tw, nombre, tipo, marca, modelo, serie, alcance, escala,
                             puntos_calibracion, id_informe, iniciado_utc, id_metrologo)
    SELECT oe.id_os, oe.id, oe.id_equipo, IFNULL(oe.orden, oe.id), ec.codigo_tw,
           LEFT(CONCAT_WS(' ', COALESCE(tc.String1, ec.clasificacion), ec.marca, ec.modelo), 300),
           COALESCE(tc.String1, ec.clasificacion), ec.marca, ec.modelo, ec.num_serie, ec.alcance_maximo, ec.escala_graduacion,
           ec.puntos_calibracion,
           (SELECT MAX(it.id_informe) FROM informe_tecnico it
            WHERE it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.eliminado_en IS NULL),
           oe.iniciado_utc,
           COALESCE(oe.id_usuario_ejecucion, os.id_tecnico_principal)
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.tipo = 'OM' AND os.eliminado_en IS NULL
                            AND os.estado NOT IN ('borrador', 'anulada')
    JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
    LEFT JOIN tabla_maestra tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
    WHERE  oe.eliminado_en IS NULL
      AND  (p_id_om IS NULL OR oe.id_os = p_id_om);

    -- Informe técnico: N° de la app, cierre de ensayos, resultado y técnico
    UPDATE tmp_cert_eq t
    JOIN   informe_tecnico it ON it.id_informe = t.id_informe
    SET    t.numero_certificado_app = NULLIF(TRIM(it.numero_certificado), ''),
           t.ensayos_finalizado_en  = it.ensayos_finalizado_en,
           t.resultado_global       = it.resultado_global,
           t.error_critico          = IF(it.error_critico_motivo IS NOT NULL, 1, 0),
           t.id_metrologo           = COALESCE(it.id_tecnico, t.id_metrologo);

    -- Tipo de certificado del ticket de correlativo (asignado o despachado)
    UPDATE tmp_cert_eq t
    SET    t.id_tipo_ticket = (SELECT tk.id_tipo_certificado FROM ticket_metrologia tk
                               WHERE tk.id_os = t.id_os AND tk.id_equipo = t.id_equipo AND tk.estado IN ('asignado', 'despachado')
                               ORDER BY tk.id_ticket_met DESC LIMIT 1);

    -- Lo que escribió el técnico cuando pidió el tipo "Otro"
    UPDATE tmp_cert_eq t
    SET    t.tipo_certificado_otro = (SELECT tk.tipo_certificado_otro FROM ticket_metrologia tk
                                      WHERE tk.id_os = t.id_os AND tk.id_equipo = t.id_equipo AND tk.estado IN ('asignado', 'despachado')
                                      ORDER BY tk.id_ticket_met DESC LIMIT 1);

    -- Recepción en laboratorio
    UPDATE tmp_cert_eq t
    SET    t.recibido_utc = (SELECT MAX(r.recibido_utc) FROM om_recepcion_equipo re
                             JOIN om_recepcion r ON r.id_recepcion = re.id_recepcion
                             WHERE re.id_os_equipo = t.id_os_equipo);

    -- Certificado subido en la intranet
    UPDATE tmp_cert_eq t
    JOIN   certificado_om_equipo c ON c.id_os_equipo = t.id_os_equipo AND c.eliminado_en IS NULL
    SET    t.id_certificado_om     = c.id_certificado_om,
           t.numero_certificado    = c.numero_certificado,
           t.id_tipo_certificado   = c.id_tipo_certificado,
           t.nombre_archivo        = c.nombre_archivo,
           t.subido_en             = c.subido_en,
           t.id_subido_por         = c.subido_por,
           t.enviado_al_cliente_en = c.enviado_al_cliente_en;

    UPDATE tmp_cert_eq t
    LEFT JOIN usuario u ON u.id_usuario = t.id_metrologo
    SET    t.metrologo           = NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), ''),
           t.id_tipo_certificado = COALESCE(t.id_tipo_certificado, t.id_tipo_ticket),
           t.calibrado           = IF(t.ensayos_finalizado_en IS NOT NULL, 1, 0),
           t.en_calibracion      = IF(t.ensayos_finalizado_en IS NULL AND t.iniciado_utc IS NOT NULL, 1, 0),
           t.estado              = CASE WHEN t.id_certificado_om IS NOT NULL THEN 'finalizado'
                                        WHEN t.id_metrologo IS NOT NULL      THEN 'asignado'
                                        ELSE 'creado' END;

    UPDATE tmp_cert_eq t
    SET    t.puede_subir    = IF(t.id_certificado_om IS NULL AND t.calibrado = 1 AND t.numero_certificado_app IS NOT NULL, 1, 0),
           t.motivo_bloqueo = CASE
                                  WHEN t.id_certificado_om IS NOT NULL THEN 'El equipo ya tiene su certificado subido.'
                                  WHEN t.calibrado = 0                 THEN 'El técnico aún no cerró los ensayos del equipo en la app móvil.'
                                  WHEN t.numero_certificado_app IS NULL THEN 'El técnico aún no guardó el N° de certificado del equipo en la app móvil.'
                                  ELSE NULL
                              END;
END$$

DELIMITER ;

-- ============================================================
-- SP_SolicitarCorrelativoMovil  (App Mobile HU-14 — "Solicitar correlativo")
-- El técnico pide a Metrología el correlativo de certificación de UN equipo de su OS. Crea el ticket TK-MET-##### (ticket_metrologia, estado solicitado).
--   Reglas (el contexto lo valida SP_ContextoCorrelativoMovil, una sola vez): la OS es suya, Hard Stop de llegada, equipo EN EJECUCIÓN, ensayos finalizados
--   (HU-10), el equipo aún sin certificado y sin otro ticket abierto (solicitado o asignado). Observación opcional de hasta 300 caracteres.
--   Se serializa por equipo bloqueando su informe técnico; luego el ticket. Avisos (notificacion, canal 5): al técnico "Solicitud de correlativo enviada" y a los
--   jefes de Metrología (SP_ArmarJefesMetrologiaMovil) "Solicitud de correlativo". Auditoría: auditoria_evento (entidad ticket_metrologia).
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) id_ticket, numero, estado, solicitado_en (hora de Lima), notificados.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_SolicitarCorrelativoMovil;

DELIMITER $$

CREATE PROCEDURE SP_SolicitarCorrelativoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_id_tipo      INT,
    IN p_observacion  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_otro    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_eq    BIGINT DEFAULT NULL;
    DECLARE v_estado   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hab      TINYINT DEFAULT 0;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_final    DATETIME DEFAULT NULL;
    DECLARE v_cert     VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cod_eq   VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_obs      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo     VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo_cod VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_dup_num  VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ticket   BIGINT DEFAULT NULL;
    DECLARE v_numero   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre   VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora    DATETIME;
    DECLARE v_jefes    INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx;
        DROP TEMPORARY TABLE IF EXISTS tmp_jm_jefes;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;
    SELECT m.String1, m.String2 INTO v_tipo, v_tipo_cod
    FROM   tabla_maestra m
    WHERE  m.Descripcion = 'TIPO_CERTIFICADO_MET' AND m.IdEmpresa = 1 AND m.Num1 = p_id_tipo AND m.eliminado_en IS NULL LIMIT 1;
    IF IFNULL(p_id_tipo, 0) <= 0 OR v_tipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Elige el tipo de certificado.' AS Mensaje; LEAVE proc;
    END IF;
    -- "Otro": el técnico escribe el tipo; ese texto es el que se guarda, se avisa y se muestra
    IF v_tipo_cod = 'otro' THEN
        SET v_otro = NULLIF(TRIM(IFNULL(p_tipo_otro, '')), '');
        IF v_otro IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Escribe qué tipo de certificado es.' AS Mensaje; LEAVE proc;
        END IF;
        IF CHAR_LENGTH(v_otro) > 100 THEN
            SELECT 1 AS IdTipoMensaje, 'El tipo de certificado puede tener hasta 100 caracteres.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_tipo = v_otro;
    END IF;
    SET v_obs = NULLIF(TRIM(IFNULL(p_observacion, '')), '');
    IF CHAR_LENGTH(v_obs) > 300 THEN
        SELECT 1 AS IdTipoMensaje, 'La observación puede tener hasta 300 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoCorrelativoMovil(p_id_usuario, p_id_os, p_id_os_equipo);
    SELECT c.mensaje, c.id_equipo, c.estado_equipo, c.habilitado, c.numero_os, c.id_informe, c.ens_final, c.numero_certificado, COALESCE(c.codigo_cliente, c.codigo_tw)
    INTO   v_msg, v_id_eq, v_estado, v_hab, v_num_os, v_informe, v_final, v_cert, v_cod_eq
    FROM   tmp_cc_ctx c LIMIT 1;
    DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx;

    IF v_msg IS NULL AND (v_hab = 0 OR v_estado <> 'en_ejecucion') THEN
        SET v_msg = IF(v_estado = 'pausado', 'El equipo está pausado: reanúdalo para solicitar el correlativo.',
                       IF(v_estado = 'completado', 'Este equipo ya está completado.', 'El servicio ya no está en curso.'));
    ELSEIF v_msg IS NULL AND (v_informe IS NULL OR v_final IS NULL) THEN
        SET v_msg = 'Primero finaliza los ensayos y la calibración del equipo.';
    ELSEIF v_msg IS NULL AND v_cert IS NOT NULL THEN
        SET v_msg = CONCAT('Este equipo ya tiene el certificado ', v_cert, '.');
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    -- Se serializa por equipo (su informe técnico) para no crear dos tickets a la vez
    SELECT it.id_informe INTO v_informe FROM informe_tecnico it WHERE it.id_informe = v_informe FOR UPDATE;
    SELECT t.numero INTO v_dup_num
    FROM   ticket_metrologia t
    WHERE  t.id_os = p_id_os AND t.id_equipo = v_id_eq AND t.estado IN ('solicitado', 'asignado') AND t.eliminado_en IS NULL
    ORDER BY t.id_ticket_met DESC LIMIT 1 FOR UPDATE;
    IF v_dup_num IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Ya hay un ticket abierto para este equipo (', v_dup_num, ').') AS Mensaje; LEAVE proc;
    END IF;

    SET v_ahora = UTC_TIMESTAMP();
    INSERT INTO ticket_metrologia (numero, id_os, id_equipo, id_tecnico_solicitante, id_tipo_certificado, tipo_certificado_otro, estado, notas, fecha_solicitud, creado_por)
    VALUES (CONCAT('TMP-', FLOOR(RAND() * 1000000000)), p_id_os, v_id_eq, p_id_usuario, p_id_tipo, v_otro, 'solicitado', v_obs, v_ahora, p_id_usuario);
    SET v_ticket = LAST_INSERT_ID();
    SET v_numero = CONCAT('TK-MET-', LPAD(v_ticket, 5, '0'));
    UPDATE ticket_metrologia SET numero = v_numero WHERE id_ticket_met = v_ticket;

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre FROM usuario u WHERE u.id_usuario = p_id_usuario LIMIT 1;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('ticket_metrologia', v_ticket, 'solicitar_correlativo', NULL, 'solicitado',
            LEFT(CONCAT(v_nombre, ' solicitó el correlativo del equipo ', IFNULL(v_cod_eq, ''), ' (', v_num_os, '). Tipo: ', v_tipo, '.'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('ticket', v_numero, 'id_os', p_id_os, 'id_equipo', v_id_eq, 'id_tipo_certificado', p_id_tipo, 'observacion', v_obs));

    -- Avisos: a los jefes de Metrología y la confirmación al técnico
    CALL SP_ArmarJefesMetrologiaMovil();
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT j.id_usuario, 5, 'Solicitud de correlativo',
           LEFT(CONCAT(v_nombre, ' solicita un correlativo · ', v_numero, ' · ', v_num_os, ' · ', IFNULL(v_cod_eq, ''), ' · ', v_tipo), 500),
           'ticket_metrologia', v_ticket, NOW(), p_id_usuario
    FROM   tmp_jm_jefes j WHERE j.id_usuario <> p_id_usuario;
    SET v_jefes = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_jm_jefes;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (p_id_usuario, 5, 'Solicitud de correlativo enviada',
            CONCAT(v_numero, IF(v_jefes > 0, ' · avisado al supervisor de Metrología', ' · en espera de Metrología')),
            'ticket_metrologia', v_ticket, NOW(), p_id_usuario);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Solicitud enviada · ticket ', v_numero, ' creado.') AS Mensaje;
    SELECT v_ticket AS id_ticket, v_numero AS numero, 'solicitado' AS estado, CONVERT_TZ(v_ahora, '+00:00', '-05:00') AS solicitado_en, v_jefes AS notificados;
END$$

DELIMITER ;

-- ============================================================
-- SP_SolicitarCorrelativoAnticipadoMovil  (App Mobile · Servicio Programado — "Pedir correlativo anticipado")
-- El técnico, EN RUTA a la planta, elige un objetivo (equipo) de su OS y pide su correlativo a Metrología. Crea el ticket TK-MET-##### con anticipado = 1.
--   Reglas: la OS es suya; ya marcó la salida (SALIDA_BASE) y la OS está en ruta, en ejecución o pausada (NO exige llegada ni ensayos);
--   el equipo es un objetivo de la OS, no está completado ni bloqueado, aún no tiene certificado y no tiene otro ticket abierto (solicitado o asignado).
--   Tipo de certificado del catálogo TIPO_CERTIFICADO_MET; observación opcional de hasta 300 caracteres.
--   Se serializa por equipo bloqueando su fila de os_equipo. Avisos (canal 5) a los jefes de Metrología y confirmación al técnico. Auditoría en auditoria_evento.
--   Usar el correlativo en el informe sigue exigiendo ensayos finalizados (SP_GuardarCertificadoMovil).
-- Resultados: 1 mensaje (1 regla · 2 éxito · 3 error) · 2 (solo éxito) id_ticket, numero, estado, solicitado_en (hora de Lima), notificados.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_SolicitarCorrelativoAnticipadoMovil;

DELIMITER $$

CREATE PROCEDURE SP_SolicitarCorrelativoAnticipadoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_id_tipo      INT,
    IN p_observacion  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_otro    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_salida   DATETIME;
    DECLARE v_llegada  DATETIME;
    DECLARE v_hab      TINYINT DEFAULT 0;
    DECLARE v_mot      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_eq    BIGINT DEFAULT NULL;
    DECLARE v_est_eq   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_bloq     TINYINT DEFAULT 0;
    DECLARE v_cod_eq   VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cert     VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_obs      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo     VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo_cod VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_dup_num  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_lock     BIGINT DEFAULT NULL;
    DECLARE v_ticket   BIGINT DEFAULT NULL;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nombre   VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora    DATETIME;
    DECLARE v_jefes    INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        DROP TEMPORARY TABLE IF EXISTS tmp_jm_jefes;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;
    SELECT m.String1, m.String2 INTO v_tipo, v_tipo_cod
    FROM   tabla_maestra m
    WHERE  m.Descripcion = 'TIPO_CERTIFICADO_MET' AND m.IdEmpresa = 1 AND m.Num1 = p_id_tipo AND m.eliminado_en IS NULL LIMIT 1;
    IF IFNULL(p_id_tipo, 0) <= 0 OR v_tipo IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Elige el tipo de certificado.' AS Mensaje; LEAVE proc;
    END IF;
    -- "Otro": el técnico escribe el tipo; ese texto es el que se guarda, se avisa y se muestra
    IF v_tipo_cod = 'otro' THEN
        SET v_otro = NULLIF(TRIM(IFNULL(p_tipo_otro, '')), '');
        IF v_otro IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Escribe qué tipo de certificado es.' AS Mensaje; LEAVE proc;
        END IF;
        IF CHAR_LENGTH(v_otro) > 100 THEN
            SELECT 1 AS IdTipoMensaje, 'El tipo de certificado puede tener hasta 100 caracteres.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_tipo = v_otro;
    END IF;
    SET v_obs = NULLIF(TRIM(IFNULL(p_observacion, '')), '');
    IF CHAR_LENGTH(v_obs) > 300 THEN
        SELECT 1 AS IdTipoMensaje, 'La observación puede tener hasta 300 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.estado, os.numero INTO v_estado, v_num_os
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_estado IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    -- Serializa por equipo: la fila del objetivo en os_equipo (debe ser de esta OS)
    SELECT oe.id INTO v_lock FROM os_equipo oe
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL FOR UPDATE;

    CALL SP_ArmarObjetivosMovil(p_id_os, v_estado, v_salida, v_llegada, v_hab, v_mot);
    SELECT t.id_equipo, t.estado, IFNULL(t.bloqueado, 0), COALESCE(t.codigo_cliente, t.codigo_tw)
    INTO   v_id_eq, v_est_eq, v_bloq, v_cod_eq
    FROM   tmp_obj_mov t WHERE t.id_os_equipo = p_id_os_equipo;
    DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;

    IF v_estado IN ('programada', 'reprogramada') OR (v_estado = 'en_ruta' AND v_salida IS NULL) THEN
        SET v_msg = 'Podrás pedirlo al iniciar el traslado a la planta.';
    ELSEIF v_estado NOT IN ('en_ruta', 'en_ejecucion', 'pausada') THEN
        SET v_msg = 'El servicio ya no está en curso.';
    ELSEIF v_lock IS NULL OR v_id_eq IS NULL THEN
        SET v_msg = 'El equipo no forma parte de los objetivos de este servicio.';
    ELSEIF v_est_eq = 'completado' THEN
        SET v_msg = 'Este equipo ya está completado.';
    ELSEIF v_bloq = 1 THEN
        SET v_msg = 'Este equipo está bloqueado: no se puede pedir su correlativo.';
    END IF;
    IF v_msg IS NULL THEN
        SELECT it.numero_certificado INTO v_cert
        FROM   informe_tecnico it
        WHERE  it.id_os = p_id_os AND it.id_equipo = v_id_eq AND it.eliminado_en IS NULL
        ORDER BY it.id_informe DESC LIMIT 1;
        IF v_cert IS NOT NULL THEN
            SET v_msg = CONCAT('Este equipo ya tiene el certificado ', v_cert, '.');
        END IF;
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT t.numero INTO v_dup_num
    FROM   ticket_metrologia t
    WHERE  t.id_os = p_id_os AND t.id_equipo = v_id_eq AND t.estado IN ('solicitado', 'asignado') AND t.eliminado_en IS NULL
    ORDER BY t.id_ticket_met DESC LIMIT 1 FOR UPDATE;
    IF v_dup_num IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Ya hay un ticket abierto para este equipo (', v_dup_num, ').') AS Mensaje; LEAVE proc;
    END IF;

    SET v_ahora = UTC_TIMESTAMP();
    INSERT INTO ticket_metrologia (numero, id_os, id_equipo, id_tecnico_solicitante, id_tipo_certificado, tipo_certificado_otro, estado, notas, fecha_solicitud, anticipado, creado_por)
    VALUES (CONCAT('TMP-', FLOOR(RAND() * 1000000000)), p_id_os, v_id_eq, p_id_usuario, p_id_tipo, v_otro, 'solicitado', v_obs, v_ahora, 1, p_id_usuario);
    SET v_ticket = LAST_INSERT_ID();
    SET v_numero = CONCAT('TK-MET-', LPAD(v_ticket, 5, '0'));
    UPDATE ticket_metrologia SET numero = v_numero WHERE id_ticket_met = v_ticket;

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_nombre FROM usuario u WHERE u.id_usuario = p_id_usuario LIMIT 1;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('ticket_metrologia', v_ticket, 'solicitar_correlativo_anticipado', NULL, 'solicitado',
            LEFT(CONCAT(v_nombre, ' pidió en ruta el correlativo anticipado del equipo ', IFNULL(v_cod_eq, ''), ' (', v_num_os, '). Tipo: ', v_tipo, '.'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('ticket', v_numero, 'id_os', p_id_os, 'id_os_equipo', p_id_os_equipo, 'id_equipo', v_id_eq,
                        'id_tipo_certificado', p_id_tipo, 'observacion', v_obs, 'anticipado', 1, 'estado_os', v_estado));

    CALL SP_ArmarJefesMetrologiaMovil();
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT j.id_usuario, 5, 'Solicitud de correlativo anticipado',
           LEFT(CONCAT(v_nombre, ' solicita un correlativo (anticipado · en ruta) · ', v_numero, ' · ', v_num_os, ' · ', IFNULL(v_cod_eq, ''), ' · ', v_tipo), 500),
           'ticket_metrologia', v_ticket, NOW(), p_id_usuario
    FROM   tmp_jm_jefes j WHERE j.id_usuario <> p_id_usuario;
    SET v_jefes = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_jm_jefes;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (p_id_usuario, 5, 'Correlativo anticipado solicitado',
            CONCAT(v_numero, IF(v_jefes > 0, ' · avisado al supervisor de Metrología', ' · en espera de Metrología')),
            'ticket_metrologia', v_ticket, NOW(), p_id_usuario);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Correlativo anticipado solicitado · ticket ', v_numero, ' creado.') AS Mensaje;
    SELECT v_ticket AS id_ticket, v_numero AS numero, 'solicitado' AS estado, CONVERT_TZ(v_ahora, '+00:00', '-05:00') AS solicitado_en, v_jefes AS notificados;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerSolicitudCorrelativoMovil  (App Mobile HU-14 — "Solicitud de correlativo" y modal "Correlativo y certificado" · solo lectura)
-- Todo lo que necesita el técnico para pedir o usar el correlativo de UN equipo de su OS. El contexto (OS suya, Hard Stop, equipo iniciado) lo valida
-- SP_ContextoCorrelativoMovil, una sola vez. No escribe nada (la reserva diaria se genera con SP_GenerarReservaCorrelativosMovil).
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 tipos de certificado · 4 correlativo asignado listo para usar (0 o 1 fila) · 5 reserva libre del técnico.
--   Cabecera: orden, equipo, serie, código, COD TW, clase y capacidad (equipo_cliente), tipo_orden (OS · Servicio técnico / OM · Metrología según la RQ),
--     puede_solicitar (en ejecución, ensayos finalizados, sin ticket abierto y sin certificado) y motivo_bloqueo con el texto cuando no se puede,
--     ticket_abierto_* (el ticket solicitado o asignado de este equipo), numero_certificado (el ya guardado en el informe), tecnico_metrologia (recibe reserva).
--   Correlativo asignado: el ticket de este equipo en estado asignado que aún no se usó (asignado por quién y cuándo, hora de Lima).
--   Reserva libre: los correlativos reservados al técnico que todavía no usó.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerSolicitudCorrelativoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerSolicitudCorrelativoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_msg       VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_eq     BIGINT DEFAULT NULL;
    DECLARE v_estado    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hab       TINYINT DEFAULT 0;
    DECLARE v_final     DATETIME DEFAULT NULL;
    DECLARE v_cert      VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tk_id     BIGINT DEFAULT NULL;
    DECLARE v_tk_num    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tk_estado VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_puede     TINYINT DEFAULT 0;
    DECLARE v_motivo    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ContextoCorrelativoMovil(p_id_usuario, p_id_os, p_id_os_equipo);
    SELECT c.mensaje, c.id_equipo, c.estado_equipo, c.habilitado, c.ens_final, c.numero_certificado
    INTO   v_msg, v_id_eq, v_estado, v_hab, v_final, v_cert
    FROM   tmp_cc_ctx c LIMIT 1;
    IF v_msg IS NOT NULL THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT t.id_ticket_met, t.numero, t.estado INTO v_tk_id, v_tk_num, v_tk_estado
    FROM   ticket_metrologia t
    WHERE  t.id_os = p_id_os AND t.id_equipo = v_id_eq AND t.estado IN ('solicitado', 'asignado') AND t.eliminado_en IS NULL
    ORDER BY t.id_ticket_met DESC LIMIT 1;

    IF v_cert IS NOT NULL THEN
        SET v_motivo = CONCAT('Este equipo ya tiene el certificado ', v_cert, '.');
    ELSEIF v_hab = 0 OR v_estado <> 'en_ejecucion' THEN
        SET v_motivo = IF(v_estado = 'pausado', 'El equipo está pausado: reanúdalo para solicitar el correlativo.',
                          IF(v_estado = 'completado', 'Este equipo ya está completado.', 'El servicio ya no está en curso.'));
    ELSEIF v_final IS NULL THEN
        SET v_motivo = 'Primero finaliza los ensayos y la calibración del equipo.';
    ELSEIF v_tk_id IS NOT NULL THEN
        SET v_motivo = CONCAT('Ya hay un ticket abierto para este equipo (', v_tk_num, ').');
    END IF;
    SET v_puede = IF(v_motivo IS NULL, 1, 0);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 Cabecera
    SELECT c.id_os, c.numero_os, c.id_os_equipo, c.nombre_equipo AS equipo, c.numero, c.num_serie, c.codigo_cliente, c.codigo_tw, c.clase, c.capacidad,
           c.tipo_orden, c.numero_rq, c.resultado,
           v_puede AS puede_solicitar, v_motivo AS motivo_bloqueo,
           v_tk_id AS ticket_abierto_id, v_tk_num AS ticket_abierto_numero, v_tk_estado AS ticket_abierto_estado,
           c.numero_certificado, c.tecnico_metrologia
    FROM   tmp_cc_ctx c;

    -- 3 Tipos de certificado
    SELECT m.Num1 AS id_tipo, m.String1 AS nombre
    FROM   tabla_maestra m
    WHERE  m.Descripcion = 'TIPO_CERTIFICADO_MET' AND m.IdEmpresa = 1 AND m.eliminado_en IS NULL
    ORDER BY COALESCE(m.Num2, m.Num1), m.Num1;

    -- 4 Correlativo asignado y todavía sin usar
    SELECT t.id_ticket_met AS id_ticket, t.numero AS ticket, t.correlativo_asignado AS correlativo,
           CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00') AS asignado_en,
           TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))) AS asignado_por
    FROM   ticket_metrologia t
    LEFT JOIN usuario j ON j.id_usuario = t.id_metrologo_asignado
    WHERE  t.id_os = p_id_os AND t.id_equipo = v_id_eq AND t.estado = 'asignado' AND t.eliminado_en IS NULL
      AND  t.id_tecnico_solicitante = p_id_usuario
    ORDER BY t.id_ticket_met DESC LIMIT 1;

    -- 5 Reserva libre del técnico
    SELECT c.codigo AS correlativo
    FROM   correlativo_metrologia c
    WHERE  c.id_tecnico = p_id_usuario AND c.estado = 'reservado' AND c.eliminado_en IS NULL
    ORDER BY c.anio, c.numero;

    DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerCorrelativoAnticipadoMovil  (App Mobile · Servicio Programado — "Pedir correlativo anticipado" · SOLO LECTURA)
-- Arma la pantalla para pedir el correlativo de un objetivo mientras el técnico va EN RUTA a la planta.
--   - La OS debe ser del técnico (principal u os_personal).
--   - puede_solicitar = 1 cuando ya marcó la salida (SALIDA_BASE) y la OS está en ruta, en ejecución o pausada.
--   - Cada objetivo dice si es seleccionable y, si no, por qué (completado, bloqueado, ya tiene certificado o ticket abierto).
-- Resultados: 1 mensaje · 2 cabecera (id_os, numero_os, estado, puede_solicitar, motivo) · 3 tipos de certificado (id, nombre)
--             · 4 objetivos (id_os_equipo, numero, nombre, marca, modelo, num_serie, codigo_tw, codigo_cliente, estado, seleccionable, motivo,
--               ticket, ticket_estado, correlativo, numero_certificado)
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCorrelativoAnticipadoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCorrelativoAnticipadoMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_estado  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_salida  DATETIME;
    DECLARE v_llegada DATETIME;
    DECLARE v_hab     TINYINT DEFAULT 0;
    DECLARE v_mot     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_puede   TINYINT DEFAULT 0;
    DECLARE v_motivo  VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no válido.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT os.estado, os.numero INTO v_estado, v_num_os
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarObjetivosMovil(p_id_os, v_estado, v_salida, v_llegada, v_hab, v_mot);

    IF v_estado IN ('programada', 'reprogramada') OR (v_estado = 'en_ruta' AND v_salida IS NULL) THEN
        SET v_motivo = 'Podrás pedirlo al iniciar el traslado a la planta.';
    ELSEIF v_estado NOT IN ('en_ruta', 'en_ejecucion', 'pausada') THEN
        SET v_motivo = 'El servicio ya no está en curso.';
    ELSE
        SET v_puede = 1;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT p_id_os AS id_os, v_num_os AS numero_os, v_estado AS estado, v_puede AS puede_solicitar, v_motivo AS motivo;

    SELECT m.Num1 AS id, m.String1 AS nombre
    FROM   tabla_maestra m
    WHERE  m.Descripcion = 'TIPO_CERTIFICADO_MET' AND m.IdEmpresa = 1 AND m.Num1 IS NOT NULL AND m.eliminado_en IS NULL
    ORDER BY COALESCE(m.Num2, m.Num1), m.Num1;

    SELECT x.id_os_equipo, x.numero, x.nombre, x.marca, x.modelo, x.num_serie, x.codigo_tw, x.codigo_cliente, x.estado,
           IF(v_puede = 1 AND x.motivo IS NULL, 1, 0) AS seleccionable,
           IF(v_puede = 0, v_motivo, x.motivo) AS motivo,
           x.ticket, x.ticket_estado, x.correlativo, x.numero_certificado
    FROM (
        SELECT t.id_os_equipo, t.numero, t.nombre, t.marca, t.modelo, t.num_serie, t.codigo_tw, t.codigo_cliente, t.estado,
               tk.numero AS ticket, tk.estado AS ticket_estado, tk.correlativo_asignado AS correlativo, it.numero_certificado,
               CASE
                   WHEN it.numero_certificado IS NOT NULL THEN CONCAT('Ya tiene el certificado ', it.numero_certificado, '.')
                   WHEN tk.numero IS NOT NULL             THEN CONCAT('Ya tiene el ticket ', tk.numero, ' (', tk.estado, ').')
                   WHEN t.estado = 'completado'           THEN 'Equipo completado.'
                   WHEN IFNULL(t.bloqueado, 0) = 1        THEN 'Equipo bloqueado.'
                   ELSE NULL
               END AS motivo
        FROM   tmp_obj_mov t
        LEFT JOIN ticket_metrologia tk ON tk.id_ticket_met = (
                   SELECT MAX(t2.id_ticket_met) FROM ticket_metrologia t2
                   WHERE  t2.id_os = p_id_os AND t2.id_equipo = t.id_equipo AND t2.estado IN ('solicitado', 'asignado') AND t2.eliminado_en IS NULL)
        LEFT JOIN informe_tecnico it ON it.id_informe = (
                   SELECT MAX(i2.id_informe) FROM informe_tecnico i2
                   WHERE  i2.id_os = p_id_os AND i2.id_equipo = t.id_equipo AND i2.eliminado_en IS NULL)
    ) x
    ORDER BY x.numero;

    DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerCorrelativosJefaturaMovil  (App Mobile HU-34 — "Correlativos · Solicitudes de los técnicos" del Jefe de Metrología · solo lectura)
-- Solo para el área de Metrología (la misma regla del menú de Jefatura: SP_ResolverJefaturaMovil); los demás reciben un mensaje.
-- Resultados: 1 mensaje · 2 KPIs (1 fila) · 3 tickets · 4 reserva por técnico.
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
           IFNULL(t.anticipado, 0) AS anticipado
    FROM   ticket_metrologia t
    JOIN   orden_servicio os ON os.id_os = t.id_os
    LEFT JOIN equipo_cliente ec ON ec.id_equipo = t.id_equipo
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro
    LEFT JOIN tmp_pesos_equipo pe ON pe.id_equipo = t.id_equipo
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    LEFT JOIN usuario ut ON ut.id_usuario = t.id_tecnico_solicitante
    LEFT JOIN usuario uj ON uj.id_usuario = t.id_metrologo_asignado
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

    DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerTicketsCorrelativoMovil  (App Mobile HU-14 — "Mis tickets" · solo lectura)
-- Los tickets de correlativo que pidió el técnico que inició sesión (el id sale del token), del más reciente al más antiguo (máx. 50).
--   p_filtro: todos (por defecto) · pendientes (solicitados) · asignados (asignados y ya usados).   p_id_os: solo los de esa OS (NULL / 0 = todos).
--   estado del ticket: solicitado → "Pendiente" · asignado → "Asignado" · despachado → asignado y ya usado en el certificado (usado = 1).
--   Línea de tiempo: solicitado_en (hora de Lima) y asignado_en / asignado_por cuando Metrología lo asignó.
--   id_os_equipo = el objetivo (os_equipo) de ese equipo en la OS, para abrir "Correlativo y certificado".  puede_usar = asignado, sin usar y el informe del equipo aún
--   sin certificado.
-- Resultados: 1 mensaje · 2 tickets.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerTicketsCorrelativoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerTicketsCorrelativoMovil(
    IN p_id_usuario BIGINT,
    IN p_filtro     VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_filtro VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    SET v_filtro = IFNULL(NULLIF(TRIM(p_filtro), ''), 'todos');
    IF IFNULL(p_id_usuario, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_filtro NOT IN ('todos', 'pendientes', 'asignados') THEN
        SELECT 1 AS IdTipoMensaje, 'El filtro de tickets no es válido.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT t.id_ticket_met AS id_ticket, t.numero AS numero, t.estado AS estado, IF(t.estado = 'despachado', 1, 0) AS usado,
           t.id_os AS id_os, os.numero AS numero_os, oe.id AS id_os_equipo,
           COALESCE(NULLIF(TRIM(su.descripcion), ''), ec.clasificacion) AS equipo, COALESCE(ec.codigo_cliente, ec.codigo_tw) AS codigo_equipo, ec.num_serie AS num_serie,
           t.id_tipo_certificado AS id_tipo, COALESCE(NULLIF(t.tipo_certificado_otro, ''), tc.String1) AS tipo_certificado, t.notas AS observacion,
           CONVERT_TZ(t.fecha_solicitud, '+00:00', '-05:00') AS solicitado_en,
           TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))) AS solicitante,
           t.correlativo_asignado AS correlativo,
           CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00') AS asignado_en,
           TRIM(CONCAT(IFNULL(uj.nombre, ''), ' ', IFNULL(uj.apellido, ''))) AS asignado_por,
           IF(t.estado = 'asignado'
              AND (SELECT it.numero_certificado FROM informe_tecnico it
                   WHERE it.id_os = t.id_os AND it.id_equipo = t.id_equipo AND it.eliminado_en IS NULL ORDER BY it.id_informe DESC LIMIT 1) IS NULL, 1, 0) AS puede_usar
    FROM   ticket_metrologia t
    JOIN   orden_servicio os ON os.id_os = t.id_os
    LEFT JOIN os_equipo oe ON oe.id_os = t.id_os AND oe.id_equipo = t.id_equipo AND oe.eliminado_en IS NULL
    LEFT JOIN equipo_cliente ec ON ec.id_equipo = t.id_equipo
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    LEFT JOIN usuario ut ON ut.id_usuario = t.id_tecnico_solicitante
    LEFT JOIN usuario uj ON uj.id_usuario = t.id_metrologo_asignado
    WHERE  t.id_tecnico_solicitante = p_id_usuario AND t.eliminado_en IS NULL AND t.estado <> 'cancelado'
      AND  (IFNULL(p_id_os, 0) <= 0 OR t.id_os = p_id_os)
      AND  (v_filtro = 'todos'
            OR (v_filtro = 'pendientes' AND t.estado = 'solicitado')
            OR (v_filtro = 'asignados'  AND t.estado IN ('asignado', 'despachado')))
    ORDER BY t.fecha_solicitud DESC, t.id_ticket_met DESC
    LIMIT 50;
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
           NULLIF(TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))), '') AS tecnico,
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

-- ============================================================
-- SP_ListarCertificadosOm  (M17 · HU-101 Detalle de la OM, tab Certificados · lectura)
-- Un registro por equipo con su situación:
--   enviado (subido y enviado al cliente) · subido (subido, falta enviar) · listo_para_subir (ensayos cerrados y N° guardado
--   en la app) · en_calibracion (iniciado, sin ensayos cerrados) · pendiente (aún no se calibra o falta el N° en la app).
-- Filtros: p_situacion (vacío/todos o una de las anteriores; subidos = subido + enviado) · p_id_tipo_certificado.
-- Acción emision_certificados.
-- Resultados: 1 mensaje · 2 KPIs (subidos, listos_para_subir, en_calibracion, enviados_al_cliente, pendientes_envio) · 3 lista.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarCertificadosOm;

DELIMITER $$

CREATE PROCEDURE SP_ListarCertificadosOm(
    IN p_id_usuario          BIGINT,
    IN p_id_om               BIGINT,
    IN p_situacion           VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_tipo_certificado INT
)
proc: BEGIN
    DECLARE v_sit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_om AND tipo = 'OM' AND eliminado_en IS NULL
                     AND estado NOT IN ('borrador', 'anulada')) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden de metrología no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_sit = LOWER(TRIM(IFNULL(p_situacion, '')));

    CALL SP_ArmarBaseCertificadosOm(p_id_om);

    ALTER TABLE tmp_cert_eq ADD COLUMN situacion VARCHAR(20) NULL;
    UPDATE tmp_cert_eq
    SET    situacion = CASE
                           WHEN enviado_al_cliente_en IS NOT NULL THEN 'enviado'
                           WHEN id_certificado_om IS NOT NULL     THEN 'subido'
                           WHEN puede_subir = 1                   THEN 'listo_para_subir'
                           WHEN en_calibracion = 1                THEN 'en_calibracion'
                           ELSE 'pendiente'
                       END;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT IFNULL(SUM(situacion IN ('subido', 'enviado')), 0) AS subidos,
           IFNULL(SUM(situacion = 'listo_para_subir'), 0)     AS listos_para_subir,
           IFNULL(SUM(situacion = 'en_calibracion'), 0)       AS en_calibracion,
           IFNULL(SUM(situacion = 'enviado'), 0)              AS enviados_al_cliente,
           IFNULL(SUM(situacion = 'subido'), 0)               AS pendientes_envio
    FROM   tmp_cert_eq;

    SELECT t.id_os_equipo, t.orden AS item, t.codigo_tw AS equipo, t.nombre, t.serie, t.estado, t.situacion,
           t.id_tipo_certificado, COALESCE(IF(tc.String2 = 'otro', NULLIF(t.tipo_certificado_otro, ''), NULL), tc.String1) AS tipo_certificado,
           COALESCE(t.numero_certificado, t.numero_certificado_app) AS numero_certificado,
           t.id_certificado_om, t.nombre_archivo,
           NULLIF(TRIM(CONCAT(IFNULL(us.nombre, ''), ' ', IFNULL(us.apellido, ''))), '') AS subido_por,
           CONVERT_TZ(t.subido_en, '+00:00', '-05:00')             AS subido_en,
           CONVERT_TZ(t.iniciado_utc, '+00:00', '-05:00')          AS inicio_calibracion,
           CONVERT_TZ(t.ensayos_finalizado_en, '+00:00', '-05:00') AS fin_calibracion,
           CONVERT_TZ(t.enviado_al_cliente_en, '+00:00', '-05:00') AS enviado_al_cliente_en,
           t.puede_subir AS puede_subir_certificado, t.motivo_bloqueo, t.metrologo
    FROM   tmp_cert_eq t
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    LEFT JOIN usuario us ON us.id_usuario = t.id_subido_por
    WHERE  (v_sit IN ('', 'todos') OR t.situacion = v_sit OR (v_sit = 'subidos' AND t.situacion IN ('subido', 'enviado')))
      AND  (IFNULL(p_id_tipo_certificado, 0) = 0 OR t.id_tipo_certificado = p_id_tipo_certificado)
    ORDER BY t.orden, t.id_os_equipo;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
END$$

DELIMITER ;

-- ============================================================
-- SP_ListarEquiposOmCertificados  (M17 · HU-99 Detalle de la OM, tab Equipos · lectura)
-- Equipos de la OM con su estado en M17 (creado, asignado, finalizado), si se puede subir el certificado y por qué no,
-- y las fechas del proceso (todas automáticas: vienen de la app o de la intranet; hora de Lima).
-- Filtros: p_estado (vacío/todos, creado, asignado, finalizado) · p_q (código TW, serie, marca, modelo, N° de certificado).
-- Acción emision_certificados.
-- Resultados: 1 mensaje · 2 equipos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarEquiposOmCertificados;

DELIMITER $$

CREATE PROCEDURE SP_ListarEquiposOmCertificados(
    IN p_id_usuario BIGINT,
    IN p_id_om      BIGINT,
    IN p_estado     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_q          VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_q      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_om AND tipo = 'OM' AND eliminado_en IS NULL
                     AND estado NOT IN ('borrador', 'anulada')) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden de metrología no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_estado = LOWER(TRIM(IFNULL(p_estado, '')));
    SET v_q      = TRIM(IFNULL(p_q, ''));

    CALL SP_ArmarBaseCertificadosOm(p_id_om);

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT t.id_os_equipo, t.id_equipo, t.codigo_tw AS numero, t.nombre, t.tipo, t.marca, t.modelo, t.serie, t.alcance, t.escala,
           t.puntos_calibracion, t.id_metrologo, t.metrologo, t.estado, t.calibrado, t.en_calibracion,
           t.puede_subir AS puede_subir_certificado, t.motivo_bloqueo,
           t.numero_certificado_app, t.id_tipo_certificado, COALESCE(IF(tc.String2 = 'otro', NULLIF(t.tipo_certificado_otro, ''), NULL), tc.String1) AS tipo_certificado,
           t.id_certificado_om, t.numero_certificado,
           IF(t.ensayos_finalizado_en IS NULL, NULL,
              IF(t.resultado_global = 'fuera' OR t.error_critico = 1, 'no_conforme', 'conforme')) AS resultado,
           CONVERT_TZ(t.recibido_utc, '+00:00', '-05:00')          AS fecha_recepcion,
           CONVERT_TZ(t.iniciado_utc, '+00:00', '-05:00')          AS fecha_inicio_calibracion,
           CONVERT_TZ(t.ensayos_finalizado_en, '+00:00', '-05:00') AS fecha_fin_calibracion,
           CONVERT_TZ(t.subido_en, '+00:00', '-05:00')             AS fecha_emision_certificado,
           CONVERT_TZ(t.enviado_al_cliente_en, '+00:00', '-05:00') AS fecha_envio_cliente
    FROM   tmp_cert_eq t
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    WHERE  (v_estado IN ('', 'todos') OR t.estado = v_estado)
      AND  (v_q = '' OR t.codigo_tw LIKE CONCAT('%', v_q, '%') OR t.serie LIKE CONCAT('%', v_q, '%')
            OR t.marca LIKE CONCAT('%', v_q, '%') OR t.modelo LIKE CONCAT('%', v_q, '%')
            OR t.numero_certificado_app LIKE CONCAT('%', v_q, '%'))
    ORDER BY t.orden, t.id_os_equipo;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerOrdenRevisionMovil  (App Mobile HU-33 — "Todo lo trabajado" en la OS / OM de un informe · solo lectura)
-- Se pide A PARTIR DE UN INFORME, para usar la misma comprobación de acceso del detalle (rt_bandeja + regla ÁREA + ROL: SP_FijarAlcanceInformesMovil → SP_ArmarBaseInformes).
-- finalizada = la orden está 'finalizada' o su constancia está cerrada (el mismo criterio del menú). Una orden finalizada solo se ve en la app: se modifica o aprueba en la intranet.
-- Resultados: 1 mensaje · 2 la orden (1 fila) · 3 sus equipos (uno por objetivo, con su informe si ya se generó y si está firmado: SP_ArmarFirmasOsMovil, HU-17)
--   · 4 solo en una OM: el certificado de cada equipo (SP_ArmarBaseCertificadosOm, los mismos datos de la pestaña Certificados de la intranet). En una OS sale vacío.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerOrdenRevisionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerOrdenRevisionMovil(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT
)
proc: BEGIN
    DECLARE v_tiene  TINYINT DEFAULT 0;
    DECLARE v_id_os  BIGINT DEFAULT NULL;
    DECLARE v_es_om  TINYINT DEFAULT 0;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_informe, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe indicado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_FijarAlcanceInformesMovil(p_id_usuario, v_tiene);
    IF v_tiene = 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformes(p_id_usuario, p_id_informe);
    SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
    SELECT MAX(b.id_os) INTO v_id_os FROM tmp_rt_base b;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT IF(os.tipo = 'OM', 1, 0) INTO v_es_om FROM orden_servicio os WHERE os.id_os = v_id_os;

    CALL SP_ArmarFirmasOsMovil(v_id_os, NULL, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    IF v_es_om = 1 THEN
        CALL SP_ArmarBaseCertificadosOm(v_id_os);
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 La orden
    SELECT os.numero AS numero_os, v_es_om AS es_metrologia,
           IF(os.estado = 'finalizada'
              OR EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = os.id_os AND k.clave_visita = 0 AND k.cerrada_en IS NOT NULL), 1, 0) AS finalizada,
           c.razon_social AS cliente, s.nombre AS sede,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS tecnico,
           DATE_FORMAT(os.fecha_ejecucion, '%Y-%m-%d') AS fecha_ejecucion,
           TIME_FORMAT(os.hora_llegada_real, '%H:%i')  AS hora_llegada,
           TIME_FORMAT(os.hora_fin_real, '%H:%i')      AS hora_fin,
           v_inf AS equipos, v_comp AS informes, v_firm AS firmados,
           (SELECT DATE_FORMAT(CONVERT_TZ(MAX(k.firmado_en), '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') FROM os_constancia k WHERE k.id_os = os.id_os) AS constancia_firmada_en,
           (SELECT DATE_FORMAT(CONVERT_TZ(MAX(k.cerrada_en), '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') FROM os_constancia k WHERE k.id_os = os.id_os) AS constancia_cerrada_en
    FROM   orden_servicio os
    LEFT JOIN cliente      c ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente s ON s.id_sede    = os.id_sede
    LEFT JOIN usuario      u ON u.id_usuario = os.id_tecnico_principal
    WHERE  os.id_os = v_id_os;

    -- 3 Sus equipos
    SELECT i.id_informe, i.numero_informe, i.equipo, i.codigo_equipo, ti.String1 AS trabajo, oe.estado_ejecucion, i.resp_nombre AS responsable, i.firmado
    FROM   tmp_fm_inf i
    JOIN   os_equipo oe ON oe.id = i.id_os_equipo
    LEFT JOIN tabla_maestra ti ON ti.Descripcion = 'TIPO_INTERVENCION_EQUIPO' AND ti.IdEmpresa = 1 AND ti.Num1 = oe.id_tipo_intervencion
    ORDER BY i.n;

    -- 4 Certificados (solo OM)
    IF v_es_om = 1 THEN
        SELECT t.id_informe, t.codigo_tw AS codigo_equipo, t.nombre AS equipo, t.serie, t.estado, COALESCE(IF(tc.String2 = 'otro', NULLIF(t.tipo_certificado_otro, ''), NULL), tc.String1) AS tipo_certificado,
               COALESCE(t.numero_certificado, t.numero_certificado_app) AS numero_certificado, t.nombre_archivo,
               NULLIF(TRIM(CONCAT(IFNULL(us.nombre, ''), ' ', IFNULL(us.apellido, ''))), '') AS subido_por,
               DATE_FORMAT(CONVERT_TZ(t.subido_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s')             AS emitido_en,
               DATE_FORMAT(CONVERT_TZ(t.iniciado_utc, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s')          AS inicio_calibracion,
               DATE_FORMAT(CONVERT_TZ(t.ensayos_finalizado_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') AS fin_calibracion,
               t.metrologo,
               DATE_FORMAT(CONVERT_TZ(t.enviado_al_cliente_en, '+00:00', '-05:00'), '%Y-%m-%dT%H:%i:%s') AS enviado_en,
               IF(t.id_certificado_om IS NULL, 0, 1) AS subido,
               t.en_calibracion, t.puede_subir
        FROM   tmp_cert_eq t
        LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
        LEFT JOIN usuario us ON us.id_usuario = t.id_subido_por
        ORDER BY t.orden, t.id_os_equipo;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
    ELSE
        SELECT NULL AS id_informe FROM DUAL WHERE FALSE;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerProcesoCalibracionEquipo  (M17 · HU-100 Proceso de calibración de un equipo de la OM · lectura)
-- Todo sale de lo que la app ya guarda (informe_tecnico, variable_ambiental, informe_ensayo, evidencia_fotografica,
-- om_recepcion_foto) y del certificado subido en la intranet. Horas en hora de Lima.
-- Resultados: 1 mensaje
--   2 equipo (datos, estado M17, informe, patrón y método, resultado, incertidumbre, N° y tipo de certificado)
--   3 etapas (orden, codigo, nombre, fecha, completada): recepcion, asignacion, inicio_calibracion, variables_ambientales,
--     fin_calibracion, certificado_subido, envio, entrega (sin dato todavía)
--   4 condiciones ambientales (la última medición del equipo en la OM; 0 o 1 fila)
--   5 lecturas por punto (tipo, punto, patrón = carga, indicación = lectura, error, EMP = tolerancia, resultado)
--   6 fotos (origen recepcion | calibracion, id, codigo, es_video): se descargan con el endpoint de fotos del M17.
-- Acción emision_certificados.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerProcesoCalibracionEquipo;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerProcesoCalibracionEquipo(
    IN p_id_usuario   BIGINT,
    IN p_id_om        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_id_equipo  BIGINT;
    DECLARE v_id_informe BIGINT;
    DECLARE v_recibido   DATETIME;
    DECLARE v_iniciado   DATETIME;
    DECLARE v_fin        DATETIME;
    DECLARE v_subido     DATETIME;
    DECLARE v_enviado    DATETIME;
    DECLARE v_asignado   DATETIME;
    DECLARE v_ambiental  DATETIME;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarBaseCertificadosOm(p_id_om);

    SELECT MAX(id_equipo), MAX(id_informe), MAX(recibido_utc), MAX(iniciado_utc), MAX(ensayos_finalizado_en), MAX(subido_en),
           MAX(enviado_al_cliente_en)
      INTO v_id_equipo, v_id_informe, v_recibido, v_iniciado, v_fin, v_subido, v_enviado
    FROM   tmp_cert_eq WHERE id_os_equipo = p_id_os_equipo;
    IF v_id_equipo IS NULL THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 1 AS IdTipoMensaje, 'El equipo no pertenece a la orden de metrología.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(tk.fecha_asignacion) INTO v_asignado
    FROM   ticket_metrologia tk
    WHERE  tk.id_os = p_id_om AND tk.id_equipo = v_id_equipo AND tk.estado IN ('asignado', 'despachado');
    SELECT MAX(va.registrado_en) INTO v_ambiental
    FROM   variable_ambiental va WHERE va.id_os = p_id_om AND va.id_equipo = v_id_equipo;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    -- 2. Equipo
    SELECT t.id_os_equipo, t.id_equipo, t.codigo_tw AS numero, t.nombre, t.tipo, t.marca, t.modelo, t.serie, t.alcance, t.escala,
           t.puntos_calibracion, t.id_metrologo, t.metrologo, t.estado, t.puede_subir AS puede_subir_certificado, t.motivo_bloqueo,
           it.id_informe, COALESCE(it.numero_informe, it.numero) AS numero_informe,
           it.patron_ensayo AS patron, it.normativa AS metodo, it.incertidumbre, it.factor_k, it.error_maximo, it.error_maximo_detalle,
           IF(t.ensayos_finalizado_en IS NULL, NULL,
              IF(t.resultado_global = 'fuera' OR t.error_critico = 1, 'no_conforme', 'conforme')) AS resultado,
           it.error_critico_motivo,
           t.numero_certificado_app, t.id_tipo_certificado, COALESCE(IF(tc.String2 = 'otro', NULLIF(t.tipo_certificado_otro, ''), NULL), tc.String1) AS tipo_certificado,
           t.id_certificado_om, t.numero_certificado, t.nombre_archivo AS archivo_certificado
    FROM   tmp_cert_eq t
    LEFT JOIN informe_tecnico it ON it.id_informe = t.id_informe
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    WHERE  t.id_os_equipo = p_id_os_equipo;

    -- 3. Etapas
    SELECT e.orden, e.codigo, e.nombre, CONVERT_TZ(e.fecha, '+00:00', '-05:00') AS fecha, IF(e.fecha IS NULL, 0, 1) AS completada
    FROM (
        SELECT 1 AS orden, 'recepcion' AS codigo, 'Recepción del equipo' AS nombre, v_recibido AS fecha UNION ALL
        SELECT 2, 'asignacion',            'N° de certificado asignado',      v_asignado  UNION ALL
        SELECT 3, 'inicio_calibracion',    'Inicio de calibración',           v_iniciado  UNION ALL
        SELECT 4, 'variables_ambientales', 'Variables ambientales',           v_ambiental UNION ALL
        SELECT 5, 'fin_calibracion',       'Ensayos y fin de calibración',    v_fin       UNION ALL
        SELECT 6, 'certificado_subido',    'Certificado subido',              v_subido    UNION ALL
        SELECT 7, 'envio',                 'Enviado al cliente',              v_enviado   UNION ALL
        SELECT 8, 'entrega',               'Entrega',                         NULL
    ) e
    ORDER BY e.orden;

    -- 4. Condiciones ambientales (la última medición)
    SELECT va.temperatura_c, va.humedad_pct, va.presion_hpa, va.procedencia,
           CONVERT_TZ(va.registrado_en, '+00:00', '-05:00') AS registrado_en
    FROM   variable_ambiental va
    WHERE  va.id_os = p_id_om AND va.id_equipo = v_id_equipo
    ORDER BY va.registrado_en DESC, va.id_variable DESC
    LIMIT 1;

    -- 5. Lecturas por punto
    SELECT e.id_ensayo, e.tipo, e.orden, e.punto, e.carga AS patron, e.lectura AS indicacion, e.error, e.tolerancia AS emp,
           e.resultado, e.critico
    FROM   informe_ensayo e
    WHERE  e.id_informe = IFNULL(v_id_informe, 0)
    ORDER BY FIELD(e.tipo, 'pesaje', 'excentricidad'), e.orden, e.id_ensayo;

    -- 6. Fotos de recepción y de calibración
    SELECT 'recepcion' AS origen, f.id_foto AS id, CONCAT('recepcion_', f.orden) AS codigo, 0 AS es_video
    FROM   om_recepcion_foto f
    WHERE  f.id_os_equipo = p_id_os_equipo
    UNION ALL
    SELECT 'calibracion', ev.id_evidencia, ev.codigo, IFNULL(ev.es_video, 0)
    FROM   evidencia_fotografica ev
    WHERE  ev.id_os = p_id_om AND ev.id_equipo = v_id_equipo AND IFNULL(ev.vigente, 1) = 1;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
END$$

DELIMITER ;
