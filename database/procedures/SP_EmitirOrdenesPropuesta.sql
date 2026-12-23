-- #4483 (reunión con el cliente 14/12/2026) Emite de una vez, en UNA transacción, todas las órdenes que le faltan a una
-- propuesta aceptada: por cada tipo de FN_TiposOrdenPropuesta (OM y/o OS) y por cada local de los equipos pendientes de ese
-- tipo (regla 14/12: una orden por local). Si una falla, no se emite ninguna.
--   OM: todos los suministros de servicio de la propuesta · OS de una propuesta de Metrología: solo los mixtos · OS de otra
--   área: todos. #4517: la venta (Equipo / Instrumento / Pesa) va siempre en la OS. Los conceptos aplican a todos los equipos
--   de la orden (General), como sugiere la ficha.
--   p_datos: { idContacto (opcional: el de la propuesta), idTipoServicio?, fechaProgramadaDesde, fechaProgramadaHasta (obligatorias
--              si se emite una OS, AAAA-MM-DD), observaciones?, certRazonSocial?, certRuc?, certDireccion?, certContacto? }
-- Cada orden la crea SP_GuardarOrdenServicio en modo lote (@tw_os_lote = 1: no abre ni confirma su transacción). Sus
-- resultados (mensaje y orden) salen antes del resultado final; si alguna falla, su mensaje es el primero que no es 2.
-- Acción os_guardar.
-- Resultados: … de cada orden · 1 mensaje final · 2 órdenes emitidas (id_os, numero, tipo, estado, id_sede, sede, resumen_final).
DROP PROCEDURE IF EXISTS SP_EmitirOrdenesPropuesta;

DELIMITER $$

