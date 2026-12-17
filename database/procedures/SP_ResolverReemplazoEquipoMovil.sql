-- ============================================================
-- SP_ResolverReemplazoEquipoMovil  (App Mobile — Jefatura aprueba o rechaza el reemplazo de un equipo de la OS · escritura)
--   Solo el encargado del área de la RQ o la supervisión general (SP_ResolverAprobadorMovil).
--   Al aprobar, el equipo escaneado ocupa el lugar del equipo del objetivo (no se suma un objetivo), siempre que no esté finalizado ni tenga informe generado.
--   Si ya tenía trabajo (iniciado, ingreso, fotos, ensayos…) EMPIEZA DE CERO: lo del equipo anterior se da de baja (soft delete) y el objetivo pasa a una fila
--   nueva "por iniciar", para que nada guardado sin señal en el teléfono con el id anterior caiga en el equipo nuevo.
--   Rechazar exige un motivo. Se notifica a los técnicos de la OS y queda en la auditoría.
--   Programación parcial: las programaciones activas de la OS que tenían el equipo anterior pasan a tener el nuevo (programacion_equipo).
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverReemplazoEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverReemplazoEquipoMovil(
    IN p_id_jefe      BIGINT,
    IN p_id_solicitud BIGINT,
    IN p_aprobar      TINYINT,
    IN p_comentario   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_jefe        VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_area_jefe   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_general     TINYINT DEFAULT 0;
    DECLARE v_id_os       BIGINT DEFAULT NULL;
    DECLARE v_numero      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_principal   BIGINT DEFAULT NULL;
    DECLARE v_area_os     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_obj      BIGINT DEFAULT NULL;
    DECLARE v_id_ant      BIGINT DEFAULT NULL;
    DECLARE v_id_nuevo    BIGINT DEFAULT NULL;
    DECLARE v_id_tecnico  BIGINT DEFAULT NULL;
    DECLARE v_cod_ant     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cod_nuevo   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_vigente     TINYINT DEFAULT 0;
    DECLARE v_activo      TINYINT DEFAULT 0;
    DECLARE v_dup         BIGINT DEFAULT NULL;
    DECLARE v_id_dest     BIGINT DEFAULT NULL;
    DECLARE v_com         VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aprobar     TINYINT DEFAULT 0;
    DECLARE v_empezado    TINYINT DEFAULT 0;
    DECLARE v_nuevo       VARCHAR(12)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_aprobar = IF(IFNULL(p_aprobar, 0) = 1, 1, 0);
    SET v_com     = NULLIF(TRIM(IFNULL(p_comentario, '')), '');
    SET v_nuevo   = IF(v_aprobar = 1, 'aprobada', 'rechazada');

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_jefe
    FROM   usuario u WHERE u.id_usuario = p_id_jefe AND u.eliminado_en IS NULL AND u.estado = 'activo';
    IF v_jefe IS NOT NULL THEN
        CALL SP_ResolverAprobadorMovil(p_id_jefe, v_area_jefe, v_general);
        SET v_general = IFNULL(v_general, 0);
    END IF;
    IF v_jefe IS NULL OR (v_area_jefe IS NULL AND v_general = 0) THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el encargado del área puede resolver el reemplazo de equipos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_aprobar = 0 AND (v_com IS NULL OR CHAR_LENGTH(v_com) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo por el que no autorizas el reemplazo.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT MAX(r.id_os) INTO v_id_os FROM reemplazo_equipo_os r WHERE r.id_solicitud = p_id_solicitud AND r.eliminado_en IS NULL;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'No se encontró la solicitud de reemplazo.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.numero, os.estado, os.id_tecnico_principal INTO v_numero, v_estado_os, v_principal
    FROM   orden_servicio os WHERE os.id_os = v_id_os AND os.eliminado_en IS NULL
    FOR UPDATE;
    IF v_numero IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Orden de servicio no encontrada.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT r.estado, r.id_os_equipo, r.id_equipo_anterior, r.id_equipo_nuevo, r.id_tecnico
    INTO   v_estado, v_id_obj, v_id_ant, v_id_nuevo, v_id_tecnico
    FROM   reemplazo_equipo_os r WHERE r.id_solicitud = p_id_solicitud AND r.eliminado_en IS NULL
    FOR UPDATE;
    IF v_estado <> 'pendiente' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta solicitud ya la resolvió otra persona.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_area_os = (SELECT asr.area_usuario
                     FROM   orden_servicio os
                     JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                     JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                     JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                     WHERE  os.id_os = v_id_os LIMIT 1);
    IF v_general = 0 AND v_area_os IS NOT NULL AND v_area_os <> v_area_jefe THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Este servicio no es de tu área: lo autoriza el encargado del área indicada en la RQ.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_cod_ant   = (SELECT codigo_tw FROM equipo_cliente WHERE id_equipo = v_id_ant);
    SET v_cod_nuevo = (SELECT codigo_tw FROM equipo_cliente WHERE id_equipo = v_id_nuevo);

    IF v_aprobar = 1 THEN
        IF v_estado_os IN ('finalizada', 'anulada') THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'El servicio ya está cerrado: rechaza la solicitud.' AS Mensaje;
            LEAVE proc;
        END IF;
        SELECT IF(COUNT(*) > 0, 1, 0) INTO v_vigente
        FROM   os_equipo oe
        WHERE  oe.id = v_id_obj AND oe.id_os = v_id_os AND oe.eliminado_en IS NULL AND oe.id_equipo = v_id_ant
          AND  IFNULL(oe.estado_ejecucion, 'pendiente') <> 'ejecutado'
          AND  NOT EXISTS (SELECT 1 FROM informe_tecnico it WHERE it.id_os = v_id_os AND it.id_equipo = v_id_ant AND it.generado_en IS NOT NULL AND it.eliminado_en IS NULL);
        IF v_vigente = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'El objetivo ya se finalizó o cambió de equipo: ya no se puede reemplazar, rechaza la solicitud.' AS Mensaje;
            LEAVE proc;
        END IF;
        SELECT IF(COUNT(*) > 0, 1, 0) INTO v_activo
        FROM   equipo_cliente ec
        WHERE  ec.id_equipo = v_id_nuevo AND ec.SoftDelete = 0
          AND  IF(ec.es_activo = 0 OR ec.estado = 'inactivo' OR ec.estado_operativo = 'evaluacion', 0, 1) = 1
          -- un equipo en borrador solo vale si es el equipo nuevo que el técnico registró en esta misma OS
          AND  (IFNULL(ec.estado, '') <> 'borrador' OR (ec.registrado_en_campo = 1 AND ec.id_os_registro = v_id_os));
        IF v_activo = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT(IFNULL(v_cod_nuevo, 'El equipo escaneado'), ' ya no está activo: rechaza la solicitud.') AS Mensaje;
            LEAVE proc;
        END IF;

        -- ¿El objetivo ya tenía algo registrado con el equipo anterior?
        SELECT IF(IFNULL(oe.estado_ejecucion, 'pendiente') <> 'pendiente' OR oe.iniciado_utc IS NOT NULL
                  OR EXISTS (SELECT 1 FROM os_equipo_ingreso i WHERE i.id_os_equipo = oe.id)
                  OR EXISTS (SELECT 1 FROM informe_tecnico it WHERE it.id_os = v_id_os AND it.id_equipo = v_id_ant AND it.eliminado_en IS NULL)
                  OR EXISTS (SELECT 1 FROM evidencia_fotografica f WHERE f.id_os = v_id_os AND f.id_equipo = v_id_ant AND f.eliminado_en IS NULL), 1, 0)
        INTO   v_empezado
        FROM   os_equipo oe WHERE oe.id = v_id_obj;

        -- Empieza de cero: lo del equipo anterior en esta OS deja de contar (queda en la base, dado de baja)
        UPDATE informe_tecnico SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE evidencia_fotografica SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE variable_ambiental SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE repuesto_instalado SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE os_equipo_observacion SET eliminado_en = NOW() WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE lectura_informe_fisico_movil SET eliminado_en = NOW() WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE os_equipo_ingreso SET eliminado_en = NOW() WHERE id_os_equipo = v_id_obj AND eliminado_en IS NULL;
        DELETE FROM os_equipo_etapa WHERE id_os = v_id_os AND id_equipo = v_id_ant;     -- clave única: si ese equipo volviera, empieza limpio
        UPDATE ticket_metrologia SET estado = 'cancelado', modificado_en = NOW() WHERE id_os = v_id_os AND id_equipo = v_id_ant AND estado = 'solicitado' AND eliminado_en IS NULL;

        SELECT oe.id INTO v_dup FROM os_equipo oe
        WHERE  oe.id_os = v_id_os AND oe.id_equipo = v_id_nuevo AND oe.eliminado_en IS NULL AND oe.id <> v_id_obj LIMIT 1;
        IF v_dup IS NOT NULL THEN
            -- el equipo ya tenía una fila (oculta) en esta OS: se deja visible y el objetivo reemplazado sale de la OS
            UPDATE os_equipo SET ingresado_en_campo = 1 WHERE id = v_dup;
            UPDATE os_equipo SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id = v_id_obj;
            SET v_id_dest = v_dup;
        ELSEIF v_empezado = 1 THEN
            -- Objetivo nuevo en el mismo lugar de la lista, "por iniciar"
            INSERT INTO os_equipo (id_os, id_equipo, id_tipo_intervencion, orden, ingresado_en_campo, estado_ejecucion, creado_por)
            SELECT oe.id_os, v_id_nuevo, oe.id_tipo_intervencion, IFNULL(oe.orden, oe.id), 1, 'pendiente', p_id_jefe
            FROM   os_equipo oe WHERE oe.id = v_id_obj;
            SET v_id_dest = LAST_INSERT_ID();
            UPDATE os_concepto_equipo SET id_os_equipo = v_id_dest WHERE id_os_equipo = v_id_obj AND eliminado_en IS NULL;
            UPDATE os_equipo SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id = v_id_obj;
        ELSE
            UPDATE os_equipo SET id_equipo = v_id_nuevo, ingresado_en_campo = 1 WHERE id = v_id_obj;
            SET v_id_dest = v_id_obj;
        END IF;

        -- Programación parcial: las visitas (activas) que tenían el equipo reemplazado pasan a tener el nuevo
        UPDATE programacion_equipo pe
        JOIN   programacion pr ON pr.id_programacion = pe.id_programacion AND pr.id_os = v_id_os
                              AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
        SET    pe.id_equipo = v_id_nuevo, pe.modificado_por = p_id_jefe
        WHERE  pe.id_equipo = v_id_ant AND pe.eliminado_en IS NULL
          AND  NOT EXISTS (SELECT 1 FROM (SELECT px.id_programacion FROM programacion_equipo px
                                          WHERE px.id_equipo = v_id_nuevo AND px.eliminado_en IS NULL) y
                           WHERE y.id_programacion = pe.id_programacion);
    END IF;

    UPDATE reemplazo_equipo_os
    SET    estado = v_nuevo, id_jefe = p_id_jefe, resuelto_en = NOW(), comentario = v_com, modificado_por = p_id_jefe
    WHERE  id_solicitud = p_id_solicitud;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT d.id_usuario, 5,
           IF(v_aprobar = 1, 'Reemplazo de equipo aprobado', 'Reemplazo de equipo rechazado'),
           LEFT(CONCAT(v_numero, ' · ', v_jefe,
                       IF(v_aprobar = 1,
                          CONCAT(' aprobó el cambio: ', IFNULL(v_cod_nuevo, 'el equipo escaneado'), ' ocupa el lugar de ', IFNULL(v_cod_ant, 'ese equipo'), '.'),
                          CONCAT(' no aprobó cambiar ', IFNULL(v_cod_ant, 'el equipo'), ' por ', IFNULL(v_cod_nuevo, 'el escaneado'), '.')),
                       IF(v_com IS NULL, '', CONCAT(IF(v_aprobar = 1, ' Comentario: ', ' Motivo: '), v_com))), 3000),
           'orden_servicio', v_id_os, NOW(), p_id_jefe
    FROM (
        SELECT v_id_tecnico AS id_usuario FROM DUAL
        UNION
        SELECT v_principal FROM DUAL WHERE v_principal IS NOT NULL
        UNION
        SELECT op.id_usuario FROM os_personal op WHERE op.id_os = v_id_os AND op.eliminado_en IS NULL
    ) d;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('os_equipo', IFNULL(v_id_dest, v_id_obj), IF(v_aprobar = 1, 'reemplazar_equipo_objetivo', 'rechazar_reemplazo_equipo'), v_cod_ant, v_cod_nuevo,
            LEFT(CONCAT(v_jefe, IF(v_aprobar = 1, ' aprobó', ' no aprobó'), ' cambiar ', IFNULL(v_cod_ant, 'el equipo'), ' por ', IFNULL(v_cod_nuevo, 'el escaneado'), ' en ', v_numero), 300),
            p_id_jefe, NOW(), JSON_OBJECT('id_solicitud', p_id_solicitud, 'id_os', v_id_os, 'comentario', v_com));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_aprobar = 1, 'Reemplazo aprobado: el equipo ya se cambió en la OS.', 'Reemplazo no autorizado.') AS Mensaje;
END$$

DELIMITER ;
