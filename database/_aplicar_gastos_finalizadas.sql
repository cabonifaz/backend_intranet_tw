-- Gastos sobre OS / OM finalizadas. Ejecutar TODO en DBeaver (Alt+X) sobre total_weight_stg ANTES de publicar el backend.
-- Incluye la migración 142 y 16 procedimientos (1 nuevo). Idempotente.

-- ============================================================
-- Migración 142 — Gastos sobre OS / OM finalizadas
--   hora_gasto      : hora (Lima) en que se registró el gasto; la fecha sigue en fecha_gasto. NULL en los gastos anteriores.
--   fuera_rendicion : 1 = se registró con la rendición ya cerrada o en una orden finalizada sin programación confirmada. El Jefe de Operaciones lo
--                     revisa aparte y NO entra en los totales ni en el saldo de la rendición.
--   No borra ni cambia datos existentes. IDEMPOTENTE.
-- ============================================================
SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'gasto_viatico' AND COLUMN_NAME = 'hora_gasto'),
    'ALTER TABLE gasto_viatico ADD COLUMN hora_gasto TIME NULL AFTER fecha_gasto', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

SET @sql := IF(NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'gasto_viatico' AND COLUMN_NAME = 'fuera_rendicion'),
    'ALTER TABLE gasto_viatico ADD COLUMN fuera_rendicion TINYINT NOT NULL DEFAULT 0 AFTER hora_gasto', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- ============================================================
-- SP_RendirGastoMovil  (App Mobile HU-27 — rendir un gasto o corregir uno observado · escritura)
-- Una sola ruta para los dos orígenes del dinero (los dos van a gasto_viatico tipo 'gasto_solicitado', los revisa el Jefe de Operaciones y entran al
-- cierre de la rendición):
--   origen 'viatico'   sale del adelanto: trae p_reparto [{ "idViaticoLinea": n, "monto": 0.00 }] (líneas viatico_asignado del MISMO técnico y de ESA OS,
--                      sin repetirse, y la suma exacta = p_monto). El concepto del gasto es el de la línea con más monto. Si una línea se pasa de lo que le
--                      queda NO se rechaza: se guarda y se devuelve una advertencia (lo aprobado de más se le paga al técnico al cerrar la rendición).
--   origen 'reembolso' lo pagó el técnico: trae p_id_concepto (CONCEPTO_GASTO) y, si es "Otro" (String3 = 'OTRO'), p_concepto_texto (2 a 100 caracteres).
--   p_id_gasto = 0: gasto nuevo. p_id_cliente_app (GUID de la app): si ya existe un gasto del técnico con ese GUID, se devuelve ese (reintento de la
--     sincronización) sin crear otro: duplicado = 1 (la API borra las fotos que acaba de guardar).
--   p_id_gasto > 0: corregir un gasto OBSERVADO del técnico (vuelve a 'pendiente'). p_fotos_conservar = [orden…] de las fotos que se quedan; las demás se
--     retiran. Las nuevas se agregan al final.
--   p_fotos_nuevas: ["ruta", …] ya guardadas por la API (JPEG validados por contenido, máx. 5 MB, nombre generado por el servidor). Total ≤ 5 fotos.
--   Sin ninguna foto, p_motivo_sin_foto es obligatorio (3 a 300 caracteres).
--   p_monto_ia / p_coincide_ia: lo que leyó la IA en la primera foto nueva (NULL = sin lectura). Al corregir sin fotos nuevas se conserva la lectura anterior.
-- Reglas: monto > 0 y hasta GASTO_MONTO_MAXIMO (5 000 por defecto); el técnico está asignado a la OS u OM (no anulada). La programación debe estar confirmada,
--   salvo que la orden ya esté FINALIZADA (estado finalizada o constancia cerrada). Con la rendición cerrada, o en una orden finalizada sin programación
--   confirmada, el gasto queda FUERA DE RENDICIÓN (solo reembolso): lo revisa el Jefe de Operaciones y no cambia los totales de la rendición.
-- Fecha y hora: p_fecha_gasto trae el momento en que el técnico registró el gasto (la app lo pone sola); sin hora, se toma la actual si es de hoy.
--   Al corregir se conservan las originales.
-- Notifica a quienes revisan gastos (prog_aprobar_reprogramacion); si la orden está finalizada, también al jefe del área y al técnico. Deja auditoría.
-- Requiere las migraciones 114 y 142.
-- Resultados: 1 mensaje · 2 gasto (id_gasto, codigo, estado, duplicado) · 3 advertencias (0 o más filas).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RendirGastoMovil;

DELIMITER $$

CREATE PROCEDURE SP_RendirGastoMovil(
    IN p_id_usuario       BIGINT,
    IN p_id_gasto         BIGINT,
    IN p_id_cliente_app   VARCHAR(36)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_origen           VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_os            BIGINT,
    IN p_id_concepto      INT,
    IN p_concepto_texto   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_monto            DECIMAL(12,2),
    IN p_fecha_gasto      DATETIME,
    IN p_descripcion      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_reparto          JSON,
    IN p_motivo_sin_foto  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_fotos_nuevas     JSON,
    IN p_fotos_conservar  JSON,
    IN p_monto_ia         DECIMAL(12,2),
    IN p_coincide_ia      TINYINT
)
proc: BEGIN
    DECLARE v_hoy        DATE;
    DECLARE v_cap        DECIMAL(18,6) DEFAULT 5000;
    DECLARE v_origen     VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_os      BIGINT;
    DECLARE v_numero     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado_os  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_principal  BIGINT;
    DECLARE v_prog       BIGINT;
    DECLARE v_codigo     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado_pg  VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_g_id       BIGINT;
    DECLARE v_g_estado   VARCHAR(15)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_g_usuario  BIGINT;
    DECLARE v_id_conc    INT;
    DECLARE v_conc_cod   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_conc_nom   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_texto      VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_desc       VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_motivo     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_n_rep      INT DEFAULT 0;
    DECLARE v_suma       DECIMAL(14,2) DEFAULT 0;
    DECLARE v_n_nuevas   INT DEFAULT 0;
    DECLARE v_n_cons     INT DEFAULT 0;
    DECLARE v_n_cons_ok  INT DEFAULT 0;
    DECLARE v_max_orden  INT DEFAULT 0;
    DECLARE v_error      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_es_nuevo   TINYINT DEFAULT 1;
    DECLARE v_url1       VARCHAR(500);
    DECLARE v_fecha      DATE;
    DECLARE v_hora       TIME DEFAULT NULL;
    DECLARE v_final      TINYINT DEFAULT 0;
    DECLARE v_cerrada    TINYINT DEFAULT 0;
    DECLARE v_fuera      TINYINT DEFAULT 0;
    DECLARE v_area       VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cuando     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_rep;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_fn;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_fc;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_adv;
        IF @err_code IN (1213, 1205) THEN
            SELECT 1 AS IdTipoMensaje, 'Otra persona está modificando este gasto en este momento. Inténtalo de nuevo.' AS Mensaje;
        ELSE
            SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
        END IF;
    END;

    SET v_hoy      = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    SET v_fecha    = IFNULL(DATE(p_fecha_gasto), v_hoy);
    SET v_hora     = IF(p_fecha_gasto IS NULL OR TIME(p_fecha_gasto) = '00:00:00', NULL, TIME(p_fecha_gasto));
    IF v_hora IS NULL AND v_fecha = v_hoy THEN SET v_hora = TIME(UTC_TIMESTAMP() - INTERVAL 5 HOUR); END IF;
    SET v_origen   = LOWER(TRIM(IFNULL(p_origen, '')));
    SET v_es_nuevo = IF(IFNULL(p_id_gasto, 0) > 0, 0, 1);
    SET v_desc     = NULLIF(TRIM(IFNULL(p_descripcion, '')), '');
    SET v_motivo   = NULLIF(TRIM(IFNULL(p_motivo_sin_foto, '')), '');
    SET v_texto    = NULLIF(TRIM(IFNULL(p_concepto_texto, '')), '');
    CALL SP_LeerParametroProgramacion('GASTO_MONTO_MAXIMO', 5000, v_cap);

    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL AND estado = 'activo') THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Reintento de la sincronización: el mismo GUID devuelve el gasto ya creado ─────────────
    IF v_es_nuevo = 1 AND NULLIF(TRIM(IFNULL(p_id_cliente_app, '')), '') IS NOT NULL THEN
        SELECT MAX(id_gasto) INTO v_g_id
        FROM gasto_viatico
        WHERE id_usuario = p_id_usuario AND id_cliente_app = TRIM(p_id_cliente_app) AND tipo = 'gasto_solicitado' AND eliminado_en IS NULL;
        IF v_g_id IS NOT NULL THEN
            SELECT 2 AS IdTipoMensaje, 'El gasto ya estaba registrado.' AS Mensaje;
            SELECT id_gasto, CONCAT('GS-', LPAD(id_gasto, 6, '0')) AS codigo, estado, 1 AS duplicado FROM gasto_viatico WHERE id_gasto = v_g_id;
            SELECT CAST(NULL AS CHAR(300)) AS advertencia FROM DUAL WHERE 1 = 0;
            LEAVE proc;
        END IF;
    END IF;

    -- ── Formas ────────────────────────────────────────────────────────────────────────────
    IF v_origen NOT IN ('viatico', 'reembolso') THEN
        SET v_error = 'El origen del gasto debe ser viatico o reembolso.';
    ELSEIF p_monto IS NULL OR p_monto <= 0 OR p_monto > v_cap THEN
        SET v_error = CONCAT('El monto debe ser mayor a 0 y de hasta S/ ', FORMAT(v_cap, 2), '.');
    ELSEIF IFNULL(p_id_gasto, 0) <= 0 AND (v_fecha > v_hoy OR v_fecha < v_hoy - INTERVAL 90 DAY) THEN
        SET v_error = 'La fecha del gasto no es válida (no futura y de los últimos 90 días): revisa la fecha del teléfono.';
    ELSEIF v_desc IS NOT NULL AND v_desc REGEXP '[[:cntrl:]]' THEN
        SET v_error = 'La descripción tiene caracteres no permitidos.';
    ELSEIF p_reparto IS NOT NULL AND (NOT JSON_VALID(p_reparto) OR JSON_TYPE(p_reparto) <> 'ARRAY') THEN
        SET v_error = 'El reparto debe enviarse como una lista.';
    ELSEIF p_fotos_nuevas IS NOT NULL AND (NOT JSON_VALID(p_fotos_nuevas) OR JSON_TYPE(p_fotos_nuevas) <> 'ARRAY') THEN
        SET v_error = 'Las fotos no tienen un formato válido.';
    ELSEIF p_fotos_conservar IS NOT NULL AND (NOT JSON_VALID(p_fotos_conservar) OR JSON_TYPE(p_fotos_conservar) <> 'ARRAY') THEN
        SET v_error = 'Las fotos a conservar deben enviarse como una lista.';
    END IF;
    IF v_error IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Gasto a corregir (solo uno observado del propio técnico) ───────────────────────────
    IF v_es_nuevo = 0 THEN
        SELECT id_gasto, estado, id_usuario, id_os, fuera_rendicion, IFNULL(fecha_gasto, fecha_solicitud), hora_gasto
          INTO v_g_id, v_g_estado, v_g_usuario, v_id_os, v_fuera, v_fecha, v_hora
        FROM gasto_viatico WHERE id_gasto = p_id_gasto AND tipo = 'gasto_solicitado' AND eliminado_en IS NULL;
        IF v_g_id IS NULL OR v_g_usuario <> p_id_usuario THEN
            SELECT 1 AS IdTipoMensaje, 'El gasto no existe.' AS Mensaje;
            LEAVE proc;
        END IF;
        IF v_g_estado <> 'observado' THEN
            SELECT 1 AS IdTipoMensaje, 'Solo se puede corregir un gasto observado por el Jefe de Operaciones.' AS Mensaje;
            LEAVE proc;
        END IF;
        IF IFNULL(p_id_os, 0) > 0 AND p_id_os <> v_id_os THEN
            SELECT 1 AS IdTipoMensaje, 'El gasto no pertenece a ese servicio.' AS Mensaje;
            LEAVE proc;
        END IF;
    ELSE
        SET v_id_os = p_id_os;
    END IF;
    IF IFNULL(v_id_os, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el servicio del gasto.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Entradas a tablas temporales ──────────────────────────────────────────────────────
    DROP TEMPORARY TABLE IF EXISTS tmp_rg_rep;
    DROP TEMPORARY TABLE IF EXISTS tmp_rg_fn;
    DROP TEMPORARY TABLE IF EXISTS tmp_rg_fc;
    DROP TEMPORARY TABLE IF EXISTS tmp_rg_adv;
    CREATE TEMPORARY TABLE tmp_rg_rep (n INT NOT NULL, id_linea BIGINT NULL, monto DECIMAL(14,2) NULL, PRIMARY KEY (n));
    CREATE TEMPORARY TABLE tmp_rg_fn (n INT NOT NULL, ruta VARCHAR(500) NULL, PRIMARY KEY (n));
    CREATE TEMPORARY TABLE tmp_rg_fc (orden INT NOT NULL, PRIMARY KEY (orden));
    CREATE TEMPORARY TABLE tmp_rg_adv (n INT NOT NULL AUTO_INCREMENT, advertencia VARCHAR(300) NOT NULL, PRIMARY KEY (n))
        DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

    IF v_origen = 'viatico' AND p_reparto IS NOT NULL THEN
        INSERT INTO tmp_rg_rep (n, id_linea, monto)
        SELECT j.n, j.id_linea, j.monto
        FROM JSON_TABLE(p_reparto, '$[*]' COLUMNS (
                n FOR ORDINALITY,
                id_linea BIGINT        PATH '$.idViaticoLinea' NULL ON EMPTY NULL ON ERROR,
                monto    DECIMAL(14,2) PATH '$.monto'          NULL ON EMPTY NULL ON ERROR)) j;
    END IF;
    IF p_fotos_nuevas IS NOT NULL THEN
        INSERT INTO tmp_rg_fn (n, ruta)
        SELECT j.n, NULLIF(TRIM(j.ruta), '')
        FROM JSON_TABLE(p_fotos_nuevas, '$[*]' COLUMNS (n FOR ORDINALITY, ruta VARCHAR(500) PATH '$' NULL ON EMPTY NULL ON ERROR)) j;
    END IF;
    IF v_es_nuevo = 0 AND p_fotos_conservar IS NOT NULL THEN
        INSERT IGNORE INTO tmp_rg_fc (orden)
        SELECT j.orden FROM JSON_TABLE(p_fotos_conservar, '$[*]' COLUMNS (orden INT PATH '$' NULL ON EMPTY NULL ON ERROR)) j
        WHERE j.orden IS NOT NULL;
    END IF;
    SELECT COUNT(*) INTO v_n_rep FROM tmp_rg_rep;
    SELECT IFNULL(SUM(monto), 0) INTO v_suma FROM tmp_rg_rep;
    SELECT COUNT(*) INTO v_n_nuevas FROM tmp_rg_fn;
    SELECT COUNT(*) INTO v_n_cons FROM tmp_rg_fc;
    IF v_es_nuevo = 0 THEN
        SELECT COUNT(*) INTO v_n_cons_ok FROM gasto_viatico_foto f
        WHERE f.id_gasto = v_g_id AND f.eliminado_en IS NULL AND f.orden IN (SELECT orden FROM tmp_rg_fc);
    END IF;

    -- ── Fotos y motivo ────────────────────────────────────────────────────────────────────
    IF EXISTS (SELECT 1 FROM tmp_rg_fn WHERE ruta IS NULL OR ruta LIKE '%..%') THEN
        SET v_error = 'Una de las fotos no es válida.';
    ELSEIF v_n_cons_ok <> v_n_cons THEN
        SET v_error = 'Una de las fotos a conservar no existe en el gasto.';
    ELSEIF v_n_nuevas + v_n_cons > 5 THEN
        SET v_error = 'Un gasto admite hasta 5 fotos.';
    ELSEIF v_n_nuevas + v_n_cons = 0 AND (v_motivo IS NULL OR CHAR_LENGTH(v_motivo) < 3) THEN
        SET v_error = 'Sin foto del comprobante, indica el motivo (mínimo 3 caracteres).';
    ELSEIF v_motivo IS NOT NULL AND v_motivo REGEXP '[[:cntrl:]]' THEN
        SET v_error = 'El motivo tiene caracteres no permitidos.';
    END IF;

    -- ── Según el origen ───────────────────────────────────────────────────────────────────
    IF v_error IS NULL AND v_origen = 'reembolso' THEN
        SELECT MAX(Num1), MAX(String3), MAX(String1) INTO v_id_conc, v_conc_cod, v_conc_nom
        FROM tabla_maestra WHERE IdMaestro = 25 AND IdEmpresa = 1 AND Num1 = p_id_concepto AND eliminado_en IS NULL;
        IF v_id_conc IS NULL THEN
            SET v_error = 'Elige un concepto del catálogo.';
        ELSEIF v_conc_cod = 'OTRO' AND (v_texto IS NULL OR CHAR_LENGTH(v_texto) < 2 OR v_texto REGEXP '[[:cntrl:]]') THEN
            SET v_error = 'Escribe el concepto del gasto (2 a 100 caracteres).';
        ELSEIF v_n_rep > 0 THEN
            SET v_error = 'Un reembolso no lleva reparto entre viáticos.';
        END IF;
        IF IFNULL(v_conc_cod, '') <> 'OTRO' THEN SET v_texto = NULL; END IF;
    ELSEIF v_error IS NULL THEN
        SET v_texto = NULL;
        IF v_n_rep = 0 THEN
            SET v_error = 'Indica de qué viáticos sale el gasto.';
        ELSEIF v_n_rep > 12 THEN
            SET v_error = 'El reparto admite hasta 12 líneas.';
        ELSEIF EXISTS (SELECT 1 FROM tmp_rg_rep WHERE id_linea IS NULL OR id_linea <= 0 OR monto IS NULL OR monto <= 0) THEN
            SET v_error = 'Cada línea del reparto debe tener el viático y un monto mayor a 0.';
        ELSEIF EXISTS (SELECT 1 FROM tmp_rg_rep GROUP BY id_linea HAVING COUNT(*) > 1) THEN
            SET v_error = 'Un viático aparece dos veces en el reparto.';
        ELSEIF v_suma <> p_monto THEN
            SET v_error = CONCAT('La suma del reparto (S/ ', FORMAT(v_suma, 2), ') debe ser igual al monto del gasto (S/ ', FORMAT(p_monto, 2), ').');
        END IF;
    END IF;
    IF v_error IS NOT NULL THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_rep;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_fn;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_fc;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_adv;
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    -- ── OS, programación y técnico ────────────────────────────────────────────────────────
    SELECT numero, estado, id_tecnico_principal INTO v_numero, v_estado_os, v_principal
    FROM orden_servicio WHERE id_os = v_id_os AND eliminado_en IS NULL FOR UPDATE;
    SELECT MAX(id_programacion) INTO v_prog FROM programacion WHERE id_os = v_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;
    IF v_prog IS NOT NULL THEN
        SELECT codigo, estado INTO v_codigo, v_estado_pg FROM programacion WHERE id_programacion = v_prog FOR UPDATE;
    END IF;

    SET v_final   = IF(v_estado_os = 'finalizada' OR EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = v_id_os AND k.cerrada_en IS NOT NULL), 1, 0);
    SET v_cerrada = IF(EXISTS (SELECT 1 FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL), 1, 0);
    IF v_es_nuevo = 1 THEN
        SET v_fuera = IF(v_cerrada = 1 OR (v_final = 1 AND (v_prog IS NULL OR v_estado_pg <> 'confirmada')), 1, 0);
    END IF;

    IF v_numero IS NULL OR v_estado_os = 'anulada' THEN
        SET v_error = 'El servicio no existe o fue anulado.';
    ELSEIF v_fuera = 0 AND (v_prog IS NULL OR v_estado_pg <> 'confirmada') THEN
        SET v_error = 'El servicio no tiene una programación confirmada: aún no admite gastos.';
    ELSEIF v_fuera = 0 AND v_cerrada = 1 THEN
        SET v_error = 'La rendición de este servicio ya se cerró mientras corregías: registra el gasto otra vez como reembolso.';
    ELSEIF v_fuera = 1 AND v_origen = 'viatico' THEN
        SET v_error = 'La rendición de este servicio ya se cerró: registra el gasto como reembolso.';
    ELSEIF NOT (IFNULL(v_principal, 0) = p_id_usuario
                OR EXISTS (SELECT 1 FROM programacion_tecnico pt WHERE pt.id_programacion = v_prog AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL)
                OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = v_id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL)) THEN
        SET v_error = 'No estás asignado a este servicio.';
    END IF;

    -- Reparto: líneas del adelanto del MISMO técnico y de ESTA OS
    IF v_error IS NULL AND v_origen = 'viatico' AND EXISTS (
        SELECT 1 FROM tmp_rg_rep t
        WHERE NOT EXISTS (SELECT 1 FROM gasto_viatico l
                          WHERE l.id_gasto = t.id_linea AND l.tipo = 'viatico_asignado' AND l.eliminado_en IS NULL AND l.id_usuario = p_id_usuario
                            AND (l.id_programacion = v_prog OR (l.id_programacion IS NULL AND l.id_os = v_id_os)))) THEN
        SET v_error = 'Una línea del reparto no es un viático tuyo de este servicio.';
    END IF;
    IF v_error IS NOT NULL THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_rep;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_fn;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_fc;
        DROP TEMPORARY TABLE IF EXISTS tmp_rg_adv;
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje;
        LEAVE proc;
    END IF;

    IF v_origen = 'viatico' THEN
        -- Concepto del gasto: el de la línea con más monto
        SELECT l.id_concepto INTO v_id_conc
        FROM tmp_rg_rep t JOIN gasto_viatico l ON l.id_gasto = t.id_linea
        ORDER BY t.monto DESC, t.id_linea LIMIT 1;
        SELECT MAX(String1) INTO v_conc_nom FROM tabla_maestra WHERE IdMaestro = 25 AND IdEmpresa = 1 AND Num1 = v_id_conc;

        -- Advertencias: la línea se pasa de lo que le queda (otros gastos no rechazados ya repartidos en ella + los antiguos sin reparto del mismo concepto)
        INSERT INTO tmp_rg_adv (advertencia)
        SELECT LEFT(CONCAT(IFNULL(c.String1, 'Viático'), ': el reparto (S/ ', FORMAT(t.monto, 2), ') supera lo que queda (S/ ',
                           FORMAT(GREATEST(l.monto - IFNULL(r.usado, 0) - IFNULL(a.usado, 0), 0), 2),
                           '). Lo aprobado de más se paga al cerrar la rendición.'), 300)
        FROM tmp_rg_rep t
        JOIN gasto_viatico l ON l.id_gasto = t.id_linea
        LEFT JOIN tabla_maestra c ON c.IdMaestro = 25 AND c.IdEmpresa = 1 AND c.Num1 = l.id_concepto
        LEFT JOIN (SELECT rp.id_viatico_linea, SUM(rp.monto) AS usado
                   FROM gasto_viatico_reparto rp
                   JOIN gasto_viatico g ON g.id_gasto = rp.id_gasto AND g.eliminado_en IS NULL AND g.estado <> 'rechazado'
                   WHERE rp.eliminado_en IS NULL AND rp.id_gasto <> IFNULL(v_g_id, 0)
                   GROUP BY rp.id_viatico_linea) r ON r.id_viatico_linea = t.id_linea
        LEFT JOIN (SELECT g.id_usuario, g.id_concepto, SUM(g.monto) AS usado
                   FROM gasto_viatico g
                   WHERE g.tipo = 'gasto_solicitado' AND g.origen IS NULL AND g.estado <> 'rechazado' AND g.eliminado_en IS NULL
                     AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = v_id_os))
                   GROUP BY g.id_usuario, g.id_concepto) a ON a.id_usuario = l.id_usuario AND a.id_concepto = l.id_concepto
        WHERE t.monto > l.monto - IFNULL(r.usado, 0) - IFNULL(a.usado, 0)
        ORDER BY t.n;
    END IF;

    SET v_motivo = IF(v_n_nuevas + v_n_cons > 0, NULL, v_motivo);

    -- ── Guardar ───────────────────────────────────────────────────────────────────────────
    IF v_es_nuevo = 1 THEN
        INSERT INTO gasto_viatico (id_os, id_programacion, id_usuario, id_concepto, id_moneda, monto, descripcion, tipo, estado,
                                   fecha_solicitud, fecha_gasto, hora_gasto, fuera_rendicion, origen, id_cliente_app, concepto_texto, motivo_sin_foto, monto_ia, coincide_ia, creado_por)
        VALUES (v_id_os, v_prog, p_id_usuario, v_id_conc, 1, p_monto, v_desc, 'gasto_solicitado', 'pendiente',
                v_hoy, v_fecha, v_hora, v_fuera, v_origen, NULLIF(TRIM(IFNULL(p_id_cliente_app, '')), ''), v_texto, v_motivo,
                p_monto_ia, IF(p_coincide_ia IS NULL, NULL, IF(p_coincide_ia = 1, 1, 0)), p_id_usuario);
        SET v_g_id = LAST_INSERT_ID();
    ELSE
        UPDATE gasto_viatico
        SET id_programacion = IFNULL(id_programacion, v_prog), id_concepto = v_id_conc, monto = p_monto, descripcion = v_desc,
            estado = 'pendiente', fecha_gasto = v_fecha, hora_gasto = v_hora, origen = v_origen, concepto_texto = v_texto, motivo_sin_foto = v_motivo,
            monto_ia    = IF(v_n_nuevas > 0, p_monto_ia, monto_ia),
            coincide_ia = IF(v_n_nuevas > 0, IF(p_coincide_ia IS NULL, NULL, IF(p_coincide_ia = 1, 1, 0)), coincide_ia),
            modificado_por = p_id_usuario
        WHERE id_gasto = v_g_id;

        UPDATE gasto_viatico_reparto SET eliminado_en = NOW(), eliminado_por = p_id_usuario WHERE id_gasto = v_g_id AND eliminado_en IS NULL;
        UPDATE gasto_viatico_foto SET eliminado_en = NOW(), eliminado_por = p_id_usuario
        WHERE id_gasto = v_g_id AND eliminado_en IS NULL AND orden NOT IN (SELECT orden FROM tmp_rg_fc);
    END IF;

    INSERT INTO gasto_viatico_reparto (id_gasto, id_viatico_linea, monto, creado_por)
    SELECT v_g_id, t.id_linea, t.monto, p_id_usuario FROM tmp_rg_rep t WHERE v_origen = 'viatico' ORDER BY t.n;

    SELECT IFNULL(MAX(orden), 0) INTO v_max_orden FROM gasto_viatico_foto WHERE id_gasto = v_g_id AND eliminado_en IS NULL;
    INSERT INTO gasto_viatico_foto (id_gasto, url, orden, creado_por)
    SELECT v_g_id, f.ruta, v_max_orden + f.n, p_id_usuario FROM tmp_rg_fn f ORDER BY f.n;

    -- Compatibilidad: url_comprobante = la primera foto (la intranet de HU-45 y los SPs anteriores la leen)
    SELECT url INTO v_url1 FROM gasto_viatico_foto WHERE id_gasto = v_g_id AND eliminado_en IS NULL ORDER BY orden LIMIT 1;
    UPDATE gasto_viatico SET url_comprobante = v_url1 WHERE id_gasto = v_g_id;

    -- Avisos. Siempre a quienes revisan gastos (Jefe de Operaciones; HU-35: solo los que ven el servicio). En una orden finalizada (o fuera de rendición)
    -- también al jefe del área del servicio y al técnico, con la fecha y hora del gasto.
    SET v_cuando = CONCAT(DATE_FORMAT(v_fecha, '%d/%m/%Y'), IFNULL(CONCAT(' ', TIME_FORMAT(v_hora, '%H:%i')), ''));
    SELECT MAX(asr.area_usuario) INTO v_area
    FROM orden_servicio os
    JOIN expediente_digital ed ON ed.id_expediente    = os.id_expediente
    JOIN requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
    JOIN area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
    WHERE os.id_os = v_id_os;

    CALL SP_ArmarAprobadoresOsMovil(v_id_os);
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT u.id_usuario, 5,
           LEFT(CONCAT(IF(v_es_nuevo = 1, 'Gasto por revisar', 'Gasto corregido'), IF(v_final = 1 OR v_fuera = 1, ' (orden finalizada)', ''), ': ', v_numero), 150),
           LEFT(CONCAT(IFNULL(CONCAT(v_codigo, ' · '), ''), v_numero, ' · ', IFNULL(v_texto, IFNULL(v_conc_nom, 'Gasto')), ' S/ ', FORMAT(p_monto, 2),
                       ' · ', v_cuando, IF(v_origen = 'reembolso', ' (reembolso)', ''), IF(v_fuera = 1, ' · fuera de la rendición', ''),
                       IF(v_n_nuevas + v_n_cons = 0, ' · sin foto', ''), '.'), 3000),
           IF(v_prog IS NULL, 'orden_servicio', 'programacion'), IFNULL(v_prog, v_id_os), NOW(), p_id_usuario
    FROM usuario u
    JOIN tmp_aprobadores ap ON ap.id_usuario = u.id_usuario
    LEFT JOIN tabla_maestra cu ON cu.IdMaestro = 80 AND cu.IdEmpresa = 1 AND cu.String2 = u.cargo
    WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_usuario
      AND (FN_PermisoAccion(u.id_usuario, 'prog_aprobar_reprogramacion') = 1
           OR ((v_final = 1 OR v_fuera = 1) AND u.rol_sistema = 'supervisor' AND v_area IS NOT NULL
               AND COALESCE(NULLIF(u.area, ''), NULLIF(cu.String3, ''), IF(u.cargo LIKE 'jefe\_%', SUBSTRING(u.cargo, 6), NULL)) = v_area));
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    IF v_final = 1 OR v_fuera = 1 THEN
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        VALUES (p_id_usuario, 5, LEFT(CONCAT('Gasto registrado en orden finalizada: ', v_numero), 150),
                LEFT(CONCAT(IFNULL(v_texto, IFNULL(v_conc_nom, 'Gasto')), ' S/ ', FORMAT(p_monto, 2), ' · ', v_cuando, '. Queda pendiente de revisión.'), 3000),
                IF(v_prog IS NULL, 'orden_servicio', 'programacion'), IFNULL(v_prog, v_id_os), NOW(), p_id_usuario);
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES (IF(v_prog IS NULL, 'orden_servicio', 'programacion'), IFNULL(v_prog, v_id_os), IF(v_es_nuevo = 1, 'rendir_gasto', 'corregir_gasto'),
            IF(v_es_nuevo = 1, NULL, 'observado'), 'pendiente',
            LEFT(CONCAT('Gasto ', CONCAT('GS-', LPAD(v_g_id, 6, '0')), IF(v_es_nuevo = 1, ' rendido', ' corregido'), ' desde la app: ',
                        IFNULL(v_texto, IFNULL(v_conc_nom, 'Gasto')), ' S/ ', FORMAT(p_monto, 2), ' (', v_origen, IF(v_fuera = 1, ', fuera de rendición', ''), ').'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('idGasto', v_g_id, 'origen', v_origen, 'monto', p_monto, 'fotos', v_n_nuevas + v_n_cons, 'reparto', v_n_rep,
                        'montoIa', p_monto_ia, 'fueraRendicion', v_fuera, 'advertencias', (SELECT COUNT(*) FROM tmp_rg_adv)));

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_es_nuevo = 1, IF(v_final = 1 OR v_fuera = 1, 'Gasto registrado en una orden finalizada: se avisó a Jefatura y queda pendiente de revisión.',
                                                               'Gasto registrado: queda pendiente de la revisión del Jefe de Operaciones.'),
                              'Gasto corregido: vuelve a la revisión del Jefe de Operaciones.') AS Mensaje;
    SELECT v_g_id AS id_gasto, CONCAT('GS-', LPAD(v_g_id, 6, '0')) AS codigo, 'pendiente' AS estado, 0 AS duplicado;
    SELECT advertencia FROM tmp_rg_adv ORDER BY n;

    DROP TEMPORARY TABLE IF EXISTS tmp_rg_rep;
    DROP TEMPORARY TABLE IF EXISTS tmp_rg_fn;
    DROP TEMPORARY TABLE IF EXISTS tmp_rg_fc;
    DROP TEMPORARY TABLE IF EXISTS tmp_rg_adv;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerOrdenesGastoMovil  (App Mobile — OS / OM sobre las que el técnico puede registrar un gasto, incluidas las finalizadas)
--   Órdenes donde el técnico es principal, está en os_personal o en la programación vigente; no anuladas. Entran las que ya admiten gasto (programación
--   confirmada) y las FINALIZADAS (estado finalizada o constancia cerrada) aunque no la tengan. Últimos 180 días; máx. 150, la más reciente primero.
--   Mismas reglas que SP_RendirGastoMovil, que vuelve a validar al guardar. Solo lectura.
-- Resultados: 1 mensaje · 2 órdenes.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerOrdenesGastoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerOrdenesGastoMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_hoy DATE;

    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL AND estado = 'activo') THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT x.id_os, x.numero_os, x.tipo, x.cliente, x.fecha_ejecucion, x.finalizada, x.rendicion_cerrada,
           IF(x.estado_os IN ('en_ruta', 'en_ejecucion', 'pausada'), 1, 0) AS en_curso
    FROM (
        SELECT os.id_os, os.numero AS numero_os, os.tipo, os.estado AS estado_os, os.fecha_ejecucion,
               COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social) AS cliente,
               IF(os.estado = 'finalizada' OR EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = os.id_os AND k.cerrada_en IS NOT NULL), 1, 0) AS finalizada,
               IF(EXISTS (SELECT 1 FROM programacion_rendicion r WHERE r.id_programacion = p.id_programacion AND r.eliminado_en IS NULL), 1, 0) AS rendicion_cerrada,
               p.estado AS estado_prog
        FROM orden_servicio os
        LEFT JOIN programacion p ON p.id_programacion = (SELECT MAX(p2.id_programacion) FROM programacion p2
                                                          WHERE p2.id_os = os.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL)
        LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
        WHERE os.eliminado_en IS NULL AND os.estado <> 'anulada'
          AND (os.fecha_ejecucion IS NULL OR os.fecha_ejecucion >= v_hoy - INTERVAL 180 DAY)
          AND (os.id_tecnico_principal = p_id_usuario
               OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL)
               OR EXISTS (SELECT 1 FROM programacion_tecnico pt WHERE pt.id_programacion = p.id_programacion AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL))
    ) x
    WHERE x.finalizada = 1 OR x.estado_prog = 'confirmada'
    ORDER BY x.fecha_ejecucion DESC, x.id_os DESC
    LIMIT 150;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerViaticosUsuarioMovil  (App Mobile HU-25/26 — apoyo, no es un endpoint)
