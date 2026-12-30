-- ============================================================
-- Migración 172 — Acceso de Servicio Técnico a la bandeja y detalle de Requerimientos
--
-- Contexto (reunión 29-dic):
--   Al implementar el ruteo RQ con área a derivar "Servicio Técnico" → Evaluación (M18),
--   los usuarios del área Servicio Técnico necesitan poder ver (solo lectura) la bandeja
--   y el detalle de los RQs derivados a su área, para abrirlos y lanzar la creación de la
--   Evaluación desde el detalle. NO pueden editar ni anular — esos permisos siguen siendo
--   exclusivos del área Comercial.
--
-- Cambios:
--   1. Matriz permiso_area_rol: dar acceso 'ver' a servicio_tecnico (usuario/supervisor/
--      administrador) al módulo 'requerimientos'. La migración 41 explícitamente dejó
--      "Servicio Técnico no accede al CRM" — esta migración abre solo lectura.
--   2. SP_ObtenerRequerimientos: cuando el usuario autenticado pertenece al área
--      servicio_tecnico, el filtro de alcance se reemplaza por "todos los RQs cuya
--      id_area apunte a 'servicio_tecnico'" (sin importar id_responsable), para que
--      Carlos/Pedro vean los RQs que el Comercial deriva a ST.
--   3. Las acciones rq_guardar y rq_anular NO se tocan — siguen sin estar en la matriz
--      para ST, por lo que el endpoint POST/PUT/DELETE devuelve 403 automáticamente.
--
-- Idempotente.
-- ============================================================

-- ── 1. Matriz: ST puede ver requerimientos ───────────────────────────────
INSERT IGNORE INTO permiso_area_rol (area, rol, modulo, acceso, UsuMod, FchMod) VALUES
  ('servicio_tecnico', 'usuario',       'requerimientos', 'ver', 'migracion_172', NOW()),
  ('servicio_tecnico', 'supervisor',    'requerimientos', 'ver', 'migracion_172', NOW()),
  ('servicio_tecnico', 'administrador', 'requerimientos', 'ver', 'migracion_172', NOW());

-- ── 2. SP_ObtenerRequerimientos — filtro implícito por área ST ──────────
--  Comercial/Metrología/Operaciones: comportamiento sin cambios (alcance por responsable).
--  Servicio Técnico: ignora el alcance por responsable y filtra por id_area = 'servicio_tecnico'.
DROP PROCEDURE IF EXISTS SP_ObtenerRequerimientos;

DELIMITER //

