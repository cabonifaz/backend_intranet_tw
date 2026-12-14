-- ============================================================
-- SP_ProyectarSctrTecnicos  (#4487 M10 SSOMA · Pólizas SCTR · ayuda interna, NO devuelve resultados)
-- Proyecta la póliza SCTR vigente de cada técnico como su documento del requisito SCTR (ssoma_requisito.es_sctr = 1) en
-- ssoma_doc_tecnico. Así el motor de validación, el expediente del técnico, la bandeja, los vencimientos y la ficha SSOMA de la
-- OS (todos leen ssoma_doc_tecnico) cumplen o bloquean por SCTR sin cambios.
-- Entrada: tabla temporal tmp_sctr_proy (id_tecnico) creada por quien llama, con los técnicos a recalcular.
-- Póliza que cuenta: la NO anulada, con el técnico vinculado (desvinculado_en NULL), de fecha_fin más tardía.
--   · hay póliza → documento = archivo de la póliza, emisión = fecha_inicio, vencimiento = fecha_fin. Si cambió, versión nueva.
--   · no hay póliza → se borra el documento SCTR del técnico (queda faltante). El histórico vive en ssoma_sctr_historial.
-- No abre transacción (la abre quien llama). Si no hay requisito SCTR en el catálogo no hace nada.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ProyectarSctrTecnicos;

DELIMITER $$

CREATE PROCEDURE SP_ProyectarSctrTecnicos(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_req BIGINT DEFAULT NULL;

    SELECT MIN(id_requisito) INTO v_req FROM ssoma_requisito WHERE es_sctr = 1 AND eliminado_en IS NULL;
    IF v_req IS NULL THEN LEAVE proc; END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_mejor;
    CREATE TEMPORARY TABLE tmp_sctr_mejor (
        id_tecnico BIGINT  NOT NULL,
        id_sctr    BIGINT  NULL,
        id_doc     BIGINT  NULL,
        cambio     TINYINT NOT NULL DEFAULT 0,
        PRIMARY KEY (id_tecnico)
    );

    INSERT INTO tmp_sctr_mejor (id_tecnico, id_sctr)
    SELECT p.id_tecnico,
           (SELECT s.id_sctr
            FROM   ssoma_sctr_tecnico v
            JOIN   ssoma_sctr s ON s.id_sctr = v.id_sctr AND s.anulada = 0
            WHERE  v.id_tecnico = p.id_tecnico AND v.desvinculado_en IS NULL
            ORDER BY s.fecha_fin DESC, s.id_sctr DESC
            LIMIT 1)
    FROM tmp_sctr_proy p;

    UPDATE tmp_sctr_mejor m
    JOIN   ssoma_doc_tecnico d ON d.id_tecnico = m.id_tecnico AND d.id_requisito = v_req
    SET    m.id_doc = d.id_doc;

    -- Sin póliza vigente: el técnico queda sin documento SCTR
    DELETE d
    FROM   ssoma_doc_tecnico d
    JOIN   tmp_sctr_mejor m ON m.id_tecnico = d.id_tecnico
    WHERE  d.id_requisito = v_req AND m.id_sctr IS NULL;

    -- Con póliza: ¿cambió algo respecto del documento actual?
    UPDATE tmp_sctr_mejor m
    JOIN   ssoma_sctr s ON s.id_sctr = m.id_sctr
    LEFT JOIN ssoma_doc_tecnico d ON d.id_doc = m.id_doc
    SET    m.cambio = 1
    WHERE  d.id_doc IS NULL
       OR  NOT (d.ruta_archivo <=> s.ruta_archivo AND d.fecha_emision <=> s.fecha_inicio AND d.fecha_vencimiento <=> s.fecha_fin);

    INSERT INTO ssoma_doc_tecnico (id_tecnico, id_requisito, version, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                   fecha_emision, fecha_vencimiento, creado_por)
    SELECT m.id_tecnico, v_req, 1, s.ruta_archivo, s.nombre_archivo, s.tipo_contenido, s.tamano_bytes,
           s.fecha_inicio, s.fecha_fin, p_id_usuario
    FROM   tmp_sctr_mejor m
    JOIN   ssoma_sctr s ON s.id_sctr = m.id_sctr
    WHERE  m.cambio = 1 AND m.id_doc IS NULL;

    UPDATE ssoma_doc_tecnico d
    JOIN   tmp_sctr_mejor m ON m.id_doc = d.id_doc
    JOIN   ssoma_sctr s     ON s.id_sctr = m.id_sctr
    SET    d.version = d.version + 1, d.ruta_archivo = s.ruta_archivo, d.nombre_archivo = s.nombre_archivo,
           d.tipo_contenido = s.tipo_contenido, d.tamano_bytes = s.tamano_bytes, d.fecha_emision = s.fecha_inicio,
           d.fecha_vencimiento = s.fecha_fin, d.modificado_por = p_id_usuario, d.modificado_en = NOW()
    WHERE  m.cambio = 1;

    INSERT INTO ssoma_doc_tecnico_version (id_doc, version, ruta_archivo, nombre_archivo, tipo_contenido, tamano_bytes,
                                           fecha_emision, fecha_vencimiento, motivo, subido_por)
    SELECT d.id_doc, d.version, d.ruta_archivo, d.nombre_archivo, d.tipo_contenido, d.tamano_bytes,
           d.fecha_emision, d.fecha_vencimiento,
           LEFT(CONCAT('Póliza SCTR ', s.proveedor, IFNULL(CONCAT(' N° ', s.numero_poliza), ''), ' (id ', s.id_sctr, ')'), 500),
           p_id_usuario
    FROM   tmp_sctr_mejor m
    JOIN   ssoma_doc_tecnico d ON d.id_tecnico = m.id_tecnico AND d.id_requisito = v_req
    JOIN   ssoma_sctr s        ON s.id_sctr = m.id_sctr
    WHERE  m.cambio = 1;

    DROP TEMPORARY TABLE IF EXISTS tmp_sctr_mejor;
END$$

DELIMITER ;