-- Reglas de los viáticos y gastos del técnico, UNA sola vez (las usan el menú y "Viáticos y Gastos").
-- Modelo de la intranet (HU-45, migración 89): el Jefe de Operaciones asigna un adelanto por técnico y concepto
-- (gasto_viatico.tipo = 'viatico_asignado') al programar; el técnico rinde sus gastos (tipo = 'gasto_solicitado').
--   Depositado : viático asignado en estado 'aprobado' o 'rendido' (lo marca Contabilidad); el resto, pendiente de depósito.
--   Rendido    : gastos del técnico que no fueron rechazados (pendientes, observados y aprobados).
--   Por rendir : asignado - rendido (nunca negativo).
--   Activo     : viático de una programación vigente (no cancelada) cuya rendición aún no se cerró; finalizado = rendición cerrada.
--   Saldo final: solo con rendición cerrada = aprobado - asignado → reembolso (>0), devolución (<0) o cuadrado.
--   En revisión: gastos en estado 'pendiente'; observados: estado 'observado'.
-- Un gasto sin id_programacion (anterior a la migración 89) se atribuye a la programación vigente de su OS.
-- Migración 114: tmp_gasto_mov también trae origen, concepto_texto ("Otro"), motivo_sin_foto, monto_ia, coincide_ia y n_fotos.
-- Deja DOS tablas temporales de la conexión que el SP que llama lee y debe borrar al terminar (y en su EXIT HANDLER):
--   tmp_gasto_mov : una fila por gasto/viático del técnico (con id_prog resuelto).
--   tmp_viat_mov  : una fila por programación con viático asignado (totales ya calculados).
-- Solo lectura sobre las tablas reales.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerViaticosUsuarioMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerViaticosUsuarioMovil(
    IN  p_id_usuario  BIGINT,
    OUT p_saldo       DECIMAL(12,2),
    OUT p_activos     INT,
    OUT p_finalizados INT,
    OUT p_rev_monto   DECIMAL(12,2),
    OUT p_rev_n       INT,
    OUT p_obs_n       INT
)
BEGIN
    DROP TEMPORARY TABLE IF EXISTS tmp_viat_mov;
    DROP TEMPORARY TABLE IF EXISTS tmp_gasto_mov;

    CREATE TEMPORARY TABLE tmp_gasto_mov AS
    SELECT g.id_gasto,
           g.tipo,
           g.estado,
           g.monto,
           g.fuera_rendicion,
           TIME_FORMAT(g.hora_gasto, '%H:%i')                                      AS hora_gasto,
           g.id_concepto,
           IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, CONCAT('Otro: ', g.concepto_texto),
              IFNULL(cg.String1, 'Concepto'))                                      AS concepto,
           g.origen,
           g.concepto_texto,
           g.motivo_sin_foto,
           g.monto_ia,
           g.coincide_ia,
           GREATEST((SELECT COUNT(*) FROM gasto_viatico_foto f WHERE f.id_gasto = g.id_gasto AND f.eliminado_en IS NULL),
                    IF(g.url_comprobante IS NULL OR g.url_comprobante = '', 0, 1)) AS n_fotos,
           IFNULL(mo.String2, 'S/')                                                AS moneda,
           COALESCE(g.fecha_gasto, g.fecha_solicitud)                              AS fecha,
           g.descripcion,
           g.comentario_revision,
           NULLIF(TRIM(CONCAT(IFNULL(rv.nombre, ''), ' ', IFNULL(rv.apellido, ''))), '') AS revisado_por,
           g.revisado_en,
           g.creado_en,
           g.fecha_deposito,
           IF(g.url_comprobante IS NULL OR g.url_comprobante = '', 0, 1)           AS tiene_comprobante,
           g.id_os,
           COALESCE(g.id_programacion,
                    (SELECT p2.id_programacion FROM programacion p2
                     WHERE  p2.id_os = g.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL
                     ORDER BY p2.id_programacion DESC LIMIT 1))                    AS id_prog
    FROM   gasto_viatico g
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
    LEFT JOIN tabla_maestra mo ON mo.IdMaestro = 1  AND mo.IdEmpresa = 1 AND mo.Num1 = g.id_moneda
    LEFT JOIN usuario       rv ON rv.id_usuario = g.revisado_por
    WHERE  g.id_usuario = p_id_usuario AND g.eliminado_en IS NULL;

    CREATE TEMPORARY TABLE tmp_viat_mov AS
    SELECT q.*,
           GREATEST(q.asignado - q.rendido, 0)                                     AS por_rendir,
           q.asignado - q.depositado                                               AS pendiente_deposito,
           ROUND(LEAST(q.rendido / NULLIF(q.asignado, 0), 1) * 100)                AS porcentaje_rendido,
           IF(q.cerrada = 1, q.aprobado - q.asignado, NULL)                        AS saldo_final,
           CASE WHEN q.cerrada = 0           THEN NULL
                WHEN q.aprobado > q.asignado THEN 'reembolso'
                WHEN q.aprobado < q.asignado THEN 'devolucion'
                ELSE 'cuadrado' END                                                AS tipo_saldo
    FROM (
        SELECT a.id_prog                                                           AS id_programacion,
               p.codigo,
               p.estado                                                            AS estado_prog,
               p.id_os,
               p.fecha_ejecucion,
               p.hora_inicio,
               p.hora_fin_estimada,
               a.asignado, a.depositado, a.rendido, a.aprobado,
               IF(EXISTS (SELECT 1 FROM programacion_rendicion r
                          WHERE r.id_programacion = a.id_prog AND r.eliminado_en IS NULL), 1, 0) AS cerrada,
               (SELECT MAX(r.cerrado_en) FROM programacion_rendicion r
                WHERE  r.id_programacion = a.id_prog AND r.eliminado_en IS NULL)   AS cerrado_en
        FROM (
            SELECT x.id_prog,
                   SUM(IF(x.tipo = 'viatico_asignado', x.monto, 0))                                          AS asignado,
                   SUM(IF(x.tipo = 'viatico_asignado' AND x.estado IN ('aprobado', 'rendido'), x.monto, 0)) AS depositado,
                   SUM(IF(x.tipo = 'gasto_solicitado' AND x.estado <> 'rechazado' AND x.fuera_rendicion = 0, x.monto, 0))              AS rendido,
                   SUM(IF(x.tipo = 'gasto_solicitado' AND x.estado = 'aprobado' AND x.fuera_rendicion = 0, x.monto, 0))                AS aprobado
            FROM   tmp_gasto_mov x
            WHERE  x.id_prog IS NOT NULL
            GROUP BY x.id_prog
            HAVING SUM(x.tipo = 'viatico_asignado') > 0
        ) a
        JOIN programacion p ON p.id_programacion = a.id_prog AND p.eliminado_en IS NULL AND p.estado <> 'cancelada'
    ) q;

    SELECT IFNULL(SUM(IF(cerrada = 0, por_rendir, 0)), 0), IFNULL(SUM(cerrada = 0), 0), IFNULL(SUM(cerrada = 1), 0)
      INTO p_saldo, p_activos, p_finalizados
    FROM   tmp_viat_mov;

    SELECT IFNULL(SUM(IF(estado = 'pendiente', monto, 0)), 0), IFNULL(SUM(estado = 'pendiente'), 0), IFNULL(SUM(estado = 'observado'), 0)
      INTO p_rev_monto, p_rev_n, p_obs_n
    FROM   tmp_gasto_mov
    WHERE  tipo = 'gasto_solicitado';
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerViaticosMovil  (App Mobile HU-25 "Rendición de viáticos" y HU-26 "Solicitudes de gastos" — lectura)
-- Viáticos que el Jefe de Operaciones asignó al técnico al programar el servicio y los gastos que rindió.
-- Las reglas (depositado, rendido, por rendir, activo/finalizado, saldo final) están en SP_ObtenerViaticosUsuarioMovil.
-- Solo ve lo suyo: el técnico sale del token. Solo lectura.
-- Resultados:
--   1. Mensaje
--   2. Resumen (1 fila): saldo_por_rendir, viaticos_activos, viaticos_finalizados, gastos_en_revision (monto y n), gastos_observados_n
--   3. Viáticos: una fila por programación con viático asignado (activos primero)
--   4. Adelanto por concepto de cada viático (asignado, depositado, rendido, por rendir)
--   5. Gastos rendidos por el técnico (más recientes primero, máx. 300), con origen, concepto "Otro", motivo sin foto, lectura de la IA y n_fotos
--   6. Reparto de sus gastos entre las líneas del adelanto · 7. Fotos de sus gastos (orden). Requiere la migración 114.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerViaticosMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerViaticosMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_saldo       DECIMAL(12,2) DEFAULT 0;
    DECLARE v_activos     INT DEFAULT 0;
    DECLARE v_finalizados INT DEFAULT 0;
    DECLARE v_rev_monto   DECIMAL(12,2) DEFAULT 0;
    DECLARE v_rev_n       INT DEFAULT 0;
    DECLARE v_obs_n       INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_viat_mov;
        DROP TEMPORARY TABLE IF EXISTS tmp_gasto_mov;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ObtenerViaticosUsuarioMovil(p_id_usuario, v_saldo, v_activos, v_finalizados, v_rev_monto, v_rev_n, v_obs_n);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Resumen (encabezado de la pantalla y del menú)
    SELECT v_saldo       AS saldo_por_rendir,
           v_activos     AS viaticos_activos,
           v_finalizados AS viaticos_finalizados,
           v_rev_monto   AS gastos_en_revision,
           v_rev_n       AS gastos_en_revision_n,
           v_obs_n       AS gastos_observados_n;

    -- 3. Viáticos (uno por programación)
    SELECT t.id_programacion,
           t.codigo,
           t.estado_prog,
           CASE t.estado_prog WHEN 'confirmada' THEN 'Programado' WHEN 'pendiente_confirmacion' THEN 'Pendiente confirmación cliente' ELSE 'Cancelada' END AS estado_prog_label,
           t.cerrada,
           t.id_os,
           os.numero                                                         AS numero_os,
           COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social)          AS cliente,
           s.nombre                                                          AS sede,
           t.fecha_ejecucion,
           TIME_FORMAT(t.hora_inicio, '%H:%i')                               AS hora_inicio,
           TIME_FORMAT(t.hora_fin_estimada, '%H:%i')                         AS hora_fin,
           t.asignado, t.depositado, t.pendiente_deposito, t.rendido, t.por_rendir, t.porcentaje_rendido,
           t.cerrado_en, t.saldo_final, t.tipo_saldo
    FROM   tmp_viat_mov t
    JOIN   orden_servicio os ON os.id_os = t.id_os
    LEFT JOIN cliente      c ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente s ON s.id_sede    = os.id_sede
    ORDER BY t.cerrada, t.fecha_ejecucion DESC, t.id_programacion DESC;

    -- 4. Adelanto por concepto de cada viático. id_viatico_linea = la línea a usar en el reparto al rendir un gasto (HU-27).
    --    Rendido de la línea: lo repartido en ella por gastos no rechazados + los gastos antiguos sin reparto del mismo concepto.
    SELECT l.id_programacion, l.id_viatico_linea, l.id_concepto, l.concepto, l.asignado, l.depositado, l.fecha_deposito, l.rendido,
           GREATEST(l.asignado - l.rendido, 0)                       AS por_rendir,
           IF(l.depositado >= l.asignado, 'depositado', 'pendiente') AS estado_deposito
    FROM (
        SELECT x.id_prog AS id_programacion, x.id_gasto AS id_viatico_linea, x.id_concepto, x.concepto,
               x.monto                                                                                   AS asignado,
               IF(x.estado IN ('aprobado', 'rendido'), x.monto, 0)                                       AS depositado,
               x.fecha_deposito,
               IFNULL((SELECT SUM(rp.monto) FROM gasto_viatico_reparto rp
                       JOIN gasto_viatico s ON s.id_gasto = rp.id_gasto AND s.eliminado_en IS NULL AND s.estado <> 'rechazado'
                       WHERE rp.id_viatico_linea = x.id_gasto AND rp.eliminado_en IS NULL), 0)
             + IFNULL((SELECT SUM(s.monto) FROM gasto_viatico s
                       WHERE s.id_usuario = p_id_usuario AND s.tipo = 'gasto_solicitado' AND s.origen IS NULL AND s.estado <> 'rechazado'
                         AND s.eliminado_en IS NULL AND s.id_concepto = x.id_concepto
                         AND (s.id_programacion = x.id_prog OR (s.id_programacion IS NULL AND s.id_os = x.id_os))), 0) AS rendido
        FROM   tmp_gasto_mov x
        JOIN   tmp_viat_mov  v ON v.id_programacion = x.id_prog
        WHERE  x.tipo = 'viatico_asignado'
    ) l
    ORDER BY l.id_programacion, l.id_concepto, l.id_viatico_linea;

    -- 5. Gastos rendidos
    SELECT x.id_gasto,
           CONCAT('GS-', LPAD(x.id_gasto, 6, '0'))  AS codigo,
           x.fecha, x.id_concepto, x.concepto, x.monto, x.moneda, x.descripcion, x.estado,
           x.comentario_revision, x.revisado_por, x.revisado_en, x.creado_en, IF(x.n_fotos > 0, 1, 0) AS tiene_comprobante,
           x.id_os,
           os.numero                                AS numero_os,
           x.id_prog                                AS id_programacion,
           pr.codigo                                AS codigo_programacion,
           x.origen, x.concepto_texto, x.motivo_sin_foto, x.monto_ia, x.coincide_ia, x.n_fotos, x.hora_gasto, x.fuera_rendicion
    FROM   tmp_gasto_mov x
    JOIN   orden_servicio os ON os.id_os = x.id_os
    LEFT JOIN programacion pr ON pr.id_programacion = x.id_prog
    WHERE  x.tipo = 'gasto_solicitado'
    ORDER BY x.fecha DESC, x.id_gasto DESC
    LIMIT 300;

    -- 6. Reparto de los gastos del técnico (para mostrarlo y para corregir un gasto observado)
    SELECT rp.id_gasto, rp.id_viatico_linea, IFNULL(cg.String1, 'Viático') AS concepto, rp.monto
    FROM   gasto_viatico_reparto rp
    JOIN   gasto_viatico g ON g.id_gasto = rp.id_gasto AND g.id_usuario = p_id_usuario AND g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL
    LEFT JOIN gasto_viatico l  ON l.id_gasto = rp.id_viatico_linea
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = l.id_concepto
    WHERE  rp.eliminado_en IS NULL
    ORDER BY rp.id_gasto, rp.id_reparto;

    -- 7. Fotos de los gastos del técnico (orden = n de GET api/movil/viaticos/gastos/{idGasto}/fotos/{n} y de fotosConservar)
    SELECT f.id_gasto, f.orden
    FROM   gasto_viatico_foto f
    JOIN   gasto_viatico g ON g.id_gasto = f.id_gasto AND g.id_usuario = p_id_usuario AND g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL
    WHERE  f.eliminado_en IS NULL
    ORDER BY f.id_gasto, f.orden;

    DROP TEMPORARY TABLE IF EXISTS tmp_viat_mov;
    DROP TEMPORARY TABLE IF EXISTS tmp_gasto_mov;