CREATE PROCEDURE SP_ObtenerRequerimientos(
    IN p_estado      VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_pagina      INT,
    IN p_por_pagina  INT,
    IN p_id_usuario  BIGINT,
    IN p_rol         VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    DECLARE v_offset INT;
    DECLARE v_limit  INT;
    DECLARE v_ver_todo    TINYINT DEFAULT 0;
    DECLARE v_solo_propio TINYINT DEFAULT 1;
    DECLARE v_ids         TEXT;
    DECLARE v_area        VARCHAR(40);
    DECLARE v_id_area_st  INT DEFAULT NULL;
    DECLARE v_es_st       TINYINT DEFAULT 0;
    SET v_offset = (p_pagina - 1) * p_por_pagina;
    SET v_limit  = p_por_pagina;

    -- Pedido 14: alcance por usuario autenticado
    CALL SP_ObtenerAlcanceCrm(p_id_usuario, v_ver_todo, v_solo_propio, v_ids, v_area);

    -- #172 — Override por área ST: ve TODOS los RQ derivados a Servicio Técnico.
    IF v_area = 'servicio_tecnico' THEN
        SET v_es_st = 1;
        SELECT Num1 INTO v_id_area_st
        FROM tabla_maestra
        WHERE IdMaestro = 64 AND IdEmpresa = 1 AND String2 = 'servicio_tecnico'
        LIMIT 1;
    END IF;

    -- 1. Header
    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. KPIs
    SELECT
        (SELECT COUNT(*) FROM requerimiento
         WHERE estado NOT IN ('cerrado','anulado') AND SoftDelete = 0
           AND (
                (v_es_st = 1 AND id_area = v_id_area_st)
             OR (v_es_st = 0 AND (v_ver_todo = 1 OR FIND_IN_SET(id_responsable, v_ids) > 0
                                  OR (id_responsable IS NULL AND v_solo_propio = 0)))
           )) AS rq_activos,
        (SELECT COUNT(*) FROM requerimiento
         WHERE estado = 'nuevo' AND SoftDelete = 0
           AND (
                (v_es_st = 1 AND id_area = v_id_area_st)
             OR (v_es_st = 0 AND (v_ver_todo = 1 OR FIND_IN_SET(id_responsable, v_ids) > 0
                                  OR (id_responsable IS NULL AND v_solo_propio = 0)))
           )) AS sin_propuesta,
        (SELECT COUNT(*) FROM requerimiento
         WHERE estado NOT IN ('cerrado','anulado') AND SoftDelete = 0
           AND id_prioridad = 1 AND DATEDIFF(NOW(), fecha_creacion) >= 7
           AND (
                (v_es_st = 1 AND id_area = v_id_area_st)
             OR (v_es_st = 0 AND (v_ver_todo = 1 OR FIND_IN_SET(id_responsable, v_ids) > 0
                                  OR (id_responsable IS NULL AND v_solo_propio = 0)))
           )) AS sla_urgentes,
        (SELECT COUNT(*) FROM requerimiento
         WHERE estado IN ('nuevo','en_proceso','con_propuesta') AND SoftDelete = 0
           AND DATEDIFF(NOW(), fecha_creacion) > 15
           AND (
                (v_es_st = 1 AND id_area = v_id_area_st)
             OR (v_es_st = 0 AND (v_ver_todo = 1 OR FIND_IN_SET(id_responsable, v_ids) > 0
                                  OR (id_responsable IS NULL AND v_solo_propio = 0)))
           )) AS bloqueados;

    -- 3. Lista paginada
    SELECT
        r.id_requerimiento,
        r.numero,
        c.razon_social,
        c.ruc,
        sc.nombre                         AS nombre_sede,
        co.nombres                        AS nombre_contacto,
        tm_area.String1                   AS tipo_label,
        tm_orig.String1                   AS origen_label,
        tm_prio.String1                   AS prioridad_label,
        r.id_prioridad,
        CONCAT(u.nombre, ' ', u.apellido) AS responsable,
        r.fecha_creacion,
        r.fecha_necesidad,
        r.estado,
        CASE r.estado
            WHEN 'nuevo'         THEN 'Nueva'
            WHEN 'en_proceso'    THEN 'En proceso'
            WHEN 'con_propuesta' THEN 'Con propuesta'
            WHEN 'cerrado'       THEN 'Cerrado'
            WHEN 'anulado'       THEN 'Anulado'
            ELSE r.estado
        END AS estado_label
    FROM requerimiento r
    JOIN cliente c ON c.id_cliente = r.id_cliente
    LEFT JOIN contacto_cliente co ON co.id_contacto = r.id_contacto
    LEFT JOIN sede_cliente sc ON sc.id_sede = r.id_sede AND sc.SoftDelete = 0
    LEFT JOIN usuario u ON u.id_usuario = r.id_responsable
    LEFT JOIN tabla_maestra tm_orig ON tm_orig.IdMaestro = 63 AND tm_orig.Num1 = r.id_origen     AND tm_orig.IdEmpresa = 1
    LEFT JOIN tabla_maestra tm_area ON tm_area.IdMaestro = 64 AND tm_area.Num1 = r.id_area       AND tm_area.IdEmpresa = 1
    LEFT JOIN tabla_maestra tm_prio ON tm_prio.IdMaestro = 65 AND tm_prio.Num1 = r.id_prioridad  AND tm_prio.IdEmpresa = 1
    WHERE r.SoftDelete = 0
      AND (p_estado   IS NULL OR p_estado   = '' OR r.estado      = p_estado)
      AND (p_busqueda IS NULL OR p_busqueda = ''
           OR r.numero        LIKE CONCAT('%', p_busqueda, '%')
           OR c.razon_social  LIKE CONCAT('%', p_busqueda, '%')
           OR c.ruc           LIKE CONCAT('%', p_busqueda, '%'))
      AND (
            (v_es_st = 1 AND r.id_area = v_id_area_st)
         OR (v_es_st = 0 AND (v_ver_todo = 1 OR FIND_IN_SET(r.id_responsable, v_ids) > 0
                              OR (r.id_responsable IS NULL AND v_solo_propio = 0)))
      )
    ORDER BY r.fecha_creacion DESC
    LIMIT v_limit OFFSET v_offset;

    -- 4. Total filtrado
    SELECT COUNT(*) AS total
    FROM requerimiento r
    JOIN cliente c ON c.id_cliente = r.id_cliente
    WHERE r.SoftDelete = 0
      AND (p_estado   IS NULL OR p_estado   = '' OR r.estado      = p_estado)
      AND (p_busqueda IS NULL OR p_busqueda = ''
           OR r.numero        LIKE CONCAT('%', p_busqueda, '%')
           OR c.razon_social  LIKE CONCAT('%', p_busqueda, '%')
           OR c.ruc           LIKE CONCAT('%', p_busqueda, '%'))
      AND (
            (v_es_st = 1 AND r.id_area = v_id_area_st)
         OR (v_es_st = 0 AND (v_ver_todo = 1 OR FIND_IN_SET(r.id_responsable, v_ids) > 0
                              OR (r.id_responsable IS NULL AND v_solo_propio = 0)))
      );

END //

DELIMITER ;
