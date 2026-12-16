-- ============================================================
-- SP_PrepararEnvioClienteSsoma  (M10 SSOMA · HU-73 Envío al cliente · lectura/validación)
-- Valida el envío y devuelve lo necesario para armar el correo (la API envía el correo y luego llama a SP_RegistrarEnvioClienteSsoma).
-- Reglas: la OS está en habilitada_ssoma o habilitada_con_excepcion (otro estado → [409]).
-- #4488 (14/12/2026): se envían SIEMPRE todos los documentos vigentes de los tres bloques que la celda de la matriz exige,
--   sin selección manual (p_docs se recibe por compatibilidad y se ignora). Un requisito con excepción autorizada no se envía.
--   empresa  → documentos corporativos de TW de la celda, no vencidos;
--   proyecto → documentos de proyecto vigentes de la OS de la celda, no observados y no vencidos;
--   personal → documentos no vencidos de los requisitos personales de la celda, de los técnicos tentativos de la
--              pre-asignación vigente (o, sin pre-asignación, del personal asignado a la OS).
-- Acción ssoma_os_gestionar.
-- Resultados: 1 mensaje · 2 cabecera (numero, tipo, razon_social, estado_ssoma, usuario, correo_usuario)
--             3 documentos (tipo, id_doc, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes, requisito, tecnico).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PrepararEnvioClienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_PrepararEnvioClienteSsoma(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_docs       TEXT
)
proc: BEGIN
    DECLARE v_estado   VARCHAR(30);
    DECLARE v_cli      BIGINT;
    DECLARE v_ts       BIGINT;
    DECLARE v_id_celda BIGINT;
    DECLARE v_id_pre   BIGINT;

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

    SELECT MAX(id_cliente), MAX(id_tipo_servicio) INTO v_cli, v_ts
    FROM   orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL;
    SELECT MAX(id_celda) INTO v_id_celda
    FROM   ssoma_celda_matriz WHERE id_cliente = v_cli AND id_tipo_servicio = v_ts AND configurada = 1;
    SELECT MAX(id_preasignacion) INTO v_id_pre
    FROM   os_preasignacion WHERE id_os = p_id_os AND estado = 'vigente' AND eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT os.numero, os.tipo, c.razon_social, v_estado AS estado_ssoma,
           TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS usuario, u.correo AS correo_usuario
    FROM   orden_servicio os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN usuario u ON u.id_usuario = p_id_usuario
    WHERE  os.id_os = p_id_os;

    SELECT x.tipo, x.id_doc, x.ruta_archivo, x.nombre_archivo, x.tipo_contenido, x.tamano_bytes, x.requisito, x.tecnico
    FROM (
        -- Bloque empresa (documentos corporativos de TW)
        SELECT 'empresa' AS tipo, d.id_doc, d.ruta_archivo, d.nombre_archivo, d.tipo_contenido, d.tamano_bytes,
               r.nombre AS requisito, CAST(NULL AS CHAR(200)) AS tecnico, r.id_requisito
        FROM   ssoma_celda_matriz_requisito cr
        JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'empresa' AND r.estado = 'activo' AND r.eliminado_en IS NULL
        JOIN   ssoma_doc_tw d ON d.id_requisito = r.id_requisito
        WHERE  cr.id_celda = IFNULL(v_id_celda, 0)
          AND  (d.fecha_vencimiento IS NULL OR d.fecha_vencimiento >= CURDATE())
        UNION ALL
        -- Bloque proyecto
        SELECT 'proyecto', d.id_doc_proyecto, d.ruta_archivo, d.nombre_archivo, d.tipo_contenido, d.tamano_bytes,
               r.nombre, CAST(NULL AS CHAR(200)), r.id_requisito
        FROM   ssoma_celda_matriz_requisito cr
        JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'proyecto' AND r.estado = 'activo' AND r.eliminado_en IS NULL
        JOIN   ssoma_doc_proyecto_os d ON d.id_requisito = r.id_requisito AND d.id_os = p_id_os
        WHERE  cr.id_celda = IFNULL(v_id_celda, 0)
          AND  d.vigente = 1 AND d.observado_cliente = 0
          AND  (d.fecha_vencimiento IS NULL OR d.fecha_vencimiento >= CURDATE())
        UNION ALL
        -- Bloque personal
        SELECT 'personal', d.id_doc, d.ruta_archivo, d.nombre_archivo, d.tipo_contenido, d.tamano_bytes,
               r.nombre, TRIM(CONCAT(u.nombre, ' ', u.apellido)), r.id_requisito
        FROM   ssoma_celda_matriz_requisito cr
        JOIN   ssoma_requisito r ON r.id_requisito = cr.id_requisito AND r.tipo = 'personal' AND r.estado = 'activo' AND r.eliminado_en IS NULL
        JOIN   ssoma_doc_tecnico d ON d.id_requisito = r.id_requisito
        JOIN   usuario u ON u.id_usuario = d.id_tecnico
        WHERE  cr.id_celda = IFNULL(v_id_celda, 0)
          AND  (d.fecha_vencimiento IS NULL OR d.fecha_vencimiento >= CURDATE())
          AND  ((v_id_pre IS NOT NULL AND EXISTS (SELECT 1 FROM os_preasignacion_tecnico pt
                                                  WHERE pt.id_preasignacion = v_id_pre AND pt.id_usuario = d.id_tecnico AND pt.eliminado_en IS NULL))
             OR (v_id_pre IS NULL AND EXISTS (SELECT 1 FROM os_personal pp
                                              WHERE pp.id_os = p_id_os AND pp.id_usuario = d.id_tecnico AND pp.eliminado_en IS NULL)))
    ) x
    -- Un requisito con excepción autorizada para esta OS deja de ser requisito: no viaja al cliente
    WHERE NOT EXISTS (
        SELECT 1
        FROM   ssoma_excepcion e,
               JSON_TABLE(IFNULL(e.requisitos_incumplidos, JSON_ARRAY()), '$[*]'
                          COLUMNS (id_req BIGINT PATH '$.idRequisito' NULL ON EMPTY NULL ON ERROR)) j
        WHERE  e.id_os = p_id_os AND j.id_req = x.id_requisito)
    ORDER BY FIELD(x.tipo, 'empresa', 'proyecto', 'personal'), x.tecnico, x.requisito;
END$$

DELIMITER ;
