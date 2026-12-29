-- M18 Evaluaciones (HU-102) Técnicos para la ficha: usuarios activos de Servicio Técnico que hacen campo (técnicos y jefe /
-- supervisor técnico; sin asistentes). Sirve para el responsable y el apoyo. Acceso: evaluacion_gestionar o evaluacion_bandeja
-- (la bandeja lo usa como filtro). Resultados: 1 mensaje, 2 técnicos.
DROP PROCEDURE IF EXISTS SP_ObtenerTecnicosEvaluacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerTecnicosEvaluacion(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'evaluacion_gestionar') = 0 AND FN_PermisoAccion(p_id_usuario, 'evaluacion_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las evaluaciones.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT u.id_usuario,
           TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) AS nombre,
           COALESCE(c.String1, u.cargo, 'Servicio Técnico')                AS cargo,
           u.cargo                                                         AS codigo_cargo
    FROM usuario u
    LEFT JOIN tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
    WHERE u.eliminado_en IS NULL AND u.estado = 'activo'
      AND u.area = 'servicio_tecnico'
      AND (u.cargo IS NULL OR u.cargo NOT LIKE 'asistente\_%')
    ORDER BY u.nombre, u.apellido;
END$$

DELIMITER ;