CREATE PROCEDURE SP_EmitirOrdenesPropuesta(
    IN p_id_usuario   BIGINT,
    IN p_id_propuesta BIGINT,
    IN p_datos        JSON
)
proc: BEGIN
    DECLARE v_tipos      VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_metro      TINYINT DEFAULT 0;
    DECLARE v_num_prop   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_contacto   BIGINT;
    DECLARE v_n          INT DEFAULT 0;
    DECLARE v_i          INT DEFAULT 1;
    DECLARE v_tipo       CHAR(2)      CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_sede       BIGINT;
    DECLARE v_con_eq     TINYINT;
    DECLARE v_conceptos  JSON;
    DECLARE v_equipos    JSON;
    DECLARE v_datos      JSON;
    DECLARE v_numeros    VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SET @tw_os_lote = NULL, @tw_os_lote_id = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_emit_plan;
        DROP TEMPORARY TABLE IF EXISTS tmp_emit_res;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET @tw_os_lote = NULL, @tw_os_lote_id = NULL;

    IF FN_PermisoAccion(p_id_usuario, 'os_guardar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para emitir órdenes de servicio.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM propuesta_comercial WHERE id_propuesta = p_id_propuesta AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Propuesta no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM propuesta_comercial WHERE id_propuesta = p_id_propuesta AND estado = 'aceptado') THEN
        SELECT 1 AS IdTipoMensaje, 'Las órdenes solo se emiten desde una propuesta aceptada por el cliente.' AS Mensaje; LEAVE proc;
    END IF;

    SET p_datos  = IF(p_datos IS NULL OR JSON_TYPE(p_datos) <> 'OBJECT', JSON_OBJECT(), p_datos);
    SET v_tipos  = FN_TiposOrdenPropuesta(p_id_propuesta);
    SET v_metro  = IF(FIND_IN_SET('OM', v_tipos) > 0, 1, 0);
    SELECT numero_base, id_contacto INTO v_num_prop, v_contacto FROM propuesta_comercial WHERE id_propuesta = p_id_propuesta;
    SET v_contacto = COALESCE(CAST(NULLIF(FN_JsonTexto(p_datos, '$.idContacto'), '') AS UNSIGNED), v_contacto);

    -- Plan: una orden por tipo y local de los equipos pendientes de ese tipo; sin equipos cotizados, una por tipo si aún no tiene
    DROP TEMPORARY TABLE IF EXISTS tmp_emit_plan;
    CREATE TEMPORARY TABLE tmp_emit_plan (n INT AUTO_INCREMENT PRIMARY KEY, tipo CHAR(2), id_sede BIGINT NULL, con_equipos TINYINT)
        DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;
    DROP TEMPORARY TABLE IF EXISTS tmp_emit_res;
    CREATE TEMPORARY TABLE tmp_emit_res (id_os BIGINT PRIMARY KEY);

    INSERT INTO tmp_emit_plan (tipo, id_sede, con_equipos)
    SELECT t.tipo, ec.id_sede, 1
    FROM (SELECT _utf8mb4'OM' COLLATE utf8mb4_0900_ai_ci AS tipo UNION ALL SELECT _utf8mb4'OS' COLLATE utf8mb4_0900_ai_ci) t
    JOIN propuesta_equipo pe ON pe.id_propuesta = p_id_propuesta AND pe.id_equipo IS NOT NULL
    JOIN equipo_cliente ec   ON ec.id_equipo = pe.id_equipo
    WHERE FIND_IN_SET(t.tipo, v_tipos) > 0
      AND NOT EXISTS (SELECT 1 FROM os_equipo oe
                      JOIN orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
                                            AND os.tipo = t.tipo
                      JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
                      WHERE oe.id_equipo = pe.id_equipo AND oe.eliminado_en IS NULL)
    GROUP BY t.tipo, ec.id_sede
    ORDER BY FIELD(t.tipo, 'OM', 'OS'), ec.id_sede;

    IF NOT EXISTS (SELECT 1 FROM propuesta_equipo pe WHERE pe.id_propuesta = p_id_propuesta AND pe.id_equipo IS NOT NULL) THEN
        INSERT INTO tmp_emit_plan (tipo, id_sede, con_equipos)
        SELECT t.tipo, NULL, 0
        FROM (SELECT _utf8mb4'OM' COLLATE utf8mb4_0900_ai_ci AS tipo UNION ALL SELECT _utf8mb4'OS' COLLATE utf8mb4_0900_ai_ci) t
        WHERE FIND_IN_SET(t.tipo, v_tipos) > 0
          AND NOT EXISTS (SELECT 1 FROM orden_servicio os
                          JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
                          WHERE os.eliminado_en IS NULL AND os.estado <> 'anulada' AND os.tipo = t.tipo)
        ORDER BY FIELD(t.tipo, 'OM', 'OS');
    END IF;

    SELECT COUNT(*) INTO v_n FROM tmp_emit_plan;
    IF v_n = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_emit_plan;
        DROP TEMPORARY TABLE IF EXISTS tmp_emit_res;
        SELECT 1 AS IdTipoMensaje, 'La propuesta ya tiene emitidas todas sus órdenes: no queda nada por emitir.' AS Mensaje; LEAVE proc;
    END IF;

    SET SESSION group_concat_max_len = 1048576;
    SET @tw_os_lote = 1;
    START TRANSACTION;

    WHILE v_i <= v_n DO
        SELECT tipo, id_sede, con_equipos INTO v_tipo, v_sede, v_con_eq FROM tmp_emit_plan WHERE n = v_i;

        -- Conceptos del tipo, en el orden de la propuesta (cada ítem es un concepto)
        SELECT CAST(CONCAT('[', IFNULL(GROUP_CONCAT(JSON_OBJECT('idSuministro', s.id_suministro, 'alcance', NULLIF(TRIM(i.alcance), ''),
                                                               'idItem', i.id_item)
                                                    ORDER BY FIELD(i.seccion, 'principal', 'opcional'), i.orden, i.id_item SEPARATOR ','), ''),
                           ']') AS JSON)
          INTO v_conceptos
        FROM propuesta_item i
        JOIN suministros s ON s.id_suministro = i.id_catalogo_item AND s.eliminado_en IS NULL
        WHERE i.id_propuesta = p_id_propuesta AND i.eliminado_en IS NULL AND IFNULL(i.es_espaciado, 0) = 0
          -- #4517: la venta (Equipo / Instrumento / Pesa) va siempre en la OS y nunca en la OM
          AND ((v_tipo = 'OM' AND s.clase = 'servicio')
               OR (v_tipo = 'OS' AND (s.clase IN ('equipo', 'instrumento', 'pesa')
                                      OR (s.clase = 'servicio' AND (v_metro = 0 OR (s.aplica_servicio = 1 AND s.aplica_metrologia = 1))))));

        -- Equipos pendientes del tipo en ese local
        SELECT CAST(CONCAT('[', IFNULL(GROUP_CONCAT(DISTINCT JSON_OBJECT('idEquipo', pe.id_equipo) SEPARATOR ','), ''), ']') AS JSON)
          INTO v_equipos
        FROM propuesta_equipo pe
        JOIN equipo_cliente ec ON ec.id_equipo = pe.id_equipo
        WHERE v_con_eq = 1 AND pe.id_propuesta = p_id_propuesta AND pe.id_equipo IS NOT NULL
          AND IFNULL(ec.id_sede, 0) = IFNULL(v_sede, 0)
          AND NOT EXISTS (SELECT 1 FROM os_equipo oe
                          JOIN orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
                                                AND os.tipo = v_tipo
                          JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
                          WHERE oe.id_equipo = pe.id_equipo AND oe.eliminado_en IS NULL);

        SET v_datos = JSON_SET(p_datos, '$.tipo', v_tipo, '$.idContacto', v_contacto);
        SET @tw_os_lote_id = NULL;
        CALL SP_GuardarOrdenServicio(p_id_usuario, 0, p_id_propuesta, v_datos, v_conceptos, v_equipos, 1, NULL);

        IF @tw_os_lote_id IS NULL THEN
            -- SP_GuardarOrdenServicio ya devolvió el motivo (su mensaje sale antes que este)
            ROLLBACK;
            SET @tw_os_lote = NULL;
            DROP TEMPORARY TABLE IF EXISTS tmp_emit_plan;
            DROP TEMPORARY TABLE IF EXISTS tmp_emit_res;
            SELECT 1 AS IdTipoMensaje, CONCAT('No se emitió ninguna orden: falló la ', IF(v_tipo = 'OM', 'OM', 'OS'),
                                              ' ', v_i, ' de ', v_n, '.') AS Mensaje;
            LEAVE proc;
        END IF;
        INSERT INTO tmp_emit_res (id_os) VALUES (@tw_os_lote_id);
        SET v_i = v_i + 1;
    END WHILE;

    COMMIT;
    SET @tw_os_lote = NULL, @tw_os_lote_id = NULL;

    SELECT GROUP_CONCAT(os.numero ORDER BY FIELD(os.tipo, 'OM', 'OS'), os.id_os SEPARATOR ', ') INTO v_numeros
    FROM tmp_emit_res r JOIN orden_servicio os ON os.id_os = r.id_os;

    SELECT 2 AS IdTipoMensaje, CONCAT('Órdenes emitidas: ', v_numeros, '. Quedaron disponibles para Programación.') AS Mensaje;
    SELECT os.id_os, os.numero, os.tipo, os.estado, os.id_sede, sc.nombre AS sede, 1 AS resumen_final
    FROM tmp_emit_res r
    JOIN orden_servicio os ON os.id_os = r.id_os
    LEFT JOIN sede_cliente sc ON sc.id_sede = os.id_sede
    ORDER BY FIELD(os.tipo, 'OM', 'OS'), os.id_os;

    DROP TEMPORARY TABLE IF EXISTS tmp_emit_plan;
    DROP TEMPORARY TABLE IF EXISTS tmp_emit_res;
END$$

DELIMITER ;
