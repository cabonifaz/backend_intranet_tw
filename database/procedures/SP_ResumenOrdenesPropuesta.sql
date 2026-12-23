-- #4483 (reunión con el cliente 14/12/2026) Qué órdenes genera una propuesta y cuánto queda por emitir de cada una.
--   Una fila por tipo (OM primero) de FN_TiposOrdenPropuesta: RQ de Metrología → OM con todos los suministros y, si hay
--   suministros mixtos (aplica_servicio = 1 y aplica_metrologia = 1), también OS solo con esos; otra área → OS con todos.
--   #4517: la venta (Equipo / Instrumento / Pesa) va siempre en la OS y nunca en la OM.
--   ids_suministros: arreglo JSON de los suministros que lleva la orden · n_equipos: equipos cotizados (los mismos en las dos)
--   n_equipos_pendientes: cotizados que aún no están en una orden activa de ese tipo · n_locales_pendientes: órdenes que
--   faltan (una por local) · ordenes_activas: arreglo JSON [{idOs, numero, estado}] · puede_emitir: queda algo por emitir y
--   la propuesta está aceptada (última versión aceptada).
-- Acción os_guardar, os_bandeja u os_bandeja_operaciones. Solo lectura.
-- Resultados: 1 mensaje · 2 cabecera (id_propuesta, numero, estado, aceptada, tipos_orden) · 3 una fila por tipo.
DROP PROCEDURE IF EXISTS SP_ResumenOrdenesPropuesta;

DELIMITER $$

CREATE PROCEDURE SP_ResumenOrdenesPropuesta(
    IN p_id_usuario   BIGINT,
    IN p_id_propuesta BIGINT
)
proc: BEGIN
    DECLARE v_tipos    VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_metro    TINYINT DEFAULT 0;
    DECLARE v_aceptada TINYINT DEFAULT 0;
    DECLARE v_num_prop VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'os_guardar') = 0 AND FN_PermisoAccion(p_id_usuario, 'os_bandeja') = 0
       AND FN_PermisoAccion(p_id_usuario, 'os_bandeja_operaciones') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver las órdenes de la propuesta.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_tipos = FN_TiposOrdenPropuesta(p_id_propuesta);
    IF v_tipos IS NULL OR NOT EXISTS (SELECT 1 FROM propuesta_comercial WHERE id_propuesta = p_id_propuesta AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Propuesta no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_metro = IF(FIND_IN_SET('OM', v_tipos) > 0, 1, 0);

    SELECT numero_base, IF(p.estado = 'aceptado'
                           AND NOT EXISTS (SELECT 1 FROM propuesta_comercial p2 WHERE p2.numero_base = p.numero_base AND p2.estado = 'aceptado'
                                             AND p2.eliminado_en IS NULL AND p2.version > p.version), 1, 0)
      INTO v_num_prop, v_aceptada
    FROM propuesta_comercial p WHERE p.id_propuesta = p_id_propuesta;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT p.id_propuesta, p.numero, p.estado, v_aceptada AS aceptada, v_tipos AS tipos_orden
    FROM propuesta_comercial p WHERE p.id_propuesta = p_id_propuesta;

    SELECT x.tipo, x.ids_suministros, x.n_conceptos, x.n_equipos, x.n_equipos_pendientes, x.n_locales_pendientes,
           x.ordenes_activas, x.n_ordenes_activas,
           IF(v_aceptada = 1 AND (x.n_equipos_pendientes > 0 OR (x.n_equipos = 0 AND x.n_ordenes_activas = 0)), 1, 0) AS puede_emitir
    FROM (
        SELECT t.tipo,
               (SELECT CONCAT('[', IFNULL(GROUP_CONCAT(DISTINCT s.id_suministro ORDER BY s.id_suministro), ''), ']')
                FROM propuesta_item i
                JOIN suministros s ON s.id_suministro = i.id_catalogo_item
                WHERE i.id_propuesta = p_id_propuesta AND i.eliminado_en IS NULL AND IFNULL(i.es_espaciado, 0) = 0
                  AND ((t.tipo = 'OM' AND s.clase = 'servicio')
                       OR (t.tipo = 'OS' AND (s.clase IN ('equipo', 'instrumento', 'pesa')
                                              OR (s.clase = 'servicio' AND (v_metro = 0 OR (s.aplica_servicio = 1 AND s.aplica_metrologia = 1))))))) AS ids_suministros,
               (SELECT COUNT(*) FROM propuesta_item i
                JOIN suministros s ON s.id_suministro = i.id_catalogo_item
                WHERE i.id_propuesta = p_id_propuesta AND i.eliminado_en IS NULL AND IFNULL(i.es_espaciado, 0) = 0
                  AND ((t.tipo = 'OM' AND s.clase = 'servicio')
                       OR (t.tipo = 'OS' AND (s.clase IN ('equipo', 'instrumento', 'pesa')
                                              OR (s.clase = 'servicio' AND (v_metro = 0 OR (s.aplica_servicio = 1 AND s.aplica_metrologia = 1))))))) AS n_conceptos,
               (SELECT COUNT(DISTINCT pe.id_equipo) FROM propuesta_equipo pe
                WHERE pe.id_propuesta = p_id_propuesta AND pe.id_equipo IS NOT NULL) AS n_equipos,
               (SELECT COUNT(DISTINCT pe.id_equipo) FROM propuesta_equipo pe
                WHERE pe.id_propuesta = p_id_propuesta AND pe.id_equipo IS NOT NULL
                  AND NOT EXISTS (SELECT 1 FROM os_equipo oe
                                  JOIN orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
                                                        AND os.tipo = t.tipo
                                  JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
                                  WHERE oe.id_equipo = pe.id_equipo AND oe.eliminado_en IS NULL)) AS n_equipos_pendientes,
               (SELECT COUNT(DISTINCT IFNULL(ec.id_sede, 0)) FROM propuesta_equipo pe
                JOIN equipo_cliente ec ON ec.id_equipo = pe.id_equipo
                WHERE pe.id_propuesta = p_id_propuesta AND pe.id_equipo IS NOT NULL
                  AND NOT EXISTS (SELECT 1 FROM os_equipo oe
                                  JOIN orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
                                                        AND os.tipo = t.tipo
                                  JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
                                  WHERE oe.id_equipo = pe.id_equipo AND oe.eliminado_en IS NULL)) AS n_locales_pendientes,
               (SELECT CAST(JSON_ARRAYAGG(JSON_OBJECT('idOs', os.id_os, 'numero', os.numero, 'estado', os.estado)) AS CHAR)
                FROM orden_servicio os JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
                WHERE os.eliminado_en IS NULL AND os.estado <> 'anulada' AND os.tipo = t.tipo) AS ordenes_activas,
               (SELECT COUNT(*)
                FROM orden_servicio os JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
                WHERE os.eliminado_en IS NULL AND os.estado <> 'anulada' AND os.tipo = t.tipo) AS n_ordenes_activas
        FROM (SELECT _utf8mb4'OM' COLLATE utf8mb4_0900_ai_ci AS tipo UNION ALL SELECT _utf8mb4'OS' COLLATE utf8mb4_0900_ai_ci) t
        WHERE FIND_IN_SET(t.tipo, v_tipos) > 0
    ) x
    ORDER BY FIELD(x.tipo, 'OM', 'OS');
END$$

DELIMITER ;
