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
