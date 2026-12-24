-- Observación 4515 (18-12-2026, migración 163) — Llamadas automáticas semanales del seguimiento comercial.
-- Lo ejecuta el worker de la API (AccionesAutomaticasSeguimientoWorker), por defecto cada 15 minutos. No valida permisos:
-- es un proceso del sistema. GET_LOCK evita que dos instancias procesen a la vez (la otra sale con ceros).
-- Cada fila de seguimiento_accion_automatica es la llamada de UNA semana, con ventana [inicio_semana, fecha_accion]:
--   1. Cancela las pendientes que ya no aplican: propuesta eliminada o que dejó de estar enviada, seguimiento cerrado,
--      propuesta con orden de compra o responsable inactivo.
--   2. Marca realizada la que ya tiene un seguimiento registrado (cualquier canal) dentro de su ventana.
--   3. Aviso anticipado: si faltan SEGUIMIENTO_DIAS_AVISO_ANTICIPADO días (3) o menos y no hay registro, notifica al comercial
--      responsable una sola vez (clave_alerta seg_auto:<id>:anticipado).
--   4. Vencida: si pasó fecha_accion sin registro queda vencida y se notifica una sola vez (clave_alerta seg_auto:<id>:vencida).
--      Si la fecha pasó hace más de 1 día (el worker estuvo detenido) se marca vencida sin notificar.
-- Notificaciones: modulo_origen seguimiento, tipo_origen recordatorio; prioridad normal (anticipado) o alta (vencida).
-- #4515 extra (24/12/2026, migración 167): las acciones de "Programar acción" (origen manual, SP_ProgramarAccionSeguimiento) usan
--   la misma tabla con ventana [fecha - 1 día, fecha + 1 día]: realizada si hay un seguimiento en la ventana, vencida al pasar
--   fecha + 1 día (con aviso). Su aviso anticipado no sale de aquí sino del worker de recordatorios (seguimiento_recordatorio
--   origen programada); al quedar realizada o cancelada, ese recordatorio pendiente se cancela.
-- p_limite: máximo de avisos de cada tipo por ejecución (NULL o menor a 1 = 200, tope 1000).
-- Resultados: 1 mensaje, 2 avisos, vencidas, realizadas y canceladas.
DROP PROCEDURE IF EXISTS SP_ProcesarAccionesAutomaticasSeguimiento;

DELIMITER $$