END$$

DELIMITER ;

-- HU-45 (Sprint 5) Tarjetas de la pestaña "Rendición de Gastos" de una programación. Devuelve UN resultado (1 fila). Solo lectura.
--   Total solicitado = todo lo que presentaron los técnicos · aprobado / observado / pendiente / rechazado por estado del gasto.
--   Saldo vs. monto asignado = (solicitado − rechazado) − asignado: positivo = a favor del técnico, negativo = a devolver, 0 = cuadrado.
--   p_gestiona = 1 si el usuario puede operar (Jefe): habilita "Cerrar rendición". El cierre exige que no queden gastos pendientes
--   ni observados (cada uno debe quedar aprobado o rechazado).
DROP PROCEDURE IF EXISTS SP_ResumenRendicionProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_ResumenRendicionProgramacion(
    IN p_id_programacion BIGINT,
    IN p_gestiona        TINYINT
)
BEGIN
    DECLARE v_id_os     BIGINT;
    DECLARE v_estado    VARCHAR(25) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_vigente   TINYINT DEFAULT 0;
    DECLARE v_cerrada   TINYINT DEFAULT 0;
    DECLARE v_asignado  DECIMAL(12,2) DEFAULT 0;
    DECLARE v_deposit   DECIMAL(12,2) DEFAULT 0;
    DECLARE v_sol       DECIMAL(12,2) DEFAULT 0;
    DECLARE v_apr       DECIMAL(12,2) DEFAULT 0;
    DECLARE v_obs       DECIMAL(12,2) DEFAULT 0;
    DECLARE v_pen       DECIMAL(12,2) DEFAULT 0;
    DECLARE v_rec       DECIMAL(12,2) DEFAULT 0;
    DECLARE v_n_gastos  INT DEFAULT 0;
    DECLARE v_n_comp    INT DEFAULT 0;
    DECLARE v_n_apr     INT DEFAULT 0;
    DECLARE v_n_rev     INT DEFAULT 0;
    DECLARE v_saldo     DECIMAL(12,2) DEFAULT 0;
    DECLARE v_por_dep   DECIMAL(12,2) DEFAULT 0;
    DECLARE v_puede     TINYINT DEFAULT 0;
    DECLARE v_motivo    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_adv       VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    SELECT id_os, estado INTO v_id_os, v_estado FROM programacion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL;
    SET v_vigente = IF(v_estado IS NOT NULL AND v_estado <> 'cancelada', 1, 0);
    SELECT IF(COUNT(*) > 0, 1, 0) INTO v_cerrada FROM programacion_rendicion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL;

    SELECT IFNULL(SUM(g.monto), 0), IFNULL(SUM(IF(g.estado IN ('aprobado', 'rendido'), g.monto, 0)), 0)
      INTO v_asignado, v_deposit
    FROM gasto_viatico g
    WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1));

    SELECT IFNULL(SUM(g.monto), 0),
           IFNULL(SUM(IF(g.estado = 'aprobado',  g.monto, 0)), 0), IFNULL(SUM(IF(g.estado = 'observado', g.monto, 0)), 0),
           IFNULL(SUM(IF(g.estado = 'pendiente', g.monto, 0)), 0), IFNULL(SUM(IF(g.estado = 'rechazado', g.monto, 0)), 0),
           COUNT(*), IFNULL(SUM(g.url_comprobante IS NOT NULL AND g.url_comprobante <> ''), 0),
           IFNULL(SUM(g.estado = 'aprobado'), 0), IFNULL(SUM(g.estado IN ('pendiente', 'observado')), 0)
      INTO v_sol, v_apr, v_obs, v_pen, v_rec, v_n_gastos, v_n_comp, v_n_apr, v_n_rev
    FROM gasto_viatico g
    WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND g.fuera_rendicion = 0
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1));

    SET v_saldo   = (v_sol - v_rec) - v_asignado;
    SET v_por_dep = v_asignado - v_deposit;

    IF v_cerrada = 1 THEN
        SET v_motivo = 'La rendición ya está cerrada.';
    ELSEIF v_estado IS NULL OR v_estado <> 'confirmada' THEN
        SET v_motivo = 'La programación debe estar confirmada por el cliente (Programado).';
    ELSEIF IFNULL(p_gestiona, 0) = 0 THEN
        SET v_motivo = 'Solo el Jefe de Operaciones cierra la rendición.';
    ELSEIF v_asignado = 0 AND v_n_gastos = 0 THEN
        SET v_motivo = 'No hay viáticos ni gastos que rendir.';
    ELSEIF v_n_rev > 0 THEN
        SET v_motivo = CONCAT('Quedan ', v_n_rev, IF(v_n_rev = 1, ' gasto', ' gastos'), ' por resolver (pendientes u observados): apruébalos o recházalos para cerrar.');
    ELSE
        SET v_puede = 1;
        IF v_por_dep > 0 THEN
            SET v_adv = CONCAT('Aún hay S/ ', FORMAT(v_por_dep, 2), ' de viáticos pendientes de depósito por Contabilidad.');
        END IF;
    END IF;

    SELECT p_id_programacion AS id_programacion, v_asignado AS total_asignado, v_deposit AS total_depositado, v_por_dep AS total_pendiente_deposito,
           v_sol AS total_solicitado, v_n_gastos AS n_gastos, v_n_comp AS n_comprobantes,
           v_apr AS total_aprobado, v_n_apr AS n_aprobados, v_obs AS total_observado, v_pen AS total_pendiente, v_rec AS total_rechazado,
           v_saldo AS saldo_vs_asignado,
           CASE WHEN v_saldo > 0 THEN 'a_favor_tecnico' WHEN v_saldo < 0 THEN 'a_devolver' ELSE 'cuadrado' END AS tipo_saldo,
           v_n_rev AS pendientes_revision, v_cerrada AS cerrada, v_puede AS puede_cerrar, v_motivo AS motivo_no_cerrar, v_adv AS advertencia_cierre;
END$$

DELIMITER ;

