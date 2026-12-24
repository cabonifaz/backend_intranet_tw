-- HU-40 / HU-43 / HU-44 (Sprint 4) Registrar (emitir) una OS/OM o guardar la edición autorizada.
--   Las OS/OM no tienen borrador: al registrarse quedan EMITIDAS (disponibles para Programación). Para modificar una orden
--   emitida hace falta una solicitud de edición APROBADA por el Jefe Comercial; al guardar, la solicitud queda ejecutada.
--   Supervisor y administrador (con os_guardar) editan directamente, sin solicitud (queda en la auditoría como edición directa).
--   p_id_os = 0: crea la orden desde la propuesta aceptada p_id_propuesta. Una propuesta puede ejecutarse en varias
--     OS/OM (los equipos se dividen en lotes) mientras le queden equipos cotizados sin OS/OM activa.
--   p_datos: { idContacto, idTipoServicio (TIPO_SERVICIO, para la matriz SSOMA; opcional; si no viene se deduce de los suministros de los conceptos (Obs 4) y, si ninguno tiene tipo, 1 = Mantenimiento Preventivo), fechaProgramadaDesde, fechaProgramadaHasta (solo OS, AAAA-MM-DD), observaciones,
--              certRazonSocial, certRuc, certDireccion, certContacto (OS y OM desde #4485; editables solo si es tercerizado;
--              obligatorios solo en OM) }
--   p_conceptos: [{ idSuministro, alcance?, idOsConcepto?, idItem? }]  (idItem = línea de la propuesta, #4435)  suministros de clase servicio, sin precios, en orden. Se
--     admite el mismo suministro varias veces (otro alcance = otro concepto). Sin alcance, se toma el del concepto
--     guardado (idOsConcepto) o, por orden de aparición, el del ítem de la propuesta / concepto anterior del mismo suministro.
--   p_equipos: [{ idEquipo, conceptosIdx: [posición 0..n-1 en p_conceptos] }]  o, compatible, { idEquipo,
--     conceptos: [idSuministro] } (aplica a todos los conceptos de ese suministro). Un concepto que ningún equipo elige
--     aplica a toda la orden ("General").
--   p_emitir: debe ser 1 (las órdenes se emiten al guardar). Exige contacto, al menos un concepto, el rango de fecha
--     programada (OS) y los datos del certificado (OM).
--   p_importacion (opcional, HU-44): resumen de la importación por Excel aplicada en el formulario
--     { nombreArchivo, modo (fusionar|reemplazar), conceptos, equipos, relaciones, advertencias } → auditoría.
-- Regla 14/12 (reunión con el cliente): una OS/OM es de un solo local. Todos los equipos deben ser de la misma sede del
--   cliente y la orden toma esa sede (sin equipos, la de la propuesta). Con varios locales, una orden por local.
-- #4483 (14/12/2026) OS y OM en paralelo: el tipo lo decide FN_TiposOrdenPropuesta (RQ de Metrología → OM y, si hay
--   suministros mixtos, también OS; otra área → OS). p_datos.tipo (OS|OM) elige cuál se emite (lo fija la bandeja: OS u OM);
--   sin tipo, el primero de la lista. Los equipos se reparten por tipo: el mismo equipo puede estar en la OM y en la OS de la
--   propuesta, pero no en dos órdenes activas del mismo tipo. La OS de una propuesta de Metrología solo lleva los suministros
--   mixtos (aplica_servicio = 1 y aplica_metrologia = 1).
--   #4517 (18/12/2026): la OS también admite como conceptos los suministros de venta (Equipo / Instrumento / Pesa), sin flags;
--   la OM, solo servicios. Una OS solo de venta toma por defecto el tipo de servicio Instalación.
--   #4517 (corrección 24/12/2026): el tipo sale del reparto ítem por ítem (FN_SuministroEnOrden): un servicio con
--   aplica_metrologia genera OM aunque el RQ sea de Comercial. La restricción de la OS (solo venta y mixtos) aplica cuando el
--   RQ es de Metrología (FN_PropuestaRqMetrologia).
--   Modo lote (SP_EmitirOrdenesPropuesta): con @tw_os_lote = 1 no abre ni confirma su transacción (la maneja el llamador)
--   y deja el id creado en @tw_os_lote_id.
-- Resultados: 1 mensaje, 2 orden (id_os, numero, tipo, estado).
DROP PROCEDURE IF EXISTS SP_GuardarOrdenServicio;

DELIMITER $$

