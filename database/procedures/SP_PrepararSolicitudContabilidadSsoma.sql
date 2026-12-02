-- ============================================================
-- SP_PrepararSolicitudContabilidadSsoma  (M10 SSOMA · HU-69 Solicitar a Contabilidad · validación)
-- Valida la solicitud y devuelve los datos del correo (la API envía el correo y luego llama a SP_RegistrarSolicitudContabilidadSsoma).
--   p_id_solicitud = 0 → nueva: p_tecnicos [idTecnico] (1 a 50, técnicos activos), p_id_requisito (personal, activo, área contabilidad),
--                         p_id_os opcional (debe existir), p_nota opcional (hasta 1000).
--   p_id_solicitud > 0 → reenvío de una solicitud existente (se ignoran los demás parámetros).
-- El correo destino es PARAMETROS_SSOMA.correo_destinatario_contabilidad (String3); si está vacío no se puede enviar.
-- Acción ssoma_expediente_gestionar.
-- Resultados: 1 mensaje · 2 cabecera (correo_destino, requisito, numero_os, nota, usuario, correo_usuario) · 3 técnicos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PrepararSolicitudContabilidadSsoma;

DELIMITER $$

CREATE PROCEDURE SP_PrepararSolicitudContabilidadSsoma(
    IN p_id_usuario   BIGINT,
    IN p_id_solicitud BIGINT,
    IN p_tecnicos     TEXT,
    IN p_id_requisito BIGINT,
    IN p_id_os        BIGINT,
    IN p_nota         VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_correo   VARCHAR(150);
    DECLARE v_req      BIGINT;
    DECLARE v_os       BIGINT;
    DECLARE v_nota     VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_json     JSON;
    DECLARE v_n        INT DEFAULT 0;
    DECLARE v_validos  INT DEFAULT 0;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para solicitar documentos a Contabilidad.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT NULLIF(TRIM(MAX(String3)), '') INTO v_correo
    FROM   tabla_maestra WHERE Descripcion = 'PARAMETROS_SSOMA' AND IdEmpresa = 1 AND String2 = 'correo_destinatario_contabilidad';
    IF v_correo IS NULL OR v_correo NOT LIKE '%_@_%._%' THEN
        SELECT 1 AS IdTipoMensaje, 'Falta configurar el correo de Contabilidad (PARAMETROS_SSOMA · correo_destinatario_contabilidad).' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_id_solicitud, 0) > 0 THEN
        SELECT MAX(id_requisito), MAX(id_os), MAX(nota) INTO v_req, v_os, v_nota
        FROM   ssoma_solicitud_contabilidad WHERE id_solicitud = p_id_solicitud;
        IF v_req IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Solicitud no encontrada.' AS Mensaje; LEAVE proc;
        END IF;
        SELECT JSON_ARRAYAGG(id_tecnico) INTO v_json FROM ssoma_solicitud_contabilidad_tecnico WHERE id_solicitud = p_id_solicitud;
    ELSE
        SET v_req  = p_id_requisito;
        SET v_os   = NULLIF(p_id_os, 0);
        SET v_nota = NULLIF(TRIM(p_nota), '');
        IF CHAR_LENGTH(IFNULL(v_nota, '')) > 1000 THEN
            SELECT 1 AS IdTipoMensaje, 'La nota puede tener hasta 1000 caracteres.' AS Mensaje; LEAVE proc;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM ssoma_requisito WHERE id_requisito = v_req AND tipo = 'personal' AND area_responsable = 'contabilidad'
                         AND estado = 'activo' AND eliminado_en IS NULL) THEN
            SELECT 1 AS IdTipoMensaje, 'El requisito debe ser de tipo personal, activo y a cargo de Contabilidad.' AS Mensaje; LEAVE proc;
        END IF;
        IF v_os IS NOT NULL AND NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = v_os AND eliminado_en IS NULL) THEN
            SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
        END IF;
        IF p_tecnicos IS NULL OR JSON_VALID(p_tecnicos) = 0 OR JSON_TYPE(CAST(p_tecnicos AS JSON)) <> 'ARRAY' THEN
            SELECT 1 AS IdTipoMensaje, 'Indica los técnicos.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_json = CAST(p_tecnicos AS JSON);
        SELECT COUNT(DISTINCT j.id) INTO v_n FROM JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j;
        IF v_n = 0 OR v_n > 50 THEN
            SELECT 1 AS IdTipoMensaje, 'Indica de 1 a 50 técnicos.' AS Mensaje; LEAVE proc;
        END IF;
        SELECT COUNT(DISTINCT u.id_usuario) INTO v_validos
        FROM   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j
        JOIN   usuario u ON u.id_usuario = j.id AND u.eliminado_en IS NULL AND u.estado = 'activo' AND u.area IN ('servicio_tecnico', 'metrologia');
        IF v_validos <> v_n THEN
            SELECT 1 AS IdTipoMensaje, 'Algún técnico no existe o no está activo.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT v_correo AS correo_destino, r.nombre AS requisito, v_req AS id_requisito, os.numero AS numero_os, v_os AS id_os, v_nota AS nota,
           TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS usuario, u.correo AS correo_usuario
    FROM   ssoma_requisito r
    LEFT JOIN orden_servicio os ON os.id_os = v_os
    LEFT JOIN usuario u ON u.id_usuario = p_id_usuario
    WHERE  r.id_requisito = v_req;

    SELECT u.id_usuario AS id_tecnico, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS nombre, u.numero_documento
    FROM   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j
    JOIN   usuario u ON u.id_usuario = j.id
    GROUP BY u.id_usuario, u.nombre, u.apellido, u.numero_documento
    ORDER BY nombre;
END$$

DELIMITER ;
