-- ============================================================
-- SP_ListarConformidadesOs  (Programación parcial fase 3 · conformidad del cliente POR VISITA · intranet, solo lectura)
-- Una fila por conformidad firmada de la OS (os_constancia con firma), una por visita (programación). Migración 153.
--   Constancia anterior a la migración (id_programacion NULL): si la OS tiene UNA sola programación activa se muestra como esa visita;
--   si no, sale como visita sin programación (id_programacion NULL).
-- Acceso: os_bandeja, os_bandeja_operaciones, os_guardar o seg_bandeja.
-- Resultados: 1 mensaje · 2 conformidades (id_constancia, id_programacion, codigo_programacion, n_visita, fecha_visita, hora_inicio,
--   tecnicos, n_equipos, modo, firmante, firmado_en (Lima), trazos, tiene_firma, tiene_foto, tiene_pdf, generada_en, cerrada_en,
--   envio_estado, envio_destino, envio_en), de la visita más antigua a la más reciente.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarConformidadesOs;

DELIMITER $$

CREATE PROCEDURE SP_ListarConformidadesOs(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_n      INT DEFAULT 0;
    DECLARE v_unica  BIGINT DEFAULT NULL;

    IF FN_PermisoAccion(p_id_usuario, 'os_bandeja') = 0 AND FN_PermisoAccion(p_id_usuario, 'os_bandeja_operaciones') = 0
       AND FN_PermisoAccion(p_id_usuario, 'os_guardar') = 0 AND FN_PermisoAccion(p_id_usuario, 'seg_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las conformidades del servicio.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_os AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT COUNT(*), MAX(id_programacion) INTO v_n, v_unica
    FROM   programacion WHERE id_os = p_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;
    IF v_n <> 1 THEN SET v_unica = NULL; END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT k.id_constancia, pr.id_programacion, pr.codigo AS codigo_programacion,
           IF(pr.id_programacion IS NULL, NULL,
              (SELECT COUNT(*) FROM programacion p2
               WHERE  p2.id_os = p_id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL
                 AND  (p2.fecha_ejecucion, p2.hora_inicio, p2.id_programacion) <= (pr.fecha_ejecucion, pr.hora_inicio, pr.id_programacion))) AS n_visita,
           pr.fecha_ejecucion AS fecha_visita, TIME_FORMAT(pr.hora_inicio, '%H:%i') AS hora_inicio,
           (SELECT GROUP_CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)) ORDER BY (pt.rol = 'principal') DESC, u.nombre SEPARATOR ', ')
            FROM   programacion_tecnico pt JOIN usuario u ON u.id_usuario = pt.id_usuario
            WHERE  pt.id_programacion = pr.id_programacion AND pt.eliminado_en IS NULL) AS tecnicos,
           IF(pr.id_programacion IS NULL, NULL,
              (SELECT COUNT(*) FROM programacion_equipo pe WHERE pe.id_programacion = pr.id_programacion AND pe.eliminado_en IS NULL)) AS n_equipos,
           k.modo, k.firmante_nombre AS firmante, CONVERT_TZ(k.firmado_en, '+00:00', '-05:00') AS firmado_en,
           CAST(k.trazos AS CHAR) AS trazos, IF(k.trazos IS NULL, 0, 1) AS tiene_firma,
           IF(k.ruta_foto IS NULL, 0, 1) AS tiene_foto, IF(k.ruta_pdf IS NULL, 0, 1) AS tiene_pdf,
           CONVERT_TZ(k.generada_en, '+00:00', '-05:00') AS generada_en, CONVERT_TZ(k.cerrada_en, '+00:00', '-05:00') AS cerrada_en,
           k.envio_estado, k.envio_destino, CONVERT_TZ(k.envio_en, '+00:00', '-05:00') AS envio_en
    FROM   os_constancia k
    LEFT JOIN programacion pr ON pr.id_programacion = IFNULL(k.id_programacion, v_unica)
    WHERE  k.id_os = p_id_os AND k.firmado_en IS NOT NULL
    ORDER BY (pr.fecha_ejecucion IS NULL), pr.fecha_ejecucion, pr.hora_inicio, k.id_constancia;
END$$

DELIMITER ;
