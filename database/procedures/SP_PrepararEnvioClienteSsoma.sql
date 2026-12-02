-- ============================================================
-- SP_PrepararEnvioClienteSsoma  (M10 SSOMA · HU-73 Envío al cliente · lectura/validación)
-- Valida el envío y devuelve lo necesario para armar el correo (la API envía el correo y luego llama a SP_RegistrarEnvioClienteSsoma).
-- Reglas: la OS está en habilitada_ssoma o habilitada_con_excepcion (otro estado → [409]);
--         p_docs: arreglo JSON de id_doc_proyecto, todos de la OS, vigentes y no observados (puede ser vacío).
-- Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 cabecera (numero, tipo, razon_social, estado_ssoma, usuario, correo_usuario) · 3 documentos a adjuntar.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PrepararEnvioClienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_PrepararEnvioClienteSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_docs       TEXT
)
proc: BEGIN
    DECLARE v_estado    VARCHAR(30);
    DECLARE v_json      JSON;
    DECLARE v_n         INT DEFAULT 0;
    DECLARE v_validos   INT DEFAULT 0;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_os_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para enviar documentación SSOMA al cliente.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(estado_ssoma) INTO v_estado FROM ssoma_validacion_os WHERE id_os = p_id_os;
    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La orden no está en la validación SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_estado NOT IN ('habilitada_ssoma', 'habilitada_con_excepcion') THEN
        SELECT 1 AS IdTipoMensaje, '[409] Solo se envía al cliente una orden habilitada por SSOMA (o con excepción).' AS Mensaje; LEAVE proc;
    END IF;

    SET p_docs = IFNULL(NULLIF(TRIM(p_docs), ''), '[]');
    IF JSON_VALID(p_docs) = 0 OR JSON_TYPE(CAST(p_docs AS JSON)) <> 'ARRAY' THEN
        SELECT 1 AS IdTipoMensaje, 'La lista de documentos a adjuntar no es válida.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_json = CAST(p_docs AS JSON);

    SELECT COUNT(DISTINCT j.id) INTO v_n FROM JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j;
    SELECT COUNT(DISTINCT d.id_doc_proyecto) INTO v_validos
    FROM   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j
    JOIN   ssoma_doc_proyecto_os d ON d.id_doc_proyecto = j.id AND d.id_os = p_id_os AND d.vigente = 1 AND d.observado_cliente = 0;
    IF v_validos <> v_n THEN
        SELECT 1 AS IdTipoMensaje, 'Algún documento no pertenece a la orden, fue reemplazado o está observado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT os.numero, os.tipo, c.razon_social, v_estado AS estado_ssoma,
           TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS usuario, u.correo AS correo_usuario
    FROM   orden_servicio os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN usuario u ON u.id_usuario = p_id_usuario
    WHERE  os.id_os = p_id_os;

    SELECT d.id_doc_proyecto, d.ruta_archivo, d.nombre_archivo, d.tipo_contenido, d.tamano_bytes, r.nombre AS requisito
    FROM   JSON_TABLE(v_json, '$[*]' COLUMNS (id BIGINT PATH '$')) j
    JOIN   ssoma_doc_proyecto_os d ON d.id_doc_proyecto = j.id
    JOIN   ssoma_requisito r ON r.id_requisito = d.id_requisito
    GROUP BY d.id_doc_proyecto, d.ruta_archivo, d.nombre_archivo, d.tipo_contenido, d.tamano_bytes, r.nombre
    ORDER BY r.nombre;
END$$

DELIMITER ;
