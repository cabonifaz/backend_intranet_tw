-- M18 Evaluaciones (HU-102) Equipos del cliente (maestro equipo_cliente, activos) para la ficha. Filtros opcionales: sede y texto
-- (código TW, serie, código del cliente, marca, modelo). equipo_cliente no tiene nombre ni tipo: los dos salen de la clasificación
-- (catálogo 71). en_otra_evaluacion = 1 si ya está en otra evaluación activa (borrador, programada o en ejecución); p_id_evaluacion
-- excluye la propia al editar. Acceso: evaluacion_gestionar. Resultados: 1 mensaje, 2 equipos.
DROP PROCEDURE IF EXISTS SP_ObtenerEquiposClienteEvaluacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerEquiposClienteEvaluacion(
    IN p_id_usuario    BIGINT,
    IN p_id_cliente    BIGINT,
    IN p_id_sede       BIGINT,
    IN p_q             VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_evaluacion BIGINT
)
proc: BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para registrar evaluaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM cliente WHERE id_cliente = p_id_cliente) THEN
        SELECT 1 AS IdTipoMensaje, 'El cliente no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET p_q = NULLIF(TRIM(IFNULL(p_q, '')), '');

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT ec.id_equipo,
           ec.codigo_tw                                AS numero,
           COALESCE(tc.String1, ec.clasificacion)      AS nombre,
           COALESCE(tc.String1, ec.clasificacion)      AS tipo,
           ec.clasificacion,
           ec.marca, ec.modelo,
           ec.num_serie                                AS serie,
           ec.codigo_cliente,
           ec.id_sede,
           sc.nombre                                   AS sede,
           ec.estado_operativo,
           IF(EXISTS (SELECT 1 FROM evaluacion_equipo ee
                      JOIN evaluacion ev ON ev.id_evaluacion = ee.id_evaluacion
                      WHERE ee.id_equipo = ec.id_equipo AND ee.eliminado_en IS NULL AND ev.eliminado_en IS NULL
                        AND ev.estado IN ('borrador', 'programada', 'en_ejecucion')
                        AND ev.id_evaluacion <> IFNULL(p_id_evaluacion, 0)), 1, 0) AS en_otra_evaluacion
    FROM equipo_cliente ec
    LEFT JOIN sede_cliente sc  ON sc.id_sede = ec.id_sede
    LEFT JOIN tabla_maestra tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
    WHERE ec.id_cliente = p_id_cliente AND ec.SoftDelete = 0 AND ec.estado = 'activo'
      AND (p_id_sede IS NULL OR p_id_sede <= 0 OR ec.id_sede = p_id_sede)
      AND (p_q IS NULL
           OR ec.codigo_tw LIKE CONCAT('%', p_q, '%') OR ec.num_serie LIKE CONCAT('%', p_q, '%')
           OR ec.codigo_cliente LIKE CONCAT('%', p_q, '%') OR ec.marca LIKE CONCAT('%', p_q, '%')
           OR ec.modelo LIKE CONCAT('%', p_q, '%') OR tc.String1 LIKE CONCAT('%', p_q, '%'))
    ORDER BY sc.nombre, ec.codigo_tw, ec.id_equipo
    LIMIT 500;
END$$

DELIMITER ;
