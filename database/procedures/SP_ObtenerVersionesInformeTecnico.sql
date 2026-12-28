-- ============================================================
-- SP_ObtenerVersionesInformeTecnico  (#4522 Versiones del informe técnico original · lectura)
-- Acceso: el mismo del detalle (SP_ArmarBaseInformeAcceso: rt_bandeja con el informe en su alcance, o precot_ver de Comercial, solo lectura).
-- version 1 = lo que dejó el técnico (si el supervisor aún no editó, es el informe tal cual: se arma en el momento con FN_InstantaneaInformeTecnico).
-- version 2 = la del supervisor (las tablas vivas; existe solo si el supervisor guardó cambios).
-- p_version: NULL = solo el resumen · 1 o 2 = además la foto JSON de esa versión.
-- puede_editar_original: rt_editar, acceso de Servicio Técnico y el informe en pendiente_revision, en_revision u observado.
-- Resultados: 1 mensaje; 2 resumen (version_actual, tiene_v1, tiene_v2, editado_por, editado_por_nombre, editado_en, puede_editar_original);
--             3 solo con p_version (version, es_version_actual, datos_json).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerVersionesInformeTecnico;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerVersionesInformeTecnico(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT,
    IN p_version    TINYINT
)
proc: BEGIN
    DECLARE v_acceso   VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_existe   INT DEFAULT 0;
    DECLARE v_estado   VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tiene_v2 TINYINT DEFAULT 0;
    DECLARE v_editar   TINYINT DEFAULT 0;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 AND FN_PermisoAccion(p_id_usuario, 'precot_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_version IS NOT NULL AND p_version NOT IN (1, 2) THEN
        SELECT 1 AS IdTipoMensaje, 'Versión no válida: use 1 (técnico) o 2 (supervisor).' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformeAcceso(p_id_usuario, IFNULL(p_id_informe, 0), v_acceso);
    SELECT COUNT(*) INTO v_existe FROM tmp_rt_base;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT estado INTO v_estado FROM informe_tecnico WHERE id_informe = p_id_informe;
    SET v_tiene_v2 = IF(EXISTS (SELECT 1 FROM informe_version WHERE id_informe = p_id_informe AND version = 2), 1, 0);
    IF p_version = 2 AND v_tiene_v2 = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no tiene versión del supervisor: aún no se editó.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_editar = IF(v_acceso = 'rt' AND FN_PermisoAccion(p_id_usuario, 'rt_editar') = 1
                      AND v_estado IN ('pendiente_revision', 'en_revision', 'observado'), 1, 0);

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT IF(v_tiene_v2 = 1, 2, 1)                                                   AS version_actual,
           1                                                                          AS tiene_v1,
           v_tiene_v2                                                                 AS tiene_v2,
           v2.editado_por,
           NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS editado_por_nombre,
           v2.editado_en,
           v_editar                                                                   AS puede_editar_original
    FROM (SELECT 1 AS x) d
    LEFT JOIN informe_version v2 ON v2.id_informe = p_id_informe AND v2.version = 2
    LEFT JOIN usuario u ON u.id_usuario = v2.editado_por;

    IF p_version IS NOT NULL THEN
        SELECT p_version                                                         AS version,
               IF(p_version = IF(v_tiene_v2 = 1, 2, 1), 1, 0)                    AS es_version_actual,
               CASE WHEN p_version = 2 THEN (SELECT datos_json FROM informe_version WHERE id_informe = p_id_informe AND version = 2)
                    ELSE IFNULL((SELECT datos_json FROM informe_version WHERE id_informe = p_id_informe AND version = 1),
                                FN_InstantaneaInformeTecnico(p_id_informe)) END  AS datos_json;
    END IF;
END$$

DELIMITER ;