CREATE PROCEDURE SP_ProcesarAccionesAutomaticasSeguimiento(
    IN p_limite INT
)
proc: BEGIN
    DECLARE v_limite      INT;
    DECLARE v_dias_aviso  INT DEFAULT 3;
    DECLARE v_canceladas  INT DEFAULT 0;
    DECLARE v_realizadas  INT DEFAULT 0;
    DECLARE v_avisos      INT DEFAULT 0;
    DECLARE v_vencidas    INT DEFAULT 0;
    DECLARE v_lock        INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        -- Primero el diagnóstico: ROLLBACK lo borra
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DO RELEASE_LOCK('tw_seguimiento_acciones_auto');
        SELECT 3 AS IdTipoMensaje,
               CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_lock = GET_LOCK('tw_seguimiento_acciones_auto', 0);
    IF IFNULL(v_lock, 0) <> 1 THEN
        SELECT 2 AS IdTipoMensaje, 'Otra instancia está procesando las acciones automáticas.' AS Mensaje;
        SELECT 0 AS avisos, 0 AS vencidas, 0 AS realizadas, 0 AS canceladas;
        LEAVE proc;
    END IF;

    SET v_limite = IF(IFNULL(p_limite, 0) < 1, 200, LEAST(p_limite, 1000));

    SELECT CAST(IFNULL(MAX(Num2), 3) AS SIGNED) INTO v_dias_aviso
    FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA' AND String2 = 'SEGUIMIENTO_DIAS_AVISO_ANTICIPADO';
    SET v_dias_aviso = IF(IFNULL(v_dias_aviso, 0) < 1, 3, v_dias_aviso);

    START TRANSACTION;

    -- 1. Pendientes que ya no aplican
    UPDATE seguimiento_accion_automatica a
    JOIN propuesta_comercial p ON p.id_propuesta = a.id_propuesta
    LEFT JOIN usuario u        ON u.id_usuario   = a.id_responsable
    SET a.estado = 'cancelada', a.resuelto_en = NOW()
    WHERE a.estado = 'pendiente' AND a.eliminado_en IS NULL
      AND (p.eliminado_en IS NOT NULL
           OR p.estado <> 'enviado'
           OR u.id_usuario IS NULL OR u.eliminado_en IS NOT NULL OR u.estado <> 'activo'
           OR EXISTS (SELECT 1 FROM seguimiento_comercial s
                      WHERE s.id_propuesta = a.id_propuesta AND s.eliminado_en IS NULL
                        AND s.estado <> 'activo')
           OR EXISTS (SELECT 1 FROM orden_compra oc
                      WHERE oc.eliminado_en IS NULL AND oc.estado <> 'anulada'
                        AND (oc.id_propuesta = a.id_propuesta
                             OR oc.id_oc IN (SELECT op.id_oc FROM oc_propuesta op
                                             WHERE op.id_propuesta = a.id_propuesta AND op.eliminado_en IS NULL))));
    SET v_canceladas = ROW_COUNT();

    -- 2. Realizadas: hay un seguimiento registrado dentro de la ventana (las manuales cierran un día después de su fecha)
    UPDATE seguimiento_accion_automatica a
    SET a.estado = 'realizada', a.resuelto_en = NOW(),
        a.id_seguimiento_realizada = (SELECT MIN(s.id_seguimiento) FROM seguimiento_comercial s
                                      WHERE s.id_propuesta = a.id_propuesta AND s.eliminado_en IS NULL
                                        AND s.fecha_interaccion BETWEEN a.inicio_semana
                                            AND IF(a.origen = 'manual', a.fecha_accion + INTERVAL 1 DAY, a.fecha_accion))
    WHERE a.estado = 'pendiente' AND a.eliminado_en IS NULL
      AND EXISTS (SELECT 1 FROM seguimiento_comercial s
                  WHERE s.id_propuesta = a.id_propuesta AND s.eliminado_en IS NULL
                    AND s.fecha_interaccion BETWEEN a.inicio_semana
                        AND IF(a.origen = 'manual', a.fecha_accion + INTERVAL 1 DAY, a.fecha_accion));
    SET v_realizadas = ROW_COUNT();

    -- Aviso pendiente de las manuales que ya no están pendientes (realizadas o canceladas)
    UPDATE seguimiento_recordatorio r
    JOIN seguimiento_accion_automatica a ON a.id_accion_auto = r.id_origen
    SET r.estado = 'cancelado', r.fecha_procesado = NOW()
    WHERE r.origen = 'programada' AND r.estado = 'pendiente' AND r.eliminado_en IS NULL
      AND a.estado IN ('realizada', 'cancelada');

    -- 3. Aviso anticipado (una sola vez por acción)
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                              modulo_origen, tipo_origen, prioridad_origen, clave_alerta)
    SELECT a.id_responsable, 5,
           LEFT(CONCAT('Recordatorio: llamada de seguimiento semana ', a.semana, ' - ', p.numero), 150),
           CONCAT('La semana ', a.semana, ' post-envío de la propuesta ', p.numero,
                  IFNULL(CONCAT(' (', c.razon_social, ')'), ''),
                  ' culmina el ', DATE_FORMAT(a.fecha_accion, '%d/%m/%Y'),
                  ' y aún no realizaste tu llamada de seguimiento.'),
           'propuesta', a.id_propuesta, NOW(), NULL,
           'seguimiento', 'recordatorio', 'normal', CONCAT('seg_auto:', a.id_accion_auto, ':anticipado')
    FROM seguimiento_accion_automatica a
    JOIN propuesta_comercial p ON p.id_propuesta = a.id_propuesta
    LEFT JOIN cliente c        ON c.id_cliente   = p.id_cliente
    WHERE a.estado = 'pendiente' AND a.eliminado_en IS NULL AND a.id_notif_anticipado IS NULL
      AND a.origen <> 'manual'
      AND NOW() >= a.fecha_accion - INTERVAL v_dias_aviso DAY
      AND NOW() <  a.fecha_accion
      AND NOT EXISTS (SELECT 1 FROM notificacion n
                      WHERE n.clave_alerta = CONCAT('seg_auto:', a.id_accion_auto, ':anticipado'))
    ORDER BY a.fecha_accion, a.id_accion_auto
    LIMIT v_limite;
    SET v_avisos = ROW_COUNT();

    UPDATE seguimiento_accion_automatica a
    JOIN notificacion n ON n.clave_alerta = CONCAT('seg_auto:', a.id_accion_auto, ':anticipado')
                       AND n.id_usuario_destino = a.id_responsable
    SET a.id_notif_anticipado = n.id_notificacion, a.notificado_anticipado_en = n.fecha_creacion
    WHERE a.estado = 'pendiente' AND a.id_notif_anticipado IS NULL;

    -- 4. Vencidas: aviso solo si venció hace menos de 1 día
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                              modulo_origen, tipo_origen, prioridad_origen, clave_alerta)
    -- Límite: automáticas = fecha_accion · manuales = fecha_accion + 1 día
    SELECT a.id_responsable, 5,
           IF(a.origen = 'manual',
              LEFT(CONCAT('Acción vencida: ', IFNULL(ta.String1, 'acción de seguimiento'), ' - ', p.numero), 150),
              LEFT(CONCAT('Acción vencida: llamada de seguimiento semana ', a.semana, ' - ', p.numero), 150)),
           IF(a.origen = 'manual',
              CONCAT('Venció la acción "', IFNULL(ta.String1, 'acción de seguimiento'), '" programada para el ',
                     DATE_FORMAT(a.fecha_accion, '%d/%m/%Y %H:%i'), ' de la propuesta ', p.numero,
                     IFNULL(CONCAT(' (', c.razon_social, ')'), ''), ': no se registró ningún seguimiento.'),
              CONCAT('Venció la llamada de seguimiento de la semana ', a.semana, ' de la propuesta ', p.numero,
                     IFNULL(CONCAT(' (', c.razon_social, ')'), ''),
                     ': no se registró ninguna acción entre el ', DATE_FORMAT(a.inicio_semana, '%d/%m/%Y'),
                     ' y el ', DATE_FORMAT(a.fecha_accion, '%d/%m/%Y'), '.')),
           'propuesta', a.id_propuesta, NOW(), NULL,
           'seguimiento', 'recordatorio', 'alta', CONCAT('seg_auto:', a.id_accion_auto, ':vencida')
    FROM seguimiento_accion_automatica a
    JOIN propuesta_comercial p ON p.id_propuesta = a.id_propuesta
    LEFT JOIN cliente c        ON c.id_cliente   = p.id_cliente
    LEFT JOIN tabla_maestra ta ON ta.Descripcion = 'TIPO_ACCION_SEGUIMIENTO' AND ta.IdEmpresa = 1 AND ta.Num1 = a.id_tipo_accion
    WHERE a.estado = 'pendiente' AND a.eliminado_en IS NULL
      AND IF(a.origen = 'manual', a.fecha_accion + INTERVAL 1 DAY, a.fecha_accion) <  NOW()
      AND IF(a.origen = 'manual', a.fecha_accion + INTERVAL 1 DAY, a.fecha_accion) >= NOW() - INTERVAL 1 DAY
      AND NOT EXISTS (SELECT 1 FROM notificacion n
                      WHERE n.clave_alerta = CONCAT('seg_auto:', a.id_accion_auto, ':vencida'))
    ORDER BY a.fecha_accion, a.id_accion_auto
    LIMIT v_limite;

    UPDATE seguimiento_accion_automatica a
    LEFT JOIN notificacion n ON n.clave_alerta = CONCAT('seg_auto:', a.id_accion_auto, ':vencida')
                            AND n.id_usuario_destino = a.id_responsable
    SET a.estado = 'vencida', a.resuelto_en = NOW(),
        a.id_notif_vencida = n.id_notificacion, a.notificado_vencida_en = n.fecha_creacion
    WHERE a.estado = 'pendiente' AND a.eliminado_en IS NULL
      AND IF(a.origen = 'manual', a.fecha_accion + INTERVAL 1 DAY, a.fecha_accion) < NOW()
      AND (n.id_notificacion IS NOT NULL
           OR IF(a.origen = 'manual', a.fecha_accion + INTERVAL 1 DAY, a.fecha_accion) < NOW() - INTERVAL 1 DAY);
    SET v_vencidas = ROW_COUNT();

    COMMIT;
    DO RELEASE_LOCK('tw_seguimiento_acciones_auto');

    SELECT 2 AS IdTipoMensaje, 'Acciones automáticas de seguimiento procesadas.' AS Mensaje;
    SELECT v_avisos AS avisos, v_vencidas AS vencidas, v_realizadas AS realizadas, v_canceladas AS canceladas;
END$$

DELIMITER ;