CREATE PROCEDURE SP_GuardarOrdenServicio(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_propuesta BIGINT,
    IN p_datos        JSON,
    IN p_conceptos    JSON,
    IN p_equipos      JSON,
    IN p_emitir       TINYINT,
    IN p_importacion  JSON
)
proc: BEGIN
    DECLARE v_id_os      BIGINT DEFAULT NULL;
    DECLARE v_id_prop    BIGINT;
    DECLARE v_estado     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado_nue VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo       CHAR(2);
    DECLARE v_resp       BIGINT;
    DECLARE v_id_cliente BIGINT;
    DECLARE v_id_sol     BIGINT DEFAULT NULL;
    DECLARE v_directo    TINYINT DEFAULT 0;
    DECLARE v_numero    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_otra       VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tercero    TINYINT DEFAULT 0;
    DECLARE v_contacto   BIGINT;
    DECLARE v_desde      DATE;
    DECLARE v_hasta      DATE;
    DECLARE v_obs        TEXT         CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_c_razon    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_c_ruc      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_c_dir      VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_c_cont     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_emitida    TINYINT DEFAULT 0;
    DECLARE v_n_conc     INT DEFAULT 0;
    DECLARE v_n_eq       INT DEFAULT 0;
    DECLARE v_n_rel      INT DEFAULT 0;
    DECLARE v_error      VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_usuario    VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cliente    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_num_prop   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_os_activas INT DEFAULT 0;
    DECLARE v_eq_cot     INT DEFAULT 0;
    DECLARE v_eq_pend    INT DEFAULT 0;
    DECLARE v_tipo_serv  INT DEFAULT NULL;
    DECLARE v_tipo_deriv INT DEFAULT NULL;
    DECLARE v_eq_total   INT DEFAULT 0;
    DECLARE v_eq_usados  INT DEFAULT 0;
    DECLARE v_eq_libres  INT DEFAULT 0;
    DECLARE v_eq_actuales INT DEFAULT 0;
    DECLARE v_eq_tope    INT DEFAULT NULL;
    DECLARE v_id_sede_eq BIGINT DEFAULT NULL;
    DECLARE v_tipos      VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo_ped   VARCHAR(5)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_metro      TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_conc;
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_rel;
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_raw;
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_src;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'os_guardar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para crear o editar órdenes de servicio.' AS Mensaje; LEAVE proc;
    END IF;
    IF IFNULL(p_emitir, 1) = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Las órdenes de servicio deben emitirse al guardar.' AS Mensaje; LEAVE proc;
    END IF;

    -- ── Orden: nueva o existente ────────────────────────────────────────────
    IF IFNULL(p_id_os, 0) > 0 THEN
        SELECT os.id_os, os.id_propuesta, os.estado, os.tipo, os.id_responsable_comercial, os.numero
          INTO v_id_os, v_id_prop, v_estado, v_tipo, v_resp, v_numero
        FROM orden_servicio os WHERE os.id_os = p_id_os AND os.eliminado_en IS NULL;
        IF v_id_os IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Orden de servicio no encontrada.' AS Mensaje; LEAVE proc;
        END IF;
        IF v_id_prop IS NULL THEN
            SELECT 1 AS IdTipoMensaje, 'Esta orden es anterior al módulo y no tiene propuesta origen: no se puede editar aquí.' AS Mensaje;
            LEAVE proc;
        END IF;
        SELECT MAX(s.id_solicitud) INTO v_id_sol FROM os_solicitud s
        WHERE s.id_os = v_id_os AND s.tipo = 'edicion' AND s.estado = 'aprobada' AND s.id_solicitante = p_id_usuario
          AND s.eliminado_en IS NULL;
        -- Supervisor y administrador editan sin solicitud
        SELECT IF(COUNT(*) > 0, 1, 0) INTO v_directo FROM usuario u
        WHERE u.id_usuario = p_id_usuario AND u.rol_sistema IN ('supervisor', 'administrador');
        IF (v_id_sol IS NULL AND v_directo = 0) OR v_estado NOT IN ('borrador', 'emitida', 'programada', 'reprogramada') THEN
            SELECT 1 AS IdTipoMensaje,
                   CONCAT('La orden está ', UPPER(REPLACE(v_estado, '_', ' ')),
                          ': para modificarla solicite la edición al Jefe Comercial.') AS Mensaje;
            LEAVE proc;
        END IF;
        SET v_emitida = 1;
    ELSE
        SET v_id_prop = p_id_propuesta;
        IF NOT EXISTS (SELECT 1 FROM propuesta_comercial WHERE id_propuesta = v_id_prop AND eliminado_en IS NULL) THEN
            SELECT 1 AS IdTipoMensaje, 'Propuesta no encontrada.' AS Mensaje; LEAVE proc;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM propuesta_comercial WHERE id_propuesta = v_id_prop AND estado = 'aceptado') THEN
            SELECT 1 AS IdTipoMensaje, 'La OS/OM solo se genera desde una propuesta aceptada por el cliente.' AS Mensaje; LEAVE proc;
        END IF;
        IF EXISTS (SELECT 1 FROM propuesta_comercial p, propuesta_comercial p2
                   WHERE p.id_propuesta = v_id_prop AND p2.numero_base = p.numero_base AND p2.estado = 'aceptado'
                     AND p2.eliminado_en IS NULL AND p2.version > p.version) THEN
            SELECT 1 AS IdTipoMensaje, 'Hay una versión aceptada más reciente de esta propuesta: genere la orden desde esa versión.' AS Mensaje;
            LEAVE proc;
        END IF;
        -- #4483: tipo de la orden nueva (OS u OM) entre los que genera la propuesta
        SET v_tipos    = FN_TiposOrdenPropuesta(v_id_prop);
        SET v_tipo_ped = UPPER(NULLIF(TRIM(FN_JsonTexto(IFNULL(p_datos, JSON_OBJECT()), '$.tipo')), ''));
        IF v_tipo_ped IS NOT NULL AND v_tipo_ped NOT IN ('OS', 'OM') THEN
            SELECT 1 AS IdTipoMensaje, 'Tipo de orden no válido: use OS u OM.' AS Mensaje; LEAVE proc;
        END IF;
        IF v_tipo_ped IS NOT NULL AND FIND_IN_SET(v_tipo_ped, v_tipos) = 0 THEN
            SELECT 1 AS IdTipoMensaje,
                   CONCAT('Esta propuesta no genera una ', IF(v_tipo_ped = 'OM', 'orden de metrología', 'orden de servicio'),
                          IF(v_tipo_ped = 'OS', ': ninguno de sus suministros va en una OS (venta, servicio técnico o mixto).',
                             ': ninguno de sus suministros de servicio aplica a metrología.')) AS Mensaje;
            LEAVE proc;
        END IF;
        SET v_tipo = IFNULL(v_tipo_ped, SUBSTRING_INDEX(v_tipos, ',', 1));
        SELECT COALESCE(p.id_responsable, p.id_creador) INTO v_resp FROM propuesta_comercial p WHERE p.id_propuesta = v_id_prop;

        -- Varias OS/OM por propuesta: mientras queden equipos cotizados sin orden activa DEL MISMO TIPO (#4483: el mismo equipo
        -- puede estar en la OM y en la OS de la propuesta)
        SELECT numero_base INTO v_num_prop FROM propuesta_comercial WHERE id_propuesta = v_id_prop;
        SELECT COUNT(*) INTO v_os_activas
        FROM orden_servicio os JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
        WHERE os.eliminado_en IS NULL AND os.estado <> 'anulada' AND os.tipo = v_tipo;
        SELECT COUNT(DISTINCT pe.id_equipo) INTO v_eq_cot
        FROM propuesta_equipo pe WHERE pe.id_propuesta = v_id_prop AND pe.id_equipo IS NOT NULL;
        SELECT COUNT(DISTINCT pe.id_equipo) INTO v_eq_pend
        FROM propuesta_equipo pe
        WHERE pe.id_propuesta = v_id_prop AND pe.id_equipo IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM os_equipo oe
                          JOIN orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
                                                AND os.tipo = v_tipo
                          JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta AND po.numero_base = v_num_prop
                          WHERE oe.id_equipo = pe.id_equipo AND oe.eliminado_en IS NULL);
        IF (v_eq_cot > 0 AND v_eq_pend = 0) OR (v_eq_cot = 0 AND v_os_activas > 0) THEN
            SELECT 1 AS IdTipoMensaje,
                   IF(v_eq_cot > 0,
                      CONCAT('Todos los equipos de la propuesta ya están en ', IF(v_tipo = 'OM', 'órdenes de metrología', 'órdenes de servicio'), ' activas.'),
                      CONCAT('La propuesta ya tiene una ', IF(v_tipo = 'OM', 'orden de metrología', 'orden de servicio'), ' activa.')) AS Mensaje;
            LEAVE proc;
        END IF;
        SET v_estado = 'nueva';
    END IF;

    SELECT p.id_cliente, IFNULL(p.es_tercerizado, 0), c.razon_social
      INTO v_id_cliente, v_tercero, v_cliente
    FROM propuesta_comercial p JOIN cliente c ON c.id_cliente = p.id_cliente
    WHERE p.id_propuesta = v_id_prop;
    -- #4483: propuesta de un RQ de Metrología: su OS paralela solo lleva la venta y los suministros mixtos.
    -- #4517 (24/12/2026): se mira el área del RQ, no si la propuesta genera OM (un RQ de Comercial con un servicio de
    -- metrología también genera OM, y su OS sigue llevando el resto de servicios).
    SET v_metro = FN_PropuestaRqMetrologia(v_id_prop);

    -- ── Datos del documento ─────────────────────────────────────────────────
    SET p_datos    = IFNULL(p_datos, JSON_OBJECT());
    SET v_contacto = CAST(NULLIF(FN_JsonTexto(p_datos, '$.idContacto'), '') AS UNSIGNED);
    SET v_obs      = NULLIF(TRIM(FN_JsonTexto(p_datos, '$.observaciones')), '');
    -- M10 SSOMA (02/12/2026): tipo de servicio (catálogo TIPO_SERVICIO) para cruzar con la matriz Cliente × Servicio.
    -- Opcional por compatibilidad con el front actual; en la edición, si no viene, se conserva el que tenía.
    SET v_tipo_serv = CAST(NULLIF(FN_JsonTexto(p_datos, '$.idTipoServicio'), '') AS UNSIGNED);
    IF v_tipo = 'OS' THEN
        SET v_desde = STR_TO_DATE(LEFT(FN_JsonTexto(p_datos, '$.fechaProgramadaDesde'), 10), '%Y-%m-%d');
        SET v_hasta = STR_TO_DATE(LEFT(FN_JsonTexto(p_datos, '$.fechaProgramadaHasta'), 10), '%Y-%m-%d');
    END IF;

    IF v_contacto IS NOT NULL AND NOT EXISTS (SELECT 1 FROM contacto_cliente WHERE id_contacto = v_contacto
                                                AND id_cliente = v_id_cliente AND SoftDelete = 0) THEN
        SET v_error = 'El contacto no pertenece al cliente.';
    ELSEIF v_tipo_serv IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'TIPO_SERVICIO' AND IdEmpresa = 1
                                                     AND Num1 = v_tipo_serv) THEN
        SET v_error = 'El tipo de servicio no es válido.';
    ELSEIF v_desde IS NOT NULL AND v_hasta IS NOT NULL AND v_desde > v_hasta THEN
        SET v_error = 'La fecha programada "Desde" no puede ser posterior a "Hasta".';
    ELSEIF CHAR_LENGTH(IFNULL(v_obs, '')) > 2000 THEN
        SET v_error = 'Las observaciones admiten hasta 2000 caracteres.';
    END IF;

    -- Certificado (OS y OM, #4485 08/12/2026): si no es tercerizado, son los datos del cliente contratante (no editables).
    -- Tercerizado: los que envía el front; el que no llegue se toma del tercero de la propuesta (lo mismo que precarga la ficha).
    -- Obligatorios solo en OM (en OS solo algunos servicios emiten certificado).
    BEGIN
        IF v_tercero = 1 THEN
            SET v_c_razon = NULLIF(TRIM(FN_JsonTexto(p_datos, '$.certRazonSocial')), '');
            SET v_c_ruc   = NULLIF(REGEXP_REPLACE(IFNULL(FN_JsonTexto(p_datos, '$.certRuc'), ''), '[^0-9]', ''), '');
            SET v_c_dir   = NULLIF(TRIM(FN_JsonTexto(p_datos, '$.certDireccion')), '');
            SET v_c_cont  = NULLIF(TRIM(FN_JsonTexto(p_datos, '$.certContacto')), '');
            SELECT COALESCE(v_c_razon, NULLIF(TRIM(p.tercero_razon_social), '')),
                   COALESCE(v_c_ruc, NULLIF(TRIM(p.tercero_ruc), '')),
                   COALESCE(v_c_dir, NULLIF(TRIM(p.tercero_direccion), ''))
              INTO v_c_razon, v_c_ruc, v_c_dir
            FROM propuesta_comercial p WHERE p.id_propuesta = v_id_prop;
        ELSE
            SELECT c.razon_social, c.ruc, COALESCE(NULLIF(c.direccion_fiscal, ''), c.domicilio_fiscal)
              INTO v_c_razon, v_c_ruc, v_c_dir
            FROM cliente c WHERE c.id_cliente = v_id_cliente;
            SELECT nombres INTO v_c_cont FROM contacto_cliente WHERE id_contacto = v_contacto;
        END IF;
        IF v_error IS NULL AND v_c_ruc IS NOT NULL AND v_c_ruc NOT REGEXP '^[0-9]{11}$' THEN
            SET v_error = 'El RUC del certificado debe tener 11 dígitos.';
        ELSEIF v_error IS NULL AND (CHAR_LENGTH(IFNULL(v_c_razon, '')) > 300 OR CHAR_LENGTH(IFNULL(v_c_dir, '')) > 500
                                    OR CHAR_LENGTH(IFNULL(v_c_cont, '')) > 200) THEN
            SET v_error = 'Algún dato del certificado es demasiado largo.';
        END IF;
    END;

    IF v_error IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje; LEAVE proc;
    END IF;

    -- ── Conceptos y equipos ─────────────────────────────────────────────────
    -- Conceptos: uno por posición (se admite el mismo suministro varias veces). k = aparición del suministro en la lista.
    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_conc;
    CREATE TEMPORARY TABLE tmp_os_g_conc (pos INT PRIMARY KEY, id_suministro BIGINT, alcance VARCHAR(100), id_os_concepto BIGINT,
                                          k INT, id_item BIGINT NULL) DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;
    INSERT INTO tmp_os_g_conc
    SELECT j.pos, j.id, NULLIF(TRIM(LEFT(j.alcance, 100)), ''), j.id_oc,
           ROW_NUMBER() OVER (PARTITION BY j.id ORDER BY j.pos), NULLIF(j.id_item, 0)
    FROM JSON_TABLE(IFNULL(p_conceptos, JSON_ARRAY()), '$[*]'
                    COLUMNS (pos FOR ORDINALITY,
                             id      BIGINT        PATH '$.idSuministro',
                             alcance VARCHAR(200)  PATH '$.alcance',
                             id_oc   BIGINT        PATH '$.idOsConcepto',
                             id_item BIGINT        PATH '$.idItem')) j
    WHERE j.id IS NOT NULL;

    -- idOsConcepto que no es de esta orden: se trata como concepto nuevo
    UPDATE tmp_os_g_conc t
    LEFT JOIN os_concepto oc ON oc.id = t.id_os_concepto AND oc.id_os = IFNULL(v_id_os, 0) AND oc.eliminado_en IS NULL
    SET t.id_os_concepto = IF(oc.id IS NULL, NULL, t.id_os_concepto),
        t.alcance        = IF(oc.id IS NOT NULL AND t.alcance IS NULL, oc.alcance, t.alcance);

    -- Alcance que no llegó: por orden de aparición del suministro, el del concepto guardado (edición) o el del ítem
    -- de la propuesta (orden nueva)
    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_src;
    CREATE TEMPORARY TABLE tmp_os_g_src (id_suministro BIGINT, k INT, alcance VARCHAR(100))
                                        DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;
    IF v_id_os IS NOT NULL THEN
        INSERT INTO tmp_os_g_src
        SELECT oc.id_suministro, ROW_NUMBER() OVER (PARTITION BY oc.id_suministro ORDER BY oc.orden, oc.id), oc.alcance
        FROM os_concepto oc WHERE oc.id_os = v_id_os AND oc.eliminado_en IS NULL;
    ELSE
        INSERT INTO tmp_os_g_src
        SELECT i.id_catalogo_item,
               ROW_NUMBER() OVER (PARTITION BY i.id_catalogo_item ORDER BY FIELD(i.seccion, 'principal', 'opcional'), i.orden, i.id_item),
               NULLIF(TRIM(i.alcance), '')
        FROM propuesta_item i
        WHERE i.id_propuesta = v_id_prop AND i.eliminado_en IS NULL AND IFNULL(i.es_espaciado, 0) = 0 AND i.id_catalogo_item IS NOT NULL;
    END IF;
    UPDATE tmp_os_g_conc t
    JOIN tmp_os_g_src x ON x.id_suministro = t.id_suministro AND x.k = t.k
    SET t.alcance = x.alcance
    WHERE t.alcance IS NULL AND t.id_os_concepto IS NULL;
    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_src;

    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_eq;
    CREATE TEMPORARY TABLE tmp_os_g_eq (orden INT, id_equipo BIGINT, PRIMARY KEY (id_equipo));
    INSERT IGNORE INTO tmp_os_g_eq
    SELECT j.orden, j.id FROM JSON_TABLE(IFNULL(p_equipos, JSON_ARRAY()), '$[*]'
                          COLUMNS (orden FOR ORDINALITY, id BIGINT PATH '$.idEquipo')) j
    WHERE j.id IS NOT NULL;

    -- Relación pedida: por posición (conceptosIdx, base 0) o, compatible, por suministro (conceptos)
    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_raw;
    CREATE TEMPORARY TABLE tmp_os_g_raw (id_equipo BIGINT, pos INT, id_suministro BIGINT);
    INSERT INTO tmp_os_g_raw
    SELECT j.id, j.idx + 1, NULL
    FROM JSON_TABLE(IFNULL(p_equipos, JSON_ARRAY()), '$[*]'
                    COLUMNS (id BIGINT PATH '$.idEquipo',
                             NESTED PATH '$.conceptosIdx[*]' COLUMNS (idx INT PATH '$'))) j
    WHERE j.id IS NOT NULL AND j.idx IS NOT NULL;
    INSERT INTO tmp_os_g_raw
    SELECT j.id, NULL, j.id_sum
    FROM JSON_TABLE(IFNULL(p_equipos, JSON_ARRAY()), '$[*]'
                    COLUMNS (id      BIGINT PATH '$.idEquipo',
                             con_idx INT    EXISTS PATH '$.conceptosIdx',
                             NESTED PATH '$.conceptos[*]' COLUMNS (id_sum BIGINT PATH '$'))) j
    WHERE j.id IS NOT NULL AND j.id_sum IS NOT NULL AND j.con_idx = 0;

    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_rel;
    CREATE TEMPORARY TABLE tmp_os_g_rel (id_equipo BIGINT, pos INT, PRIMARY KEY (id_equipo, pos));
    INSERT IGNORE INTO tmp_os_g_rel
    SELECT r.id_equipo, c.pos
    FROM tmp_os_g_raw r
    JOIN tmp_os_g_conc c ON (r.pos IS NOT NULL AND c.pos = r.pos) OR (r.pos IS NULL AND c.id_suministro = r.id_suministro);

    SELECT COUNT(*) INTO v_n_conc FROM tmp_os_g_conc;
    SELECT COUNT(*) INTO v_n_eq   FROM tmp_os_g_eq;

    -- Obs 4 (10/12/2026) Tipo de servicio automático desde los conceptos (#4482: los tipos de servicio base que cada suministro
    -- hereda de su Tipo de Suministro, migración 147): si todos apuntan a un solo tipo, ese; si hay varios, el que más conceptos
    -- cubre (empate: el del primer concepto). Provisional hasta que el cliente confirme la regla para propuestas con varios
    -- tipos. Solo se usa si el front no envía idTipoServicio.
    SELECT st.id_tipo_servicio INTO v_tipo_deriv
    FROM   tmp_os_g_conc t
    JOIN   suministros s    ON s.id_suministro = t.id_suministro
    JOIN   tabla_maestra tm ON tm.IdMaestro = 72 AND tm.IdEmpresa = 1 AND tm.String2 = s.tipo AND tm.eliminado_en IS NULL
    JOIN   tipo_suministro_tipo_servicio st ON st.id_tipo_suministro = tm.Num1
    WHERE  s.clase = 'servicio'
    GROUP BY st.id_tipo_servicio
    ORDER BY COUNT(DISTINCT t.pos) DESC, MIN(t.pos), st.id_tipo_servicio
    LIMIT 1;
    -- #4517: una OS solo de venta (sin conceptos de servicio) toma por defecto Instalación (TIPO_SERVICIO código INSTALACION)
    IF v_tipo_deriv IS NULL AND EXISTS (SELECT 1 FROM tmp_os_g_conc t JOIN suministros s ON s.id_suministro = t.id_suministro
                                        WHERE s.clase IN ('equipo', 'instrumento', 'pesa')) THEN
        SELECT MIN(Num1) INTO v_tipo_deriv FROM tabla_maestra
        WHERE IdMaestro = 3 AND IdEmpresa = 1 AND String2 = 'INSTALACION' AND eliminado_en IS NULL;
    END IF;
    SELECT COUNT(*) INTO v_n_rel  FROM tmp_os_g_rel;

    -- #4484 (08/12/2026) Reemplazo 1↔1: la orden puede cambiar equipos de la propuesta por otros, pero no superar el total
    -- cotizado. Tope = equipos cotizados (cada fila de propuesta_equipo es un equipo; el mismo equipo repetido cuenta una vez)
    -- − equipos ya incluidos en las OTRAS OS/OM activas de la propuesta (todas sus versiones). Sin equipos cotizados: sin tope.
    SELECT COUNT(DISTINCT pe.id_equipo) + IFNULL(SUM(pe.id_equipo IS NULL), 0) INTO v_eq_total
    FROM   propuesta_equipo pe WHERE pe.id_propuesta = v_id_prop;
    SELECT COUNT(DISTINCT oe.id_equipo) INTO v_eq_usados
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada' AND os.id_os <> IFNULL(v_id_os, 0)
                            AND os.tipo = v_tipo
    JOIN   propuesta_comercial po ON po.id_propuesta = os.id_propuesta
    JOIN   propuesta_comercial pa ON pa.id_propuesta = v_id_prop AND pa.numero_base = po.numero_base
    WHERE  oe.eliminado_en IS NULL;
    -- Bug 14/12: el tope nunca baja de los cotizados que no están en otra orden activa ni de los equipos que la orden
    -- editada ya tiene (igual que SP_PrepararOrdenServicio). v_eq_tope NULL = sin tope.
    SELECT COUNT(DISTINCT pe.id_equipo) INTO v_eq_libres
    FROM   propuesta_equipo pe
    WHERE  pe.id_propuesta = v_id_prop AND pe.id_equipo IS NOT NULL
      AND  NOT EXISTS (SELECT 1 FROM os_equipo oe
                       JOIN orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
                                             AND os.id_os <> IFNULL(v_id_os, 0) AND os.tipo = v_tipo
                       JOIN propuesta_comercial po ON po.id_propuesta = os.id_propuesta
                       JOIN propuesta_comercial pa ON pa.id_propuesta = v_id_prop AND pa.numero_base = po.numero_base
                       WHERE oe.id_equipo = pe.id_equipo AND oe.eliminado_en IS NULL);
    SELECT COUNT(DISTINCT oe.id_equipo) INTO v_eq_actuales
    FROM   os_equipo oe WHERE oe.id_os = IFNULL(v_id_os, 0) AND oe.eliminado_en IS NULL;
    SET v_eq_tope = IF(v_eq_total = 0, NULL, GREATEST(v_eq_total - v_eq_usados, v_eq_libres, v_eq_actuales));

    IF v_n_conc > 200 THEN
        SET v_error = 'Una orden admite hasta 200 conceptos.';
    ELSEIF v_n_eq > 1000 THEN
        SET v_error = 'Una orden admite hasta 1000 equipos.';
    ELSEIF v_id_os IS NULL AND v_eq_tope IS NOT NULL AND v_eq_tope <= 0 THEN
        SET v_error = CONCAT('Las órdenes activas de la propuesta ya cubren sus ', v_eq_total, ' equipos cotizados.');
    ELSEIF v_eq_tope IS NOT NULL AND v_n_eq > v_eq_tope THEN
        SET v_error = IF(v_eq_usados > 0,
                         CONCAT('La orden puede tener hasta ', v_eq_tope, ' equipos: la propuesta cotizó ',
                                v_eq_total, ' y ', v_eq_usados, ' ya están en otras órdenes activas. Puede reemplazar equipos, pero no agregar más.'),
                         CONCAT('La orden puede tener hasta ', v_eq_total,
                                ' equipos (los cotizados en la propuesta). Puede reemplazar equipos, pero no agregar más.'));
    ELSEIF EXISTS (SELECT 1 FROM tmp_os_g_conc t
                   WHERE NOT EXISTS (SELECT 1 FROM suministros s WHERE s.id_suministro = t.id_suministro
                                       -- #4517: la OS también lleva la venta (Equipo / Instrumento / Pesa); la OM, solo servicios
                                       AND (s.clase = 'servicio' OR (v_tipo = 'OS' AND s.clase IN ('equipo', 'instrumento', 'pesa')))
                                       AND s.eliminado_en IS NULL AND s.estado = 'activo')
                     -- un concepto ya guardado se conserva aunque el suministro se haya desactivado después
                     AND NOT EXISTS (SELECT 1 FROM os_concepto oc WHERE oc.id_os = IFNULL(v_id_os, 0)
                                       AND oc.id_suministro = t.id_suministro AND oc.eliminado_en IS NULL)) THEN
        SET v_error = IF(v_tipo = 'OS', 'Hay conceptos que no son suministros activos del catálogo de tipo Servicio, Equipo, Instrumento o Pesa.',
                         'Hay conceptos que no son suministros de tipo Servicio activos del catálogo.');
    ELSEIF v_tipo = 'OS' AND v_metro = 1
       AND EXISTS (SELECT 1 FROM tmp_os_g_conc t
                   WHERE NOT EXISTS (SELECT 1 FROM suministros s WHERE s.id_suministro = t.id_suministro
                                       AND ((s.aplica_servicio = 1 AND s.aplica_metrologia = 1)
                                            OR s.clase IN ('equipo', 'instrumento', 'pesa')))
                     AND NOT EXISTS (SELECT 1 FROM os_concepto oc WHERE oc.id_os = IFNULL(v_id_os, 0)
                                       AND oc.id_suministro = t.id_suministro AND oc.eliminado_en IS NULL)) THEN
        -- #4483: la OS paralela de una propuesta de Metrología solo lleva los suministros mixtos (los demás van en la OM)
        SET v_error = 'La OS de una propuesta de Metrología solo lleva la venta (Equipo, Instrumento o Pesa) y los suministros que aplican a servicio y a metrología; los demás van en la OM.';
    ELSEIF EXISTS (SELECT 1 FROM tmp_os_g_eq t
                   WHERE NOT EXISTS (SELECT 1 FROM equipo_cliente ec WHERE ec.id_equipo = t.id_equipo
                                       AND ec.id_cliente = v_id_cliente AND ec.SoftDelete = 0)) THEN
        SET v_error = 'Hay equipos que no pertenecen al catálogo del cliente.';
    ELSEIF (SELECT COUNT(DISTINCT ec.id_sede) FROM tmp_os_g_eq t JOIN equipo_cliente ec ON ec.id_equipo = t.id_equipo) > 1 THEN
        -- Regla 14/12 (reunión con el cliente): una OS/OM es de un solo local. Con equipos de varios locales se emite una
        -- orden por local (la ficha los devuelve agrupados en equiposPorLocal).
        SET v_error = CONCAT('Una orden es de un solo local y los equipos elegidos son de ',
                             (SELECT GROUP_CONCAT(DISTINCT IFNULL(sc.nombre, 'sin local') ORDER BY sc.nombre SEPARATOR ', ')
                              FROM tmp_os_g_eq t JOIN equipo_cliente ec ON ec.id_equipo = t.id_equipo
                              LEFT JOIN sede_cliente sc ON sc.id_sede = ec.id_sede),
                             '. Emita una orden por cada local.');
    ELSEIF EXISTS (SELECT 1 FROM tmp_os_g_raw r
                   WHERE NOT EXISTS (SELECT 1 FROM tmp_os_g_conc c
                                     WHERE (r.pos IS NOT NULL AND c.pos = r.pos)
                                        OR (r.pos IS NULL AND c.id_suministro = r.id_suministro))) THEN
        SET v_error = 'Un equipo tiene asignado un concepto que no está en la sección Conceptos del Servicio.';
    END IF;

    -- La orden se emite al guardar: debe estar completa
    IF v_error IS NULL THEN
        IF v_contacto IS NULL THEN
            SET v_error = 'Seleccione el contacto del cliente.';
        ELSEIF v_n_conc = 0 THEN
            SET v_error = 'Agregue al menos un concepto del servicio.';
        ELSEIF v_tipo = 'OS' AND (v_desde IS NULL OR v_hasta IS NULL) THEN
            SET v_error = 'Indique el rango de fecha programada tentativa (Desde y Hasta).';
        ELSEIF v_tipo = 'OM' AND (v_c_razon IS NULL OR v_c_ruc IS NULL) THEN
            SET v_error = 'Complete la razón social y el RUC para la emisión del certificado.';
        END IF;
    END IF;

    IF v_error IS NOT NULL THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_conc;
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_rel;
        DROP TEMPORARY TABLE IF EXISTS tmp_os_g_raw;
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje; LEAVE proc;
    END IF;

    SELECT CONCAT(nombre, ' ', apellido) INTO v_usuario FROM usuario WHERE id_usuario = p_id_usuario;

    -- Regla 14/12: el local de la orden es el de sus equipos (ya se validó que es uno solo); sin equipos, el de la propuesta
    SELECT MIN(ec.id_sede) INTO v_id_sede_eq
    FROM tmp_os_g_eq t JOIN equipo_cliente ec ON ec.id_equipo = t.id_equipo;

    -- Modo lote (#4483, SP_EmitirOrdenesPropuesta): la transacción la abre y confirma el llamador
    IF @tw_os_lote IS NULL THEN
        START TRANSACTION;
    END IF;

    -- ── Cabecera ────────────────────────────────────────────────────────────
    IF v_id_os IS NULL THEN
        SELECT CONCAT(v_tipo, '-', LPAD(IFNULL(MAX(CAST(SUBSTRING(numero, 4) AS UNSIGNED)), 0) + 1, 6, '0')) INTO v_numero
        FROM orden_servicio WHERE numero REGEXP CONCAT('^', v_tipo, '-[0-9]+$') FOR UPDATE;

        INSERT INTO orden_servicio (numero, tipo, id_expediente, id_propuesta, id_requerimiento, id_cliente, id_sede, id_contacto,
                                    id_responsable_comercial, estado, fecha_programada_desde, fecha_programada_hasta,
                                    observaciones, es_tercerizado, cert_razon_social, cert_ruc, cert_direccion, cert_contacto,
                                    confirmacion_cliente, fecha_emision, emitido_por, fecha_creacion, creado_en, creado_por,
                                    id_tipo_servicio)
        SELECT v_numero, v_tipo, FN_ExpedienteDePropuesta(p.id_propuesta), p.id_propuesta, p.id_requerimiento, p.id_cliente,
               COALESCE(v_id_sede_eq, p.id_sede), v_contacto, v_resp, 'emitida', v_desde, v_hasta, v_obs, v_tercero,
               v_c_razon, v_c_ruc, v_c_dir, v_c_cont, 0, NOW(), p_id_usuario, NOW(), NOW(), p_id_usuario,
               COALESCE(v_tipo_serv, v_tipo_deriv, 1)  -- front → conceptos (Obs 4) → 1 Mantenimiento Preventivo (workaround demo 03/12)
        FROM propuesta_comercial p WHERE p.id_propuesta = v_id_prop;
        SET v_id_os = LAST_INSERT_ID();
    ELSE
        UPDATE orden_servicio SET
            id_contacto            = v_contacto,
            id_sede                = COALESCE(v_id_sede_eq, id_sede),
            fecha_programada_desde = v_desde,
            fecha_programada_hasta = v_hasta,
            observaciones          = v_obs,
            cert_razon_social      = v_c_razon,
            cert_ruc               = v_c_ruc,
            cert_direccion         = v_c_dir,
            cert_contacto          = v_c_cont,
            id_tipo_servicio       = COALESCE(v_tipo_serv, id_tipo_servicio, v_tipo_deriv, 1),  -- conserva el que tenía; si no, conceptos → 1
            id_expediente          = IFNULL(id_expediente, FN_ExpedienteDePropuesta(v_id_prop)),
            estado                 = IF(estado = 'borrador', 'emitida', estado),
            fecha_emision          = IFNULL(fecha_emision, NOW()),
            emitido_por            = IFNULL(emitido_por, p_id_usuario),
            modificado_por         = p_id_usuario,
            modificado_en          = NOW()
        WHERE id_os = v_id_os;
    END IF;

    -- ── Conceptos: se conservan los que llegan con su idOsConcepto, se agregan los nuevos y se quitan los demás ──
    UPDATE os_concepto oc
    LEFT JOIN tmp_os_g_conc t ON t.id_os_concepto = oc.id
    SET oc.eliminado_en   = IF(t.pos IS NULL, NOW(), oc.eliminado_en),
        oc.eliminado_por  = IF(t.pos IS NULL, p_id_usuario, oc.eliminado_por),
        oc.orden          = IFNULL(t.pos, oc.orden),
        oc.alcance        = IF(t.pos IS NULL, oc.alcance, t.alcance),
        oc.id_item        = IF(t.pos IS NULL, oc.id_item, IFNULL(t.id_item, oc.id_item)),
        oc.modificado_por = p_id_usuario
    WHERE oc.id_os = v_id_os AND oc.eliminado_en IS NULL;

    INSERT INTO os_concepto (id_os, id_suministro, id_item, codigo, descripcion, alcance, orden, creado_por)
    SELECT v_id_os, s.id_suministro, t.id_item, s.codigo, LEFT(s.descripcion, 300), t.alcance, t.pos, p_id_usuario
    FROM tmp_os_g_conc t
    JOIN suministros s ON s.id_suministro = t.id_suministro
    WHERE t.id_os_concepto IS NULL
    ORDER BY t.pos;

    -- ── Equipos (se conserva su avance de ejecución) ────────────────────────
    UPDATE os_equipo oe
    LEFT JOIN tmp_os_g_eq t ON t.id_equipo = oe.id_equipo
    SET oe.eliminado_en = IF(t.id_equipo IS NULL, NOW(), oe.eliminado_en),
        oe.eliminado_por = IF(t.id_equipo IS NULL, p_id_usuario, oe.eliminado_por),
        oe.orden = IFNULL(t.orden, oe.orden),
        oe.modificado_por = p_id_usuario
    WHERE oe.id_os = v_id_os AND oe.eliminado_en IS NULL;

    INSERT INTO os_equipo (id_os, id_equipo, orden, ingresado_en_campo, estado_ejecucion, creado_por)
    SELECT v_id_os, t.id_equipo, t.orden, 0, 'pendiente', p_id_usuario
    FROM tmp_os_g_eq t
    WHERE NOT EXISTS (SELECT 1 FROM os_equipo oe WHERE oe.id_os = v_id_os AND oe.id_equipo = t.id_equipo
                        AND oe.eliminado_en IS NULL);

    -- ── Concepto ↔ equipo: se reemplaza la relación completa ────────────────
    UPDATE os_concepto_equipo SET eliminado_en = NOW(), eliminado_por = p_id_usuario
    WHERE id_os = v_id_os AND eliminado_en IS NULL;

    INSERT INTO os_concepto_equipo (id_os, id_os_concepto, id_os_equipo, creado_por)
    SELECT v_id_os, oc.id, oe.id, p_id_usuario
    FROM tmp_os_g_rel r
    JOIN os_concepto oc ON oc.id_os = v_id_os AND oc.orden = r.pos AND oc.eliminado_en IS NULL
    JOIN os_equipo oe   ON oe.id_os = v_id_os AND oe.id_equipo = r.id_equipo AND oe.eliminado_en IS NULL;

    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_conc;
    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_eq;
    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_rel;
    DROP TEMPORARY TABLE IF EXISTS tmp_os_g_raw;

    -- ── Importación por Excel (HU-44): queda en la auditoría ────────────────
    IF p_importacion IS NOT NULL AND JSON_TYPE(p_importacion) = 'OBJECT' THEN
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion,
                                      id_usuario, registrado_en, metadata)
        VALUES ('orden_servicio', v_id_os, 'importar_excel_os', NULL, NULL,
                LEFT(CONCAT('Importación desde Excel', IFNULL(CONCAT(' (', FN_JsonTexto(p_importacion, '$.nombreArchivo'), ')'), ''),
                            ': ', IFNULL(FN_JsonTexto(p_importacion, '$.conceptos'), '0'), ' conceptos, ',
                            IFNULL(FN_JsonTexto(p_importacion, '$.equipos'), '0'), ' equipos y ',
                            IFNULL(FN_JsonTexto(p_importacion, '$.relaciones'), '0'), ' relaciones',
                            IF(IFNULL(FN_JsonTexto(p_importacion, '$.modo'), '') = 'reemplazar', ' (reemplazó lo anterior)',
                               ' (fusionado con lo existente)'),
                            IF(CAST(IFNULL(FN_JsonTexto(p_importacion, '$.advertencias'), '0') AS UNSIGNED) > 0,
                               CONCAT('; ', FN_JsonTexto(p_importacion, '$.advertencias'), ' advertencias aceptadas'), ''),
                            '.'), 1000),
                p_id_usuario, NOW(), p_importacion);
    END IF;

    -- ── Emisión / edición autorizada ────────────────────────────────────────
    SET v_estado_nue = v_estado;
    IF v_estado = 'nueva' THEN
        SET v_estado_nue = 'emitida';

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion,
                                      id_usuario, registrado_en, metadata)
        VALUES ('orden_servicio', v_id_os, 'emitir_os', NULL, 'emitida',
                CONCAT(v_tipo, ' ', v_numero, ' emitida: ', v_n_eq, ' equipos y ', v_n_conc, ' conceptos. Pasa a Programación.'),
                p_id_usuario, NOW(), JSON_OBJECT('equipos', v_n_eq, 'conceptos', v_n_conc));

        -- Aviso a Operaciones (supervisores y administradores): la orden queda disponible para programar
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        SELECT u.id_usuario, 5, CONCAT(v_tipo, ' emitida: ', v_numero),
               CONCAT(IFNULL(v_usuario, 'Comercial'), ' emitió la ', v_tipo, ' ', v_numero, ' de ', IFNULL(v_cliente, 'el cliente'),
                      ' (', v_n_eq, ' equipos, ', v_n_conc, ' conceptos). Está lista para Programación.'),
               'orden_servicio', v_id_os, NOW(), p_id_usuario
        FROM usuario u
        WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_usuario
          AND u.area = 'operaciones' AND u.rol_sistema IN ('supervisor', 'administrador');
    ELSEIF v_id_sol IS NOT NULL OR v_directo = 1 THEN
        IF v_id_sol IS NOT NULL THEN
            UPDATE os_solicitud SET estado = 'ejecutada', fecha_ejecucion = NOW(), modificado_por = p_id_usuario
            WHERE id_solicitud = v_id_sol;
        END IF;

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion,
                                      id_usuario, registrado_en, metadata)
        VALUES ('orden_servicio', v_id_os, 'editar_os', v_estado, v_estado,
                CONCAT(v_tipo, ' ', v_numero,
                       IF(v_id_sol IS NOT NULL, ' editada con la autorización del Jefe Comercial y re-emitida: ',
                          ' editada directamente (supervisor/administrador) y re-emitida: '),
                       v_n_eq, ' equipos y ', v_n_conc, ' conceptos.'),
                p_id_usuario, NOW(), JSON_OBJECT('id_solicitud', v_id_sol, 'edicion_directa', v_id_sol IS NULL));

        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        SELECT u.id_usuario, 5, CONCAT(v_tipo, ' modificada: ', v_numero),
               CONCAT(IFNULL(v_usuario, 'Comercial'), ' modificó y re-emitió la ', v_tipo, ' ', v_numero, ' de ',
                      IFNULL(v_cliente, 'el cliente'), '. Revise la programación.'),
               'orden_servicio', v_id_os, NOW(), p_id_usuario
        FROM usuario u
        WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_usuario
          AND u.area = 'operaciones' AND u.rol_sistema IN ('supervisor', 'administrador');
    END IF;

    IF @tw_os_lote IS NULL THEN
        COMMIT;
    ELSE
        SET @tw_os_lote_id = v_id_os;
    END IF;

    SELECT 2 AS IdTipoMensaje,
           IF(v_estado = 'nueva', CONCAT(v_tipo, ' ', v_numero, ' emitida. Quedó disponible para Programación.'),
              CONCAT('Cambios guardados: ', v_tipo, ' ', v_numero, ' re-emitida.')) AS Mensaje;

    SELECT v_id_os AS id_os, v_numero AS numero, v_tipo AS tipo,
           (SELECT estado FROM orden_servicio WHERE id_os = v_id_os) AS estado;
END$$

DELIMITER ;
