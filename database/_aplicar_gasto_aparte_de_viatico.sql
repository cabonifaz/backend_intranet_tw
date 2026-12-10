-- El gasto se separa del viático. Ejecutar TODO en DBeaver (Alt+X) sobre total_weight_stg. Requiere haber ejecutado antes _aplicar_gastos_finalizadas.sql.
-- Incluye la migración 143 y 4 procedimientos. Idempotente.

-- ============================================================
-- Migración 143 — El GASTO se separa del VIÁTICO
--   fuera_rendicion = 1 pasa a significar: GASTO aparte de lo asignado (origen 'reembolso'). No suma en "rendido", "por rendir" ni en el saldo de la
--   rendición; se paga aparte cuando el Jefe de Operaciones lo aprueba. Los gastos de rendiciones YA CERRADAS no se tocan (su saldo ya se liquidó).
--   IDEMPOTENTE.
-- ============================================================
UPDATE gasto_viatico g
SET g.fuera_rendicion = 1
WHERE g.tipo = 'gasto_solicitado' AND g.origen = 'reembolso' AND g.fuera_rendicion = 0 AND g.eliminado_en IS NULL
  AND NOT EXISTS (SELECT 1 FROM programacion_rendicion r
                  WHERE r.eliminado_en IS NULL
                    AND r.id_programacion = COALESCE(g.id_programacion,
                        (SELECT MAX(p.id_programacion) FROM programacion p WHERE p.id_os = g.id_os AND p.estado <> 'cancelada' AND p.eliminado_en IS NULL)));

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
--   salvo un GASTO sobre una orden ya FINALIZADA (estado finalizada o constancia cerrada).
-- VIÁTICO y GASTO son cosas distintas: origen 'viatico' = el técnico rinde lo que gastó de lo que le asignó Jefatura (fecha que él indica, sin hora, y no admite
--   más cuando la rendición se cierra); origen 'reembolso' = GASTO aparte de lo asignado (fuera_rendicion = 1: no descuenta el viático ni entra en su saldo).
--   La hora automática y los avisos de orden finalizada (o rendición cerrada) son solo del gasto. Todo queda 'pendiente' hasta que lo apruebe Jefatura.
-- Fecha y hora (gasto): p_fecha_gasto trae el momento en que el técnico registró el gasto (la app lo pone sola); sin hora, se toma la actual si es de hoy.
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
    SET v_origen   = LOWER(TRIM(IFNULL(p_origen, '')));
    IF v_origen = 'viatico' THEN
        SET v_hora = NULL;
    ELSEIF v_hora IS NULL AND v_fecha = v_hoy THEN
        SET v_hora = TIME(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    END IF;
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
    ELSEIF (IFNULL(p_id_gasto, 0) <= 0 OR v_origen = 'viatico') AND (v_fecha > v_hoy OR v_fecha < v_hoy - INTERVAL 90 DAY) THEN
        SET v_error = 'Indica una fecha válida (no futura y de los últimos 90 días).';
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
        -- Al corregir un viático la fecha sí se puede cambiar (la hora y la fecha fijas son del gasto)
        IF v_origen = 'viatico' THEN
            SET v_fecha = IFNULL(DATE(p_fecha_gasto), v_fecha);
            SET v_hora  = NULL;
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

    SET v_final   = IF(v_origen = 'reembolso' AND (v_estado_os = 'finalizada'
                       OR EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = v_id_os AND k.cerrada_en IS NOT NULL)), 1, 0);
    SET v_cerrada = IF(EXISTS (SELECT 1 FROM programacion_rendicion WHERE id_programacion = v_prog AND eliminado_en IS NULL), 1, 0);
    IF v_es_nuevo = 1 THEN
        SET v_fuera = IF(v_origen = 'reembolso', 1, 0);
    END IF;
    IF v_origen = 'reembolso' AND v_cerrada = 1 THEN SET v_final = 1; END IF;

    IF v_numero IS NULL OR v_estado_os = 'anulada' THEN
        SET v_error = 'El servicio no existe o fue anulado.';
    ELSEIF v_final = 0 AND (v_prog IS NULL OR v_estado_pg <> 'confirmada') THEN
        SET v_error = 'El servicio no tiene una programación confirmada: aún no admite gastos.';
    ELSEIF v_origen = 'viatico' AND v_cerrada = 1 THEN
        SET v_error = 'La rendición de este viático ya se cerró. Si fue un gasto aparte, regístralo como gasto.';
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
           LEFT(CONCAT(IF(v_es_nuevo = 1, 'Gasto por revisar', 'Gasto corregido'), IF(v_final = 1, ' (orden finalizada)', ''), ': ', v_numero), 150),
           LEFT(CONCAT(IFNULL(CONCAT(v_codigo, ' · '), ''), v_numero, ' · ', IFNULL(v_texto, IFNULL(v_conc_nom, 'Gasto')), ' S/ ', FORMAT(p_monto, 2),
                       ' · ', v_cuando, IF(v_origen = 'reembolso', ' (reembolso)', ''), IF(v_fuera = 1, ' · aparte del viático', ''),
                       IF(v_n_nuevas + v_n_cons = 0, ' · sin foto', ''), '.'), 3000),
           IF(v_prog IS NULL, 'orden_servicio', 'programacion'), IFNULL(v_prog, v_id_os), NOW(), p_id_usuario
    FROM usuario u
    JOIN tmp_aprobadores ap ON ap.id_usuario = u.id_usuario
    LEFT JOIN tabla_maestra cu ON cu.IdMaestro = 80 AND cu.IdEmpresa = 1 AND cu.String2 = u.cargo
    WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_usuario
      AND (FN_PermisoAccion(u.id_usuario, 'prog_aprobar_reprogramacion') = 1
           OR (v_final = 1 AND u.rol_sistema = 'supervisor' AND v_area IS NOT NULL
               AND COALESCE(NULLIF(u.area, ''), NULLIF(cu.String3, ''), IF(u.cargo LIKE 'jefe\_%', SUBSTRING(u.cargo, 6), NULL)) = v_area));
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    IF v_final = 1 THEN
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        VALUES (p_id_usuario, 5, LEFT(CONCAT('Gasto registrado en orden finalizada: ', v_numero), 150),
                LEFT(CONCAT(IFNULL(v_texto, IFNULL(v_conc_nom, 'Gasto')), ' S/ ', FORMAT(p_monto, 2), ' · ', v_cuando, '. Queda pendiente de revisión.'), 3000),
                IF(v_prog IS NULL, 'orden_servicio', 'programacion'), IFNULL(v_prog, v_id_os), NOW(), p_id_usuario);
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES (IF(v_prog IS NULL, 'orden_servicio', 'programacion'), IFNULL(v_prog, v_id_os), IF(v_es_nuevo = 1, 'rendir_gasto', 'corregir_gasto'),
            IF(v_es_nuevo = 1, NULL, 'observado'), 'pendiente',
            LEFT(CONCAT('Gasto ', CONCAT('GS-', LPAD(v_g_id, 6, '0')), IF(v_es_nuevo = 1, ' rendido', ' corregido'), ' desde la app: ',
                        IFNULL(v_texto, IFNULL(v_conc_nom, 'Gasto')), ' S/ ', FORMAT(p_monto, 2), ' (', v_origen, IF(v_fuera = 1, ', aparte del viático', ''), ').'), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('idGasto', v_g_id, 'origen', v_origen, 'monto', p_monto, 'fotos', v_n_nuevas + v_n_cons, 'reparto', v_n_rep,
                        'montoIa', p_monto_ia, 'fueraRendicion', v_fuera, 'advertencias', (SELECT COUNT(*) FROM tmp_rg_adv)));

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_es_nuevo = 1, IF(v_final = 1, 'Gasto registrado en una orden finalizada: se avisó a Jefatura y queda pendiente de revisión.',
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
    -- Un gasto aparte del viático (fuera_rendicion) se revisa aunque la rendición esté cerrada o no haya programación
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

    IF v_nuevo = 'aprobado' AND v_fuera = 1 THEN
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        SELECT u.id_usuario, 5, LEFT(CONCAT('Gasto por pagar: ', v_numero), 150),
               LEFT(CONCAT('Gasto GS-', LPAD(p_id_gasto, 6, '0'), ' aprobado · ', v_numero, ' · ', v_concepto, ' S/ ', FORMAT(v_g_monto, 2),
                           ' · ', (SELECT TRIM(CONCAT(IFNULL(t.nombre, ''), ' ', IFNULL(t.apellido, ''))) FROM usuario t WHERE t.id_usuario = v_g_tec),
                           '. Se paga aparte del viático.'), 3000),
               IF(IFNULL(p_id_programacion, 0) > 0, 'programacion', 'orden_servicio'), IF(IFNULL(p_id_programacion, 0) > 0, p_id_programacion, v_id_os), NOW(), p_id_usuario
        FROM usuario u
        WHERE u.eliminado_en IS NULL AND u.estado = 'activo' AND u.area = 'contabilidad' AND u.id_usuario <> p_id_usuario;
    END IF;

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

    SELECT IFNULL(SUM(IF(g.fuera_rendicion = 0, g.monto, 0)), 0),
           IFNULL(SUM(IF(g.estado = 'aprobado' AND g.fuera_rendicion = 0, g.monto, 0)), 0),
           IFNULL(SUM(IF(g.estado = 'rechazado' AND g.fuera_rendicion = 0, g.monto, 0)), 0),
           IFNULL(SUM(IF(g.estado IN ('pendiente', 'observado'), g.monto, 0)), 0),
           IFNULL(SUM(g.estado IN ('pendiente', 'observado')), 0)
      INTO v_sol, v_apr, v_rec, v_rev, v_n_rev
    FROM gasto_viatico g
    WHERE g.tipo = 'gasto_solicitado' AND g.eliminado_en IS NULL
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
               LEFT(CONCAT_WS(' · ', CONCAT('GS-', LPAD(g.id_gasto, 6, '0')), IF(g.origen = 'reembolso', 'reembolso', NULL),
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

SELECT 'Gasto separado del viático (debe ser 4 y 0)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE()
          AND ROUTINE_NAME IN ('SP_RendirGastoMovil', 'SP_RevisarGastoProgramacion', 'SP_ArmarViaticosOs', 'SP_ObtenerAprobacionesExtraMovil')) AS procedimientos,
       (SELECT COUNT(*) FROM gasto_viatico g WHERE g.tipo = 'gasto_solicitado' AND g.origen = 'reembolso' AND g.fuera_rendicion = 0 AND g.eliminado_en IS NULL
          AND NOT EXISTS (SELECT 1 FROM programacion_rendicion r WHERE r.eliminado_en IS NULL AND r.id_os = g.id_os)) AS gastos_sin_separar;