-- HU-45 (Sprint 5) Modal "Gestión de Viáticos" de una programación: pestaña 1 Asignación de Viáticos y pestaña 2 Rendición de Gastos.
-- Acceso: prog_bandeja (solo lectura: también es la referencia de la pestaña Programación del detalle de la OS y del Expediente Digital).
-- Operar (guardar, revisar gastos, cerrar) lo hace solo el Jefe (prog_aprobar_reprogramacion) y con la programación CONFIRMADA (Programado).
--   Un viático asignado en estado 'aprobado' es DEPOSITADO (lo marca Contabilidad fuera de este módulo); cualquier otro = pendiente de depósito.
-- Resultados: 1 mensaje, 2 cabecera, 3 técnicos (subtotal, rendido y saldo), 4 conceptos del catálogo, 5 líneas de la asignación,
--   6 totales de la asignación, 7 gastos rendidos, 8 tarjetas de la rendición, 9 cierre (0 o 1 fila).
DROP PROCEDURE IF EXISTS SP_ObtenerViaticosProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerViaticosProgramacion(
    IN p_id_usuario      BIGINT,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_codigo    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado    VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_vigente   TINYINT DEFAULT 0;
    DECLARE v_cerrada   TINYINT DEFAULT 0;
    DECLARE v_jefe      TINYINT DEFAULT 0;
    DECLARE v_gestiona  TINYINT DEFAULT 0;
    DECLARE v_motivo    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_version   VARCHAR(80);
    DECLARE v_pend_not  DECIMAL(12,2) DEFAULT 0;
    DECLARE v_n_pend_not INT DEFAULT 0;
    DECLARE v_en_campo  TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los viáticos de la programación.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_programacion, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La programación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT id_os, codigo, estado INTO v_id_os, v_codigo, v_estado
    FROM programacion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La programación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_vigente = IF(v_estado <> 'cancelada', 1, 0);
    -- El servicio ya salió a campo: la asignación queda congelada (los gastos se siguen revisando)
    SELECT IF(estado IN ('en_ruta', 'en_ejecucion', 'pausada', 'finalizada'), 1, 0) INTO v_en_campo
    FROM orden_servicio WHERE id_os = v_id_os;
    SELECT IF(COUNT(*) > 0, 1, 0) INTO v_cerrada FROM programacion_rendicion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL;
    SET v_jefe     = FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion');
    SET v_gestiona = IF(v_jefe = 1 AND v_estado = 'confirmada' AND v_cerrada = 0, 1, 0);
    SET v_motivo = CASE WHEN v_jefe = 0 THEN 'Solo el Jefe de Operaciones gestiona los viáticos.'
                        WHEN v_estado = 'cancelada' THEN 'La programación está cancelada.'
                        WHEN v_estado <> 'confirmada' THEN 'La programación aún no está confirmada por el cliente.'
                        WHEN v_cerrada = 1 THEN 'La rendición ya fue cerrada: los viáticos y gastos quedan solo de lectura.'
                        ELSE NULL END;

    CALL SP_VersionViaticosProgramacion(p_id_programacion, v_id_os, v_vigente, v_version);

    SELECT IFNULL(SUM(g.monto), 0), COUNT(*) INTO v_pend_not, v_n_pend_not
    FROM gasto_viatico g
    WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL AND g.estado NOT IN ('aprobado', 'rendido') AND g.notificado_en IS NULL
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1));

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Cabecera
    SELECT p.id_programacion, p.codigo, p.estado,
           CASE p.estado WHEN 'confirmada' THEN 'Programado' WHEN 'pendiente_confirmacion' THEN 'Pendiente confirmación cliente' ELSE 'Cancelada' END AS estado_label,
           os.id_os, os.numero AS numero_os, os.tipo, c.razon_social, p.fecha_ejecucion,
           TIME_FORMAT(p.hora_inicio, '%H:%i') AS hora_inicio, TIME_FORMAT(p.hora_fin_estimada, '%H:%i') AS hora_fin,
           p.id_tecnico_principal, TRIM(CONCAT(tp.nombre, ' ', tp.apellido)) AS tecnico_principal, COALESCE(cg.String1, tp.cargo) AS cargo_principal,
           v_gestiona AS puede_gestionar, v_motivo AS motivo_no_gestionar, v_cerrada AS rendicion_cerrada,
           v_version AS version, 'S/' AS moneda,
           IF(v_gestiona = 1 AND v_en_campo = 0, 1, 0) AS puede_editar_asignacion,
           IF(v_en_campo = 1, 'La asignación ya no se puede editar: el servicio salió a campo.', NULL) AS motivo_no_editar_asignacion
    FROM programacion p
    JOIN orden_servicio os ON os.id_os = p.id_os
    LEFT JOIN cliente c    ON c.id_cliente = os.id_cliente
    LEFT JOIN usuario tp   ON tp.id_usuario = p.id_tecnico_principal
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 80 AND cg.IdEmpresa = 1 AND cg.String2 = tp.cargo
    WHERE p.id_programacion = p_id_programacion;

    -- 3. Técnicos: el personal de la programación y quienes ya tienen viáticos o gastos (aunque hoy no estén asignados)
    SELECT u.id_usuario, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS nombre, COALESCE(cg.String1, u.cargo) AS cargo,
           IFNULL(pt.rol, 'apoyo') AS rol, IF(pt.id_usuario IS NULL, 0, 1) AS vigente,
           IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL AND g.id_usuario = u.id_usuario
                     AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1))), 0) AS subtotal_asignado,
           IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g WHERE g.tipo = 'gasto_solicitado' AND g.estado = 'aprobado' AND g.fuera_rendicion = 0 AND g.eliminado_en IS NULL AND g.id_usuario = u.id_usuario
                     AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1))), 0) AS rendido_aprobado
    FROM usuario u
    LEFT JOIN programacion_tecnico pt ON pt.id_programacion = p_id_programacion AND pt.id_usuario = u.id_usuario AND pt.eliminado_en IS NULL
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 80 AND cg.IdEmpresa = 1 AND cg.String2 = u.cargo
    WHERE u.eliminado_en IS NULL
      AND (pt.id_usuario IS NOT NULL
           OR EXISTS (SELECT 1 FROM gasto_viatico g WHERE g.eliminado_en IS NULL AND g.id_usuario = u.id_usuario
                        AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1))))
    ORDER BY IF(pt.rol = 'principal', 0, 1), u.nombre, u.id_usuario;

    -- 4. Conceptos del catálogo
    SELECT t.Num1 AS id_concepto, t.String1 AS nombre, t.String2 AS categoria, IF(t.String3 LIKE 'PERS\_%', 1, 0) AS personalizado
    FROM tabla_maestra t
    WHERE t.IdMaestro = 25 AND t.IdEmpresa = 1 AND t.eliminado_en IS NULL
    ORDER BY IF(t.String2 = 'viatico', 0, 1), t.Num1;

    -- 5. Líneas de la asignación
    SELECT g.id_gasto, g.id_usuario AS id_tecnico, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS tecnico, IFNULL(pt.rol, 'apoyo') AS rol,
           g.id_concepto, IFNULL(cg.String1, 'Concepto') AS concepto, g.monto,
           IF(g.estado IN ('aprobado', 'rendido'), 'depositado', 'pendiente') AS estado_deposito,
           g.fecha_deposito, IF(g.notificado_en IS NULL, 0, 1) AS notificado,
           IF(v_gestiona = 1 AND v_en_campo = 0 AND g.estado NOT IN ('aprobado', 'rendido'), 1, 0) AS editable
    FROM gasto_viatico g
    JOIN usuario u ON u.id_usuario = g.id_usuario
    LEFT JOIN programacion_tecnico pt ON pt.id_programacion = p_id_programacion AND pt.id_usuario = g.id_usuario AND pt.eliminado_en IS NULL
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
    WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1))
    ORDER BY IF(pt.rol = 'principal', 0, 1), u.nombre, g.id_gasto;

    -- 6. Totales de la asignación
    SELECT IFNULL(SUM(g.monto), 0) AS total_asignado,
           IFNULL(SUM(IF(g.estado IN ('aprobado', 'rendido'), g.monto, 0)), 0) AS total_depositado,
           IFNULL(SUM(IF(g.estado IN ('aprobado', 'rendido'), 0, g.monto)), 0) AS total_pendiente,
           v_pend_not AS pendiente_por_notificar, v_n_pend_not AS lineas_por_notificar
    FROM gasto_viatico g
    WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1));

    -- 7. Gastos rendidos por los técnicos
    SELECT g.id_gasto, COALESCE(g.fecha_gasto, g.fecha_solicitud) AS fecha, g.id_usuario AS id_tecnico, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS tecnico,
           g.id_concepto,
           IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, CONCAT('Otro: ', g.concepto_texto), IFNULL(cg.String1, 'Concepto')) AS concepto,
           g.descripcion, g.monto,
           IF(g.url_comprobante IS NULL OR g.url_comprobante = '', 0, 1) AS tiene_comprobante,
           g.estado, g.comentario_revision,
           IF((v_gestiona = 1 OR (g.fuera_rendicion = 1 AND v_jefe = 1)) AND g.estado IN ('pendiente', 'observado'), 1, 0) AS puede_aprobar,
           IF((v_gestiona = 1 OR (g.fuera_rendicion = 1 AND v_jefe = 1)) AND g.estado = 'pendiente', 1, 0) AS puede_observar,
           IF((v_gestiona = 1 OR (g.fuera_rendicion = 1 AND v_jefe = 1)) AND g.estado IN ('pendiente', 'observado'), 1, 0) AS puede_rechazar
    FROM gasto_viatico g
    JOIN usuario u ON u.id_usuario = g.id_usuario
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
    WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os AND v_vigente = 1))
    ORDER BY COALESCE(g.fecha_gasto, g.fecha_solicitud), g.id_gasto;

    -- 8. Tarjetas de la rendición
    CALL SP_ResumenRendicionProgramacion(p_id_programacion, v_jefe);

    -- 9. Cierre
    SELECT r.cerrado_en, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS cerrado_por, r.total_asignado, r.total_aprobado, r.saldo, r.tipo_saldo
    FROM programacion_rendicion r LEFT JOIN usuario u ON u.id_usuario = r.cerrado_por
    WHERE r.id_programacion = p_id_programacion AND r.eliminado_en IS NULL
    ORDER BY r.id_rendicion DESC LIMIT 1;
END$$

DELIMITER ;

-- HU-52 / HU-57 (Sprint 5) Ayuda interna: viáticos de una OS vistos desde el Seguimiento (durante) y desde la Revisión de Informes (después).
-- NO valida permisos (lo hace quien llama) y solo LEE. Requiere la migración 114. Devuelve 4 resultados (A a D):
--   A. resumen (1 fila): asignado, depositado, pendiente de depósito, rendido (presentado − rechazado), aprobado, rechazado, por revisar
--      (pendiente + observado), por rendir (asignado − rendido, mínimo 0), saldo (rendido − asignado) y tipo de saldo (reembolso | devolucion | cuadrado)
--   B. líneas de la asignación por técnico y concepto: asignado, rendido (lo repartido en la línea por gastos no rechazados + gastos antiguos sin
--      reparto del mismo técnico y concepto), por rendir y depósito
--   C. gastos rendidos con su estado, origen (viatico | reembolso), fotos, motivo sin foto y lectura de la IA (monto_ia, coincide_ia)
--   D. reparto de los gastos entre las líneas del adelanto (id_gasto, id_viatico_linea, concepto, monto)
--   p_id_programacion: la programación de la OS (NULL = solo lo que no tiene programación). p_gestiona = 1 habilita puede_revisar por gasto.
-- Mismo universo que SP_ObtenerViaticosProgramacion: lo de la programación o, sin programación asignada, lo de la OS.
DROP PROCEDURE IF EXISTS SP_ArmarViaticosOs;

DELIMITER $$

CREATE PROCEDURE SP_ArmarViaticosOs(
    IN p_id_os           BIGINT,
    IN p_id_programacion BIGINT,
    IN p_gestiona        TINYINT
)
BEGIN
    DECLARE v_asignado DECIMAL(12,2) DEFAULT 0;
    DECLARE v_deposit  DECIMAL(12,2) DEFAULT 0;
    DECLARE v_sol      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_apr      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_rec      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_rev      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_n_rev    INT DEFAULT 0;
    DECLARE v_rendido  DECIMAL(12,2) DEFAULT 0;
    DECLARE v_saldo    DECIMAL(12,2) DEFAULT 0;

    SELECT IFNULL(SUM(g.monto), 0), IFNULL(SUM(IF(g.estado IN ('aprobado', 'rendido'), g.monto, 0)), 0)
      INTO v_asignado, v_deposit
    FROM gasto_viatico g
    WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = p_id_os));

    SELECT IFNULL(SUM(g.monto), 0),
           IFNULL(SUM(IF(g.estado = 'aprobado', g.monto, 0)), 0),
           IFNULL(SUM(IF(g.estado = 'rechazado', g.monto, 0)), 0),
           IFNULL(SUM(IF(g.estado IN ('pendiente', 'observado'), g.monto, 0)), 0),
           IFNULL(SUM(g.estado IN ('pendiente', 'observado')), 0)
      INTO v_sol, v_apr, v_rec, v_rev, v_n_rev
    FROM gasto_viatico g
    WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND g.fuera_rendicion = 0
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = p_id_os));

    SET v_rendido = v_sol - v_rec;
    SET v_saldo   = v_rendido - v_asignado;

    -- A. Resumen
    SELECT v_asignado AS asignado, v_deposit AS depositado, v_asignado - v_deposit AS pendiente_deposito,
           v_rendido AS rendido, v_apr AS aprobado, v_rec AS rechazado, v_rev AS por_revisar, v_n_rev AS n_por_revisar,
           GREATEST(v_asignado - v_rendido, 0) AS por_rendir, v_saldo AS saldo,
           CASE WHEN v_saldo > 0 THEN 'reembolso' WHEN v_saldo < 0 THEN 'devolucion' ELSE 'cuadrado' END AS tipo_saldo;

    -- B. Líneas de la asignación por técnico y concepto
    SELECT x.id_gasto, x.id_tecnico, x.tecnico, x.rol, x.id_concepto, x.concepto, x.asignado, x.rendido,
           GREATEST(x.asignado - x.rendido, 0) AS por_rendir, x.estado_deposito, x.fecha_deposito
    FROM (
        SELECT g.id_gasto, g.id_usuario AS id_tecnico, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS tecnico, IFNULL(pt.rol, 'apoyo') AS rol,
               g.id_concepto, IFNULL(cg.String1, 'Concepto') AS concepto, g.monto AS asignado,
               -- Rendido de la línea: lo repartido en ella por gastos no rechazados (migración 114) + los gastos antiguos sin reparto del mismo
               -- técnico y concepto
               IFNULL((SELECT SUM(rp.monto) FROM gasto_viatico_reparto rp
                       JOIN gasto_viatico s ON s.id_gasto = rp.id_gasto AND s.eliminado_en IS NULL AND s.estado <> 'rechazado'
                       WHERE rp.id_viatico_linea = g.id_gasto AND rp.eliminado_en IS NULL), 0)
             + IFNULL((SELECT SUM(s.monto) FROM gasto_viatico s
                       WHERE s.tipo = 'gasto_solicitado' AND s.eliminado_en IS NULL AND s.estado <> 'rechazado' AND s.origen IS NULL
                         AND s.id_usuario = g.id_usuario AND s.id_concepto = g.id_concepto
                         AND (s.id_programacion = p_id_programacion OR (s.id_programacion IS NULL AND s.id_os = p_id_os))), 0) AS rendido,
               IF(g.estado IN ('aprobado', 'rendido'), 'depositado', 'pendiente') AS estado_deposito,
               g.fecha_deposito,
               IF(pt.rol = 'principal', 0, 1) AS ord_rol, u.nombre AS ord_nombre
        FROM gasto_viatico g
        JOIN usuario u ON u.id_usuario = g.id_usuario
        LEFT JOIN programacion_tecnico pt ON pt.id_programacion = p_id_programacion AND pt.id_usuario = g.id_usuario AND pt.eliminado_en IS NULL
        LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
        WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL
          AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = p_id_os))
    ) x
    ORDER BY x.ord_rol, x.ord_nombre, x.id_gasto;

    -- C. Gastos rendidos
    SELECT g.id_gasto, COALESCE(g.fecha_gasto, g.fecha_solicitud) AS fecha, g.id_usuario AS id_tecnico,
           TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS tecnico, g.id_concepto,
           IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, CONCAT('Otro: ', g.concepto_texto), IFNULL(cg.String1, 'Concepto')) AS concepto,
           g.descripcion, g.monto, g.estado, g.comentario_revision,
           NULLIF(TRIM(CONCAT(IFNULL(rv.nombre, ''), ' ', IFNULL(rv.apellido, ''))), '') AS revisado_por, g.revisado_en,
           GREATEST((SELECT COUNT(*) FROM gasto_viatico_foto f WHERE f.id_gasto = g.id_gasto AND f.eliminado_en IS NULL),
                    IF(NULLIF(TRIM(IFNULL(g.url_comprobante, '')), '') IS NULL, 0, 1)) AS n_fotos,
           g.motivo_sin_foto, g.monto_ia, g.coincide_ia, g.origen,
           IF(IFNULL(p_gestiona, 0) = 1 AND g.estado IN ('pendiente', 'observado'), 1, 0) AS puede_revisar
    FROM gasto_viatico g
    JOIN usuario u ON u.id_usuario = g.id_usuario
    LEFT JOIN usuario rv ON rv.id_usuario = g.revisado_por
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
    WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = p_id_os))
    ORDER BY COALESCE(g.fecha_gasto, g.fecha_solicitud), g.id_gasto;

    -- D. Reparto de los gastos entre las líneas del adelanto
    SELECT rp.id_gasto, rp.id_viatico_linea, IFNULL(cg.String1, 'Viático') AS concepto, rp.monto
    FROM gasto_viatico_reparto rp
    JOIN gasto_viatico g ON g.id_gasto = rp.id_gasto AND g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL
    LEFT JOIN gasto_viatico l  ON l.id_gasto = rp.id_viatico_linea
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = l.id_concepto
    WHERE rp.eliminado_en IS NULL
      AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = p_id_os))
    ORDER BY rp.id_gasto, rp.id_reparto;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerViaticosEquipoMovil  (App Mobile HU-35 — "Viáticos y gastos del equipo" del Jefe de Área · lectura)
-- Resumen por servicio de lo que el jefe asignó a sus técnicos (viáticos) y de lo que ellos rindieron (gastos), con el alcance de la app (SP_ArmarAlcanceViaticosMovil:
-- Gerencia, Operaciones, Administración, TI, SSOMA, Calidad, Comercial y Administradores ven todo; el Supervisor de Servicio Técnico / Metrología, solo su área).
-- Acceso: prog_bandeja (ver). Asignar y revisar gastos exige prog_aprobar_reprogramacion: puede_asignar lo dice por servicio.
-- Mismas definiciones que HU-45 (SP_ArmarViaticosOs) y HU-25 (SP_ObtenerViaticosUsuarioMovil), por programación:
--   asignado   = viáticos asignados (gasto_viatico.tipo = 'viatico_asignado') · depositado = los de estado 'aprobado' o 'rendido' (Contabilidad o el jefe desde la app)
--   rendido    = gastos rendidos (tipo = 'gasto_solicitado') que no fueron rechazados
--   por_revisar = gastos en estado 'pendiente' (los que esperan la decisión del jefe; los 'observado' esperan al técnico). Es el mismo cálculo del contador del menú.
-- Ventana: servicios del alcance con programación NO cancelada y (rendición abierta o servicio de los últimos 7 días), los más recientes primero (máx. 50).
-- Estado del servicio: cerrado (rendición cerrada) · por_revisar (hay gastos pendientes) · por_depositar (hay viáticos pendientes de depósito) · al_dia.
-- avance = rendido / asignado en % (0 si no hay asignado; tope 100).
-- Resultados: 1 mensaje · 2 KPIs (sobre los servicios listados) · 3 servicios.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerViaticosEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerViaticosEquipoMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_sin   TINYINT DEFAULT 0;
    DECLARE v_hoy   DATE;
    DECLARE v_puede TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_srv;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los viáticos del equipo.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_hoy   = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    SET v_puede = FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion');

    CALL SP_ArmarAlcanceViaticosMovil(p_id_usuario, NULL, v_sin);
    IF v_sin = 1 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_vi_srv;
    CREATE TEMPORARY TABLE tmp_vi_srv (
        id_os           BIGINT        NOT NULL,
        id_programacion BIGINT        NOT NULL,
        numero_os       VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        cliente         VARCHAR(300)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        estado_os       VARCHAR(25)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        estado_prog     VARCHAR(25)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        cerrada         TINYINT       NOT NULL DEFAULT 0,
        fecha_ejecucion DATE          NULL,
        asignado        DECIMAL(12,2) NOT NULL DEFAULT 0,
        depositado      DECIMAL(12,2) NOT NULL DEFAULT 0,
        rendido         DECIMAL(12,2) NOT NULL DEFAULT 0,
        por_revisar     DECIMAL(12,2) NOT NULL DEFAULT 0,
        n_por_revisar   INT           NOT NULL DEFAULT 0,
        tecnicos        VARCHAR(600)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        n_tecnicos      INT           NOT NULL DEFAULT 0,
        PRIMARY KEY (id_os)
    );

    -- La programación vigente de cada servicio (la última no cancelada) y la ventana de la lista
    INSERT INTO tmp_vi_srv (id_os, id_programacion, numero_os, cliente, estado_os, estado_prog, cerrada, fecha_ejecucion)
    SELECT os.id_os, pr.id_programacion, os.numero, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social), os.estado, pr.estado,
           IF(EXISTS (SELECT 1 FROM programacion_rendicion pre WHERE pre.id_programacion = pr.id_programacion AND pre.eliminado_en IS NULL), 1, 0),
           os.fecha_ejecucion
    FROM   tmp_vi_alc a
    JOIN   orden_servicio os ON os.id_os = a.id_os
    JOIN   programacion pr   ON pr.id_programacion = (SELECT MAX(p2.id_programacion) FROM programacion p2
                                                      WHERE p2.id_os = os.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL)
    LEFT JOIN cliente cl     ON cl.id_cliente = os.id_cliente
    WHERE  NOT EXISTS (SELECT 1 FROM programacion_rendicion pre WHERE pre.id_programacion = pr.id_programacion AND pre.eliminado_en IS NULL)
        OR os.fecha_ejecucion >= v_hoy - INTERVAL 7 DAY
    ORDER BY os.fecha_ejecucion DESC, os.id_os DESC
    LIMIT 50;

    DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;

    -- Montos por programación (mismas definiciones que SP_ArmarViaticosOs)
    UPDATE tmp_vi_srv s
    SET s.asignado   = IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g
                               WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL
                                 AND (g.id_programacion = s.id_programacion OR (g.id_programacion IS NULL AND g.id_os = s.id_os))), 0),
        s.depositado = IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g
                               WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL AND g.estado IN ('aprobado', 'rendido')
                                 AND (g.id_programacion = s.id_programacion OR (g.id_programacion IS NULL AND g.id_os = s.id_os))), 0),
        s.rendido    = IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g
                               WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND g.estado <> 'rechazado' AND g.fuera_rendicion = 0
                                 AND (g.id_programacion = s.id_programacion OR (g.id_programacion IS NULL AND g.id_os = s.id_os))), 0),
        s.por_revisar = IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g
                                WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND g.estado = 'pendiente'
                                  AND (g.id_programacion = s.id_programacion OR (g.id_programacion IS NULL AND g.id_os = s.id_os))), 0),
        s.n_por_revisar = (SELECT COUNT(*) FROM gasto_viatico g
                           WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND g.estado = 'pendiente'
                             AND (g.id_programacion = s.id_programacion OR (g.id_programacion IS NULL AND g.id_os = s.id_os))),
        s.tecnicos   = (SELECT GROUP_CONCAT(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, '')))
                                            ORDER BY IF(pt.rol = 'principal', 0, 1), u.nombre SEPARATOR ', ')
                        FROM programacion_tecnico pt JOIN usuario u ON u.id_usuario = pt.id_usuario
                        WHERE pt.id_programacion = s.id_programacion AND pt.eliminado_en IS NULL),
        s.n_tecnicos = (SELECT COUNT(*) FROM programacion_tecnico pt
                        WHERE pt.id_programacion = s.id_programacion AND pt.eliminado_en IS NULL);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 KPIs (sobre los servicios de la lista)
    SELECT IFNULL(SUM(s.asignado), 0)    AS asignado,
           IFNULL(SUM(s.rendido), 0)     AS rendido,
           IFNULL(SUM(s.por_revisar), 0) AS por_revisar,
           DATE_FORMAT(UTC_TIMESTAMP() - INTERVAL 5 HOUR, '%H:%i') AS actualizado,
           30 AS refresco_segundos
    FROM   tmp_vi_srv s;

    -- 3 Servicios
    SELECT s.id_os, s.numero_os, s.cliente, s.id_programacion,
           IFNULL(s.tecnicos, '') AS tecnicos, s.n_tecnicos,
           s.asignado, s.depositado, s.rendido, s.por_revisar, s.n_por_revisar AS gastos_por_revisar,
           IF(s.asignado <= 0, 0, LEAST(100, ROUND(s.rendido * 100 / s.asignado))) AS avance,
           CASE WHEN s.cerrada = 1                  THEN 'cerrado'
                WHEN s.n_por_revisar > 0            THEN 'por_revisar'
                WHEN s.asignado - s.depositado > 0  THEN 'por_depositar'
                ELSE 'al_dia' END AS estado,
           IF(v_puede = 1 AND s.estado_prog = 'confirmada' AND s.cerrada = 0
              AND IFNULL(s.estado_os, '') NOT IN ('en_ruta', 'en_ejecucion', 'pausada', 'finalizada'), 1, 0) AS puede_asignar
    FROM   tmp_vi_srv s
    ORDER BY s.fecha_ejecucion DESC, s.id_os DESC;

    DROP TEMPORARY TABLE IF EXISTS tmp_vi_srv;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerViaticoServicioEquipoMovil  (App Mobile HU-35 — detalle de los viáticos y gastos de UN servicio del equipo · lectura)
