-- ============================================================
-- SP_GuardarTipoSuministro  (#4482 · Maestros · Suministros · escritura)
-- Crea o edita un Tipo de Suministro (tabla_maestra TIPO_SUMINISTRO, IdMaestro 72) y sus tipos de servicio base (migración 147).
-- Los tipos de servicio base son fijos (catálogo TIPO_SERVICIO): lo que se crea aquí son combinaciones de ellos.
--   p_id_tipo = 0: crea. Exige p_nombre, p_codigo (lo arma la API desde el nombre) y p_clase (servicio, equipo, instrumento o pesa).
--   p_id_tipo > 0: edita (Num1 del tipo). p_nombre NULL = no cambia el nombre. El código y la clase no cambian.
--   p_tipos: arreglo JSON de Num1 de TIPO_SERVICIO, ej. [1, 3]. NULL = no tocar (al crear = sin tipos).
--            Clase servicio: al menos uno. Otra clase: debe venir vacío.
-- Acción catalogo_suministro. Auditoría en auditoria_evento (entidad tipo_suministro).
-- Resultados: 1 mensaje · 2 tipo (id, codigo, nombre, clase).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarTipoSuministro;

DELIMITER $$

CREATE PROCEDURE SP_GuardarTipoSuministro(
    IN p_id_usuario BIGINT,
    IN p_id_tipo    INT,
    IN p_nombre     VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_codigo     VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_clase      VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipos      JSON
)
proc: BEGIN
    DECLARE v_id          INT DEFAULT NULL;
    DECLARE v_codigo      VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre_ant  VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase       VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre      VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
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

    IF FN_PermisoAccion(p_id_usuario, 'catalogo_suministro') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para crear o editar tipos de suministro.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_nombre = NULLIF(TRIM(p_nombre), '');

    IF IFNULL(p_id_tipo, 0) > 0 THEN
        SELECT Num1, String2, String1, String3 INTO v_id, v_codigo, v_nombre_ant, v_clase
        FROM tabla_maestra WHERE IdMaestro = 72 AND IdEmpresa = 1 AND Num1 = p_id_tipo AND eliminado_en IS NULL
        LIMIT 1;
        IF v_id IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Tipo de suministro no encontrado.' AS Mensaje; LEAVE proc;
        END IF;
        IF v_nombre IS NOT NULL AND EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 72 AND IdEmpresa = 1
                                              AND eliminado_en IS NULL AND String1 = v_nombre AND Num1 <> v_id) THEN
            SELECT 1 AS IdTipoMensaje, CONCAT('Ya existe el tipo "', v_nombre, '".') AS Mensaje; LEAVE proc;
        END IF;
    ELSE
        SET v_codigo = NULLIF(TRIM(p_codigo), '');
        SET v_clase  = LOWER(NULLIF(TRIM(p_clase), ''));
        IF v_nombre IS NULL OR v_codigo IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'El nombre del tipo es obligatorio.' AS Mensaje; LEAVE proc;
        END IF;
        IF v_clase IS NULL OR NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 71 AND IdEmpresa = 1 AND String2 = v_clase) THEN
            SELECT 1 AS IdTipoMensaje, 'Indique la clase (servicio, equipo, instrumento o pesa) del nuevo tipo.' AS Mensaje; LEAVE proc;
        END IF;
        IF EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 72 AND IdEmpresa = 1 AND eliminado_en IS NULL
                     AND (String1 = v_nombre OR String2 = v_codigo)) THEN
            SELECT 1 AS IdTipoMensaje, CONCAT('Ya existe el tipo "', v_nombre, '".') AS Mensaje; LEAVE proc;
        END IF;
    END IF;

    -- Tipos de servicio base
    IF p_tipos IS NOT NULL THEN
        IF JSON_VALID(p_tipos) = 0 OR JSON_TYPE(p_tipos) <> 'ARRAY' THEN
            SELECT 1 AS IdTipoMensaje, 'Los tipos de servicio deben enviarse como una lista.' AS Mensaje; LEAVE proc;
        END IF;
        SELECT MAX(IdMaestro) INTO v_ids_maestro FROM tabla_maestra WHERE Descripcion = 'TIPO_SERVICIO' AND IdEmpresa = 1;
        SELECT COUNT(DISTINCT j.id),
               COUNT(DISTINCT IF(EXISTS (SELECT 1 FROM tabla_maestra ts WHERE ts.IdMaestro = v_ids_maestro AND ts.IdEmpresa = 1
                                           AND ts.Num1 = j.id AND ts.eliminado_en IS NULL), j.id, NULL))
          INTO v_n, v_validos
        FROM JSON_TABLE(p_tipos, '$[*]' COLUMNS (id INT PATH '$')) j
        WHERE j.id IS NOT NULL;
        IF v_validos < v_n THEN
            SELECT 1 AS IdTipoMensaje, 'Hay tipos de servicio que no pertenecen al catálogo de tipos de servicio base.' AS Mensaje; LEAVE proc;
        END IF;
        IF v_n > 0 AND IFNULL(v_clase, '') NOT IN ('', 'servicio') THEN
            SELECT 1 AS IdTipoMensaje, 'Solo los tipos de la clase Servicio se vinculan con tipos de servicio base.' AS Mensaje; LEAVE proc;
        END IF;
    END IF;
    IF v_clase = 'servicio' AND IFNULL(v_n, 0) = 0 AND (p_tipos IS NOT NULL OR v_id IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Seleccione al menos un tipo de servicio base para el tipo.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    IF v_id IS NULL THEN
        SELECT IFNULL(MAX(Num1), 0) + 1 INTO v_id FROM tabla_maestra WHERE IdMaestro = 72 AND IdEmpresa = 1 FOR UPDATE;
        INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3, creado_en, creado_por)
        VALUES (1, 72, 'TIPO_SUMINISTRO', v_id, v_nombre, v_codigo, v_clase, NOW(), p_id_usuario);
    ELSEIF v_nombre IS NOT NULL AND NOT (v_nombre <=> v_nombre_ant) THEN
        UPDATE tabla_maestra SET String1 = v_nombre, modificado_por = p_id_usuario
        WHERE IdMaestro = 72 AND IdEmpresa = 1 AND Num1 = v_id AND eliminado_en IS NULL;
    END IF;

    SELECT GROUP_CONCAT(id_tipo_servicio ORDER BY id_tipo_servicio) INTO v_antes
    FROM tipo_suministro_tipo_servicio WHERE id_tipo_suministro = v_id;

    IF p_tipos IS NOT NULL THEN
        DELETE FROM tipo_suministro_tipo_servicio WHERE id_tipo_suministro = v_id;
        INSERT INTO tipo_suministro_tipo_servicio (id_tipo_suministro, id_tipo_servicio, creado_por)
        SELECT DISTINCT v_id, j.id, p_id_usuario
        FROM JSON_TABLE(p_tipos, '$[*]' COLUMNS (id INT PATH '$')) j
        WHERE j.id IS NOT NULL;
    END IF;

    SELECT GROUP_CONCAT(id_tipo_servicio ORDER BY id_tipo_servicio) INTO v_despues
    FROM tipo_suministro_tipo_servicio WHERE id_tipo_suministro = v_id;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    SELECT 'tipo_suministro', v_id, IF(p_id_tipo > 0, 'editar', 'crear'), NULL, NULL,
           CONCAT('Tipo de suministro ', tm.String1, ': tipos de servicio base ',
                  IFNULL((SELECT GROUP_CONCAT(ts.String1 ORDER BY ts.Num1 SEPARATOR ', ')
                          FROM tipo_suministro_tipo_servicio tt
                          JOIN tabla_maestra ts ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = tt.id_tipo_servicio
                               AND ts.IdMaestro = (SELECT MAX(x.IdMaestro) FROM tabla_maestra x WHERE x.Descripcion = 'TIPO_SERVICIO' AND x.IdEmpresa = 1)
                          WHERE tt.id_tipo_suministro = v_id), 'ninguno'), '.'),
           p_id_usuario, NOW(),
           JSON_OBJECT('nombreAntes', v_nombre_ant, 'nombre', tm.String1, 'antes', IFNULL(v_antes, ''), 'despues', IFNULL(v_despues, ''))
    FROM tabla_maestra tm WHERE tm.IdMaestro = 72 AND tm.IdEmpresa = 1 AND tm.Num1 = v_id AND tm.eliminado_en IS NULL
    LIMIT 1;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(p_id_tipo > 0, 'Tipo de suministro actualizado.', 'Tipo de suministro creado.') AS Mensaje;
    SELECT tm.Num1 AS id, tm.String2 AS codigo, tm.String1 AS nombre, tm.String3 AS clase
    FROM tabla_maestra tm WHERE tm.IdMaestro = 72 AND tm.IdEmpresa = 1 AND tm.Num1 = v_id AND tm.eliminado_en IS NULL
    LIMIT 1;
END$$

DELIMITER ;
