-- ============================================================
-- SP_EvaluarSsomaOsInterno  (M10 SSOMA · motor de validación · USO INTERNO)
-- Evalúa una OS/OM que ya tiene registro en ssoma_validacion_os y aplica la transición automática. No devuelve result sets
-- (se llama con CALL desde SP_IniciarSsomaOs y SP_RevalidarSsoma); el resultado sale por los parámetros OUT.
-- Secciones (sobre la celda configurada cliente × tipo de servicio de la OS; sin celda configurada → sin_matriz, nada se cumple):
--   · Personal: con pre-asignación vigente (flujo Operaciones antes de SSOMA, 14/12/2026), TODOS los técnicos tentativos con
--               documento NO vencido de cada requisito personal activo de la celda (n_tecnicos_habilitados = los que cumplen).
--               Sin pre-asignación (órdenes anteriores): al menos un técnico activo que cumpla.
--   · Proyecto: homologación no vencida del cliente + servicio, o un documento de proyecto vigente y no observado
--               por cada requisito de proyecto activo de la celda.
--   · Empresa:  documento TW no vencido de cada requisito de empresa activo de la celda.
-- Transición:
--   cumple    → pendiente_ssoma pasa a habilitada_ssoma (evento habilitada_ssoma); los demás estados no cambian.
--   no cumple → habilitada_ssoma vuelve a pendiente_ssoma (evento según la causa); enviada_cliente se mantiene con alerta (p_alerta = 1);
--               aceptada_cliente y habilitada_con_excepcion no cambian.
-- p_causa: matriz · doc_tecnico · doc_tw · homologacion · doc_proyecto · vencimiento · emision · carga_inicial · observacion · catalogo.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EvaluarSsomaOsInterno;

DELIMITER $$

