-- ============================================================
-- SP_MarcarChecklistSalidaMovil  (App Mobile HU-04)
-- El técnico confirma (o desmarca) un ítem manual del checklist de pre-salida.
--   p_codigo: expediente | epp | materiales | herramientas | pesas_patron  (lista blanca)
-- Solo mientras la OS siga programada/reprogramada y desde el día programado (SP_ObtenerSalidaHabilitadaMovil).
-- Deja registro en auditoria_evento.
-- Programación parcial (FN_OsPorVisitas = 1): p_id_programacion = la visita (sin valor, la del técnico de hoy). El ítem es de esa visita
--   (checklist_presalida_os.id_programacion): cada visita hace su propio checklist. Estado y fecha son los de la visita.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_MarcarChecklistSalidaMovil;

DELIMITER $$

CREATE PROCEDURE SP_MarcarChecklistSalidaMovil(
    IN p_id_usuario      BIGINT,
    IN p_id_os           BIGINT,
    IN p_codigo          VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_confirmado      TINYINT,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_prog       BIGINT DEFAULT NULL;
    DECLARE v_prog_msg   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_fecha_prog DATE DEFAULT NULL;
    DECLARE v_estado   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id       BIGINT;
    DECLARE v_anterior TINYINT DEFAULT 0;
    DECLARE v_nombre   VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_salida_ok  TINYINT DEFAULT 1;
    DECLARE v_salida_msg VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_nombre = CASE p_codigo
                       WHEN 'expediente'   THEN 'Expediente revisado'
                       WHEN 'epp'          THEN 'EPP revisado'
                       WHEN 'materiales'   THEN 'Materiales e insumos'
                       WHEN 'herramientas' THEN 'Herramientas listas'
                       WHEN 'pesas_patron' THEN 'Pesas patrón asignadas'
                   END;

    IF v_nombre IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Ítem del checklist no válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.estado INTO v_estado
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op
                       WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
    FOR UPDATE;

    IF v_estado IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Visita (programación parcial): su estado de campo y su fecha mandan
    SET v_prog = p_id_programacion;
    CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 0, 0, v_prog, v_prog_msg);
    IF v_prog_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_prog_msg AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_prog IS NOT NULL THEN
        SELECT pr.estado_campo, pr.fecha_ejecucion INTO v_estado, v_fecha_prog
        FROM programacion pr WHERE pr.id_programacion = v_prog;
    END IF;

    IF v_estado NOT IN ('programada', 'reprogramada') THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El traslado ya se inició: el checklist ya no se puede cambiar.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- La salida se valida solo desde el día programado (de la visita, si la OS va por visitas)
    IF v_prog IS NOT NULL THEN
        IF v_fecha_prog > DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR) THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT('Aún no es el día de la visita. Podrás validar la salida el ', DATE_FORMAT(v_fecha_prog, '%d/%m/%Y'), '.') AS Mensaje;
            LEAVE proc;
        END IF;
    ELSE
        CALL SP_ObtenerSalidaHabilitadaMovil(p_id_os, v_salida_ok, v_salida_msg);
        IF v_salida_ok = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, v_salida_msg AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    SELECT c.id_checklist, c.confirmado INTO v_id, v_anterior
    FROM   checklist_presalida_os c
    WHERE  c.id_os = p_id_os AND c.codigo = p_codigo AND c.eliminado_en IS NULL AND c.id_programacion <=> v_prog
    ORDER BY c.id_checklist DESC LIMIT 1;

    IF v_id IS NULL THEN
        INSERT INTO checklist_presalida_os (id_os, id_programacion, codigo, confirmado, confirmado_por, confirmado_en, creado_por)
        VALUES (p_id_os, v_prog, p_codigo, IF(p_confirmado = 1, 1, 0),
                IF(p_confirmado = 1, p_id_usuario, NULL), IF(p_confirmado = 1, NOW(), NULL), p_id_usuario);
    ELSE
        UPDATE checklist_presalida_os
        SET    confirmado     = IF(p_confirmado = 1, 1, 0),
               confirmado_por = IF(p_confirmado = 1, p_id_usuario, NULL),
               confirmado_en  = IF(p_confirmado = 1, NOW(), NULL),
               modificado_por = p_id_usuario
        WHERE  id_checklist = v_id;
    END IF;

    IF IFNULL(v_anterior, 0) <> IF(p_confirmado = 1, 1, 0) THEN
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en)
        VALUES ('orden_servicio', p_id_os, 'checklist_salida',
                IF(IFNULL(v_anterior, 0) = 1, 'conforme', 'pendiente'),
                IF(p_confirmado = 1, 'conforme', 'pendiente'),
                CONCAT(v_nombre, IF(p_confirmado = 1, ': confirmado por el técnico.', ': desmarcado por el técnico.')),
                p_id_usuario, NOW());
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT(v_nombre, IF(p_confirmado = 1, ' confirmado.', ' desmarcado.')) AS Mensaje;
END$$

DELIMITER ;