-- Por técnico: lo asignado por concepto (con su estado de depósito), lo rendido y lo que espera su decisión; y los gastos rendidos con su estado y la lectura de la IA del comprobante.
-- Acceso: prog_bandeja y el servicio dentro del alcance de la app (SP_ArmarAlcanceViaticosMovil). Un servicio fuera del alcance se responde como si no existiera.
-- Mismas definiciones que HU-45 (SP_ArmarViaticosOs). por_revisar = gastos en estado 'pendiente' (los que espera el jefe).
-- puede_asignar / motivo_no_asignar: las mismas condiciones con las que SP_GuardarViaticosProgramacion acepta o rechaza (prog_aprobar_reprogramacion, programación confirmada,
--   rendición abierta y servicio sin salir a campo); allí se vuelven a validar al guardar. version = huella de la asignación (SP_VersionViaticosProgramacion) que debe enviarse al asignar.
-- clave del concepto: movilidad | alimentacion | alojamiento (los conceptos fijos del catálogo CONCEPTO_GASTO) u otros (cualquier otro concepto).
-- Resultados: 1 mensaje · 2 cabecera · 3 técnicos · 4 líneas asignadas · 5 gastos rendidos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerViaticoServicioEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerViaticoServicioEquipoMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_sin       TINYINT DEFAULT 0;
    DECLARE v_prog      BIGINT DEFAULT NULL;
    DECLARE v_numero    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cliente   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado_os VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado_pr VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cerrada   TINYINT DEFAULT 0;
    DECLARE v_jefe      TINYINT DEFAULT 0;
    DECLARE v_puede     TINYINT DEFAULT 0;
    DECLARE v_motivo    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_version   VARCHAR(80);
    DECLARE v_asignado  DECIMAL(12,2) DEFAULT 0;
    DECLARE v_deposit   DECIMAL(12,2) DEFAULT 0;
    DECLARE v_rendido   DECIMAL(12,2) DEFAULT 0;
    DECLARE v_revisar   DECIMAL(12,2) DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver los viáticos del equipo.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_os, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El servicio indicado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarAlcanceViaticosMovil(p_id_usuario, p_id_os, v_sin);
    IF v_sin = 1 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM tmp_vi_alc WHERE id_os = p_id_os) THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        SELECT 1 AS IdTipoMensaje, 'El servicio no existe, no tiene programación o no pertenece a tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;
    DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;

    SELECT MAX(p2.id_programacion) INTO v_prog
    FROM programacion p2 WHERE p2.id_os = p_id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL;

    SELECT os.numero, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social), os.estado
      INTO v_numero, v_cliente, v_estado_os
    FROM orden_servicio os LEFT JOIN cliente cl ON cl.id_cliente = os.id_cliente
    WHERE os.id_os = p_id_os;
    SELECT pr.estado INTO v_estado_pr FROM programacion pr WHERE pr.id_programacion = v_prog;
    SET v_cerrada = IF(EXISTS (SELECT 1 FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL), 1, 0);
    SET v_jefe    = FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion');

    IF v_jefe = 0 THEN
        SET v_motivo = 'Solo el Jefe de Operaciones puede asignar viáticos y revisar gastos.';
    ELSEIF IFNULL(v_estado_os, '') IN ('en_ruta', 'en_ejecucion', 'pausada', 'finalizada') THEN
        SET v_motivo = 'La asignación ya no se puede editar: el servicio salió a campo.';
    ELSEIF IFNULL(v_estado_pr, '') <> 'confirmada' THEN
        SET v_motivo = 'La programación aún no está confirmada por el cliente: los viáticos se asignan cuando está Programado.';
    ELSEIF v_cerrada = 1 THEN
        SET v_motivo = 'La rendición ya fue cerrada: los viáticos quedan solo de lectura.';
    END IF;
    SET v_puede = IF(v_motivo IS NULL, 1, 0);

    CALL SP_VersionViaticosProgramacion(v_prog, p_id_os, 1, v_version);

    SELECT IFNULL(SUM(g.monto), 0), IFNULL(SUM(IF(g.estado IN ('aprobado', 'rendido'), g.monto, 0)), 0)
      INTO v_asignado, v_deposit
    FROM gasto_viatico g
    WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = p_id_os));
    SELECT IFNULL(SUM(IF(g.estado <> 'rechazado' AND g.fuera_rendicion = 0, g.monto, 0)), 0), IFNULL(SUM(IF(g.estado = 'pendiente', g.monto, 0)), 0)
      INTO v_rendido, v_revisar
    FROM gasto_viatico g
    WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = p_id_os));

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 Cabecera
    SELECT p_id_os AS id_os, v_numero AS numero_os, v_cliente AS cliente, v_prog AS id_programacion, v_cerrada AS cerrada,
           v_puede AS puede_asignar, v_motivo AS motivo_no_asignar, v_version AS version,
           v_asignado AS asignado, v_deposit AS depositado, v_rendido AS rendido, v_revisar AS por_revisar;

    -- 3 Técnicos del servicio (el principal primero) con sus montos
    SELECT pt.id_usuario AS id_tecnico, TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) AS nombre,
           IF(pt.rol = 'principal', 1, 0) AS principal,
           IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g
                   WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL AND g.id_usuario = pt.id_usuario
                     AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = p_id_os))), 0) AS asignado,
           IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g
                   WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL AND g.id_usuario = pt.id_usuario AND g.estado IN ('aprobado', 'rendido')
                     AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = p_id_os))), 0) AS depositado,
           IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g
                   WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND g.id_usuario = pt.id_usuario AND g.estado <> 'rechazado' AND g.fuera_rendicion = 0
                     AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = p_id_os))), 0) AS rendido,
           IFNULL((SELECT SUM(g.monto) FROM gasto_viatico g
                   WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND g.id_usuario = pt.id_usuario AND g.estado = 'pendiente'
                     AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = p_id_os))), 0) AS por_revisar
    FROM   programacion_tecnico pt
    JOIN   usuario u ON u.id_usuario = pt.id_usuario
    WHERE  pt.id_programacion = v_prog AND pt.eliminado_en IS NULL
    ORDER BY IF(pt.rol = 'principal', 0, 1), u.nombre, pt.id_usuario;

    -- 4 Líneas asignadas por técnico y concepto
    SELECT g.id_gasto, g.id_usuario AS id_tecnico, IFNULL(cg.String1, 'Concepto') AS concepto,
           CASE UPPER(IFNULL(cg.String3, '')) WHEN 'MOVILIDAD' THEN 'movilidad' WHEN 'ALIMENTACION' THEN 'alimentacion'
                                              WHEN 'ALOJAMIENTO' THEN 'alojamiento' ELSE 'otros' END AS clave,
           g.monto, IF(g.estado IN ('aprobado', 'rendido'), 1, 0) AS depositado
    FROM   gasto_viatico g
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
    WHERE  g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = p_id_os))
    ORDER BY g.id_usuario, g.id_gasto;

    -- 5 Gastos rendidos (con el comprobante y la lectura de la IA)
    SELECT g.id_gasto, g.id_usuario AS id_tecnico, TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) AS tecnico,
           IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, CONCAT('Otro: ', g.concepto_texto), IFNULL(cg.String1, 'Concepto')) AS concepto,
           g.monto, g.estado, DATE_FORMAT(COALESCE(g.fecha_gasto, g.fecha_solicitud), '%Y-%m-%d') AS fecha, TIME_FORMAT(g.hora_gasto, '%H:%i') AS hora_gasto,
           IF(GREATEST((SELECT COUNT(*) FROM gasto_viatico_foto f WHERE f.id_gasto = g.id_gasto AND f.eliminado_en IS NULL),
                       IF(NULLIF(TRIM(IFNULL(g.url_comprobante, '')), '') IS NULL, 0, 1)) > 0, 1, 0) AS tiene_comprobante,
           g.monto_ia, g.coincide_ia
    FROM   gasto_viatico g
    JOIN   usuario u ON u.id_usuario = g.id_usuario
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
    WHERE  g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = p_id_os))
    ORDER BY COALESCE(g.fecha_gasto, g.fecha_solicitud), g.id_gasto;
END$$

DELIMITER ;

-- HU-57 (Sprint 5) Viáticos de la OS de un informe técnico (Revisión de Informes): el resultado final de lo asignado y lo rendido. Solo lee; la revisión de los gastos
-- por revisar se hace con SP_RevisarGastoInforme. puede_revisar = el usuario es el Jefe de Operaciones (prog_aprobar_reprogramacion), la programación está confirmada y la
-- rendición sigue abierta (misma regla que el Seguimiento): habilita aprobar / observar / rechazar en cada gasto.
-- Acceso: rt_bandeja y el informe en el alcance del usuario (SP_ArmarBaseInformes), igual que el detalle del informe.
-- Resuelve informe → OS → programación (la última no cancelada) y devuelve lo mismo que la pestaña Viáticos del Seguimiento más el cierre de la rendición.
-- Resultados: 1 mensaje · 2 cabecera · 3 resumen · 4 líneas · 5 gastos (SP_ArmarViaticosOs) ·
--   6 cierre (1 fila): estado (abierta | cerrada | sin_programacion), asignado, aprobado, rechazado, saldo, tipo (devolucion | reembolso | cuadrado),
--     cerrado_por y cerrado_en (solo si está cerrada; si está abierta, los montos son los de ese momento).
DROP PROCEDURE IF EXISTS SP_ObtenerViaticosInforme;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerViaticosInforme(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT
)
proc: BEGIN
    DECLARE v_existe   INT DEFAULT 0;
    DECLARE v_id_os    BIGINT;
    DECLARE v_prog     BIGINT;
    DECLARE v_codigo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(25) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_rend  BIGINT;
    DECLARE v_asignado DECIMAL(12,2) DEFAULT 0;
    DECLARE v_sol      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_apr      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_rec      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_saldo    DECIMAL(12,2) DEFAULT 0;
    DECLARE v_revisa   TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_informe, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformes(p_id_usuario, p_id_informe);
    SELECT COUNT(*), MAX(id_os) INTO v_existe, v_id_os FROM tmp_rt_base;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El informe no está vinculado a una orden de servicio.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT MAX(id_programacion) INTO v_prog
    FROM programacion WHERE id_os = v_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;
    IF v_prog IS NOT NULL THEN
        SELECT codigo, estado INTO v_codigo, v_estado FROM programacion WHERE id_programacion = v_prog;
        SELECT MAX(id_rendicion) INTO v_id_rend FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL;
    END IF;

    SET v_revisa = IF(FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion') = 1 AND v_estado = 'confirmada' AND v_id_rend IS NULL, 1, 0);

    -- Montos del momento (para la rendición abierta)
    SELECT IFNULL(SUM(g.monto), 0) INTO v_asignado
    FROM gasto_viatico g
    WHERE g.tipo = 'viatico_asignado' AND g.eliminado_en IS NULL
      AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = v_id_os));
    SELECT IFNULL(SUM(g.monto), 0), IFNULL(SUM(IF(g.estado = 'aprobado', g.monto, 0)), 0), IFNULL(SUM(IF(g.estado = 'rechazado', g.monto, 0)), 0)
      INTO v_sol, v_apr, v_rec
    FROM gasto_viatico g
    WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL AND g.fuera_rendicion = 0
      AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = v_id_os));
    SET v_saldo = (v_sol - v_rec) - v_asignado;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT v_prog AS id_programacion, v_codigo AS codigo, v_estado AS estado,
           v_revisa AS puede_revisar, 0 AS puede_gestionar, IF(v_id_rend IS NULL, 0, 1) AS rendicion_cerrada, 'S/' AS moneda;

    CALL SP_ArmarViaticosOs(v_id_os, v_prog, v_revisa);

    IF v_id_rend IS NOT NULL THEN
        SELECT 'cerrada' AS estado, r.total_asignado AS asignado, r.total_aprobado AS aprobado, r.total_rechazado AS rechazado,
               r.saldo, r.tipo_saldo AS tipo,
               NULLIF(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), '') AS cerrado_por, r.cerrado_en
        FROM programacion_rendicion r
        LEFT JOIN usuario u ON u.id_usuario = r.cerrado_por
        WHERE r.id_rendicion = v_id_rend;
    ELSE
        SELECT IF(v_prog IS NULL, 'sin_programacion', 'abierta') AS estado, v_asignado AS asignado, v_apr AS aprobado, v_rec AS rechazado,
               v_saldo AS saldo,
               CASE WHEN v_saldo > 0 THEN 'reembolso' WHEN v_saldo < 0 THEN 'devolucion' ELSE 'cuadrado' END AS tipo,
               CAST(NULL AS CHAR(210)) AS cerrado_por, CAST(NULL AS DATETIME) AS cerrado_en;
    END IF;
END$$

DELIMITER ;

