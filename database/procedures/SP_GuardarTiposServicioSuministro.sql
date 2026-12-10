-- ============================================================
-- SP_GuardarTiposServicioSuministro  (#4482 · Maestros · Suministros · escritura)
-- Reemplaza los tipos de servicio base vinculados a un suministro (migración 140). Lo llama la API al guardar la ficha,
-- después de SP_GuardarSuministro (antes, con p_solo_validar = 1, para no guardar el suministro si los tipos no son válidos).
--   p_clase: clase del suministro. Solo 'servicio' admite tipos; en otra clase la lista debe venir vacía (y se limpian los vínculos).
--   p_tipos: arreglo JSON de Num1 del catálogo TIPO_SERVICIO vigente, ej. [1, 3]. [] = sin tipos.
--   p_solo_validar = 1: valida la lista sin guardar (p_id_suministro puede ser 0).
-- Acción suministro_guardar. Auditoría con los tipos anteriores y nuevos.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarTiposServicioSuministro;

DELIMITER $$

CREATE PROCEDURE SP_GuardarTiposServicioSuministro(
    IN p_id_usuario    BIGINT,
    IN p_id_suministro BIGINT,
    IN p_clase         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipos         JSON,
    IN p_solo_validar  TINYINT
)
proc: BEGIN
    DECLARE v_ids_maestro INT;
    DECLARE v_n           INT DEFAULT 0;
    DECLARE v_validos     INT DEFAULT 0;
    DECLARE v_antes       VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_despues     VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'suministro_guardar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para guardar suministros.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_tipos IS NULL OR JSON_VALID(p_tipos) = 0 OR JSON_TYPE(p_tipos) <> 'ARRAY' THEN
        SELECT 1 AS IdTipoMensaje, 'Los tipos de servicio deben enviarse como una lista.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(IdMaestro) INTO v_ids_maestro FROM tabla_maestra WHERE Descripcion = 'TIPO_SERVICIO' AND IdEmpresa = 1;

    SELECT COUNT(DISTINCT j.id),
           COUNT(DISTINCT IF(EXISTS (SELECT 1 FROM tabla_maestra ts WHERE ts.IdMaestro = v_ids_maestro AND ts.IdEmpresa = 1
                                       AND ts.Descripcion = 'TIPO_SERVICIO' AND ts.Num1 = j.id AND ts.eliminado_en IS NULL), j.id, NULL))
      INTO v_n, v_validos
    FROM JSON_TABLE(p_tipos, '$[*]' COLUMNS (id INT PATH '$')) j
    WHERE j.id IS NOT NULL;

    IF v_n > 0 AND IFNULL(p_clase, '') <> 'servicio' THEN
        SELECT 1 AS IdTipoMensaje, 'Solo los suministros de clase Servicio se vinculan con tipos de servicio.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_validos < v_n THEN
        SELECT 1 AS IdTipoMensaje, 'Hay tipos de servicio que no pertenecen al catálogo de tipos de servicio base.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_solo_validar, 0) = 1 THEN
        SELECT 2 AS IdTipoMensaje, 'Validado.' AS Mensaje; LEAVE proc;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM suministros WHERE id_suministro = p_id_suministro AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Suministro no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT GROUP_CONCAT(id_tipo_servicio ORDER BY id_tipo_servicio) INTO v_antes
    FROM suministro_tipo_servicio WHERE id_suministro = p_id_suministro;

    START TRANSACTION;

    DELETE FROM suministro_tipo_servicio WHERE id_suministro = p_id_suministro;
    INSERT INTO suministro_tipo_servicio (id_suministro, id_tipo_servicio, creado_por)
    SELECT DISTINCT p_id_suministro, j.id, p_id_usuario
    FROM JSON_TABLE(p_tipos, '$[*]' COLUMNS (id INT PATH '$')) j
    WHERE j.id IS NOT NULL;

    SELECT GROUP_CONCAT(id_tipo_servicio ORDER BY id_tipo_servicio) INTO v_despues
    FROM suministro_tipo_servicio WHERE id_suministro = p_id_suministro;

    IF NOT (v_antes <=> v_despues) THEN
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        SELECT 'suministro', p_id_suministro, 'tipos_servicio', NULL, NULL,
               CONCAT('Suministro ', s.codigo, ': tipos de servicio base ',
                      IFNULL((SELECT GROUP_CONCAT(ts.String1 ORDER BY ts.Num1 SEPARATOR ', ')
                              FROM suministro_tipo_servicio st
                              JOIN tabla_maestra ts ON ts.IdMaestro = v_ids_maestro AND ts.IdEmpresa = 1 AND ts.Num1 = st.id_tipo_servicio
                              WHERE st.id_suministro = p_id_suministro), 'ninguno'), '.'),
               p_id_usuario, NOW(), JSON_OBJECT('antes', IFNULL(v_antes, ''), 'despues', IFNULL(v_despues, ''))
        FROM suministros s WHERE s.id_suministro = p_id_suministro;
    END IF;

    COMMIT;
    SELECT 2 AS IdTipoMensaje, 'Tipos de servicio guardados.' AS Mensaje;
END$$

DELIMITER ;
