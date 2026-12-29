-- M18 Evaluaciones (HU-103) Bandeja: KPIs + filas paginadas.
--   p_estado: todos (o vacío) | borrador | programada | en_ejecucion | finalizada | anulada.
--   p_id_tecnico: responsable O apoyo. p_recojo: NULL todos, 1 recojo al laboratorio, 0 in situ.
--   p_q: número de evaluación, número de RQ, razón social o RUC. p_desde / p_hasta: fecha de la evaluación.
--   KPIs (sin filtros): programadas, en ejecución, finalizadas y total creadas en el mes actual (sin anuladas).
-- Acceso: evaluacion_bandeja o evaluacion_gestionar. Resultados: 1 mensaje, 2 KPIs, 3 filas, 4 total.
DROP PROCEDURE IF EXISTS SP_ObtenerBandejaEvaluaciones;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerBandejaEvaluaciones(
    IN p_id_usuario BIGINT,
    IN p_estado     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_tecnico BIGINT,
    IN p_recojo     TINYINT,
    IN p_q          VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_desde      DATE,
    IN p_hasta      DATE,
    IN p_pagina     INT,
    IN p_por_pagina INT
)
proc: BEGIN
    DECLARE v_offset INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_bandeja') = 0 AND FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las evaluaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET p_estado     = NULLIF(NULLIF(TRIM(IFNULL(p_estado, '')), ''), 'todos');
    SET p_q          = NULLIF(TRIM(IFNULL(p_q, '')), '');
    SET p_pagina     = GREATEST(IFNULL(p_pagina, 1), 1);
    SET p_por_pagina = LEAST(GREATEST(IFNULL(p_por_pagina, 20), 1), 100);
    SET v_offset     = (p_pagina - 1) * p_por_pagina;
    IF p_id_tecnico IS NOT NULL AND p_id_tecnico <= 0 THEN SET p_id_tecnico = NULL; END IF;

    IF p_estado IS NOT NULL AND p_estado NOT IN ('borrador', 'programada', 'en_ejecucion', 'finalizada', 'anulada') THEN
        SELECT 1 AS IdTipoMensaje, 'El estado del filtro no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT IFNULL(SUM(e.estado = 'programada'), 0)   AS programadas,
           IFNULL(SUM(e.estado = 'en_ejecucion'), 0) AS en_ejecucion,
           IFNULL(SUM(e.estado = 'finalizada'), 0)   AS finalizadas,
           IFNULL(SUM(e.estado <> 'anulada' AND e.creado_en >= DATE_FORMAT(CURDATE(), '%Y-%m-01')), 0) AS este_mes_totales
    FROM evaluacion e
    WHERE e.eliminado_en IS NULL;

    SELECT e.id_evaluacion, e.numero_evaluacion, e.id_rq, r.numero AS numero_rq,
           e.id_cliente, c.razon_social AS cliente, c.ruc,
           e.id_sede, sc.nombre AS nombre_sede,
           (SELECT COUNT(*) FROM evaluacion_equipo ee WHERE ee.id_evaluacion = e.id_evaluacion AND ee.eliminado_en IS NULL) AS cantidad_equipos,
           e.recojo_equipos,
           e.id_tecnico_responsable AS id_tecnico,
           TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))) AS tecnico,
           e.id_tecnico_apoyo,
           NULLIF(TRIM(CONCAT(IFNULL(ua.nombre, ''), ' ', IFNULL(ua.apellido, ''))), '') AS tecnico_apoyo,
           e.fecha_evaluacion, e.estado, e.emitido_en AS fecha_emision
    FROM evaluacion e
    LEFT JOIN requerimiento r ON r.id_requerimiento = e.id_rq
    LEFT JOIN cliente c       ON c.id_cliente = e.id_cliente
    LEFT JOIN sede_cliente sc ON sc.id_sede = e.id_sede
    LEFT JOIN usuario ut      ON ut.id_usuario = e.id_tecnico_responsable
    LEFT JOIN usuario ua      ON ua.id_usuario = e.id_tecnico_apoyo
    WHERE e.eliminado_en IS NULL
      AND (p_estado IS NULL OR e.estado = p_estado)
      AND (p_id_tecnico IS NULL OR e.id_tecnico_responsable = p_id_tecnico OR e.id_tecnico_apoyo = p_id_tecnico)
      AND (p_recojo IS NULL OR e.recojo_equipos = p_recojo)
      AND (p_desde IS NULL OR e.fecha_evaluacion >= p_desde)
      AND (p_hasta IS NULL OR e.fecha_evaluacion <= p_hasta)
      AND (p_q IS NULL OR e.numero_evaluacion LIKE CONCAT('%', p_q, '%') OR r.numero LIKE CONCAT('%', p_q, '%')
           OR c.razon_social LIKE CONCAT('%', p_q, '%') OR c.ruc LIKE CONCAT('%', p_q, '%'))
    ORDER BY (e.fecha_evaluacion IS NULL), e.fecha_evaluacion DESC, e.id_evaluacion DESC
    LIMIT v_offset, p_por_pagina;

    SELECT COUNT(*) AS total
    FROM evaluacion e
    LEFT JOIN requerimiento r ON r.id_requerimiento = e.id_rq
    LEFT JOIN cliente c       ON c.id_cliente = e.id_cliente
    WHERE e.eliminado_en IS NULL
      AND (p_estado IS NULL OR e.estado = p_estado)
      AND (p_id_tecnico IS NULL OR e.id_tecnico_responsable = p_id_tecnico OR e.id_tecnico_apoyo = p_id_tecnico)
      AND (p_recojo IS NULL OR e.recojo_equipos = p_recojo)
      AND (p_desde IS NULL OR e.fecha_evaluacion >= p_desde)
      AND (p_hasta IS NULL OR e.fecha_evaluacion <= p_hasta)
      AND (p_q IS NULL OR e.numero_evaluacion LIKE CONCAT('%', p_q, '%') OR r.numero LIKE CONCAT('%', p_q, '%')
           OR c.razon_social LIKE CONCAT('%', p_q, '%') OR c.ruc LIKE CONCAT('%', p_q, '%'));
END$$

DELIMITER ;