-- HU-57 (Sprint 5) Revisión Técnica: modal "Detalle del Servicio Técnico" y pantalla de edición (HU-58).
-- Acceso: rt_bandeja (y el informe debe estar en el alcance del usuario, ver SP_ArmarBaseInformes).
-- Resultados:
--   1 mensaje
--   2 cabecera: Resumen (tarjetas, información general, validaciones —incluida la rendición de viáticos de la OS: rendicion_estado
--     abierta | cerrada | sin_programacion, rendicion_saldo, rendicion_tipo reembolso | devolucion | cuadrado, gastos_por_revisar—,
--     diagnóstico, trazabilidad), resultado global de los
--     ensayos, descripción complementaria, precotización (cabecera) y acciones permitidas
--   3 procedimiento ejecutado · 4 ensayos · 5 observaciones · 6 recomendaciones · 7 fotos · 8 ítems de la precotización
--   9 historial reciente (5 últimos eventos; el completo está en SP_ObtenerHistorialInforme)
-- Informe Complementario (23/11/2026): el informe del técnico es INMUTABLE (puede_editar y puede_registrar_precotizacion quedan siempre en 0).
--   La cabecera trae id_informe_complementario / tiene_complementario / estado_complementario y puede_generar_complementario.
--   Los ítems de precotización (resultado 8) son los de la precotización vigente: la del complementario o, si es anterior al cambio, la del original.
-- PDF del informe del técnico (24/11/2026): también lo usa GET /informes/{id}/pdf. Acceso con SP_ArmarBaseInformeAcceso: rt_bandeja con el informe en su
--   alcance, o precot_ver (Comercial) si una precotización del informe o de su complementario está en su alcance (solo lectura, sin acciones).
--   url_pdf: el que dejó la app o, si no hay, el endpoint del PDF. La cabecera trae además lo que el técnico cargó en la app: N° de informe, quién
--   atendió en planta, detalle del servicio (JSON), comentario de las pruebas y diagnóstico final.
-- HU-55 (24/11/2026, requiere la migración 127): via (app · intranet) y, solo con via = 'intranet', id_registrado_por, registrado_por (nombre de quien lo
--   registró en nombre del técnico) y fecha_registro (primera vez, hora de Lima).
DROP PROCEDURE IF EXISTS SP_ObtenerDetalleInformeTecnico;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDetalleInformeTecnico(
    IN p_id_usuario BIGINT,
    IN p_id_informe BIGINT
)
proc: BEGIN
    DECLARE v_editar  TINYINT DEFAULT 0;
    DECLARE v_revisar TINYINT DEFAULT 0;
    DECLARE v_existe  INT DEFAULT 0;
    DECLARE v_id_os       BIGINT;
    DECLARE v_prog        BIGINT;
    DECLARE v_id_rend     BIGINT;
    DECLARE v_rend_estado VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_rend_saldo  DECIMAL(12,2);
    DECLARE v_rend_tipo   VARCHAR(12)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_gastos_rev  INT DEFAULT 0;
    DECLARE v_acceso      VARCHAR(10)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 AND FN_PermisoAccion(p_id_usuario, 'precot_ver') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformeAcceso(p_id_usuario, p_id_informe, v_acceso);
    -- Comercial solo lee: sin acciones
    SET v_editar  = IF(v_acceso = 'rt', FN_PermisoAccion(p_id_usuario, 'rt_editar'), 0);
    SET v_revisar = IF(v_acceso = 'rt', FN_PermisoAccion(p_id_usuario, 'rt_revisar'), 0);
    SELECT COUNT(*) INTO v_existe FROM tmp_rt_base;
    IF v_existe = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        SELECT 1 AS IdTipoMensaje, 'El informe no existe o no está en tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Rendición de viáticos de la OS (Resumen de Validaciones): abierta | cerrada | sin_programacion, saldo, tipo y gastos por revisar
    SELECT MAX(id_os) INTO v_id_os FROM tmp_rt_base;
    SELECT MAX(id_programacion) INTO v_prog
    FROM programacion WHERE id_os = v_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;
    IF v_prog IS NULL THEN
        SET v_rend_estado = 'sin_programacion';
    ELSE
        SELECT MAX(id_rendicion) INTO v_id_rend FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL;
        IF v_id_rend IS NOT NULL THEN
            SELECT 'cerrada', saldo, tipo_saldo INTO v_rend_estado, v_rend_saldo, v_rend_tipo
            FROM programacion_rendicion WHERE id_rendicion = v_id_rend;
        ELSE
            SELECT IFNULL(SUM(IF(g.tipo = 'gasto_solicitado' AND g.estado <> 'rechazado' AND g.fuera_rendicion = 0, g.monto, 0)), 0)
                 - IFNULL(SUM(IF(g.tipo = 'viatico_asignado', g.monto, 0)), 0)
              INTO v_rend_saldo
            FROM gasto_viatico g
            WHERE g.eliminado_en IS NULL AND g.tipo IN ('viatico_asignado', 'gasto_solicitado')
              AND (g.id_programacion = v_prog OR (g.id_programacion IS NULL AND g.id_os = v_id_os));
            SET v_rend_estado = 'abierta';
            SET v_rend_tipo = CASE WHEN v_rend_saldo > 0 THEN 'reembolso' WHEN v_rend_saldo < 0 THEN 'devolucion' ELSE 'cuadrado' END;
        END IF;
    END IF;
    SELECT COUNT(*) INTO v_gastos_rev
    FROM gasto_viatico
    WHERE id_os = v_id_os AND tipo = 'gasto_solicitado' AND estado IN ('pendiente', 'observado') AND eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Cabecera
    SELECT b.id_informe, b.numero_informe, b.version, b.estado, b.grupo_estado,
           CASE b.grupo_estado
               WHEN 'pendiente_revision'          THEN CASE b.estado WHEN 'en_revision' THEN 'En revisión' WHEN 'observado' THEN 'Observado'
                                                                     ELSE 'Pendiente de revisión' END
               WHEN 'revisado_sin_complementario' THEN 'Revisado'
               ELSE 'Revisado con complementario' END                  AS estado_label,
           COALESCE(b.url_pdf, CONCAT('/api/servicio-tecnico/informes/', b.id_informe, '/pdf')) AS url_pdf,
           b.id_os, b.numero_os, b.tipo_os,
           b.id_cliente, b.razon_social, b.ruc, b.id_sede, b.sede,
           b.id_equipo, b.equipo, b.codigo_tw, b.numero_serie, b.marca, b.modelo, b.tipo_equipo,
           b.id_tipo_servicio, b.tipo_servicio,
           b.id_tecnico, b.tecnico,
           b.fecha_ejecucion, b.hora_inicio, b.hora_fin, b.duracion_min,
           b.id_propuesta, b.numero_propuesta, b.version_propuesta,
           b.id_requerimiento, b.numero_rq, b.contacto,
           b.diagnostico,
           -- Validaciones
           b.n_fotos, b.n_fotos_validas, b.n_ensayos, b.n_ensayos_sin_resultado, b.n_ensayos_no_conformes,
           b.n_observaciones, b.n_recomendaciones, b.n_pasos, b.n_pasos_realizados,
           IF(b.n_pasos = 0, NULL, ROUND(100 * b.n_pasos_realizados / b.n_pasos, 0)) AS porcentaje_procedimiento,
           CASE WHEN b.n_ensayos = 0 THEN 'sin_registro'
                WHEN b.n_ensayos_sin_resultado > 0 THEN 'incompletos'
                ELSE 'completos' END                                   AS estado_ensayos,
           CASE WHEN b.id_propuesta_derivada IS NOT NULL THEN 'convertida'
                WHEN IFNULL(b.n_items_precot, 0) > 0 THEN 'precotizacion_enviada'
                ELSE 'no_aplica' END                                   AS oportunidad_comercial,
           v_rend_estado AS rendicion_estado, v_rend_saldo AS rendicion_saldo, v_rend_tipo AS rendicion_tipo, v_gastos_rev AS gastos_por_revisar,
           -- Resultado global de los ensayos
           it.normativa, it.patron_ensayo, it.tolerancia_excentricidad, it.resultado_global,
           it.error_maximo, it.error_maximo_detalle, it.incertidumbre, it.factor_k, it.decision_tecnica,
           it.descripcion_complementaria,
           -- Lo que cargó el técnico en la cabecera del informe de la app
           it.numero_informe                                            AS numero_informe_tecnico,
           it.generado_en                                               AS informe_generado_en,
           COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), ct.nombres) AS responsable_nombre,
           COALESCE(NULLIF(TRIM(it.responsable_cargo), ''), ct.cargo)    AS responsable_cargo,
           COALESCE(NULLIF(TRIM(it.responsable_telefono), ''), NULLIF(TRIM(ct.telefono_movil), '')) AS responsable_telefono,
           it.detalle_servicio, it.comentario_pruebas, it.severidad_general, it.estado_equipo_final,
           IFNULL(it.rev_jefatura, 0) AS rev_jefatura, IFNULL(it.requiere_precotizacion, 0) AS requiere_precotizacion,
           IFNULL(it.segunda_visita, 0) AS segunda_visita, IFNULL(it.aplica_garantia, 0) AS aplica_garantia,
           it.error_critico_motivo AS error_critico,
           -- HU-55 (migración 127): registrado desde la intranet en nombre del técnico. registrado_en está en UTC → hora de Lima
           it.via,
           IF(it.via = 'intranet', it.id_registrado_por, NULL)          AS id_registrado_por,
           IF(it.via = 'intranet', NULLIF(TRIM(CONCAT(IFNULL(urg.nombre, ''), ' ', IFNULL(urg.apellido, ''))), ''), NULL) AS registrado_por,
           IF(it.via = 'intranet' AND it.registrado_en IS NOT NULL, CONVERT_TZ(it.registrado_en, '+00:00', '-05:00'), NULL) AS fecha_registro,
           -- Trazabilidad
           b.fecha_envio_revision, b.fecha_inicio_revision, b.fecha_revision, b.id_revisor, b.revisor, b.nota_revision,
           b.horas_espera, b.sla_horas, b.sla_vencido,
           b.id_precotizacion, b.numero_precot, b.estado_precot, b.fecha_precot, b.autor_precot, b.n_items_precot,
           pc.nota_supervisor                                          AS nota_precotizacion,
           b.id_propuesta_derivada, b.numero_propuesta_derivada, b.version_propuesta_derivada, b.estado_propuesta_derivada,
           -- Informe complementario
           b.id_complementario                                          AS id_informe_complementario,
           b.numero_complementario                                      AS numero_complementario,
           b.estado_complementario,
           (b.estado_complementario = 'complementario')                 AS tiene_complementario,
           -- Acciones (el informe del técnico es inmutable: se corrige con un complementario)
           0                                                            AS puede_editar,
           0                                                            AS puede_registrar_precotizacion,
           (v_editar = 1 AND b.estado NOT IN ('revisado', 'aprobado') AND b.id_complementario IS NULL)  AS puede_generar_complementario,
           (v_revisar = 1 AND b.estado NOT IN ('revisado', 'aprobado')
            AND IFNULL(b.estado_complementario, '') <> 'borrador')                                        AS puede_registrar_revision,
           CASE WHEN b.estado IN ('revisado', 'aprobado') THEN NULL
                WHEN b.estado_complementario = 'borrador'
                    THEN 'Tienes un informe complementario sin guardar. Guárdalo o descártalo antes de marcar el informe como revisado.'
                ELSE NULL END                                          AS mensaje_bloqueo,
           CASE WHEN b.estado IN ('revisado', 'aprobado') THEN NULL
                WHEN b.estado_complementario = 'borrador' THEN 'continuar_complementario'
                ELSE 'registrar_revision' END                          AS accion_principal
    FROM tmp_rt_base b
    JOIN informe_tecnico it       ON it.id_informe = b.id_informe
    LEFT JOIN orden_servicio os   ON os.id_os = b.id_os
    LEFT JOIN contacto_cliente ct ON ct.id_contacto = os.id_contacto
    LEFT JOIN usuario urg         ON urg.id_usuario = it.id_registrado_por
    LEFT JOIN precotizacion pc    ON pc.id_precotizacion = b.id_precotizacion;

    -- 3. Procedimiento ejecutado
    SELECT ip.id_paso, ip.orden, ip.titulo, ip.detalle, ip.realizado, ip.nota, ip.origen
    FROM informe_procedimiento ip
    WHERE ip.id_informe = p_id_informe AND ip.eliminado_en IS NULL
    ORDER BY ip.orden, ip.id_paso;

    -- 4. Ensayos
    SELECT en.id_ensayo, en.tipo, en.orden, en.punto, en.nota_punto, en.carga, en.lectura, en.error, en.tolerancia,
           en.resultado,
           CASE en.resultado WHEN 'conforme'    THEN IF(en.tipo = 'pesaje', 'Dentro', 'Conforme')
                             WHEN 'no_conforme' THEN IF(en.tipo = 'pesaje', 'Fuera', 'No conforme') END AS resultado_label,
           en.origen
    FROM informe_ensayo en
    WHERE en.id_informe = p_id_informe AND en.eliminado_en IS NULL
    ORDER BY (en.tipo = 'excentricidad'), en.orden, en.id_ensayo;

    -- 5. Observaciones
    SELECT o.id_observacion, o.codigo, o.orden, o.titulo, o.descripcion, o.ubicacion, o.detalle_extra,
           o.nivel_afectacion, o.id_evidencia, f.url_archivo AS url_foto, o.origen
    FROM informe_observacion o
    LEFT JOIN evidencia_fotografica f ON f.id_evidencia = o.id_evidencia AND f.eliminado_en IS NULL
    WHERE o.id_informe = p_id_informe AND o.eliminado_en IS NULL
    ORDER BY o.orden, o.id_observacion;

    -- 6. Recomendaciones
    SELECT r.id_recomendacion, r.codigo, r.orden, r.titulo, r.descripcion, r.prioridad, r.plazo,
           r.id_observacion, o.codigo AS codigo_observacion, r.origen
    FROM informe_recomendacion r
    LEFT JOIN informe_observacion o ON o.id_observacion = r.id_observacion AND o.eliminado_en IS NULL
    WHERE r.id_informe = p_id_informe AND r.eliminado_en IS NULL
    ORDER BY r.orden, r.id_recomendacion;

    -- 7. Fotos (subidas desde la app; solo lectura)
    --    etapa / etapa_nombre / etapa_descripcion: la etapa del registro fotográfico de la app (placa, inicial, prueba…) con el mismo nombre y
    --    descripción que muestra el móvil (SP_CatalogoEvidenciasMovil). descripcion = el comentario opcional que el técnico escribe en la foto.
    CALL SP_CatalogoEvidenciasMovil();
    SELECT f.id_evidencia, f.url_archivo, f.descripcion,
           f.codigo                                           AS etapa,
           COALESCE(ce.nombre, IF(f.codigo = 'falla', 'Falla', NULL), IF(f.codigo = 'adicional', CONCAT('Foto adicional ', f.pagina), NULL)) AS etapa_nombre,
           COALESCE(ce.descripcion, IF(f.codigo = 'adicional', 'Foto extra del servicio (opcional)', NULL)) AS etapa_descripcion,
           tf.String2                                         AS momento,
           IF(f.es_video = 1, 'Video de encendido', tf.String1) AS momento_label,
           CONVERT_TZ(f.timestamp_captura, '+00:00', '-05:00') AS fecha_captura,   -- hora de Lima
           f.latitud, f.longitud, (f.latitud IS NOT NULL AND f.longitud IS NOT NULL) AS georreferenciada,
           f.validacion_ia,
           f.es_video,
           IF(f.override_aprobado = 1, 1, 0)                  AS forzada,           -- HU-12: la IA la rechazó y el técnico la aceptó con un motivo
           f.motivo_forzado, f.motivo_rechazo_ia,
           NULLIF(TRIM(CONCAT(IFNULL(uf.nombre, ''), ' ', IFNULL(uf.apellido, ''))), '') AS forzada_por,
           IF(f.forzada_en IS NULL, NULL, CONVERT_TZ(f.forzada_en, '+00:00', '-05:00')) AS forzada_en,
           COALESCE(f.id_observacion, o.id_observacion)       AS id_observacion,
           COALESCE(ov.codigo, o.codigo)                      AS codigo_observacion
    FROM evidencia_fotografica f
    JOIN tmp_rt_base b ON b.id_informe = p_id_informe
    LEFT JOIN tabla_maestra tf ON tf.IdMaestro = 30 AND tf.IdEmpresa = 1 AND tf.Num1 = f.id_tipo_evidencia
    LEFT JOIN usuario uf ON uf.id_usuario = f.id_usuario_override
    LEFT JOIN informe_observacion ov ON ov.id_observacion = f.id_observacion AND ov.eliminado_en IS NULL
    LEFT JOIN informe_observacion o  ON o.id_evidencia = f.id_evidencia AND o.id_informe = p_id_informe AND o.eliminado_en IS NULL
    LEFT JOIN tmp_cat_evid ce        ON ce.codigo = f.codigo
    WHERE f.eliminado_en IS NULL AND f.id_tipo_evidencia NOT IN (6, 7)
      AND f.url_archivo NOT LIKE 'qr://%' AND IFNULL(f.vigente, 1) = 1   -- sin las lecturas del QR (no tienen archivo) ni los intentos descartados por retoma
      AND (f.id_informe = p_id_informe
           OR (f.id_informe IS NULL AND f.id_os = b.id_os AND (f.id_equipo = b.id_equipo OR f.id_equipo IS NULL)))
    ORDER BY f.timestamp_captura, f.id_evidencia;
    DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;

    -- 8. Ítems de la precotización
    SELECT pi.id_item, pi.orden, pi.concepto, pi.codigo, pi.id_suministro, pi.descripcion_tecnica, pi.cantidad, pi.unidad,
           pi.prioridad, pi.id_observacion, o.codigo AS codigo_observacion
    FROM precotizacion_item pi
    JOIN tmp_rt_base b ON b.id_precotizacion = pi.id_precotizacion
    LEFT JOIN informe_observacion o ON o.id_observacion = pi.id_observacion AND o.eliminado_en IS NULL
    WHERE pi.eliminado_en IS NULL
    ORDER BY pi.orden, pi.id_item;

    -- 9. Historial reciente
    SELECT a.id_auditoria, a.accion, a.descripcion, a.registrado_en AS fecha,
           IF(a.id_usuario IS NULL, 'Sistema', TRIM(CONCAT(u.nombre, ' ', u.apellido))) AS usuario
    FROM auditoria_evento a
    LEFT JOIN usuario u ON u.id_usuario = a.id_usuario
    WHERE a.entidad_tipo = 'informe_tecnico' AND a.id_entidad = p_id_informe
    ORDER BY a.registrado_en DESC, a.id_auditoria DESC
    LIMIT 5;

    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
END$$

DELIMITER ;