CREATE PROCEDURE SP_EvaluarSsomaOsInterno(
    IN  p_id_os           BIGINT,
    IN  p_causa           VARCHAR(30),
    IN  p_id_usuario      BIGINT,
    OUT p_estado_anterior VARCHAR(30),
    OUT p_estado_nuevo    VARCHAR(30),
    OUT p_alerta          TINYINT
)
proc: BEGIN
    DECLARE v_cli        BIGINT;
    DECLARE v_ts         BIGINT;
    DECLARE v_id_celda   BIGINT;
    DECLARE v_config     TINYINT DEFAULT 0;
    DECLARE v_n_tec      INT DEFAULT 0;
    DECLARE v_id_hom     BIGINT;
    DECLARE v_falta_proy INT DEFAULT 0;
    DECLARE v_falta_emp  INT DEFAULT 0;
    DECLARE v_p_ok       TINYINT DEFAULT 0;
    DECLARE v_pr_ok      TINYINT DEFAULT 0;
    DECLARE v_e_ok       TINYINT DEFAULT 0;
    DECLARE v_cumple     TINYINT DEFAULT 0;
    DECLARE v_tipo_ev    VARCHAR(40);
    DECLARE v_id_pre     BIGINT DEFAULT NULL;
    DECLARE v_n_pre      INT DEFAULT 0;

    SET p_alerta = 0;

    SELECT MAX(estado_ssoma) INTO p_estado_anterior FROM ssoma_validacion_os WHERE id_os = p_id_os;
    SET p_estado_nuevo = p_estado_anterior;
    IF p_estado_anterior IS NULL THEN LEAVE proc; END IF;

    SELECT MAX(id_cliente), MAX(id_tipo_servicio) INTO v_cli, v_ts FROM orden_servicio WHERE id_os = p_id_os;

    SELECT MAX(id_celda), IFNULL(MAX(configurada), 0) INTO v_id_celda, v_config
    FROM   ssoma_celda_matriz WHERE id_cliente = v_cli AND id_tipo_servicio = v_ts;

    IF v_config = 1 THEN
        -- Personal. Con pre-asignación vigente (flujo 14/12): se validan SOLO los técnicos tentativos y deben cumplir TODOS.
        -- Sin pre-asignación (órdenes anteriores al flujo): al menos un técnico de la plantilla que cumpla.
        SELECT MAX(id_preasignacion) INTO v_id_pre
        FROM   os_preasignacion WHERE id_os = p_id_os AND estado = 'vigente' AND eliminado_en IS NULL;

        SELECT COUNT(*) INTO v_n_tec
        FROM   usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo'
          AND  u.area IN ('servicio_tecnico', 'metrologia')
          AND  (u.cargo IS NULL OR (u.cargo NOT LIKE 'jefe\_%' AND u.cargo NOT LIKE 'asistente\_%'))
          AND  (v_id_pre IS NULL
                OR EXISTS (SELECT 1 FROM os_preasignacion_tecnico pt
                           WHERE pt.id_preasignacion = v_id_pre AND pt.id_usuario = u.id_usuario AND pt.eliminado_en IS NULL))
          AND  NOT EXISTS (
                   SELECT 1
                   FROM   ssoma_celda_matriz_requisito cr
                   JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'personal' AND r.estado = 'activo' AND r.eliminado_en IS NULL
                   LEFT JOIN ssoma_doc_tecnico d ON d.id_tecnico = u.id_usuario AND d.id_requisito = r.id_requisito
                   WHERE  cr.id_celda = v_id_celda
                     AND  (d.id_doc IS NULL OR d.fecha_vencimiento < CURDATE()));

        IF v_id_pre IS NULL THEN
            SET v_p_ok = IF(v_n_tec > 0, 1, 0);
        ELSE
            SELECT COUNT(*) INTO v_n_pre FROM os_preasignacion_tecnico WHERE id_preasignacion = v_id_pre AND eliminado_en IS NULL;
            SET v_p_ok = IF(v_n_pre > 0 AND v_n_tec = v_n_pre, 1, 0);
        END IF;

        -- Proyecto
        SELECT MAX(id_homologacion) INTO v_id_hom
        FROM   ssoma_homologacion WHERE id_cliente = v_cli AND id_tipo_servicio = v_ts AND fecha_vencimiento >= CURDATE();
        IF v_id_hom IS NOT NULL THEN
            SET v_pr_ok = 1;
        ELSE
            SELECT COUNT(*) INTO v_falta_proy
            FROM   ssoma_celda_matriz_requisito cr
            JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'proyecto' AND r.estado = 'activo' AND r.eliminado_en IS NULL
            WHERE  cr.id_celda = v_id_celda
              AND  NOT EXISTS (SELECT 1 FROM ssoma_doc_proyecto_os d
                               WHERE d.id_os = p_id_os AND d.id_requisito = r.id_requisito AND d.vigente = 1 AND d.observado_cliente = 0);
            SET v_pr_ok = IF(v_falta_proy = 0, 1, 0);
        END IF;

        -- Empresa
        SELECT COUNT(*) INTO v_falta_emp
        FROM   ssoma_celda_matriz_requisito cr
        JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'empresa' AND r.estado = 'activo' AND r.eliminado_en IS NULL
        LEFT JOIN ssoma_doc_tw d ON d.id_requisito = r.id_requisito
        WHERE  cr.id_celda = v_id_celda
          AND  (d.id_doc IS NULL OR d.fecha_vencimiento < CURDATE());
        SET v_e_ok = IF(v_falta_emp = 0, 1, 0);
    END IF;

    SET v_cumple = IF(v_p_ok = 1 AND v_pr_ok = 1 AND v_e_ok = 1, 1, 0);

    IF v_cumple = 1 AND p_estado_anterior = 'pendiente_ssoma' THEN
        SET p_estado_nuevo = 'habilitada_ssoma';
        SET v_tipo_ev = 'habilitada_ssoma';
    ELSEIF v_cumple = 0 AND p_estado_anterior = 'habilitada_ssoma' THEN
        SET p_estado_nuevo = 'pendiente_ssoma';
        SET v_tipo_ev = CASE p_causa
                            WHEN 'matriz'      THEN 're_validacion_matriz'
                            WHEN 'catalogo'    THEN 're_validacion_matriz'
                            WHEN 'doc_tecnico' THEN 're_validacion_doc_tecnico'
                            WHEN 'doc_tw'      THEN 'vencimiento_doc_tw'
                            WHEN 'vencimiento' THEN 'vencimiento_doc_tw'
                            ELSE 're_validacion'
                        END;
    ELSEIF v_cumple = 0 AND p_estado_anterior = 'enviada_cliente' THEN
        SET p_alerta = 1;
    END IF;

    UPDATE ssoma_validacion_os
    SET    estado_ssoma = p_estado_nuevo, sin_matriz = IF(v_config = 1, 0, 1),
           personal_ok = v_p_ok, proyecto_ok = v_pr_ok, empresa_ok = v_e_ok, n_tecnicos_habilitados = v_n_tec,
           id_homologacion = v_id_hom, validado_en = NOW(),
           actualizado_en = IF(p_estado_nuevo <> p_estado_anterior, NOW(), actualizado_en)
    WHERE  id_os = p_id_os;

    IF v_tipo_ev IS NOT NULL THEN
        INSERT INTO ssoma_evento (id_os, tipo, id_usuario, payload)
        VALUES (p_id_os, v_tipo_ev, NULLIF(p_id_usuario, 0),
                JSON_OBJECT('estadoAnterior', p_estado_anterior, 'estadoNuevo', p_estado_nuevo, 'causa', p_causa,
                            'personalOk', v_p_ok = 1, 'proyectoOk', v_pr_ok = 1, 'empresaOk', v_e_ok = 1,
                            'tecnicosHabilitados', v_n_tec, 'idHomologacion', v_id_hom));
    END IF;
END$$

DELIMITER ;
