-- ============================================================
-- SP_GuardarDocExpedienteSsoma  (M10 SSOMA · HU-50 / HU-66 · escritura)
-- Sube un documento al expediente del técnico (p_origen 'tecnico') o de TW (p_origen 'tw'). Si ya existía, crea una versión nueva.
-- p_solo_validar = 1 → solo valida (la API lo llama antes de guardar el archivo) y no escribe nada.
-- Reglas:
--   · tecnico: técnico activo del área servicio_tecnico / metrologia; requisito activo de tipo personal.
--   · tw: requisito activo de tipo empresa.
--   · fecha de emisión no futura.
--   · requisito con vigencia: vencimiento = el enviado o, si no viene, emisión + vigencia_meses; debe quedar alguno y ser posterior a la emisión.
--   · requisito sin vigencia: el vencimiento queda NULL.
-- Acción ssoma_expediente_gestionar.
-- La re-validación de las OS afectadas la hará el motor de validación (fase 5).
-- #4487 (11/12/2026): el requisito SCTR (es_sctr = 1) no admite subida manual: su documento lo proyecta la póliza SCTR vigente.
-- Resultados: 1 mensaje · 2 (id_doc, version, id_version, fecha_vencimiento, estado). Con p_solo_validar = 1, solo el mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarDocExpedienteSsoma;

DELIMITER $$

