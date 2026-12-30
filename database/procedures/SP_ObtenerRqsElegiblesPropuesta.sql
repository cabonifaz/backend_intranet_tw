-- HU-07 — RQ elegibles para una nueva propuesta comercial: área a derivar Comercial o Metrología
-- (requerimiento.id_area = catálogo 64 con String2 IN ('comercial', 'metrologia')). Excluye área
-- Servicio Técnico (su flujo paralelo es Evaluación, no Propuesta). No anulados ni cerrados.
-- p_q busca en número de RQ, razón social, RUC y descripción. Acceso: propuesta_guardar.
-- Resultados: 1 mensaje, 2 RQ (hasta 200, los más recientes primero), 3 sedes activas de los clientes de esos RQ.
DROP PROCEDURE IF EXISTS SP_ObtenerRqsElegiblesPropuesta;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerRqsElegiblesPropuesta(
    IN p_id_usuario BIGINT,
    IN p_q          VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'propuesta_guardar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para crear propuestas.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET p_q = NULLIF(TRIM(IFNULL(p_q, '')), '');

    DROP TEMPORARY TABLE IF EXISTS tmp_pc_rq;
    CREATE TEMPORARY TABLE tmp_pc_rq (
        id_rq      BIGINT NOT NULL PRIMARY KEY,
        id_cliente BIGINT NULL
    ) ENGINE=MEMORY;

    INSERT INTO tmp_pc_rq (id_rq, id_cliente)
    SELECT r.id_requerimiento, r.id_cliente
    FROM requerimiento r
    JOIN tabla_maestra ta ON ta.IdMaestro = 64 AND ta.IdEmpresa = 1 AND ta.Num1 = r.id_area
                         AND ta.String2 IN ('comercial', 'metrologia')
    LEFT JOIN cliente c   ON c.id_cliente = r.id_cliente
    WHERE r.SoftDelete = 0 AND r.estado NOT IN ('anulado', 'cerrado')
      AND (p_q IS NULL OR r.numero LIKE CONCAT('%', p_q, '%') OR c.razon_social LIKE CONCAT('%', p_q, '%')
           OR c.ruc LIKE CONCAT('%', p_q, '%') OR r.descripcion LIKE CONCAT('%', p_q, '%'))
    ORDER BY r.id_requerimiento DESC
    LIMIT 200;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT r.id_requerimiento                                           AS id_rq,
           r.numero                                                     AS numero_rq,
           r.fecha_creacion                                             AS fecha_rq,
           r.id_cliente, c.razon_social                                 AS cliente, c.ruc,
           r.descripcion                                                AS descripcion_cliente,
           r.fecha_necesidad                                            AS fecha_solicitada,
           COALESCE(r.id_responsable, r.id_usuario_creador)             AS id_comercial,
           TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) AS comercial,
           r.id_sede                                                    AS id_sede_rq,
           tm_area.String1                                              AS area_label
    FROM tmp_pc_rq t
    JOIN requerimiento r ON r.id_requerimiento = t.id_rq
    LEFT JOIN cliente c  ON c.id_cliente = r.id_cliente
    LEFT JOIN usuario u  ON u.id_usuario = COALESCE(r.id_responsable, r.id_usuario_creador)
    LEFT JOIN tabla_maestra tm_area ON tm_area.IdMaestro = 64 AND tm_area.IdEmpresa = 1 AND tm_area.Num1 = r.id_area
    ORDER BY r.id_requerimiento DESC;

    SELECT sc.id_cliente, sc.id_sede, sc.nombre, sc.direccion_exacta AS direccion,
           NULLIF(CONCAT_WS(', ', NULLIF(sc.distrito, ''), NULLIF(sc.provincia, '')), '') AS ciudad
    FROM sede_cliente sc
    WHERE sc.SoftDelete = 0
      AND sc.id_cliente IN (SELECT DISTINCT x.id_cliente FROM tmp_pc_rq x WHERE x.id_cliente IS NOT NULL)
    ORDER BY sc.id_cliente, sc.nombre;

    DROP TEMPORARY TABLE IF EXISTS tmp_pc_rq;
END$$

DELIMITER ;