-- HU-45 (Sprint 5) Cierre de la rendición: calcula el saldo final (devolución del técnico si gastó menos de lo asignado, reembolso adicional si
-- gastó más), deja la rendición de solo lectura y notifica a Contabilidad. Reglas en SP_ResumenRendicionProgramacion (puede_cerrar):
-- programación confirmada, sin gastos pendientes u observados, algo que rendir. Con depósitos pendientes se permite y se advierte.
-- Solo el Jefe. Resultados: 1 mensaje, 2 cierre.
DROP PROCEDURE IF EXISTS SP_CerrarRendicionProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_CerrarRendicionProgramacion(
    IN p_id_usuario      BIGINT,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_numero    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_codigo    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado    VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_error     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_asig      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_depos     DECIMAL(12,2) DEFAULT 0;
    DECLARE v_solic     DECIMAL(12,2) DEFAULT 0;
    DECLARE v_aprob     DECIMAL(12,2) DEFAULT 0;
    DECLARE v_rech      DECIMAL(12,2) DEFAULT 0;
    DECLARE v_saldo     DECIMAL(12,2) DEFAULT 0;
    DECLARE v_tipo      VARCHAR(12)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_contab    INT DEFAULT 0;
    DECLARE v_texto     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_mensaje   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;
        ROLLBACK;
        IF @err_code IN (1213, 1205) THEN
            SELECT 1 AS IdTipoMensaje, 'Otra persona está modificando esta programación en este momento. Inténtalo de nuevo.' AS Mensaje;
        ELSE
            SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
        END IF;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el Jefe de Operaciones puede cerrar la rendición.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_programacion, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La programación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;
    SELECT id_os INTO v_id_os FROM programacion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La programación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT numero INTO v_numero FROM orden_servicio WHERE id_os = v_id_os AND eliminado_en IS NULL FOR UPDATE;
    SELECT codigo, estado INTO v_codigo, v_estado FROM programacion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL FOR UPDATE;
    IF v_codigo IS NULL THEN
        SET v_error = 'La programación no existe.';
    ELSEIF v_estado <> 'confirmada' THEN
        SET v_error = CONCAT('La programación ', v_codigo, ' no está Programada: no se puede cerrar su rendición.');
    END IF;
    IF v_error IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje;
        LEAVE proc;
    END IF;

    -- Con los bloqueos tomados, el resumen es consistente
    SELECT IFNULL(SUM(IF(tipo = 'viatico_asignado', monto, 0)), 0),
           IFNULL(SUM(IF(tipo = 'viatico_asignado' AND estado IN ('aprobado', 'rendido'), monto, 0)), 0),
           IFNULL(SUM(IF(tipo = 'gasto_solicitado', monto, 0)), 0),
           IFNULL(SUM(IF(tipo = 'gasto_solicitado' AND estado IN ('aprobado', 'rendido'), monto, 0)), 0),
           IFNULL(SUM(IF(tipo = 'gasto_solicitado' AND estado = 'rechazado', monto, 0)), 0),
           IFNULL(SUM(tipo = 'gasto_solicitado' AND estado IN ('pendiente', 'observado')), 0)
      INTO v_asig, v_depos, v_solic, v_aprob, v_rech, @pendientes
    FROM gasto_viatico
    WHERE eliminado_en IS NULL AND fuera_rendicion = 0 AND (id_programacion = p_id_programacion OR (id_programacion IS NULL AND id_os = v_id_os));

    IF EXISTS (SELECT 1 FROM programacion_rendicion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL) THEN
        SET v_error = 'La rendición ya fue cerrada.';
    ELSEIF v_asig = 0 AND v_solic = 0 THEN
        SET v_error = 'No hay viáticos ni gastos que rendir.';
    ELSEIF @pendientes > 0 THEN
        SET v_error = CONCAT('Aún hay ', @pendientes, ' gasto(s) pendientes u observados: apruébalos o recházalos antes de cerrar.');
    END IF;
    IF v_error IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje;
        LEAVE proc;
    END IF;

    -- Saldo: lo aprobado menos lo asignado. >0: reembolso adicional al técnico; <0: devolución del técnico
    SET v_saldo = v_aprob - v_asig;
    SET v_tipo = IF(v_saldo > 0, 'reembolso', IF(v_saldo < 0, 'devolucion', 'cuadrado'));

    INSERT INTO programacion_rendicion (id_programacion, id_os, total_asignado, total_depositado, total_solicitado, total_aprobado, total_rechazado,
                                        saldo, tipo_saldo, cerrado_por, cerrado_en, creado_por)
    VALUES (p_id_programacion, v_id_os, v_asig, v_depos, v_solic, v_aprob, v_rech, ABS(v_saldo), v_tipo, p_id_usuario, NOW(), p_id_usuario);

    SET v_texto = CASE v_tipo WHEN 'reembolso' THEN CONCAT('Reembolso adicional al técnico: S/ ', FORMAT(ABS(v_saldo), 2))
                              WHEN 'devolucion' THEN CONCAT('Devolución del técnico: S/ ', FORMAT(ABS(v_saldo), 2))
                              ELSE 'Cuadrado: sin saldo' END;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT u.id_usuario, 5, LEFT(CONCAT('Rendición cerrada: ', v_numero), 150),
           LEFT(CONCAT('Programación ', v_codigo, ' · ', v_numero, '. Asignado S/ ', FORMAT(v_asig, 2), ', aprobado S/ ', FORMAT(v_aprob, 2),
                       ', rechazado S/ ', FORMAT(v_rech, 2), '. ', v_texto, '.'), 3000),
           'programacion', p_id_programacion, NOW(), p_id_usuario
    FROM usuario u
    WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.area = 'contabilidad' AND u.id_usuario <> p_id_usuario;
    SET v_contab = ROW_COUNT();

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('programacion', p_id_programacion, 'cerrar_rendicion', v_estado, v_estado,
            LEFT(CONCAT('Rendición cerrada en ', v_codigo, ': asignado S/ ', FORMAT(v_asig, 2), ', aprobado S/ ', FORMAT(v_aprob, 2), '. ', v_texto, '.'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('asignado', v_asig, 'aprobado', v_aprob, 'rechazado', v_rech, 'saldo', v_saldo, 'tipoSaldo', v_tipo, 'notificadosContabilidad', v_contab));

    COMMIT;

    SET v_mensaje = CONCAT('Rendición cerrada. ', v_texto, '.',
                           IF(v_contab > 0, ' Se notificó a Contabilidad.', ' No hay usuarios de Contabilidad configurados para recibir el aviso.'),
                           IF(v_depos < v_asig, CONCAT(' Atención: quedaban S/ ', FORMAT(v_asig - v_depos, 2), ' sin depositar.'), ''));
    SELECT 2 AS IdTipoMensaje, v_mensaje AS Mensaje;
    SELECT p_id_programacion AS id_programacion, v_asig AS total_asignado, v_depos AS total_depositado, v_solic AS total_solicitado,
           v_aprob AS total_aprobado, v_rech AS total_rechazado, ABS(v_saldo) AS saldo, v_tipo AS tipo_saldo, v_contab AS notificados_contabilidad;
END$$

DELIMITER ;

-- HU-45 (Sprint 5) Revisión de un gasto rendido por el técnico desde la app móvil (pestaña Rendición de Gastos).
--   p_accion: 'aprobar' | 'observar' | 'rechazar'.
--   · Observar: comentario OBLIGATORIO; el técnico recibe la notificación para ajustar o adjuntar el comprobante.
--   · Rechazar: motivo OBLIGATORIO; el gasto no se reembolsa.
--   · Aprobar: solo con comprobante adjunto (url_comprobante o fotos de gasto_viatico_foto) o, sin foto, con el motivo que dio el técnico (migración 114).
--   Solo el Jefe (prog_aprobar_reprogramacion), con la programación confirmada y la rendición abierta. Un gasto aprobado o rechazado es definitivo.
-- Resultados: 1 mensaje, 2 gasto resultante (estado, tarjetas).
DROP PROCEDURE IF EXISTS SP_RevisarGastoProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_RevisarGastoProgramacion(
    IN p_id_usuario      BIGINT,
    IN p_id_programacion BIGINT,
    IN p_id_gasto        BIGINT,
    IN p_accion          VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_comentario      VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_numero    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_codigo    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado    VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_g_estado  VARCHAR(15)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_g_tec     BIGINT DEFAULT NULL;
    DECLARE v_g_monto   DECIMAL(12,2);
    DECLARE v_g_url     VARCHAR(500);
    DECLARE v_sin_foto  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_concepto  VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nuevo     VARCHAR(15)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_com       VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_error     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_titulo    VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cuerpo    VARCHAR(3000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_mensaje   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_fuera     TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;
        ROLLBACK;
        IF @err_code IN (1213, 1205) THEN
            SELECT 1 AS IdTipoMensaje, 'Otra persona está modificando esta programación en este momento. Inténtalo de nuevo.' AS Mensaje;
        ELSE
            SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
        END IF;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el Jefe de Operaciones puede revisar los gastos rendidos.' AS Mensaje;
        LEAVE proc;
    END IF;
    -- Un gasto fuera de rendición (orden finalizada) se revisa aunque la rendición esté cerrada o no haya programación
    SELECT IFNULL(MAX(fuera_rendicion), 0), MAX(id_os) INTO v_fuera, v_id_os
    FROM gasto_viatico WHERE id_gasto = p_id_gasto AND tipo = 'gasto_solicitado' AND eliminado_en IS NULL;
    IF v_fuera = 0 AND IFNULL(p_id_programacion, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La programación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_gasto, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El gasto no existe.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_accion IS NULL OR p_accion NOT IN ('aprobar', 'observar', 'rechazar') THEN
        SELECT 1 AS IdTipoMensaje, 'La acción debe ser aprobar, observar o rechazar.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_com = NULLIF(TRIM(IFNULL(p_comentario, '')), '');
    IF v_com IS NOT NULL AND (CHAR_LENGTH(v_com) > 400 OR v_com REGEXP '[[:cntrl:]]') THEN
        SELECT 1 AS IdTipoMensaje, 'El comentario admite hasta 400 caracteres, sin caracteres de control.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_accion = 'observar' AND (v_com IS NULL OR CHAR_LENGTH(v_com) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Para observar un gasto debes indicar qué debe corregir el técnico.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_accion = 'rechazar' AND (v_com IS NULL OR CHAR_LENGTH(v_com) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Para rechazar un gasto debes indicar el motivo.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF v_fuera = 0 THEN
        SET v_id_os = (SELECT id_os FROM programacion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL);
    END IF;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La programación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT numero INTO v_numero FROM orden_servicio WHERE id_os = v_id_os AND eliminado_en IS NULL FOR UPDATE;
    SELECT codigo, estado INTO v_codigo, v_estado FROM programacion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL FOR UPDATE;

    IF v_fuera = 1 THEN
        SET v_codigo = IFNULL(v_codigo, 'Sin programación');
    ELSEIF v_codigo IS NULL THEN
        SET v_error = 'La programación no existe.';
    ELSEIF v_estado <> 'confirmada' THEN
        SET v_error = CONCAT('La programación ', v_codigo, ' no está Programada: no admite revisión de gastos.');
    ELSEIF EXISTS (SELECT 1 FROM programacion_rendicion WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL) THEN
        SET v_error = 'La rendición ya fue cerrada: los gastos quedan solo de lectura.';
    END IF;

    IF v_error IS NULL THEN
        SELECT g.estado, g.id_usuario, g.monto, g.url_comprobante,
               IF(c.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, g.concepto_texto, IFNULL(c.String1, 'Gasto')), g.motivo_sin_foto
          INTO v_g_estado, v_g_tec, v_g_monto, v_g_url, v_concepto, v_sin_foto
        FROM gasto_viatico g
        LEFT JOIN tabla_maestra c ON c.IdMaestro = 25 AND c.IdEmpresa = 1 AND c.Num1 = g.id_concepto
        WHERE g.id_gasto = p_id_gasto AND g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL
          AND (g.id_programacion = p_id_programacion OR (g.id_programacion IS NULL AND g.id_os = v_id_os))
        FOR UPDATE;
        IF v_g_estado IS NULL THEN
            SET v_error = 'El gasto no existe en esta programación.';
        ELSEIF v_g_estado IN ('aprobado', 'rechazado', 'rendido') THEN
            SET v_error = CONCAT('El gasto ya fue ', IF(v_g_estado = 'rechazado', 'rechazado', 'aprobado'), ': la decisión es definitiva.');
        ELSEIF v_g_estado = 'observado' AND p_accion = 'observar' THEN
            SET v_error = 'El gasto ya está observado: espera a que el técnico lo ajuste.';
        ELSEIF p_accion = 'aprobar' AND NULLIF(TRIM(IFNULL(v_g_url, '')), '') IS NULL
               AND NOT EXISTS (SELECT 1 FROM gasto_viatico_foto f WHERE f.id_gasto = p_id_gasto AND f.eliminado_en IS NULL)
               AND NULLIF(TRIM(IFNULL(v_sin_foto, '')), '') IS NULL THEN
            SET v_error = 'No se puede aprobar un gasto sin comprobante ni motivo: obsérvalo para que el técnico lo adjunte.';
        END IF;
    END IF;
    IF v_error IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_error AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_nuevo = CASE p_accion WHEN 'aprobar' THEN 'aprobado' WHEN 'observar' THEN 'observado' ELSE 'rechazado' END;

    UPDATE gasto_viatico
    SET estado = v_nuevo, comentario_revision = IF(p_accion = 'aprobar', NULL, v_com), revisado_por = p_id_usuario, revisado_en = NOW(),
        aprobado_por = IF(p_accion = 'aprobar', p_id_usuario, NULL), modificado_por = p_id_usuario
    WHERE id_gasto = p_id_gasto;

    SET v_titulo = LEFT(CASE p_accion WHEN 'aprobar' THEN CONCAT('Gasto aprobado: ', v_concepto)
                                      WHEN 'observar' THEN CONCAT('Gasto observado: ', v_concepto)
                                      ELSE CONCAT('Gasto rechazado: ', v_concepto) END, 150);
    SET v_cuerpo = LEFT(CONCAT(v_codigo, ' · ', v_numero, ' · ', v_concepto, ' S/ ', FORMAT(v_g_monto, 2), '. ',
                       CASE p_accion WHEN 'aprobar' THEN 'Tu gasto fue aprobado.'
                                     WHEN 'observar' THEN CONCAT('Ajusta o adjunta el comprobante: ', v_com)
                                     ELSE CONCAT('No se reembolsará. Motivo: ', v_com) END), 3000);
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    VALUES (v_g_tec, 5, v_titulo, v_cuerpo, IF(IFNULL(p_id_programacion, 0) > 0, 'programacion', 'orden_servicio'),
            IF(IFNULL(p_id_programacion, 0) > 0, p_id_programacion, v_id_os), NOW(), p_id_usuario);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES (IF(IFNULL(p_id_programacion, 0) > 0, 'programacion', 'orden_servicio'), IF(IFNULL(p_id_programacion, 0) > 0, p_id_programacion, v_id_os), CONCAT('gasto_', v_nuevo), v_g_estado, v_nuevo,
            LEFT(CONCAT('Gasto ', p_id_gasto, ' (', v_concepto, ' S/ ', FORMAT(v_g_monto, 2), ') ', v_nuevo, ' en ', v_codigo, IF(v_com IS NULL, '', CONCAT(': ', v_com))), 900),
            p_id_usuario, NOW(), JSON_OBJECT('idGasto', p_id_gasto, 'idTecnico', v_g_tec, 'monto', v_g_monto, 'accion', p_accion));

    COMMIT;

    SET v_mensaje = CASE p_accion WHEN 'aprobar' THEN 'Gasto aprobado.'
                                  WHEN 'observar' THEN 'Gasto observado: se notificó al técnico para que lo ajuste.'
                                  ELSE 'Gasto rechazado: no se reembolsará.' END;
    SELECT 2 AS IdTipoMensaje, v_mensaje AS Mensaje;
    SELECT IFNULL(p_id_programacion, 0) AS id_programacion, p_id_gasto AS id_gasto, v_nuevo AS estado, v_g_tec AS id_tecnico;
    CALL SP_ResumenRendicionProgramacion(IFNULL(p_id_programacion, 0), 1);
END$$

DELIMITER ;

-- ============================================================
-- SP_RevisarGastoMovil  (App Mobile HU-31 — el Jefe de Operaciones aprueba, observa o rechaza un gasto desde la bandeja de aprobaciones · escritura)
--   HU-35: además el gasto debe ser de un servicio del alcance del jefe (Área + Rol, SP_ArmarAlcanceViaticosMovil); fuera del alcance responde como si no existiera.
--   Resuelve la programación del gasto y llama a SP_RevisarGastoProgramacion (HU-45), que valida: solo prog_aprobar_reprogramacion, programación confirmada,
--   rendición abierta, acción aprobar | observar | rechazar con su comentario (obligatorio al observar o rechazar) y que un gasto ya aprobado o rechazado
--   no se vuelve a resolver (si otro jefe ya lo resolvió responde con un mensaje de negocio). Notifica al técnico y deja auditoría.
-- Resultados: los de SP_RevisarGastoProgramacion (1 mensaje, 2 gasto resultante, 3 tarjetas de la rendición).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RevisarGastoMovil;

DELIMITER $$

CREATE PROCEDURE SP_RevisarGastoMovil(
    IN p_id_usuario BIGINT,
    IN p_id_gasto   BIGINT,
    IN p_accion     VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_comentario VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_n    INT DEFAULT 0;
    DECLARE v_id_os BIGINT;
    DECLARE v_prog BIGINT;
    DECLARE v_sin  TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el Jefe de Operaciones puede revisar los gastos rendidos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(p_id_gasto, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El gasto no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT COUNT(*), MAX(id_os), MAX(id_programacion) INTO v_n, v_id_os, v_prog
    FROM gasto_viatico WHERE id_gasto = p_id_gasto AND tipo = 'gasto_solicitado' AND eliminado_en IS NULL;
    IF v_n = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'El gasto no existe.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_prog IS NULL THEN
        SELECT MAX(id_programacion) INTO v_prog FROM programacion WHERE id_os = v_id_os AND estado <> 'cancelada' AND eliminado_en IS NULL;
    END IF;
    IF v_prog IS NULL AND NOT EXISTS (SELECT 1 FROM gasto_viatico WHERE id_gasto = p_id_gasto AND fuera_rendicion = 1) THEN
        SELECT 1 AS IdTipoMensaje, 'El servicio del gasto no tiene una programación activa.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Alcance Área + Rol (HU-35, SP_ArmarAlcanceViaticosMovil): solo gastos de servicios que el jefe ve (Supervisor de ST / Metrología: los de su área)
    CALL SP_ArmarAlcanceViaticosMovil(p_id_usuario, v_id_os, v_sin);
    IF v_sin = 1 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM tmp_vi_alc WHERE id_os = v_id_os) THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;
        SELECT 1 AS IdTipoMensaje, 'El gasto no existe o no pertenece a tu alcance.' AS Mensaje;
        LEAVE proc;
    END IF;
    DROP TEMPORARY TABLE IF EXISTS tmp_vi_alc;

    CALL SP_RevisarGastoProgramacion(p_id_usuario, v_prog, p_id_gasto, p_accion, p_comentario);
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerAprobacionesExtraMovil  (App Mobile HU-31 — bandeja del jefe: evidencias forzadas, ensayos con error y gastos · lectura)
-- Se suma a las salidas y llegadas forzadas que ya arma ObtenerAprobacionesMovilCasoDeUso, con el MISMO formato de ítem:
--   tipo, id, titulo, numero_os, tecnico, cliente, detalle, fecha_ejecucion, hora_inicio, urgente, solicitada_en
--   evidencia: id = id_evidencia. Forzada (HU-12), vigente y sin revisar (migración 113). Ve: encargado del área de la RQ, supervisión general, administrador.
--   ensayo   : id = id_informe. Guardado con error crítico y sin revisar. Mismas personas que la evidencia. Urgente (el técnico espera para cerrar).
--   gasto    : id = id_gasto. Gasto rendido 'pendiente' de una programación confirmada con la rendición abierta. Solo quien revisa gastos
--              (prog_aprobar_reprogramacion: el Jefe de Operaciones).
-- Urgente = el servicio es de hoy (o, en el ensayo, siempre). Solo OS no anuladas. Máximo 200 filas. Requiere las migraciones 113 y 114.
-- Resultados: 1 mensaje · 2 ítems.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerAprobacionesExtraMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerAprobacionesExtraMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_area_jefe VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_general   TINYINT DEFAULT 0;
    DECLARE v_existe    TINYINT DEFAULT 0;
    DECLARE v_gastos    TINYINT DEFAULT 0;
    DECLARE v_hoy       DATE;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_apx;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);

    SELECT COUNT(*) INTO v_existe FROM usuario u
    WHERE  u.id_usuario = p_id_usuario AND u.eliminado_en IS NULL AND u.estado = 'activo';
    -- Regla Área + Rol (SP_ResolverAprobadorMovil): otras áreas con cualquier rol y Administradores ven todo; Supervisor de ST / Metrología, solo su área
    CALL SP_ResolverAprobadorMovil(p_id_usuario, v_area_jefe, v_general);

    IF v_existe = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_general = IFNULL(v_general, 0);
    SET v_gastos  = FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion');

    DROP TEMPORARY TABLE IF EXISTS tmp_apx;
    CREATE TEMPORARY TABLE tmp_apx (
        tipo            VARCHAR(12)  NOT NULL,
        id              BIGINT       NOT NULL,
        titulo          VARCHAR(200) NOT NULL,
        numero_os       VARCHAR(20)  NULL,
        tecnico         VARCHAR(210) NULL,
        cliente         VARCHAR(300) NULL,
        detalle         VARCHAR(500) NULL,
        fecha_ejecucion DATE         NULL,
        hora_inicio     VARCHAR(5)   NULL,
        urgente         TINYINT      NOT NULL DEFAULT 0,
        solicitada_en   DATETIME     NULL
    ) DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

    -- Evidencias forzadas y ensayos con error: encargado del área de la RQ o supervisión general
    IF v_area_jefe IS NOT NULL OR v_general = 1 THEN
        INSERT INTO tmp_apx
        SELECT 'evidencia', f.id_evidencia,
               LEFT(CONCAT('Evidencia forzada: ', IFNULL(f.codigo, 'foto'), IF(IFNULL(f.pagina, 1) > 1, CONCAT(' (hoja ', f.pagina, ')'), '')), 200),
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT_WS(' · ', IF(ec.codigo_tw IS NULL, NULL, CONCAT('Equipo ', ec.codigo_tw)),
                              IF(f.motivo_forzado IS NULL, NULL, CONCAT('motivo: ', f.motivo_forzado))), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               IF(os.fecha_ejecucion = v_hoy, 1, 0),
               CONVERT_TZ(COALESCE(f.forzada_en, f.timestamp_captura), '+00:00', '-05:00')
        FROM evidencia_fotografica f
        JOIN orden_servicio os ON os.id_os = f.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
        LEFT JOIN cliente cl            ON cl.id_cliente = os.id_cliente
        LEFT JOIN equipo_cliente ec     ON ec.id_equipo = f.id_equipo
        LEFT JOIN usuario t             ON t.id_usuario = COALESCE(f.id_usuario_override, f.id_usuario)
        LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
        LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
        WHERE f.eliminado_en IS NULL AND f.override_aprobado = 1 AND f.vigente = 1 AND f.revision_jefe IS NULL
          AND (v_general = 1 OR asr.area_usuario IS NULL OR asr.area_usuario = v_area_jefe);

        INSERT INTO tmp_apx
        SELECT 'ensayo', it.id_informe,
               'Ensayo con error crítico',
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT_WS(' · ', IF(ec.codigo_tw IS NULL, NULL, CONCAT('Equipo ', ec.codigo_tw)),
                              CONCAT((SELECT COUNT(*) FROM informe_ensayo ie WHERE ie.id_informe = it.id_informe AND ie.critico = 1 AND ie.eliminado_en IS NULL),
                                     ' lectura(s) fuera del EMP'),
                              CONCAT('motivo: ', it.error_critico_motivo)), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               1,
               COALESCE(it.error_critico_notificado_en, it.ensayos_finalizado_en, it.modificado_en, it.creado_en)
        FROM informe_tecnico it
        JOIN orden_servicio os ON os.id_os = it.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
        LEFT JOIN cliente cl            ON cl.id_cliente = os.id_cliente
        LEFT JOIN equipo_cliente ec     ON ec.id_equipo = it.id_equipo
        LEFT JOIN usuario t             ON t.id_usuario = it.id_tecnico
        LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
        LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
        WHERE it.eliminado_en IS NULL AND it.error_critico_motivo IS NOT NULL AND it.error_critico_revision IS NULL
          AND (v_general = 1 OR asr.area_usuario IS NULL OR asr.area_usuario = v_area_jefe);

        -- Reemplazos de equipo pedidos desde campo: el técnico está esperando, siempre urgentes
        INSERT INTO tmp_apx
        SELECT 'reemplazo', r.id_solicitud,
               'Reemplazo de equipo',
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT('Cambiar ', IFNULL(ea.codigo_tw, 'equipo'), ' por ', IFNULL(en.codigo_tw, 'equipo')), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               1,
               r.solicitado_en
        FROM reemplazo_equipo_os r
        JOIN orden_servicio os ON os.id_os = r.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('anulada', 'finalizada')
        LEFT JOIN cliente cl            ON cl.id_cliente = os.id_cliente
        LEFT JOIN equipo_cliente ea     ON ea.id_equipo = r.id_equipo_anterior
        LEFT JOIN equipo_cliente en     ON en.id_equipo = r.id_equipo_nuevo
        LEFT JOIN usuario t             ON t.id_usuario = r.id_tecnico
        LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
        LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
        WHERE r.eliminado_en IS NULL AND r.estado = 'pendiente'
          AND (v_general = 1 OR asr.area_usuario IS NULL OR asr.area_usuario = v_area_jefe);
    END IF;

    -- Gastos pendientes: solo quien revisa gastos
    IF v_gastos = 1 THEN
        INSERT INTO tmp_apx
        SELECT 'gasto', g.id_gasto,
               LEFT(CONCAT('Gasto: ', IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, g.concepto_texto, IFNULL(cg.String1, 'Concepto')),
                           ' S/ ', FORMAT(g.monto, 2)), 200),
               os.numero,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), ''),
               COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social),
               LEFT(CONCAT_WS(' · ', CONCAT('GS-', LPAD(g.id_gasto, 6, '0')), IF(g.origen = 'reembolso', 'reembolso', NULL), IF(g.fuera_rendicion = 1, 'orden finalizada', NULL),
                              IF(NULLIF(TRIM(IFNULL(g.url_comprobante, '')), '') IS NULL, 'sin foto', NULL),
                              IF(g.coincide_ia = 0, CONCAT('la IA leyó S/ ', FORMAT(g.monto_ia, 2)), NULL)), 500),
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i'),
               IF(os.fecha_ejecucion = v_hoy, 1, 0),
               COALESCE(g.modificado_en, g.creado_en)
        FROM gasto_viatico g
        JOIN orden_servicio os ON os.id_os = g.id_os AND os.eliminado_en IS NULL AND os.estado <> 'anulada'
        LEFT JOIN programacion pr ON pr.id_programacion = COALESCE(g.id_programacion,
                                     (SELECT MAX(p2.id_programacion) FROM programacion p2
                                      WHERE p2.id_os = g.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL))
                              AND pr.estado = 'confirmada' AND pr.eliminado_en IS NULL
        LEFT JOIN cliente cl       ON cl.id_cliente = os.id_cliente
        LEFT JOIN usuario t        ON t.id_usuario = g.id_usuario
        LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
        WHERE g.tipo = 'gasto_solicitado' AND g.estado = 'pendiente' AND g.eliminado_en IS NULL
          AND (g.fuera_rendicion = 1
               OR (pr.id_programacion IS NOT NULL
                   AND NOT EXISTS (SELECT 1 FROM programacion_rendicion r WHERE r.id_programacion = pr.id_programacion AND r.eliminado_en IS NULL)));
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;
    SELECT tipo, id, titulo, numero_os, tecnico, cliente, detalle, fecha_ejecucion, hora_inicio, urgente, solicitada_en
    FROM tmp_apx
    ORDER BY urgente DESC, solicitada_en DESC
    LIMIT 200;
    DROP TEMPORARY TABLE IF EXISTS tmp_apx;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerAprobacionDetalleMovil  (App Mobile HU-31 — detalle de una evidencia forzada, un ensayo con error o un gasto para el jefe · lectura)
--   p_tipo: evidencia (id = id_evidencia) | ensayo (id = id_informe) | gasto (id = id_gasto).
--   Ver y resolver evidencia/ensayo: encargado del área de la RQ, supervisión general (Jefe/Coordinador de Operaciones, supervisor de Operaciones) o
--   administrador. Gasto: solo quien revisa gastos (prog_aprobar_reprogramacion). A quien no corresponde se le responde como si no existiera.
--   puede_resolver: sigue pendiente (gasto: pendiente u observado, programación confirmada y rendición abierta).
-- Resultados: 1 mensaje · 2 cabecera (1 fila; columnas que no aplican al tipo van en NULL) ·
--   3 líneas: gasto = reparto (id_viatico_linea, concepto, monto, asignado); ensayo = lecturas fuera del EMP (tipo, punto, carga, lectura, error, tolerancia);
--     evidencia = sin filas ·
--   4 fotos: orden, es_video, tiene_cuadro (gasto: sus fotos; evidencia: la toma; ensayo: sin filas). El archivo se pide por
--     GET api/movil/aprobaciones/evidencias/{id}/archivo[?cuadro=true] o GET api/movil/aprobaciones/gastos/{id}/fotos/{orden}.
--   Requiere las migraciones 113 y 114.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerAprobacionDetalleMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerAprobacionDetalleMovil(
    IN p_id_usuario BIGINT,
    IN p_tipo       VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id         BIGINT
)
proc: BEGIN
    DECLARE v_tipo      VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area_jefe VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_general   TINYINT DEFAULT 0;
    DECLARE v_id_os     BIGINT;
    DECLARE v_area_os   VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ve        TINYINT DEFAULT 0;
    DECLARE v_prog      BIGINT;
    DECLARE v_abierta   TINYINT DEFAULT 0;
    DECLARE v_pl_aplica TINYINT DEFAULT 0;
    DECLARE v_pl_os     BIGINT;
    DECLARE v_pl_eq     BIGINT;
    DECLARE v_pl_otro   BIGINT;
    DECLARE v_pl_serie  VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pl_marca  VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pl_modelo VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pl_cap    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pl_texto  VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_noexiste  VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
                        DEFAULT 'No se encontró la aprobación o no corresponde a tu área.';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_tipo = LOWER(TRIM(IFNULL(p_tipo, '')));
    IF v_tipo NOT IN ('evidencia', 'ensayo', 'gasto', 'reemplazo') OR IFNULL(p_id, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, v_noexiste AS Mensaje;
        LEAVE proc;
    END IF;

    -- Regla Área + Rol (SP_ResolverAprobadorMovil)
    CALL SP_ResolverAprobadorMovil(p_id_usuario, v_area_jefe, v_general);
    SET v_general = IFNULL(v_general, 0);

    IF v_tipo = 'evidencia' THEN
        SELECT MAX(id_os) INTO v_id_os FROM evidencia_fotografica WHERE id_evidencia = p_id AND override_aprobado = 1 AND eliminado_en IS NULL;
    ELSEIF v_tipo = 'ensayo' THEN
        SELECT MAX(id_os) INTO v_id_os FROM informe_tecnico WHERE id_informe = p_id AND error_critico_motivo IS NOT NULL AND eliminado_en IS NULL;
    ELSEIF v_tipo = 'reemplazo' THEN
        SELECT MAX(id_os) INTO v_id_os FROM reemplazo_equipo_os WHERE id_solicitud = p_id AND eliminado_en IS NULL;
    ELSE
        SELECT MAX(id_os) INTO v_id_os FROM gasto_viatico WHERE id_gasto = p_id AND tipo = 'gasto_solicitado' AND eliminado_en IS NULL;
    END IF;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, v_noexiste AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT asr.area_usuario INTO v_area_os
    FROM orden_servicio os
    LEFT JOIN expediente_digital ed ON ed.id_expediente = os.id_expediente
    LEFT JOIN requerimiento rq      ON rq.id_requerimiento = ed.id_requerimiento
    LEFT JOIN area_servicio_rq asr  ON asr.id_area_rq = rq.id_area
    WHERE os.id_os = v_id_os;

    IF v_tipo = 'gasto' THEN
        -- HU-35: además del permiso, el servicio del gasto debe estar en el alcance Área + Rol del jefe (la misma regla de las demás aprobaciones y de SP_ArmarAlcanceViaticosMovil)
        SET v_ve = IF(FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion') = 1
                      AND (v_general = 1 OR (v_area_jefe IS NOT NULL AND (v_area_os IS NULL OR v_area_os = v_area_jefe))), 1, 0);
        SELECT COALESCE(g.id_programacion, (SELECT MAX(p2.id_programacion) FROM programacion p2
                                            WHERE p2.id_os = g.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL))
          INTO v_prog FROM gasto_viatico g WHERE g.id_gasto = p_id;
        SET v_abierta = IF(EXISTS (SELECT 1 FROM programacion WHERE id_programacion = v_prog AND estado = 'confirmada' AND eliminado_en IS NULL)
                           AND NOT EXISTS (SELECT 1 FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL), 1, 0);
        IF EXISTS (SELECT 1 FROM gasto_viatico WHERE id_gasto = p_id AND fuera_rendicion = 1) THEN SET v_abierta = 1; END IF;
    ELSE
        SET v_ve = IF(v_general = 1 OR (v_area_jefe IS NOT NULL AND (v_area_os IS NULL OR v_area_os = v_area_jefe)), 1, 0);
    END IF;
    IF v_ve = 0 THEN
        SELECT 1 AS IdTipoMensaje, v_noexiste AS Mensaje;
        LEAVE proc;
    END IF;

    -- Foto de placa de otro equipo: Jefatura ve qué cambiará antes de aprobar
    IF v_tipo = 'evidencia' AND EXISTS (SELECT 1 FROM evidencia_fotografica WHERE id_evidencia = p_id AND revision_jefe IS NULL) THEN
        CALL SP_EvaluarPlacaForzada(p_id, v_pl_aplica, v_pl_os, v_pl_eq, v_pl_otro, v_pl_serie, v_pl_marca, v_pl_modelo, v_pl_cap, v_pl_texto);
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    -- 2. Cabecera
    IF v_tipo = 'evidencia' THEN
        SELECT 'evidencia' AS tipo, f.id_evidencia AS id,
               CONCAT('Evidencia forzada: ', IFNULL(f.codigo, 'foto')) AS titulo,
               IFNULL(f.revision_jefe, 'pendiente') AS estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               CONVERT_TZ(COALESCE(f.forzada_en, f.timestamp_captura), '+00:00', '-05:00') AS solicitada_en,
               f.motivo_forzado AS motivo,
               CONCAT_WS(' · ', IF(ec.codigo_tw IS NULL, NULL, CONCAT('Equipo ', ec.codigo_tw)), IF(IFNULL(f.pagina, 1) > 1, CONCAT('hoja ', f.pagina), NULL), v_pl_texto) AS detalle,
               f.comentario_jefe AS comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, f.revisado_jefe_en AS resuelto_en,
               IF(f.revision_jefe IS NULL, 1, 0) AS puede_resolver,
               f.codigo AS codigo_evidencia, f.motivo_rechazo_ia, f.es_video, ec.codigo_tw AS equipo,
               CAST(NULL AS SIGNED) AS n_criticas,
               CAST(NULL AS CHAR(20)) AS codigo, CAST(NULL AS CHAR(10)) AS origen, CAST(NULL AS CHAR(100)) AS concepto,
               CAST(NULL AS DECIMAL(12,2)) AS monto, CAST(NULL AS DATE) AS fecha_gasto, CAST(NULL AS CHAR(300)) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(5)) AS hora_gasto, CAST(NULL AS CHAR(20)) AS codigo_programacion
        FROM evidencia_fotografica f
        JOIN orden_servicio os      ON os.id_os = f.id_os
        LEFT JOIN cliente cl        ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc   ON sc.id_sede = os.id_sede
        LEFT JOIN equipo_cliente ec ON ec.id_equipo = f.id_equipo
        LEFT JOIN usuario t         ON t.id_usuario = COALESCE(f.id_usuario_override, f.id_usuario)
        LEFT JOIN usuario j         ON j.id_usuario = f.revisado_jefe_por
        WHERE f.id_evidencia = p_id;

        SELECT CAST(NULL AS SIGNED) AS id_viatico_linea FROM DUAL WHERE 1 = 0;

        SELECT 1 AS orden, f.es_video, IF(NULLIF(TRIM(IFNULL(f.ruta_cuadro, '')), '') IS NULL, 0, 1) AS tiene_cuadro
        FROM evidencia_fotografica f
        WHERE f.id_evidencia = p_id AND NULLIF(TRIM(IFNULL(f.url_archivo, '')), '') IS NOT NULL;

    ELSEIF v_tipo = 'ensayo' THEN
        SELECT 'ensayo' AS tipo, it.id_informe AS id,
               'Ensayo con error crítico' AS titulo,
               IFNULL(it.error_critico_revision, 'pendiente') AS estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               COALESCE(it.error_critico_notificado_en, it.ensayos_finalizado_en, it.modificado_en, it.creado_en) AS solicitada_en,
               it.error_critico_motivo AS motivo,
               IF(ec.codigo_tw IS NULL, NULL, CONCAT('Equipo ', ec.codigo_tw)) AS detalle,
               it.error_critico_comentario AS comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, it.error_critico_revisado_en AS resuelto_en,
               IF(it.error_critico_revision IS NULL, 1, 0) AS puede_resolver,
               CAST(NULL AS CHAR(20)) AS codigo_evidencia, CAST(NULL AS CHAR(300)) AS motivo_rechazo_ia, CAST(NULL AS SIGNED) AS es_video,
               ec.codigo_tw AS equipo,
               (SELECT COUNT(*) FROM informe_ensayo ie WHERE ie.id_informe = it.id_informe AND ie.critico = 1 AND ie.eliminado_en IS NULL) AS n_criticas,
               CAST(NULL AS CHAR(20)) AS codigo, CAST(NULL AS CHAR(10)) AS origen, CAST(NULL AS CHAR(100)) AS concepto,
               CAST(NULL AS DECIMAL(12,2)) AS monto, CAST(NULL AS DATE) AS fecha_gasto, CAST(NULL AS CHAR(300)) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(5)) AS hora_gasto, CAST(NULL AS CHAR(20)) AS codigo_programacion
        FROM informe_tecnico it
        JOIN orden_servicio os      ON os.id_os = it.id_os
        LEFT JOIN cliente cl        ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc   ON sc.id_sede = os.id_sede
        LEFT JOIN equipo_cliente ec ON ec.id_equipo = it.id_equipo
        LEFT JOIN usuario t         ON t.id_usuario = it.id_tecnico
        LEFT JOIN usuario j         ON j.id_usuario = it.error_critico_revisado_por
        WHERE it.id_informe = p_id;

        SELECT ie.tipo, ie.punto, ie.carga, ie.lectura, ie.error, ie.tolerancia
        FROM informe_ensayo ie
        WHERE ie.id_informe = p_id AND ie.critico = 1 AND ie.eliminado_en IS NULL
        ORDER BY ie.tipo, ie.orden, ie.id_ensayo;

        SELECT CAST(NULL AS SIGNED) AS orden FROM DUAL WHERE 1 = 0;

    ELSEIF v_tipo = 'reemplazo' THEN
        SELECT 'reemplazo' AS tipo, r.id_solicitud AS id,
               'Reemplazo de equipo' AS titulo,
               r.estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               r.solicitado_en AS solicitada_en,
               CAST(NULL AS CHAR(300)) AS motivo,
               CONCAT_WS(' · ', CONCAT('Equipo actual: ', IFNULL(ea.codigo_tw, '—')),
                         NULLIF(TRIM(CONCAT(IFNULL(ea.marca, ''), ' ', IFNULL(ea.modelo, ''))), ''),
                         CONCAT('N/S ', NULLIF(TRIM(ea.num_serie), '')), NULLIF(TRIM(ea.ubicacion_especifica), '')) AS detalle,
               r.comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, r.resuelto_en,
               IF(r.estado = 'pendiente', 1, 0) AS puede_resolver,
               CAST(NULL AS CHAR(20)) AS codigo_evidencia, CAST(NULL AS CHAR(300)) AS motivo_rechazo_ia, CAST(NULL AS SIGNED) AS es_video,
               en.codigo_tw AS equipo, CAST(NULL AS SIGNED) AS n_criticas,
               ea.codigo_tw AS codigo, CAST(NULL AS CHAR(10)) AS origen, CAST(NULL AS CHAR(100)) AS concepto,
               CAST(NULL AS DECIMAL(12,2)) AS monto, CAST(NULL AS DATE) AS fecha_gasto,
               CONCAT_WS(' · ', CONCAT('Equipo escaneado: ', IFNULL(en.codigo_tw, '—')),
                         NULLIF(TRIM(CONCAT(IFNULL(en.marca, ''), ' ', IFNULL(en.modelo, ''))), ''),
                         CONCAT('N/S ', NULLIF(TRIM(en.num_serie), '')), NULLIF(TRIM(en.ubicacion_especifica), '')) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(5)) AS hora_gasto, CAST(NULL AS CHAR(20)) AS codigo_programacion
        FROM reemplazo_equipo_os r
        JOIN orden_servicio os      ON os.id_os = r.id_os
        LEFT JOIN cliente cl        ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc   ON sc.id_sede = os.id_sede
        LEFT JOIN equipo_cliente ea ON ea.id_equipo = r.id_equipo_anterior
        LEFT JOIN equipo_cliente en ON en.id_equipo = r.id_equipo_nuevo
        LEFT JOIN usuario t         ON t.id_usuario = r.id_tecnico
        LEFT JOIN usuario j         ON j.id_usuario = r.id_jefe
        WHERE r.id_solicitud = p_id;

        SELECT CAST(NULL AS SIGNED) AS id_viatico_linea FROM DUAL WHERE 1 = 0;

        SELECT CAST(NULL AS SIGNED) AS orden FROM DUAL WHERE 1 = 0;

    ELSE
        SELECT 'gasto' AS tipo, g.id_gasto AS id,
               CONCAT('Gasto: ', IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, g.concepto_texto, IFNULL(cg.String1, 'Concepto'))) AS titulo,
               g.estado,
               os.id_os, os.numero AS numero_os, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social) AS cliente, sc.nombre AS sede,
               NULLIF(TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))), '') AS tecnico,
               os.fecha_ejecucion, TIME_FORMAT(os.hora_inicio, '%H:%i') AS hora_inicio,
               COALESCE(g.modificado_en, g.creado_en) AS solicitada_en,
               g.motivo_sin_foto AS motivo,
               IF(g.coincide_ia = 0, CONCAT('La IA leyó S/ ', FORMAT(g.monto_ia, 2), ' en la boleta.'), NULL) AS detalle,
               g.comentario_revision AS comentario,
               NULLIF(TRIM(CONCAT(IFNULL(j.nombre, ''), ' ', IFNULL(j.apellido, ''))), '') AS resuelto_por, g.revisado_en AS resuelto_en,
               IF(v_abierta = 1 AND g.estado IN ('pendiente', 'observado'), 1, 0) AS puede_resolver,
               CAST(NULL AS CHAR(20)) AS codigo_evidencia, CAST(NULL AS CHAR(300)) AS motivo_rechazo_ia, CAST(NULL AS SIGNED) AS es_video,
               CAST(NULL AS CHAR(30)) AS equipo, CAST(NULL AS SIGNED) AS n_criticas,
               CONCAT('GS-', LPAD(g.id_gasto, 6, '0')) AS codigo, g.origen,
               IF(cg.String3 = 'OTRO' AND g.concepto_texto IS NOT NULL, CONCAT('Otro: ', g.concepto_texto), IFNULL(cg.String1, 'Concepto')) AS concepto,
               g.monto, COALESCE(g.fecha_gasto, g.fecha_solicitud) AS fecha_gasto, TIME_FORMAT(g.hora_gasto, '%H:%i') AS hora_gasto, g.descripcion, g.motivo_sin_foto, g.monto_ia, g.coincide_ia,
               pr.codigo AS codigo_programacion
        FROM gasto_viatico g
        JOIN orden_servicio os     ON os.id_os = g.id_os
        LEFT JOIN cliente cl       ON cl.id_cliente = os.id_cliente
        LEFT JOIN sede_cliente sc  ON sc.id_sede = os.id_sede
        LEFT JOIN usuario t        ON t.id_usuario = g.id_usuario
        LEFT JOIN usuario j        ON j.id_usuario = g.revisado_por
        LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = g.id_concepto
        LEFT JOIN programacion pr  ON pr.id_programacion = v_prog
        WHERE g.id_gasto = p_id;

        SELECT rp.id_viatico_linea, IFNULL(cg.String1, 'Viático') AS concepto, rp.monto, l.monto AS asignado
        FROM gasto_viatico_reparto rp
        LEFT JOIN gasto_viatico l   ON l.id_gasto = rp.id_viatico_linea
        LEFT JOIN tabla_maestra cg  ON cg.IdMaestro = 25 AND cg.IdEmpresa = 1 AND cg.Num1 = l.id_concepto
        WHERE rp.id_gasto = p_id AND rp.eliminado_en IS NULL
        ORDER BY rp.id_reparto;

        SELECT x.orden, 0 AS es_video, 0 AS tiene_cuadro
        FROM (SELECT f.orden FROM gasto_viatico_foto f WHERE f.id_gasto = p_id AND f.eliminado_en IS NULL
              UNION
              SELECT 1 FROM gasto_viatico g2
              WHERE g2.id_gasto = p_id AND NULLIF(TRIM(IFNULL(g2.url_comprobante, '')), '') IS NOT NULL
                AND NOT EXISTS (SELECT 1 FROM gasto_viatico_foto f2 WHERE f2.id_gasto = p_id AND f2.eliminado_en IS NULL)) x
        ORDER BY x.orden;
    END IF;
END$$

DELIMITER ;

SELECT 'Gastos en órdenes finalizadas (debe ser 16 y 2)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME IN ('SP_RendirGastoMovil', 'SP_ObtenerOrdenesGastoMovil', 'SP_ObtenerViaticosUsuarioMovil', 'SP_ObtenerViaticosMovil', 'SP_ResumenRendicionProgramacion', 'SP_ObtenerViaticosProgramacion', 'SP_ArmarViaticosOs', 'SP_ObtenerViaticosEquipoMovil', 'SP_ObtenerViaticoServicioEquipoMovil', 'SP_ObtenerViaticosInforme', 'SP_ObtenerDetalleInformeTecnico', 'SP_CerrarRendicionProgramacion', 'SP_RevisarGastoProgramacion', 'SP_RevisarGastoMovil', 'SP_ObtenerAprobacionesExtraMovil', 'SP_ObtenerAprobacionDetalleMovil')) AS procedimientos,
       (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'gasto_viatico' AND COLUMN_NAME IN ('hora_gasto', 'fuera_rendicion')) AS columnas;
