-- HU-35 (Sprint 5) Bandeja de Programación Operativa — tab "Pendientes": programaciones que requieren acción de Operaciones.
-- Acceso: prog_bandeja (módulo operaciones). Solo lectura.
-- Sub-estado (ver la cabecera de SP_ArmarBaseProgramacion): pendiente_programar · pendiente_conf_cliente ·
--   pendiente_reprogramacion · pendiente_ssoma · pendiente_preasignacion y observada_programacion (flujo 14/12/2026:
--   Operaciones pre-asigna antes de SSOMA; puede_preasignar habilita la acción, también masiva con SP_PreAsignarOs).
-- Filtros (todos opcionales; los selects solo traen datos que existen en el sistema):
--   p_sub_estado: vacío o todos, o uno de los cuatro anteriores
--   p_tipo: vacío o todos, OS u OM · p_id_cliente · p_id_area (área del requerimiento, catálogo 64)
--   p_id_tecnico (técnico asignado: principal o de apoyo) · p_id_sede (sede / planta del cliente)
--   p_busqueda: N° OS/OM, N° de propuesta, cliente, RUC o técnico (principal o de apoyo)
--   p_exportar = 1: todas las filas hasta 5000, sin paginar (Exportar XLSX)
-- estado_ssoma: estado de la OS en M10 (ssoma_validacion_os; null = sin registro). Una emitida que M10 todavía no deja
--   programar (falta la aceptación del cliente) cae en pendiente_ssoma, no en pendiente_programar, y puede_programar = 0.
-- Acciones por fila según el estado y el rol: programar (HU-36, prog_gestionar), reprogramar / resolver reprogramación (HU-38,
--   prog_aprobar_reprogramacion), solicitar reprogramación (HU-38, prog_gestionar sin ser jefe), cancelar (anulación de la
--   OS/OM ya existente: os_anular y estado emitida, programada o reprogramada) y ver detalle (os_bandeja u os_bandeja_operaciones).
--   p_zona: región de la sede del cliente (texto exacto de las opciones del resultado 8)
-- Reprogramación de pendientes (app móvil, migración 161): una OS/OM con equipos que salieron de su visita por una reprogramación aprobada por Jefatura entra como
--   pendiente_programar (reprogramacion_pendiente = 1; fecha y horario = los propuestos por el técnico; equipos_por_programar = los equipos sin visita). Sin PROGRAMACION_PARCIAL
--   no se puede programar desde acá (puede_programar = 0): la OS ya tiene su programación activa.
-- Resultados: 1 mensaje, 2 filas, 3 total, 4 clientes, 5 áreas, 6 técnicos, 7 sedes, 8 zonas (4 a 8 son opciones de filtro),
--   9 cantidad por sub-estado con los demás filtros aplicados.
DROP PROCEDURE IF EXISTS SP_ObtenerPendientesProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerPendientesProgramacion(
    IN p_id_usuario BIGINT,
    IN p_sub_estado VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo       VARCHAR(5)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_cliente BIGINT,
    IN p_id_area    INT,
    IN p_id_tecnico BIGINT,
    IN p_id_sede    BIGINT,
    IN p_zona       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_pagina     INT,
    IN p_por_pagina INT,
    IN p_exportar   TINYINT
)
proc: BEGIN
    DECLARE v_gestionar  TINYINT DEFAULT 0;
    DECLARE v_aprobar    TINYINT DEFAULT 0;
    DECLARE v_detalle    TINYINT DEFAULT 0;
    DECLARE v_anular     TINYINT DEFAULT 0;
    DECLARE v_zona       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_por_pagina INT;
    DECLARE v_offset     INT;
    DECLARE v_sub        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo       VARCHAR(5)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_busqueda   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_param      DECIMAL(18,6) DEFAULT 0;
    DECLARE v_parcial    TINYINT DEFAULT 0;

    IF FN_PermisoAccion(p_id_usuario, 'prog_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la programación operativa.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_gestionar  = FN_PermisoAccion(p_id_usuario, 'prog_gestionar');
    SET v_aprobar    = FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion');
    -- "Ver detalle" abre el detalle de la OS/OM: requiere poder consultar órdenes (Comercial u Operaciones)
    SET v_detalle    = IF(FN_PermisoAccion(p_id_usuario, 'os_bandeja') = 1
                          OR FN_PermisoAccion(p_id_usuario, 'os_bandeja_operaciones') = 1, 1, 0);
    -- "Cancelar" es la anulación de la OS/OM (api/crm/ordenes-servicio/{id}/anular): mismo permiso y mismos estados
    SET v_anular     = FN_PermisoAccion(p_id_usuario, 'os_anular');
    SET v_por_pagina = IF(IFNULL(p_por_pagina, 0) < 1, 10, LEAST(p_por_pagina, 100));
    SET v_offset     = (GREATEST(IFNULL(p_pagina, 1), 1) - 1) * v_por_pagina;
    IF IFNULL(p_exportar, 0) = 1 THEN
        SET v_por_pagina = 5000, v_offset = 0;
    END IF;
    SET v_sub        = IF(IFNULL(p_sub_estado, '') = '', 'todos', LOWER(TRIM(p_sub_estado)));
    SET v_tipo       = UPPER(TRIM(IFNULL(p_tipo, '')));
    SET v_busqueda   = TRIM(IFNULL(p_busqueda, ''));
    SET v_zona       = TRIM(IFNULL(p_zona, ''));

    -- Programación parcial (14/12/2026), detrás del parámetro PROGRAMACION_PARCIAL (1 = activa)
    CALL SP_LeerParametroProgramacion('PROGRAMACION_PARCIAL', 0, v_param);
    SET v_parcial = IF(v_param = 1, 1, 0);

    CALL SP_ArmarBaseProgramacion(NULL, NULL);

    -- Filas con todos los filtros salvo el sub-estado (sirve para la lista y para los contadores por sub-estado).
    -- Tab Pendientes = sub-estados accionables por Operaciones: pendiente_preasignacion y pendiente_programar (fix 17-dic).
    -- Los demás viven en sus bandejas propias: pendiente_ssoma / observada_programacion (SSOMA), pendiente_conf_cliente (tab
    -- "Por confirmar cliente"), pendiente_reprogramacion (tab Programados). pendiente_conf_cliente solo entra cuando ese tab
    -- la pide (v_sub = 'pendiente_conf_cliente').
    -- pendiente_parcial: ya no se usa; una OS con equipos pendientes y programación esperando confirmación se ve en su tab
    -- "Por confirmar cliente". Si el cliente confirma y aún quedan equipos, la columna equipos_pendientes_programar se ve en
    -- la bandeja de Programados, no acá.
    CREATE TEMPORARY TABLE tmp_prog_conteo AS
    SELECT b.*,
           0 AS pendiente_parcial
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND (v_tipo IN ('', 'TODOS') OR b.tipo = v_tipo)
      AND (IFNULL(p_id_cliente, 0) = 0 OR b.id_cliente = p_id_cliente)
      AND (IFNULL(p_id_area, 0)    = 0 OR b.id_area    = p_id_area)
      AND (IFNULL(p_id_tecnico, 0) = 0
           OR b.id_tecnico = p_id_tecnico
           OR EXISTS (SELECT 1 FROM tmp_prog_asig s WHERE s.id_os = b.id_os AND s.id_usuario = p_id_tecnico))
      AND (IFNULL(p_id_sede, 0)    = 0 OR b.id_sede    = p_id_sede)
      AND (v_zona = '' OR b.zona = v_zona)
      AND (v_busqueda = ''
           OR b.numero           LIKE CONCAT('%', v_busqueda, '%')
           OR b.numero_propuesta LIKE CONCAT('%', v_busqueda, '%')
           OR b.razon_social     LIKE CONCAT('%', v_busqueda, '%')
           OR b.ruc              LIKE CONCAT('%', v_busqueda, '%')
           OR b.tecnico          LIKE CONCAT('%', v_busqueda, '%')
           OR b.tecnicos_apoyo   LIKE CONCAT('%', v_busqueda, '%'));

    CREATE TEMPORARY TABLE tmp_prog_lista AS
    SELECT c.*
    FROM tmp_prog_conteo c
    WHERE v_sub = 'todos' OR c.sub_estado = v_sub OR (v_sub = 'pendiente_parcial' AND c.pendiente_parcial = 1);

    -- 1. Header
    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Filas
    SELECT
        t.id_os, t.tipo, t.numero, t.estado,
        CASE t.estado
            WHEN 'emitida'  THEN 'Emitida'    WHEN 'programada' THEN 'Programada' WHEN 'reprogramada' THEN 'Reprogramada'
            ELSE t.estado
        END                                                                           AS estado_label,
        t.sub_estado,
        CASE t.sub_estado
            WHEN 'pendiente_programar'      THEN 'Pendiente por programar'
            WHEN 'pendiente_conf_cliente'   THEN 'Pendiente confirmación cliente'
            WHEN 'pendiente_reprogramacion' THEN 'Pendiente de reprogramación'
            WHEN 'pendiente_ssoma'          THEN 'Pendiente SSOMA'
            WHEN 'pendiente_preasignacion'  THEN 'Pendiente pre-asignación'
            WHEN 'observada_programacion'   THEN 'Observada por cliente (programación)'
            ELSE t.sub_estado
        END                                                                           AS sub_estado_label,
        -- Flujo 14/12/2026: pre-asignación (paso 1) y devolución de SSOMA
        t.id_preasignacion, t.fecha_tentativa, t.tecnicos_tentativos, t.motivo_devolucion_ssoma,
        -- Programación parcial (14/12/2026): badge "Pendiente parcial" cuando pendiente_parcial = 1
        t.equipos_pendientes_programar, t.n_programaciones, t.pendiente_parcial, v_parcial AS programacion_parcial_habilitada,
        -- #4520: programación por cantidad mínima ("Mínimo X · Tomados Y · Atendidos Z"; equipos_minimos NULL = por equipos elegidos)
        t.equipos_minimos, t.equipos_tomados, t.equipos_atendidos,
        -- #4519: expuesto a la bandeja para que el front avise en la programación masiva ANTES de entrar a la ficha.
        -- Misma regla que SP_PrepararProgramacion/SP_CrearProgramacion. tmp_prog_base.id_propuesta ya resuelve el COALESCE con el expediente.
        IF(t.tipo = 'OS'
           AND (EXISTS (SELECT 1 FROM os_concepto oc JOIN suministros s ON s.id_suministro = oc.id_suministro
                        WHERE oc.id_os = t.id_os AND oc.eliminado_en IS NULL AND s.clase IN ('equipo', 'instrumento', 'pesa'))
                OR EXISTS (SELECT 1 FROM propuesta_item i
                           JOIN suministros s ON s.id_suministro = i.id_catalogo_item AND s.clase IN ('equipo', 'instrumento', 'pesa')
                           WHERE i.id_propuesta = t.id_propuesta AND i.eliminado_en IS NULL AND IFNULL(i.es_espaciado, 0) = 0)),
           1, 0)                                                                   AS incluye_venta,
        t.id_expediente, t.id_cliente, t.razon_social, t.ruc, t.id_sede, t.sede, t.zona,
        t.id_propuesta, t.numero_propuesta, t.version_propuesta, t.numero_requerimiento, t.numero_oc, t.id_area, t.area,
        t.id_tecnico, t.tecnico, t.tecnicos_apoyo, t.n_tecnicos,
        t.id_tipo_servicio, t.tipo_servicio, t.ssoma_motivo, t.estado_ssoma_os AS estado_ssoma,
        t.id_programacion, t.codigo_programacion,
        IF(rp.id_solicitud IS NULL, t.fecha_ejecucion, rp.fecha_propuesta)           AS fecha_ejecucion,
        TIME_FORMAT(IF(rp.id_solicitud IS NULL, t.hora_inicio, rp.hora_inicio), '%H:%i') AS hora_inicio,
        TIME_FORMAT(IF(rp.id_solicitud IS NULL, t.hora_fin, rp.hora_fin), '%H:%i')    AS hora_fin,
        IF(rp.id_solicitud IS NULL, t.horas, ROUND(TIME_TO_SEC(TIMEDIFF(rp.hora_fin, rp.hora_inicio)) / 3600, 2)) AS horas,
        t.fecha_programada_desde, t.fecha_programada_hasta,
        t.confirmacion_cliente, t.fecha_confirmacion_cliente,
        t.en_conflicto,
        t.id_reprogramacion_pendiente,
        DATEDIFF(CURDATE(), DATE(t.fecha_emision))                                    AS dias_en_espera,
        t.viatico_monto,
        t.viatico_pendiente_monto                                                     AS viatico_pendiente,
        IFNULL(t.viatico_moneda, 'S/')                                                AS viatico_moneda,
        CASE WHEN t.viatico_monto = 0        THEN 'sin_asignar'
             WHEN t.viatico_pendientes > 0   THEN 'pendiente_deposito'
             ELSE 'depositado'
        END                                                                           AS viatico_estado,
        -- Acciones según sub-estado y rol
        -- Una OS con reprogramación de pendientes aprobada solo se programa desde acá con PROGRAMACION_PARCIAL = 1 (sin eso la OS ya tiene su programación activa)
        (v_gestionar = 1 AND ((t.sub_estado = 'pendiente_programar' AND (t.reprogramacion_pendiente = 0 OR v_parcial = 1)) OR t.pendiente_parcial = 1)) AS puede_programar,
        (v_gestionar = 1 AND t.sub_estado = 'pendiente_preasignacion')                AS puede_preasignar,
        (v_aprobar = 1 AND t.estado IN ('programada', 'reprogramada')
         AND t.id_reprogramacion_pendiente IS NULL)                                   AS puede_reprogramar,
        (v_gestionar = 1 AND v_aprobar = 0 AND t.estado IN ('programada', 'reprogramada')
         AND t.id_reprogramacion_pendiente IS NULL)                                   AS puede_solicitar_reprogramacion,
        (v_aprobar = 1 AND t.id_reprogramacion_pendiente IS NOT NULL)                 AS puede_resolver_reprogramacion,
        (v_anular = 1 AND t.estado IN ('emitida', 'programada', 'reprogramada'))      AS puede_cancelar,
        (v_detalle = 1)                                                               AS puede_ver_detalle,
        -- Reprogramación de pendientes pedida por el técnico en campo y aprobada por Jefatura (app móvil): la fecha y el horario de arriba son los PROPUESTOS por el técnico
        t.reprogramacion_pendiente,
        rp.motivo                                                                     AS reprogramacion_motivo,
        IF(t.reprogramacion_pendiente = 1,
           (SELECT GROUP_CONCAT(COALESCE(NULLIF(ec.codigo_cliente, ''), ec.codigo_tw) ORDER BY oe.id SEPARATOR ', ')
            FROM   os_equipo oe
            JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
            WHERE  oe.id_os = t.id_os AND oe.eliminado_en IS NULL
              AND  FN_EquipoPendienteProgramar(t.id_os, oe.id_equipo) = 1),
           NULL)                                                                      AS equipos_por_programar
    FROM tmp_prog_lista t
    LEFT JOIN reprogramacion_os_solicitud rp
           ON rp.id_solicitud = (SELECT MAX(x.id_solicitud) FROM reprogramacion_os_solicitud x
                                 WHERE x.id_os = t.id_os AND x.estado = 'aprobada' AND x.eliminado_en IS NULL)
          AND t.reprogramacion_pendiente = 1
    ORDER BY FIELD(t.sub_estado, 'pendiente_reprogramacion', 'observada_programacion', 'pendiente_preasignacion',
                   'pendiente_ssoma', 'pendiente_programar', 'pendiente_conf_cliente'),
             COALESCE(t.fecha_ejecucion, t.fecha_programada_desde, DATE(t.fecha_emision)),
             t.id_os
    LIMIT v_por_pagina OFFSET v_offset;

    -- 3. Total
    SELECT COUNT(*) AS total FROM tmp_prog_lista;

    -- 4. Clientes con pendientes (filtro). Tab Pendientes = pre-asignar + programar; conf_cliente solo cuando es su tab.
    SELECT DISTINCT b.id_cliente AS id, b.razon_social AS nombre, b.ruc AS codigo
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND b.id_cliente IS NOT NULL AND b.razon_social IS NOT NULL
    ORDER BY nombre;

    -- 5. Áreas del requerimiento de los servicios pendientes (filtro).
    SELECT DISTINCT b.id_area AS id, b.area AS nombre, NULL AS codigo
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND b.id_area IS NOT NULL AND b.area IS NOT NULL
    ORDER BY nombre;

    -- 6. Técnicos (filtro)
    SELECT t.id_usuario AS id, t.nombre AS nombre, t.cargo AS codigo
    FROM tmp_prog_tecnicos t
    ORDER BY nombre;

    -- 7. Sedes / plantas de los clientes con pendientes (filtro; el código es el cliente)
    SELECT DISTINCT b.id_sede AS id, b.sede AS nombre, b.razon_social AS codigo
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND b.id_sede IS NOT NULL AND b.sede IS NOT NULL
    ORDER BY nombre;

    -- 8. Zonas (región de la sede del cliente) de los servicios pendientes (filtro)
    SELECT DISTINCT NULL AS id, b.zona AS nombre, b.zona AS codigo
    FROM tmp_prog_base b
    WHERE (b.sub_estado IN ('pendiente_preasignacion', 'pendiente_programar')
           OR (b.sub_estado = 'pendiente_conf_cliente' AND v_sub = 'pendiente_conf_cliente'))
      AND b.zona IS NOT NULL
    ORDER BY nombre;

    -- 9. Cantidad por sub-estado con los demás filtros aplicados (chips del filtro de sub-estado)
    SELECT
        IFNULL(SUM(t.sub_estado = 'pendiente_programar'), 0)      AS pendiente_programar,
        IFNULL(SUM(t.sub_estado = 'pendiente_conf_cliente'), 0)   AS pendiente_conf_cliente,
        IFNULL(SUM(t.sub_estado = 'pendiente_reprogramacion'), 0) AS pendiente_reprogramacion,
        IFNULL(SUM(t.sub_estado = 'pendiente_ssoma'), 0)          AS pendiente_ssoma,
        IFNULL(SUM(t.sub_estado = 'pendiente_preasignacion'), 0)  AS pendiente_preasignacion,
        IFNULL(SUM(t.sub_estado = 'observada_programacion'), 0)   AS observada_programacion,
        -- Pendiente parcial: solo las que no cuentan ya en otro sub-estado de la lista (las programadas y confirmadas)
        IFNULL(SUM(t.pendiente_parcial = 1 AND t.sub_estado = 'programado'), 0) AS pendiente_parcial
    FROM tmp_prog_conteo t;

    CALL SP_LimpiarBaseProgramacion();
END$$

DELIMITER ;