CREATE PROCEDURE SP_GuardarDocExpedienteSsoma(
    IN p_id_usuario     BIGINT,
    IN p_origen         VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_tecnico     BIGINT,
    IN p_id_requisito   BIGINT,
    IN p_ruta           VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre_archivo VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_contenido VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tamano_bytes   BIGINT,
    IN p_fecha_emision  DATE,
    IN p_fecha_venc     DATE,
    IN p_motivo         VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_solo_validar   TINYINT
)
proc: BEGIN
    DECLARE v_tipo_req   VARCHAR(20);
    DECLARE v_vig        TINYINT;
    DECLARE v_meses      INT;
    DECLARE v_venc       DATE;
    DECLARE v_id_doc     BIGINT;
    DECLARE v_version    INT;
    DECLARE v_id_version BIGINT;
    DECLARE v_motivo     VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_es_sctr    TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'ssoma_expediente_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para subir documentos a los expedientes SSOMA.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_origen NOT IN ('tecnico', 'tw') THEN
        SELECT 1 AS IdTipoMensaje, 'Origen no válido.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_origen = 'tecnico' AND NOT EXISTS (
           SELECT 1 FROM usuario WHERE id_usuario = p_id_tecnico AND eliminado_en IS NULL AND estado = 'activo'
              AND area IN ('servicio_tecnico', 'metrologia')) THEN
        SELECT 1 AS IdTipoMensaje, 'Técnico no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(tipo), MAX(tiene_vigencia), MAX(vigencia_meses), MAX(es_sctr) INTO v_tipo_req, v_vig, v_meses, v_es_sctr
    FROM   ssoma_requisito WHERE id_requisito = p_id_requisito AND eliminado_en IS NULL AND estado = 'activo';
    IF v_tipo_req IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Requisito no encontrado o inactivo.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_es_sctr = 1 THEN
        SELECT 1 AS IdTipoMensaje, 'El SCTR se gestiona desde Pólizas SCTR: vincula al técnico a una póliza vigente.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_origen = 'tecnico' AND v_tipo_req <> 'personal' THEN
        SELECT 1 AS IdTipoMensaje, 'El expediente del técnico solo admite requisitos de tipo personal.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_origen = 'tw' AND v_tipo_req <> 'empresa' THEN
        SELECT 1 AS IdTipoMensaje, 'El expediente TW solo admite requisitos de tipo empresa.' AS Mensaje; LEAVE proc;
    END IF;

    IF p_fecha_emision IS NOT NULL AND p_fecha_emision > CURDATE() THEN
        SELECT 1 AS IdTipoMensaje, 'La fecha de emisión no puede ser futura.' AS Mensaje; LEAVE proc;
    END IF;

    IF v_vig = 1 THEN
        SET v_venc = IFNULL(p_fecha_venc, IF(p_fecha_emision IS NULL, NULL, DATE_ADD(p_fecha_emision, INTERVAL v_meses MONTH)));
        IF v_venc IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Este requisito tiene vigencia: indica la fecha de emisión o la de vencimiento.' AS Mensaje; LEAVE proc;
        END IF;
        IF p_fecha_emision IS NOT NULL AND v_venc <= p_fecha_emision THEN
            SELECT 1 AS IdTipoMensaje, 'La fecha de vencimiento debe ser posterior a la de emisión.' AS Mensaje; LEAVE proc;
        END IF;
    ELSE
        SET v_venc = NULL;
    END IF;

    IF IFNULL(p_solo_validar, 0) = 1 THEN
        SELECT 2 AS IdTipoMensaje, 'Validación correcta.' AS Mensaje; LEAVE proc;
    END IF;

    IF NULLIF(TRIM(p_ruta), '') IS NULL OR NULLIF(TRIM(p_nombre_archivo), '') IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Falta el archivo.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_motivo = NULLIF(TRIM(p_motivo), '');

    START TRANSACTION;

    IF p_origen = 'tecnico' THEN
        SELECT MAX(id_doc), MAX(version) INTO v_id_doc, v_version
        FROM   ssoma_doc_tecnico WHERE id_tecnico = p_id_tecnico AND id_requisito = p_id_requisito FOR UPDATE;

        IF v_id_doc IS NULL THEN
            SET v_version = 1;
            INSERT INTO ssoma_doc_tecnico (id_tecnico, id_requisito, version, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                           fecha_emision, fecha_vencimiento, creado_por)
            VALUES (p_id_tecnico, p_id_requisito, 1, p_ruta, p_nombre_archivo, p_tipo_contenido, IFNULL(p_tamano_bytes, 0),
                    p_fecha_emision, v_venc, p_id_usuario);
            SET v_id_doc = LAST_INSERT_ID();
        ELSE
            SET v_version = v_version + 1;
            UPDATE ssoma_doc_tecnico
            SET    version = v_version, ruta_archivo = p_ruta, nombre_archivo = p_nombre_archivo, tipo_contenido = p_tipo_contenido,
                   tamano_bytes = IFNULL(p_tamano_bytes, 0), fecha_emision = p_fecha_emision, fecha_vencimiento = v_venc,
                   modificado_por = p_id_usuario, modificado_en = NOW()
            WHERE  id_doc = v_id_doc;
        END IF;

        INSERT INTO ssoma_doc_tecnico_version (id_doc, version, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                               fecha_emision, fecha_vencimiento, motivo, subido_por)
        VALUES (v_id_doc, v_version, p_ruta, p_nombre_archivo, p_tipo_contenido, IFNULL(p_tamano_bytes, 0),
                p_fecha_emision, v_venc, v_motivo, p_id_usuario);
        SET v_id_version = LAST_INSERT_ID();
    ELSE
        SELECT MAX(id_doc), MAX(version) INTO v_id_doc, v_version
        FROM   ssoma_doc_tw WHERE id_requisito = p_id_requisito FOR UPDATE;

        IF v_id_doc IS NULL THEN
            SET v_version = 1;
            INSERT INTO ssoma_doc_tw (id_requisito, version, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                      fecha_emision, fecha_vencimiento, creado_por)
            VALUES (p_id_requisito, 1, p_ruta, p_nombre_archivo, p_tipo_contenido, IFNULL(p_tamano_bytes, 0),
                    p_fecha_emision, v_venc, p_id_usuario);
            SET v_id_doc = LAST_INSERT_ID();
        ELSE
            SET v_version = v_version + 1;
            UPDATE ssoma_doc_tw
            SET    version = v_version, ruta_archivo = p_ruta, nombre_archivo = p_nombre_archivo, tipo_contenido = p_tipo_contenido,
                   tamano_bytes = IFNULL(p_tamano_bytes, 0), fecha_emision = p_fecha_emision, fecha_vencimiento = v_venc,
                   modificado_por = p_id_usuario, modificado_en = NOW()
            WHERE  id_doc = v_id_doc;
        END IF;

        INSERT INTO ssoma_doc_tw_version (id_doc, version, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                          fecha_emision, fecha_vencimiento, motivo, subido_por)
        VALUES (v_id_doc, v_version, p_ruta, p_nombre_archivo, p_tipo_contenido, IFNULL(p_tamano_bytes, 0),
                p_fecha_emision, v_venc, v_motivo, p_id_usuario);
        SET v_id_version = LAST_INSERT_ID();
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_version = 1, 'Documento cargado.', CONCAT('Documento renovado (versión ', v_version, ').')) AS Mensaje;
    SELECT v_id_doc AS id_doc, v_version AS version, v_id_version AS id_version, v_venc AS fecha_vencimiento,
           FN_EstadoVigenciaSsoma(v_venc) AS estado;
END$$

DELIMITER ;
