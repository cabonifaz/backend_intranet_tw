-- M18 Informe de Evaluación por equipo en la app móvil (variables · fotos · ensayos · cabecera · cierre del equipo). Requiere la migración 171 (ya aplicada) e incluye la 172. Ejecutar ANTES de desplegar el backend, en UNA ventana de DBeaver con Alt+X (Ejecutar script, sin selección).
SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- ============================================================
-- 172 · M18 Informe de Evaluación por equipo (app móvil, pedido del dueño)
-- El técnico evalúa cada equipo de la evaluación (en oficina o planta) en 4 etapas: Variables ambientales · Registro fotográfico (sin foto del informe) ·
-- Ensayos y Calibración · Cabecera del informe. Al cerrar el equipo se genera su «Informe de Evaluación» (IE-####-AAAA). Tablas propias: NO dependen de
-- orden_servicio ni de informe_tecnico (la evaluación no tiene OS).
--   evaluacion_equipo_informe    una fila vigente por evaluación + equipo: variables, forma del plato, resultado de los ensayos, cabecera (condiciones iniciales,
--                                estado B/R/M/N/A de componentes, celdas, resultado y recomendaciones), banderas de etapa y número del informe.
--   evaluacion_equipo_ensayo     lecturas de pesaje (linealidad) y excentricidad; error, EMP y resultado los calcula el servidor.
--   evaluacion_equipo_foto       tomas del registro fotográfico (4 obligatorias + «adicional» = falla encontrada, varias).
--   evaluacion_informe_secuencia correlativo anual del informe (IE-0001-2026), sembrado 2026 a 2035.
-- Idempotente. Sin FK ni UNIQUE (la integridad la cuidan los SP).
-- ============================================================

CREATE TABLE IF NOT EXISTS evaluacion_equipo_informe (
    id_informe_eval        BIGINT        NOT NULL AUTO_INCREMENT,
    id_evaluacion          BIGINT        NOT NULL,
    id_equipo              BIGINT        NOT NULL,
    id_tecnico             BIGINT        NULL,
    temperatura_c          DECIMAL(6,2)  NULL,
    humedad_pct            DECIMAL(5,2)  NULL,
    procedencia            VARCHAR(100)  NULL,
    variables_en           DATETIME      NULL,
    forma_plato            VARCHAR(20)   NULL,
    ensayos_finalizado_en  DATETIME      NULL,
    error_critico_motivo   VARCHAR(300)  NULL,
    criticos               INT           NOT NULL DEFAULT 0,
    error_maximo           DECIMAL(14,4) NULL,
    cie                    VARCHAR(40)   NULL,
    fecha_evaluacion       DATE          NULL,
    fuente                 TINYINT(1)    NULL,
    enciende               TINYINT(1)    NULL,
    pesa                   TINYINT(1)    NULL,
    detalle_condicion      VARCHAR(1000) NULL,
    estado_componentes     LONGTEXT      NULL,
    celdas                 LONGTEXT      NULL,
    tiempo_ejecucion_min   INT           NULL,
    detalle_resultado      VARCHAR(3000) NULL,
    resumen_resultado      VARCHAR(1000) NULL,
    recomendaciones        VARCHAR(2000) NULL,
    cabecera_en            DATETIME      NULL,
    etapa_variables        TINYINT(1)    NOT NULL DEFAULT 0,
    etapa_fotos            TINYINT(1)    NOT NULL DEFAULT 0,
    etapa_ensayos          TINYINT(1)    NOT NULL DEFAULT 0,
    etapa_cabecera         TINYINT(1)    NOT NULL DEFAULT 0,
    etapas_conformes       TINYINT       NOT NULL DEFAULT 0,
    numero                 VARCHAR(20)   NULL,
    resultado_global       VARCHAR(10)   NULL,
    generado_en            DATETIME      NULL,
    generado_por           BIGINT        NULL,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por             BIGINT        NULL,
    modificado_en          DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por         BIGINT        NULL,
    eliminado_en           DATETIME      NULL,
    eliminado_por          BIGINT        NULL,
    PRIMARY KEY (id_informe_eval),
    KEY ix_eval_eq_informe_ev (id_evaluacion, id_equipo),
    KEY ix_eval_eq_informe_numero (numero)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- Tipo de equipo del formato (laboratorio | sobremesa | unicelda | plataforma | camiones | determinadora | otros) y celdas de carga (camiones): columnas añadidas después
-- de la primera versión de la tabla; idempotente.
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'tipo_equipo') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN tipo_equipo VARCHAR(20) NULL AFTER celdas', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'cantidad_celdas') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN cantidad_celdas TINYINT NULL AFTER tipo_equipo', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

-- Ajuste de Cap. máx, d y e por el técnico (solo vale para esta evaluación; NO toca equipo_cliente): valores ajustados y originales (al primer ajuste), motivo, quién y cuándo;
-- ensayos_por_recalcular = 1 cuando el ajuste reabrió los ensayos ya guardados (se limpia al volver a guardarlos).
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'cap_max_ajustada') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN cap_max_ajustada DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'd_ajustada') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN d_ajustada DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'e_ajustada') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN e_ajustada DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'cap_max_original') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN cap_max_original DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'd_original') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN d_original DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'e_original') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN e_original DECIMAL(14,4) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'ajuste_motivo') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN ajuste_motivo VARCHAR(200) NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'ajuste_specs_por') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN ajuste_specs_por BIGINT NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'ajuste_specs_en') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN ajuste_specs_en DATETIME NULL', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe' AND COLUMN_NAME = 'ensayos_por_recalcular') = 0,
               'ALTER TABLE evaluacion_equipo_informe ADD COLUMN ensayos_por_recalcular TINYINT(1) NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;

CREATE TABLE IF NOT EXISTS evaluacion_equipo_ensayo (
    id_ensayo              BIGINT        NOT NULL AUTO_INCREMENT,
    id_informe_eval        BIGINT        NOT NULL,
    tipo                   VARCHAR(15)   NOT NULL,
    grupo                  INT           NULL,
    orden                  INT           NOT NULL,
    carga                  DECIMAL(14,4) NULL,
    lectura                DECIMAL(14,4) NULL,
    error                  DECIMAL(14,4) NULL,
    tolerancia             DECIMAL(14,4) NULL,
    resultado              VARCHAR(12)   NULL,
    critico                TINYINT(1)    NOT NULL DEFAULT 0,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por             BIGINT        NULL,
    eliminado_en           DATETIME      NULL,
    eliminado_por          BIGINT        NULL,
    PRIMARY KEY (id_ensayo),
    KEY ix_eval_eq_ensayo_inf (id_informe_eval)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS evaluacion_equipo_foto (
    id_foto                BIGINT        NOT NULL AUTO_INCREMENT,
    id_evaluacion          BIGINT        NOT NULL,
    id_equipo              BIGINT        NOT NULL,
    codigo                 VARCHAR(20)   NOT NULL,
    numero                 INT           NOT NULL DEFAULT 1,
    intento                INT           NOT NULL DEFAULT 1,
    ruta_archivo           VARCHAR(500)  NOT NULL,
    latitud                DECIMAL(10,7) NULL,
    longitud               DECIMAL(10,7) NULL,
    precision_m            DECIMAL(8,1)  NULL,
    capturado_en           DATETIME      NULL,
    comentario             VARCHAR(200)  NULL,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por             BIGINT        NULL,
    eliminado_en           DATETIME      NULL,
    eliminado_por          BIGINT        NULL,
    PRIMARY KEY (id_foto),
    KEY ix_eval_eq_foto_ev (id_evaluacion, id_equipo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS evaluacion_informe_secuencia (
    id_secuencia           INT           NOT NULL AUTO_INCREMENT,
    anio                   INT           NOT NULL,
    ultimo                 INT           NOT NULL DEFAULT 0,
    PRIMARY KEY (id_secuencia)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

INSERT INTO evaluacion_informe_secuencia (anio, ultimo)
SELECT y.anio, 0
FROM (SELECT 2026 AS anio UNION ALL SELECT 2027 UNION ALL SELECT 2028 UNION ALL SELECT 2029 UNION ALL SELECT 2030 UNION ALL
      SELECT 2031 UNION ALL SELECT 2032 UNION ALL SELECT 2033 UNION ALL SELECT 2034 UNION ALL SELECT 2035) y
WHERE NOT EXISTS (SELECT 1 FROM evaluacion_informe_secuencia s WHERE s.anio = y.anio);


-- ============================================================
-- SP_ContextoEvaluacionEquipoMovil  (App Mobile M18 — apoyo, NO es un endpoint)
-- Valida y arma, UNA sola vez, el contexto de trabajo de un equipo dentro de una evaluación. Lo usan todos los SP del Informe de Evaluación por equipo.
--   - El técnico (token) debe ser el responsable o el apoyo VIGENTE de la evaluación y la evaluación debe estar EN EJECUCIÓN (primero se inicia desde la lista).
--   - El equipo debe ser uno de los equipos de la evaluación.
--   - p_bloquear = 1 bloquea la fila de la evaluación (FOR UPDATE): el SP que escribe debe llamarlo DENTRO de su transacción.
--   - Especificaciones del equipo (clase, capacidad máxima, d y e en kg): SP_EspecEquipoMovil, con el ajuste del técnico en la evaluación (si lo hay) por encima.
-- Si algo impide trabajar, p_mensaje trae el texto para el técnico (y lo demás queda NULL). Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ContextoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ContextoEvaluacionEquipoMovil(
    IN  p_id_usuario    BIGINT,
    IN  p_id_evaluacion BIGINT,
    IN  p_id_equipo     BIGINT,
    IN  p_bloquear      TINYINT,
    OUT p_mensaje       VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_estado        VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_numero_eval   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_nombre_equipo VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_clase         VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_cap_max       DECIMAL(14,4),
    OUT p_d             DECIMAL(14,4),
    OUT p_e             DECIMAL(14,4)
)
BEGIN
    DECLARE v_resp   BIGINT DEFAULT NULL;
    DECLARE v_apoyo  BIGINT DEFAULT NULL;
    DECLARE v_unidad VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    SET p_mensaje = NULL, p_estado = NULL, p_numero_eval = NULL, p_nombre_equipo = NULL, p_clase = NULL, p_cap_max = NULL, p_d = NULL, p_e = NULL;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SET p_mensaje = 'Evaluación o equipo no encontrado.';
    ELSE
        IF IFNULL(p_bloquear, 0) = 1 THEN
            SELECT e.estado, e.numero_evaluacion, e.id_tecnico_responsable, e.id_tecnico_apoyo INTO p_estado, p_numero_eval, v_resp, v_apoyo
            FROM   evaluacion e
            WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL
            FOR UPDATE;
        ELSE
            SELECT e.estado, e.numero_evaluacion, e.id_tecnico_responsable, e.id_tecnico_apoyo INTO p_estado, p_numero_eval, v_resp, v_apoyo
            FROM   evaluacion e
            WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL;
        END IF;

        IF p_estado IS NULL THEN
            SET p_mensaje = 'La evaluación no existe.';
        ELSEIF p_id_usuario <> IFNULL(v_resp, 0) AND p_id_usuario <> IFNULL(v_apoyo, 0) THEN
            SET p_mensaje = CONCAT('La evaluación ', p_numero_eval, ' ya no está asignada a tu usuario.');
        ELSEIF p_estado = 'anulada' THEN
            SET p_mensaje = CONCAT('La evaluación ', p_numero_eval, ' fue anulada.');
        ELSEIF p_estado = 'finalizada' THEN
            SET p_mensaje = CONCAT('La evaluación ', p_numero_eval, ' ya está finalizada.');
        ELSEIF p_estado <> 'en_ejecucion' THEN
            SET p_mensaje = CONCAT('Primero inicia la evaluación ', p_numero_eval, '.');
        ELSE
            SELECT LEFT(COALESCE(NULLIF(TRIM(su.descripcion), ''), tc.String1, ec.clasificacion, 'Equipo'), 150) INTO p_nombre_equipo
            FROM   evaluacion_equipo ee
            JOIN   equipo_cliente    ec ON ec.id_equipo = ee.id_equipo
            LEFT JOIN suministros    su ON su.id_suministro = ec.id_suministro
            LEFT JOIN tabla_maestra  tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
            WHERE  ee.id_evaluacion = p_id_evaluacion AND ee.id_equipo = p_id_equipo AND ee.eliminado_en IS NULL
            LIMIT 1;
            IF p_nombre_equipo IS NULL THEN
                SET p_mensaje = 'El equipo no forma parte de esta evaluación.';
            ELSE
                CALL SP_EspecEquipoMovil(p_id_equipo, p_clase, v_unidad, p_cap_max, p_d, p_e);
                -- Ajuste de Cap. máx, d y e hecho por el técnico en esta evaluación (SP_GuardarEspecificacionesEvaluacionEquipoMovil): manda sobre los del equipo
                SELECT IFNULL(i.cap_max_ajustada, p_cap_max), IFNULL(i.d_ajustada, p_d), IFNULL(i.e_ajustada, p_e) INTO p_cap_max, p_d, p_e
                FROM   evaluacion_equipo_informe i
                WHERE  i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL AND i.cap_max_ajustada IS NOT NULL
                ORDER BY i.id_informe_eval DESC LIMIT 1;
            END IF;
        END IF;
    END IF;
END$$

DELIMITER ;

-- ============================================================
-- SP_AsegurarInformeEvaluacionEquipoMovil  (App Mobile M18 — apoyo, NO es un endpoint)
-- Devuelve la fila vigente del Informe de Evaluación de un equipo (la crea en borrador si todavía no existe) y la bloquea. Llamarlo DENTRO de la transacción
-- del SP que escribe. p_generado = 1 si el informe ya fue generado (entonces ya no se modifica nada).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AsegurarInformeEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_AsegurarInformeEvaluacionEquipoMovil(
    IN  p_id_usuario    BIGINT,
    IN  p_id_evaluacion BIGINT,
    IN  p_id_equipo     BIGINT,
    OUT p_id_informe    BIGINT,
    OUT p_generado      TINYINT
)
BEGIN
    SET p_id_informe = NULL, p_generado = 0;

    SELECT i.id_informe_eval, IF(i.numero IS NULL, 0, 1) INTO p_id_informe, p_generado
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL
    ORDER BY i.id_informe_eval DESC LIMIT 1
    FOR UPDATE;

    IF p_id_informe IS NULL THEN
        INSERT INTO evaluacion_equipo_informe (id_evaluacion, id_equipo, id_tecnico, creado_por)
        VALUES (p_id_evaluacion, p_id_equipo, p_id_usuario, p_id_usuario);
        SET p_id_informe = LAST_INSERT_ID();
        SET p_generado = 0;
    END IF;
END$$

DELIMITER ;

-- ============================================================
-- SP_RecalcularEtapasEvaluacionEquipoMovil  (App Mobile M18 — apoyo, NO es un endpoint)
-- ÚNICO lugar donde se decide si cada etapa del Informe de Evaluación de un equipo está conforme; lo llaman los SP que escriben y lo leen la lista, el
-- trabajo del equipo y el cierre del equipo (columnas etapa_* y etapas_conformes de evaluacion_equipo_informe).
--   variables : temperatura y humedad guardadas.
--   fotos     : las 4 tomas obligatorias (equipo, indicador, plataforma, placa). La falla encontrada («adicional») es opcional. SIN foto del informe.
--   ensayos   : variables guardadas y ensayo finalizado (pesaje y excentricidad completos; un error crítico exige su motivo).
--   cabecera  : detalle del resultado (mínimo 10 caracteres) y resumen del resultado (visible en el presupuesto).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RecalcularEtapasEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_RecalcularEtapasEvaluacionEquipoMovil(
    IN p_id_informe BIGINT
)
BEGIN
    DECLARE v_ev    BIGINT;
    DECLARE v_eq    BIGINT;
    DECLARE v_var   TINYINT DEFAULT 0;
    DECLARE v_fotos TINYINT DEFAULT 0;
    DECLARE v_ens   TINYINT DEFAULT 0;
    DECLARE v_cab   TINYINT DEFAULT 0;

    SELECT i.id_evaluacion, i.id_equipo,
           IF(i.temperatura_c IS NOT NULL AND i.humedad_pct IS NOT NULL, 1, 0),
           IF(i.temperatura_c IS NOT NULL AND i.humedad_pct IS NOT NULL AND i.ensayos_finalizado_en IS NOT NULL, 1, 0),
           IF(CHAR_LENGTH(TRIM(IFNULL(i.detalle_resultado, ''))) >= 10 AND CHAR_LENGTH(TRIM(IFNULL(i.resumen_resultado, ''))) >= 1, 1, 0)
    INTO   v_ev, v_eq, v_var, v_ens, v_cab
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_informe_eval = p_id_informe;

    IF v_ev IS NOT NULL THEN
        SELECT IF(COUNT(DISTINCT f.codigo) = 4, 1, 0) INTO v_fotos
        FROM   evaluacion_equipo_foto f
        WHERE  f.id_evaluacion = v_ev AND f.id_equipo = v_eq AND f.eliminado_en IS NULL
          AND  f.codigo IN ('equipo', 'indicador', 'plataforma', 'placa');

        UPDATE evaluacion_equipo_informe
        SET    etapa_variables = v_var, etapa_fotos = v_fotos, etapa_ensayos = v_ens, etapa_cabecera = v_cab,
               etapas_conformes = v_var + v_fotos + v_ens + v_cab
        WHERE  id_informe_eval = p_id_informe;
    END IF;
END$$

DELIMITER ;

-- ============================================================
-- SP_GuardarVariablesEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 1 · escritura)
-- Variables ambientales del equipo evaluado. Mismas reglas que SP_GuardarVariablesAmbientalesMovil (servicios): temperatura de -20 a 60 °C, humedad de 0 a
-- 100 %, procedencia opcional (vacía = «N.I»).
--   - Acceso: SP_ContextoEvaluacionEquipoMovil (técnico responsable o apoyo, evaluación EN EJECUCIÓN, equipo de la evaluación).
--   - Una fila vigente por evaluación + equipo; guardar otra vez la actualiza. Repetir exactamente el mismo envío responde éxito sin cambiar nada.
--   - Sin señal la app envía p_capturado_utc (solo se respeta si no es futura —tolerancia 5 min— ni tiene más de 24 h); se guarda en hora de Lima.
--   - Con el informe del equipo ya generado no se modifica nada. Habilita «Ensayos y Calibración».
-- Resultados: 1 mensaje; 2 (temperatura_c, humedad_pct, procedencia, registrado_en, actualizada, repetida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarVariablesEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarVariablesEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_temperatura   DECIMAL(6,2),
    IN p_humedad       DECIMAL(5,2),
    IN p_procedencia   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_capturado_utc DATETIME
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_proc     VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_t_ant    DECIMAL(6,2) DEFAULT NULL;
    DECLARE v_h_ant    DECIMAL(5,2) DEFAULT NULL;
    DECLARE v_p_ant    VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_var_en   DATETIME DEFAULT NULL;
    DECLARE v_ahora    DATETIME;
    DECLARE v_capt     DATETIME;
    DECLARE v_repetida TINYINT DEFAULT 0;
    DECLARE v_actualiza TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_temperatura IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Ingresa la temperatura (°C).' AS Mensaje; LEAVE proc;
    END IF;
    IF p_humedad IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Ingresa la humedad relativa (%).' AS Mensaje; LEAVE proc;
    END IF;
    IF p_temperatura < -20 OR p_temperatura > 60 THEN
        SELECT 1 AS IdTipoMensaje, 'La temperatura debe estar entre -20 y 60 °C.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_humedad < 0 OR p_humedad > 100 THEN
        SELECT 1 AS IdTipoMensaje, 'La humedad relativa debe estar entre 0 y 100 %.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(TRIM(IFNULL(p_procedencia, ''))) > 100 THEN
        SELECT 1 AS IdTipoMensaje, 'La procedencia puede tener hasta 100 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_proc = IFNULL(NULLIF(TRIM(IFNULL(p_procedencia, '')), ''), 'N.I');

    SET v_ahora = UTC_TIMESTAMP();
    SET v_capt  = v_ahora;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora + INTERVAL 5 MINUTE THEN
        SET v_capt = LEAST(p_capturado_utc, v_ahora);
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT i.temperatura_c, i.humedad_pct, i.procedencia, i.variables_en INTO v_t_ant, v_h_ant, v_p_ant, v_var_en
    FROM   evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;

    IF v_t_ant IS NOT NULL AND v_h_ant IS NOT NULL AND v_t_ant = p_temperatura AND v_h_ant = p_humedad AND IFNULL(v_p_ant, 'N.I') = v_proc THEN
        SET v_repetida = 1;
    ELSE
        SET v_actualiza = IF(v_t_ant IS NOT NULL, 1, 0);
        SET v_var_en = v_capt - INTERVAL 5 HOUR;
        UPDATE evaluacion_equipo_informe
        SET    temperatura_c = p_temperatura, humedad_pct = p_humedad, procedencia = v_proc, variables_en = v_var_en,
               id_tecnico = p_id_usuario, modificado_por = p_id_usuario
        WHERE  id_informe_eval = v_informe;
        CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('evaluacion_equipo', v_informe, IF(v_actualiza = 1, 'actualizar_variables_ambientales', 'registrar_variables_ambientales'),
                IF(v_actualiza = 1, CONCAT(v_t_ant, ' °C · ', v_h_ant, ' % · ', IFNULL(v_p_ant, 'N.I')), NULL),
                CONCAT(p_temperatura, ' °C · ', p_humedad, ' % · ', v_proc),
                LEFT(CONCAT('Variables ambientales de ', v_nombre, ' (', v_numero, '): ', p_temperatura, ' °C, ', p_humedad, ' %, procedencia ', v_proc), 300),
                p_id_usuario, NOW(),
                JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_repetida = 1, 'Las variables ambientales ya estaban registradas.', 'Variables ambientales guardadas. Ya puedes continuar con Ensayos y Calibración.') AS Mensaje;
    SELECT p_temperatura AS temperatura_c, p_humedad AS humedad_pct, v_proc AS procedencia,
           v_var_en AS registrado_en, v_actualiza AS actualizada, v_repetida AS repetida;
END$$

DELIMITER ;

-- ============================================================
-- SP_GuardarEnsayosEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 3 · escritura)
-- Ensayos y Calibración del equipo evaluado: pesaje (linealidad) y excentricidad. La app envía SOLO la carga (L) y la indicación (I); aquí se calcula el error
-- (E = I − L), el EMP (SP_EmpEnsayoMovil) y la conformidad (|E| ≤ EMP): nunca se confía en lo que la app mostró. Misma lógica que SP_GuardarEnsayosMovil.
--   - Acceso: SP_ContextoEvaluacionEquipoMovil + variables ambientales guardadas. El equipo debe tener clase de exactitud y e para poder evaluarse.
--   - p_json = {"pesaje":[{"carga":..,"indicacion":..}], "excentricidad":[{"carga":..,"lecturas":[..]}], "posiciones":n (opcional)}. Cada guardado REEMPLAZA las lecturas.
--   - Error crítico = una lectura fuera del EMP. Se guarda igual (borrador); para FINALIZAR hay que corregirlo o aceptarlo con un motivo (3 a 300 caracteres).
--   - p_finalizar = 1 exige pesaje y excentricidad completos; guardar de nuevo sin finalizar reabre la etapa. Con el informe ya generado no se modifica nada.
--   - No hay OS: el aviso por error crítico no se envía (el motivo queda en el informe para Jefatura).
-- Resultados: 1 mensaje; 2 (id_informe_eval, criticos, finalizado).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarEnsayosEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarEnsayosEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_forma         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_json          LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_motivo        VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_finalizar     TINYINT,
    IN p_tipo_equipo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_cantidad_celdas INT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_forma    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo     VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_motivo   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pos_req  INT;
    DECLARE v_pos_json INT DEFAULT 0;
    DECLARE v_dec      INT DEFAULT NULL;
    DECLARE v_n        INT DEFAULT 0;
    DECLARE v_i        INT DEFAULT 0;
    DECLARE v_fila     BIGINT;
    DECLARE v_carga    DECIMAL(14,4);
    DECLARE v_emp      DECIMAL(14,4);
    DECLARE v_n_pes    INT DEFAULT 0;
    DECLARE v_n_ecc    INT DEFAULT 0;
    DECLARE v_incompl  INT DEFAULT 0;
    DECLARE v_invalid  INT DEFAULT 0;
    DECLARE v_criticos INT DEFAULT 0;
    DECLARE v_err_max  DECIMAL(14,4) DEFAULT NULL;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_vars     TINYINT DEFAULT 0;
    DECLARE v_final    TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_forma = LOWER(TRIM(IFNULL(p_forma, 'rectangular')));
    IF v_forma NOT IN ('rectangular', 'circular', 'triangular') THEN
        SELECT 1 AS IdTipoMensaje, 'La forma del plato no es válida.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_tipo = NULLIF(LOWER(TRIM(IFNULL(p_tipo_equipo, ''))), '');
    IF v_tipo IS NOT NULL AND v_tipo NOT IN ('laboratorio', 'sobremesa', 'unicelda', 'plataforma', 'camiones', 'determinadora', 'otros') THEN
        SELECT 1 AS IdTipoMensaje, 'El tipo de equipo no es válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_cantidad_celdas IS NOT NULL AND (p_cantidad_celdas < 1 OR p_cantidad_celdas > 12) THEN
        SELECT 1 AS IdTipoMensaje, 'La cantidad de celdas debe estar entre 1 y 12.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_pos_req = IF(v_forma = 'triangular', 4, 5);
    IF p_json IS NULL OR NOT JSON_VALID(p_json) OR CHAR_LENGTH(p_json) > 30000 THEN
        SELECT 1 AS IdTipoMensaje, 'Las lecturas enviadas no son válidas.' AS Mensaje; LEAVE proc;
    END IF;
    IF JSON_EXTRACT(p_json, '$.posiciones') IS NOT NULL AND JSON_TYPE(JSON_EXTRACT(p_json, '$.posiciones')) <> 'NULL' THEN
        SET v_pos_json = IFNULL(CAST(JSON_UNQUOTE(JSON_EXTRACT(p_json, '$.posiciones')) AS SIGNED), 0);
        IF v_pos_json < 1 OR v_pos_json > 12 THEN
            SELECT 1 AS IdTipoMensaje, 'Las posiciones de excentricidad deben estar entre 1 y 12.' AS Mensaje; LEAVE proc;
        END IF;
        SET v_pos_req = v_pos_json;
    END IF;
    SET v_motivo = NULLIF(TRIM(IFNULL(p_motivo, '')), '');
    IF v_motivo IS NOT NULL AND (CHAR_LENGTH(v_motivo) < 3 OR CHAR_LENGTH(v_motivo) > 300) THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo debe tener entre 3 y 300 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NULL AND (v_clase IS NULL OR v_e IS NULL OR v_e <= 0) THEN
        SET v_msg = 'El equipo no tiene clase de exactitud o división e registradas: complétalas en la ficha del equipo para evaluar el ensayo.';
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;
    SELECT IF(i.temperatura_c IS NOT NULL AND i.humedad_pct IS NOT NULL, 1, 0) INTO v_vars FROM evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;
    IF v_vars = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Primero registra las variables ambientales: Ensayos y Calibración se habilita al guardarlas.' AS Mensaje; LEAVE proc;
    END IF;

    -- ── Lecturas que llegan ─────────────────────────────────────────────────────────────────────
    DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
    CREATE TEMPORARY TABLE tmp_ens_ev_filas (
        id INT NOT NULL AUTO_INCREMENT, tipo VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, grupo INT NULL, pos INT NULL,
        carga DECIMAL(14,4) NULL, ind DECIMAL(14,4) NULL, emp DECIMAL(14,4) NULL, err DECIMAL(14,4) NULL, res VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        PRIMARY KEY (id));

    INSERT INTO tmp_ens_ev_filas (tipo, grupo, pos, carga, ind)
    SELECT 'pesaje', NULL, jt.n, jt.carga, jt.ind
    FROM   JSON_TABLE(p_json, '$.pesaje[*]' COLUMNS (
               n FOR ORDINALITY,
               carga DECIMAL(14,4) PATH '$.carga'      NULL ON EMPTY NULL ON ERROR,
               ind   DECIMAL(14,4) PATH '$.indicacion' NULL ON EMPTY NULL ON ERROR)) jt;

    INSERT INTO tmp_ens_ev_filas (tipo, grupo, pos, carga, ind)
    SELECT 'excentricidad', jt.g, jt.pos, jt.carga, jt.ind
    FROM   JSON_TABLE(p_json, '$.excentricidad[*]' COLUMNS (
               g FOR ORDINALITY,
               carga DECIMAL(14,4) PATH '$.carga' NULL ON EMPTY NULL ON ERROR,
               NESTED PATH '$.lecturas[*]' COLUMNS (
                   pos FOR ORDINALITY,
                   ind DECIMAL(14,4) PATH '$' NULL ON EMPTY NULL ON ERROR))) jt
    WHERE  jt.pos IS NOT NULL;

    SELECT COUNT(*) INTO v_n FROM tmp_ens_ev_filas;
    SELECT COUNT(*) INTO v_n_pes FROM tmp_ens_ev_filas WHERE tipo = 'pesaje';
    SELECT COUNT(DISTINCT grupo) INTO v_n_ecc FROM tmp_ens_ev_filas WHERE tipo = 'excentricidad';

    SELECT COUNT(*) INTO v_invalid
    FROM   tmp_ens_ev_filas
    WHERE  carga IS NULL OR carga <= 0 OR carga > 100000000 OR (ind IS NOT NULL AND (ind < 0 OR ind > 100000000))
        OR (tipo = 'pesaje' AND pos > 12) OR (tipo = 'excentricidad' AND (grupo > 10 OR pos > v_pos_req));
    IF v_n = 0 OR v_n_pes > 12 OR v_n_ecc > 10 OR v_invalid > 0 THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
        SELECT 1 AS IdTipoMensaje,
               IF(v_n = 0, 'No hay lecturas para guardar.',
                  'Revisa las lecturas: cada carga debe ser mayor que 0, las indicaciones no pueden ser negativas y no se aceptan más de 12 cargas de pesaje, 10 de excentricidad ni posiciones fuera del plato.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- La indicación I admite como máximo los decimales de d y e del equipo
    SET v_dec = IF(v_e IS NULL AND v_d IS NULL, NULL,
                   GREATEST(IF(v_e IS NULL, 0, CHAR_LENGTH(SUBSTRING_INDEX(TRIM(TRAILING '0' FROM CAST(v_e AS CHAR)), '.', -1))),
                     IF(v_d IS NULL, 0, CHAR_LENGTH(SUBSTRING_INDEX(TRIM(TRAILING '0' FROM CAST(v_d AS CHAR)), '.', -1)))));
    IF v_dec IS NOT NULL AND (SELECT COUNT(*) FROM tmp_ens_ev_filas WHERE ind IS NOT NULL AND ind <> TRUNCATE(ind, v_dec)) > 0 THEN
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
        SELECT 1 AS IdTipoMensaje, IF(v_dec = 0, 'La división de verificación del equipo es un número entero: la indicación "I" no admite decimales.',
                      CONCAT('La indicación "I" admite hasta ', v_dec, IF(v_dec = 1, ' decimal', ' decimales'), ' (los que tienen d y e del equipo).')) AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── EMP, error y conformidad: aquí, una sola vez ───────────────────────────────────────────
    WHILE v_i < v_n DO
        SELECT id, carga INTO v_fila, v_carga FROM tmp_ens_ev_filas ORDER BY id LIMIT 1 OFFSET v_i;
        CALL SP_EmpEnsayoMovil(v_clase, v_e, v_carga, v_emp);
        UPDATE tmp_ens_ev_filas SET emp = v_emp WHERE id = v_fila;
        SET v_i = v_i + 1;
    END WHILE;
    UPDATE tmp_ens_ev_filas
    SET    err = IF(ind IS NULL, NULL, ind - carga),
           res = IF(ind IS NULL OR emp IS NULL, NULL, IF(ABS(ind - carga) <= emp, 'conforme', 'no_conforme'));

    SELECT COUNT(*) INTO v_criticos FROM tmp_ens_ev_filas WHERE res = 'no_conforme';
    SELECT MAX(ABS(err)) INTO v_err_max FROM tmp_ens_ev_filas WHERE tipo = 'pesaje';

    -- Completitud (para finalizar): todo con indicación y cada carga de excentricidad con todas sus posiciones
    SELECT COUNT(*) INTO v_incompl FROM tmp_ens_ev_filas WHERE ind IS NULL;
    IF v_n_pes = 0 OR v_n_ecc = 0 THEN SET v_incompl = v_incompl + 1; END IF;
    SELECT COUNT(*) INTO v_invalid
    FROM  (SELECT grupo, COUNT(*) AS c FROM tmp_ens_ev_filas WHERE tipo = 'excentricidad' GROUP BY grupo HAVING COUNT(*) <> v_pos_req) x;
    SET v_incompl = v_incompl + v_invalid;

    IF p_finalizar = 1 THEN
        IF v_incompl > 0 THEN
            ROLLBACK;
            DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
            SELECT 1 AS IdTipoMensaje, 'Completa todas las lecturas de pesaje y de excentricidad (todas las posiciones de cada carga) antes de finalizar el ensayo.' AS Mensaje;
            LEAVE proc;
        END IF;
        IF v_criticos > 0 AND v_motivo IS NULL THEN
            ROLLBACK;
            DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;
            SELECT 1 AS IdTipoMensaje, 'Hay un error crítico: corrige la lectura, repite el ensayo o usa "Guardar de todas formas" con un motivo.' AS Mensaje;
            LEAVE proc;
        END IF;
        SET v_final = 1;
    END IF;

    UPDATE evaluacion_equipo_ensayo
    SET    eliminado_en = NOW(), eliminado_por = p_id_usuario
    WHERE  id_informe_eval = v_informe AND eliminado_en IS NULL;

    INSERT INTO evaluacion_equipo_ensayo (id_informe_eval, tipo, grupo, orden, carga, lectura, error, tolerancia, resultado, critico, creado_por)
    SELECT v_informe, t.tipo, t.grupo, t.pos, t.carga, t.ind, t.err, t.emp, t.res, IF(t.res = 'no_conforme', 1, 0), p_id_usuario
    FROM   tmp_ens_ev_filas t
    ORDER BY t.id;

    UPDATE evaluacion_equipo_informe
    SET    forma_plato = v_forma,
           tipo_equipo = IFNULL(v_tipo, tipo_equipo),
           cantidad_celdas = IF(v_tipo IS NULL, cantidad_celdas, IF(v_tipo = 'camiones', p_cantidad_celdas, NULL)),
           error_critico_motivo = IF(v_criticos > 0, v_motivo, NULL),
           criticos = v_criticos,
           ensayos_finalizado_en = IF(v_final = 1, NOW(), NULL),
           ensayos_por_recalcular = 0,
           error_maximo = v_err_max,
           id_tecnico = p_id_usuario,
           modificado_por = p_id_usuario
    WHERE  id_informe_eval = v_informe;
    CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('evaluacion_equipo', v_informe, IF(v_final = 1, 'finalizar_ensayos', 'guardar_ensayos'), NULL, IF(v_final = 1, 'finalizado', 'borrador'),
            LEFT(CONCAT(IF(v_final = 1, 'Ensayos finalizados', 'Ensayos guardados'), ' de ', v_nombre, ' (', v_numero, '): ', v_n_pes, ' cargas de pesaje, ', v_n_ecc,
                        ' de excentricidad, ', v_criticos, ' fuera del EMP', IF(v_criticos > 0 AND v_motivo IS NOT NULL, CONCAT('. Motivo: ', v_motivo), '')), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo, 'criticos', v_criticos, 'clase', v_clase, 'e', v_e));

    COMMIT;
    DROP TEMPORARY TABLE IF EXISTS tmp_ens_ev_filas;

    SELECT 2 AS IdTipoMensaje,
           IF(v_final = 1, 'Ensayo finalizado.', IF(v_criticos > 0 AND v_motivo IS NOT NULL, 'Ensayo guardado con error crítico.', 'Ensayo guardado.')) AS Mensaje;
    SELECT v_informe AS id_informe_eval, v_criticos AS criticos, v_final AS finalizado;
END$$

DELIMITER ;

-- ============================================================
-- SP_GuardarCabeceraEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 4 · escritura)
-- Cabecera del Informe de Evaluación: condiciones iniciales (CIE, fecha, fuente / enciende / pesa, detalle de la condición), estado de los componentes del
-- indicador y la plataforma (B = bueno, R = regular, M = malo, NA = no aplica), celdas, tiempo de ejecución, detalle del resultado, resumen del resultado
-- (visible en el presupuesto) y recomendaciones para la próxima intervención.
--   - Acceso: SP_ContextoEvaluacionEquipoMovil. Con el informe del equipo ya generado no se modifica nada.
--   - Obligatorios: detalle del resultado (10 a 3000 caracteres) y resumen del resultado (1 a 1000). Guardar de nuevo REEMPLAZA lo anterior.
--   - p_componentes = JSON {"indicador":{…},"plataforma":{…}} y p_celdas = JSON [{"celda":..,"senalEnVacio":..,"balanceo":..,"aislamiento":..}]: la app y el caso
--     de uso ya validaron los valores permitidos; aquí solo se exige JSON válido y un tamaño razonable.
--   - Repetir exactamente el mismo envío responde éxito sin tocar nada (reenvío de la cola sin señal).
-- Resultados: 1 mensaje; 2 (id_informe_eval, cabecera_en, repetida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarCabeceraEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarCabeceraEvaluacionEquipoMovil(
    IN p_id_usuario        BIGINT,
    IN p_id_evaluacion     BIGINT,
    IN p_id_equipo         BIGINT,
    IN p_cie               VARCHAR(40)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_fecha_evaluacion  DATE,
    IN p_fuente            TINYINT,
    IN p_enciende          TINYINT,
    IN p_pesa              TINYINT,
    IN p_detalle_condicion VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_componentes       LONGTEXT      CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_celdas            LONGTEXT      CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tiempo_min        INT,
    IN p_detalle_resultado VARCHAR(3000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_resumen_resultado VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_recomendaciones   VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_equipo       VARCHAR(20)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_cantidad_celdas   INT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_cie      VARCHAR(40)   CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cond     VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_detalle  VARCHAR(3000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_resumen  VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_recom    VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_comp     LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cel      LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_repetida TINYINT DEFAULT 0;
    DECLARE v_cabecera_en DATETIME DEFAULT NULL;
    DECLARE v_tipo     VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_cie     = NULLIF(TRIM(IFNULL(p_cie, '')), '');
    SET v_cond    = NULLIF(TRIM(IFNULL(p_detalle_condicion, '')), '');
    SET v_detalle = NULLIF(TRIM(IFNULL(p_detalle_resultado, '')), '');
    SET v_resumen = NULLIF(TRIM(IFNULL(p_resumen_resultado, '')), '');
    SET v_recom   = NULLIF(TRIM(IFNULL(p_recomendaciones, '')), '');
    IF CHAR_LENGTH(IFNULL(v_cie, '')) > 40 THEN
        SELECT 1 AS IdTipoMensaje, 'El CIE puede tener hasta 40 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_cond, '')) > 1000 THEN
        SELECT 1 AS IdTipoMensaje, 'El detalle de la condición puede tener hasta 1000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_detalle, '')) < 10 THEN
        SELECT 1 AS IdTipoMensaje, 'Escribe el detalle del resultado de la evaluación (mínimo 10 caracteres).' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_detalle) > 3000 THEN
        SELECT 1 AS IdTipoMensaje, 'El detalle del resultado puede tener hasta 3000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_resumen IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Escribe el resumen del resultado (es el que ve Comercial en el presupuesto).' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(v_resumen) > 1000 THEN
        SELECT 1 AS IdTipoMensaje, 'El resumen del resultado puede tener hasta 1000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(v_recom, '')) > 2000 THEN
        SELECT 1 AS IdTipoMensaje, 'Las recomendaciones pueden tener hasta 2000 caracteres.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_tiempo_min IS NOT NULL AND (p_tiempo_min < 0 OR p_tiempo_min > 9999) THEN
        SELECT 1 AS IdTipoMensaje, 'El tiempo de ejecución no es válido.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_comp = NULLIF(TRIM(IFNULL(p_componentes, '')), '');
    SET v_cel  = NULLIF(TRIM(IFNULL(p_celdas, '')), '');
    SET v_tipo = NULLIF(LOWER(TRIM(IFNULL(p_tipo_equipo, ''))), '');
    IF v_tipo IS NOT NULL AND v_tipo NOT IN ('laboratorio', 'sobremesa', 'unicelda', 'plataforma', 'camiones', 'determinadora', 'otros') THEN
        SELECT 1 AS IdTipoMensaje, 'El tipo de equipo no es válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_cantidad_celdas IS NOT NULL AND (p_cantidad_celdas < 1 OR p_cantidad_celdas > 12) THEN
        SELECT 1 AS IdTipoMensaje, 'La cantidad de celdas debe estar entre 1 y 12.' AS Mensaje; LEAVE proc;
    END IF;
    IF (v_comp IS NOT NULL AND IF(JSON_VALID(v_comp), CHAR_LENGTH(v_comp) > 4000 OR JSON_TYPE(v_comp) <> 'OBJECT', 1))
       OR (v_cel IS NOT NULL AND IF(JSON_VALID(v_cel), CHAR_LENGTH(v_cel) > 6000 OR JSON_TYPE(v_cel) <> 'ARRAY', 1)) THEN
        SELECT 1 AS IdTipoMensaje, 'El estado de los componentes o las celdas no son válidos.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;

    IF EXISTS (SELECT 1 FROM evaluacion_equipo_informe i
               WHERE i.id_informe_eval = v_informe AND i.cabecera_en IS NOT NULL
                 AND i.cie <=> v_cie AND i.fecha_evaluacion <=> p_fecha_evaluacion AND i.fuente <=> p_fuente AND i.enciende <=> p_enciende AND i.pesa <=> p_pesa
                 AND i.detalle_condicion <=> v_cond AND i.estado_componentes <=> v_comp AND i.celdas <=> v_cel AND i.tiempo_ejecucion_min <=> p_tiempo_min
                 AND i.detalle_resultado <=> v_detalle AND i.resumen_resultado <=> v_resumen AND i.recomendaciones <=> v_recom
                 AND i.tipo_equipo <=> IFNULL(v_tipo, i.tipo_equipo)
                 AND i.cantidad_celdas <=> IF(v_tipo IS NULL, i.cantidad_celdas, IF(v_tipo = 'camiones', p_cantidad_celdas, NULL))) THEN
        SET v_repetida = 1;
        SELECT i.cabecera_en INTO v_cabecera_en FROM evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;
    ELSE
        SET v_cabecera_en = NOW();
        UPDATE evaluacion_equipo_informe
        SET    cie = v_cie, fecha_evaluacion = p_fecha_evaluacion, fuente = p_fuente, enciende = p_enciende, pesa = p_pesa, detalle_condicion = v_cond,
               estado_componentes = v_comp, celdas = v_cel, tiempo_ejecucion_min = p_tiempo_min, detalle_resultado = v_detalle, resumen_resultado = v_resumen,
               recomendaciones = v_recom, cabecera_en = v_cabecera_en,
               tipo_equipo = IFNULL(v_tipo, tipo_equipo),
               cantidad_celdas = IF(v_tipo IS NULL, cantidad_celdas, IF(v_tipo = 'camiones', p_cantidad_celdas, NULL)), id_tecnico = p_id_usuario, modificado_por = p_id_usuario
        WHERE  id_informe_eval = v_informe;
        CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('evaluacion_equipo', v_informe, 'guardar_cabecera_evaluacion', NULL, 'borrador',
                LEFT(CONCAT('Cabecera del Informe de Evaluación de ', v_nombre, ' (', v_numero, ') guardada.'), 300),
                p_id_usuario, NOW(), JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_repetida = 1, 'La cabecera ya estaba guardada.', 'Cabecera del informe guardada.') AS Mensaje;
    SELECT v_informe AS id_informe_eval, v_cabecera_en AS cabecera_en, v_repetida AS repetida;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerFotosEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 2 · solo lectura)
-- Fotos vigentes del equipo evaluado. Exige la evaluación EN EJECUCIÓN y asignada al técnico (SP_ContextoEvaluacionEquipoMovil).
--   1. mensaje · 2. (puede_registrar: 0 si el informe ya fue generado) · 3. fotos vigentes (id_foto, codigo, numero, intento, capturado_en, comentario)
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerFotosEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerFotosEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase  VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap    DECIMAL(14,4);
    DECLARE v_d      DECIMAL(14,4);
    DECLARE v_e      DECIMAL(14,4);

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 0, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT IF(EXISTS (SELECT 1 FROM evaluacion_equipo_informe i
                      WHERE i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL AND i.numero IS NOT NULL), 0, 1) AS puede_registrar;

    SELECT f.id_foto, f.codigo, f.numero, f.intento, f.capturado_en, f.comentario
    FROM   evaluacion_equipo_foto f
    WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.eliminado_en IS NULL
    ORDER BY f.codigo, f.numero, f.id_foto;
END$$

DELIMITER ;

-- ============================================================
-- SP_RegistrarFotoEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · etapa 2 · escritura)
-- Guarda UNA toma del registro fotográfico del equipo evaluado (la foto ya fue validada y guardada en disco por el back; aquí solo se registra).
--   - Tomas: equipo · indicador · plataforma · placa (las 4 obligatorias) y adicional = falla encontrada (opcional, varias, el SP asigna el número).
--     NO hay foto del informe. Sin IA: la evaluación no pasa por el validador de evidencias de servicios.
--   - Una toma obligatoria nueva REEMPLAZA a la anterior del mismo código (intento + 1); la anterior queda eliminada.
--   - Idempotente: si ya existe una toma con el mismo código y la misma hora de captura (reenvío de la cola sin señal) responde éxito con repetida = 1 y no
--     inserta nada (el back borra el archivo recién guardado).
--   - Acceso: SP_ContextoEvaluacionEquipoMovil. Con el informe del equipo ya generado no se modifica nada.
-- Resultados: 1 mensaje; 2 (id_foto, codigo, numero, intento, repetida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarFotoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarFotoEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_codigo        VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_ruta_archivo  VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_latitud       DECIMAL(10,7),
    IN p_longitud      DECIMAL(10,7),
    IN p_precision     DECIMAL(8,1),
    IN p_capturado_utc DATETIME,
    IN p_comentario    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero_ev VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_codigo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_ahora    DATETIME;
    DECLARE v_capt     DATETIME;
    DECLARE v_capt_lima DATETIME;
    DECLARE v_num      INT DEFAULT 1;
    DECLARE v_intento  INT DEFAULT 1;
    DECLARE v_id_foto  BIGINT DEFAULT NULL;
    DECLARE v_repetida TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_codigo = LOWER(TRIM(IFNULL(p_codigo, '')));
    IF v_codigo NOT IN ('equipo', 'indicador', 'plataforma', 'placa', 'adicional') THEN
        SELECT 1 AS IdTipoMensaje, 'La toma no existe en el registro fotográfico de la evaluación.' AS Mensaje; LEAVE proc;
    END IF;
    IF NULLIF(TRIM(IFNULL(p_ruta_archivo, '')), '') IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Falta el archivo de la captura.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_latitud IS NOT NULL AND (p_latitud NOT BETWEEN -90 AND 90 OR p_longitud IS NULL OR p_longitud NOT BETWEEN -180 AND 180) THEN
        SELECT 1 AS IdTipoMensaje, 'La ubicación GPS no es válida.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(TRIM(IFNULL(p_comentario, ''))) > 200 THEN
        SELECT 1 AS IdTipoMensaje, 'El comentario puede tener hasta 200 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_ahora = UTC_TIMESTAMP();
    SET v_capt  = v_ahora;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora + INTERVAL 5 MINUTE THEN
        SET v_capt = LEAST(p_capturado_utc, v_ahora);
    END IF;
    SET v_capt_lima = v_capt - INTERVAL 5 HOUR;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero_ev, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;

    -- Reenvío de una toma ya registrada (misma toma, misma hora de captura)
    IF p_capturado_utc IS NOT NULL THEN
        SELECT f.id_foto, f.numero, f.intento INTO v_id_foto, v_num, v_intento
        FROM   evaluacion_equipo_foto f
        WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.codigo = v_codigo
          AND  f.capturado_en = v_capt_lima AND f.eliminado_en IS NULL
        ORDER BY f.id_foto DESC LIMIT 1;
    END IF;

    IF v_id_foto IS NOT NULL THEN
        SET v_repetida = 1;
    ELSE
        IF v_codigo = 'adicional' THEN
            SELECT IFNULL(MAX(f.numero), 0) + 1 INTO v_num
            FROM   evaluacion_equipo_foto f
            WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.codigo = 'adicional';
            SET v_intento = 1;
        ELSE
            SELECT IFNULL(MAX(f.intento), 0) + 1 INTO v_intento
            FROM   evaluacion_equipo_foto f
            WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.codigo = v_codigo;
            SET v_num = 1;
            UPDATE evaluacion_equipo_foto
            SET    eliminado_en = NOW(), eliminado_por = p_id_usuario
            WHERE  id_evaluacion = p_id_evaluacion AND id_equipo = p_id_equipo AND codigo = v_codigo AND eliminado_en IS NULL;
        END IF;

        INSERT INTO evaluacion_equipo_foto (id_evaluacion, id_equipo, codigo, numero, intento, ruta_archivo, latitud, longitud, precision_m, capturado_en, comentario, creado_por)
        VALUES (p_id_evaluacion, p_id_equipo, v_codigo, v_num, v_intento, TRIM(p_ruta_archivo), p_latitud, p_longitud, p_precision, v_capt_lima,
                NULLIF(TRIM(IFNULL(p_comentario, '')), ''), p_id_usuario);
        SET v_id_foto = LAST_INSERT_ID();

        CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('evaluacion_equipo', v_informe, 'registrar_foto_evaluacion', NULL, v_codigo,
                LEFT(CONCAT('Foto «', v_codigo, '» de ', v_nombre, ' (', v_numero_ev, ') registrada.'), 300),
                p_id_usuario, NOW(), JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo, 'id_foto', v_id_foto, 'intento', v_intento));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_repetida = 1, 'La foto ya estaba registrada.', 'Foto guardada.') AS Mensaje;
    SELECT v_id_foto AS id_foto, v_codigo AS codigo, v_num AS numero, v_intento AS intento, v_repetida AS repetida;
END$$

DELIMITER ;

-- ============================================================
-- SP_QuitarFotoEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · escritura)
-- El técnico quita una de sus fotos ADICIONALES (falla encontrada). Las 4 tomas obligatorias no se quitan: se reemplazan tomando otra. Borrado lógico.
-- Acceso: SP_ContextoEvaluacionEquipoMovil; con el informe del equipo ya generado no se modifica nada. Repetir la acción responde éxito.
-- Resultados: 1 mensaje; 2 (id_foto).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_QuitarFotoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_QuitarFotoEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_id_foto       BIGINT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_codigo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_borrada  DATETIME DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 OR IFNULL(p_id_foto, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT f.codigo, f.eliminado_en INTO v_codigo, v_borrada
    FROM   evaluacion_equipo_foto f
    WHERE  f.id_foto = p_id_foto AND f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo
    FOR UPDATE;
    IF v_codigo IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_codigo <> 'adicional' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Solo se pueden quitar las fotos adicionales: para cambiar una toma obligatoria, vuelve a tomarla.' AS Mensaje; LEAVE proc;
    END IF;

    IF v_borrada IS NULL THEN
        UPDATE evaluacion_equipo_foto SET eliminado_en = NOW(), eliminado_por = p_id_usuario WHERE id_foto = p_id_foto;
    END IF;

    COMMIT;
    SELECT 2 AS IdTipoMensaje, 'Foto quitada.' AS Mensaje;
    SELECT p_id_foto AS id_foto;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerArchivoFotoEvaluacionEquipoMovil  (App Mobile M18 — solo lectura)
-- Ruta del archivo de una foto del registro fotográfico de la evaluación. Solo el responsable o el apoyo de la evaluación (en cualquier estado, para poder
-- repasar lo tomado). Resultados: 1 mensaje; 2 (ruta_archivo).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerArchivoFotoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerArchivoFotoEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_id_foto       BIGINT
)
proc: BEGIN
    DECLARE v_ruta VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_foto, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT f.ruta_archivo INTO v_ruta
    FROM   evaluacion_equipo_foto f
    JOIN   evaluacion e ON e.id_evaluacion = f.id_evaluacion AND e.eliminado_en IS NULL
    WHERE  f.id_foto = p_id_foto AND f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.eliminado_en IS NULL
      AND  (e.id_tecnico_responsable = p_id_usuario OR e.id_tecnico_apoyo = p_id_usuario);

    IF v_ruta IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_ruta AS ruta_archivo;
END$$

DELIMITER ;

-- ============================================================
-- SP_GuardarEspecificacionesEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · el técnico ajusta Cap. máx, d y e · escritura)
-- El técnico puede corregir la capacidad máxima, la división de escala (d) y la de verificación (e) del equipo evaluado. A diferencia de los servicios, el cambio
-- se guarda SOLO en la evaluación (evaluacion_equipo_informe): NO modifica equipo_cliente; la intranet corrige la ficha del equipo cuando lo decida.
--   - Acceso: SP_ContextoEvaluacionEquipoMovil (responsable o apoyo, evaluación EN EJECUCIÓN) y el informe del equipo sin generar.
--   - p_capacidad, p_d y p_e llegan en kg, mayores que 0, con hasta 4 decimales; d <= e <= capacidad.
--   - Si los valores nuevos son iguales a los vigentes: no hace nada (idempotente: la app puede reenviarlo sin señal). Si vuelven a los del equipo, se quita el ajuste.
--     Si difieren de los del equipo, el motivo es obligatorio (3 a 200 caracteres).
--   - Con ensayos ya guardados, la etapa de Ensayos se REABRE (ensayos_por_recalcular = 1): el técnico debe volver a guardarlos, y ahí el servidor recalcula error y EMP
--     con los valores nuevos (SP_GuardarEnsayosEvaluacionEquipoMovil). Así nunca queda un informe con E/EMP calculados con otra capacidad.
--   - Deja constancia en evaluacion_historial (ajuste_especificaciones), en auditoria_evento y AVISA (notificación del sistema) a quien emitió la evaluación y a Jefatura
--     de Servicio Técnico (SP_ArmarAprobadoresMovil), con el valor anterior, el nuevo y el motivo.
--   - p_capturado_utc: hora del teléfono (UTC) cuando se guardó sin señal; solo se respeta si no es futura ni de más de 24 h.
-- Resultados: 1 mensaje; 2 (cambios, notificados, reabre_ensayos).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarEspecificacionesEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarEspecificacionesEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT,
    IN p_capacidad     DECIMAL(14,4),
    IN p_d             DECIMAL(14,4),
    IN p_e             DECIMAL(14,4),
    IN p_motivo        VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_capturado_utc DATETIME
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_unidad   VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_m_cap    DECIMAL(14,4);
    DECLARE v_m_d      DECIMAL(14,4);
    DECLARE v_m_e      DECIMAL(14,4);
    DECLARE v_o_cap    DECIMAL(14,4);
    DECLARE v_o_d      DECIMAL(14,4);
    DECLARE v_o_e      DECIMAL(14,4);
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_motivo   VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cambia_c TINYINT DEFAULT 0;
    DECLARE v_cambia_d TINYINT DEFAULT 0;
    DECLARE v_cambia_e TINYINT DEFAULT 0;
    DECLARE v_vuelve   TINYINT DEFAULT 0;
    DECLARE v_con_ens  TINYINT DEFAULT 0;
    DECLARE v_emisor   BIGINT DEFAULT NULL;
    DECLARE v_codigo   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nom_tec  VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_t_cap    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_t_d      VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_t_e      VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_detalle  VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT '';
    DECLARE v_texto    VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ahora_utc DATETIME;
    DECLARE v_capt_utc  DATETIME;
    DECLARE v_fecha_lima DATETIME;
    DECLARE v_notif    INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        DROP TEMPORARY TABLE IF EXISTS tmp_destino_specs_eval;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_capacidad IS NULL OR p_d IS NULL OR p_e IS NULL OR p_capacidad <= 0 OR p_d <= 0 OR p_e <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La capacidad, d y e deben ser mayores que 0.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_capacidad > 100000000 OR p_d > 100000000 OR p_e > 100000000 THEN
        SELECT 1 AS IdTipoMensaje, 'Revisa los valores: son demasiado grandes.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_d > p_e THEN
        SELECT 1 AS IdTipoMensaje, 'La división de verificación (e) no puede ser menor que d.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_e > p_capacidad THEN
        SELECT 1 AS IdTipoMensaje, 'La división de verificación (e) no puede ser mayor que la capacidad.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_motivo = NULLIF(TRIM(IFNULL(p_motivo, '')), '');
    IF v_motivo IS NOT NULL AND CHAR_LENGTH(v_motivo) > 200 THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo puede tener hasta 200 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    -- Valores VIGENTES (ya con el ajuste de la evaluación, si lo hay)
    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);
    IF v_generado = 1 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.' AS Mensaje; LEAVE proc;
    END IF;

    -- Valores ORIGINALES: los guardados al primer ajuste o, si nunca se ajustó, los del equipo
    CALL SP_EspecEquipoMovil(p_id_equipo, v_clase, v_unidad, v_m_cap, v_m_d, v_m_e);
    SELECT IFNULL(i.cap_max_original, v_m_cap), IFNULL(i.d_original, v_m_d), IFNULL(i.e_original, v_m_e)
    INTO   v_o_cap, v_o_d, v_o_e
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_informe_eval = v_informe;

    SET v_cambia_c = IF(v_cap IS NULL OR ABS(p_capacidad - v_cap) >= 0.00005, 1, 0),
        v_cambia_d = IF(v_d   IS NULL OR ABS(p_d - v_d)           >= 0.00005, 1, 0),
        v_cambia_e = IF(v_e   IS NULL OR ABS(p_e - v_e)           >= 0.00005, 1, 0);
    IF v_cambia_c + v_cambia_d + v_cambia_e = 0 THEN
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, 'Sin cambios en la capacidad, d ni e.' AS Mensaje;
        SELECT 0 AS cambios, 0 AS notificados, 0 AS reabre_ensayos;
        LEAVE proc;
    END IF;

    SET v_vuelve = IF(v_o_cap IS NOT NULL AND v_o_d IS NOT NULL AND v_o_e IS NOT NULL
                      AND ABS(p_capacidad - v_o_cap) < 0.00005 AND ABS(p_d - v_o_d) < 0.00005 AND ABS(p_e - v_o_e) < 0.00005, 1, 0);
    IF v_vuelve = 0 AND (v_motivo IS NULL OR CHAR_LENGTH(v_motivo) < 3) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo del cambio (mínimo 3 caracteres).' AS Mensaje; LEAVE proc;
    END IF;

    -- Hora del cambio: la del servidor, salvo una guardada sin señal (la del teléfono, sin futuro ni más de 24 h)
    SET v_ahora_utc = UTC_TIMESTAMP();
    SET v_capt_utc  = v_ahora_utc;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora_utc - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora_utc + INTERVAL 5 MINUTE THEN
        SET v_capt_utc = LEAST(p_capturado_utc, v_ahora_utc);
    END IF;
    SET v_fecha_lima = v_capt_utc - INTERVAL 5 HOUR;

    SELECT IF(COUNT(*) > 0, 1, 0) INTO v_con_ens
    FROM   evaluacion_equipo_ensayo n
    WHERE  n.id_informe_eval = v_informe AND n.eliminado_en IS NULL;

    IF v_vuelve = 1 THEN
        UPDATE evaluacion_equipo_informe
        SET    cap_max_ajustada = NULL, d_ajustada = NULL, e_ajustada = NULL, cap_max_original = NULL, d_original = NULL, e_original = NULL,
               ajuste_motivo = NULL, ajuste_specs_por = NULL, ajuste_specs_en = NULL,
               ensayos_por_recalcular = IF(v_con_ens = 1, 1, ensayos_por_recalcular),
               ensayos_finalizado_en = IF(v_con_ens = 1, NULL, ensayos_finalizado_en),
               modificado_por = p_id_usuario
        WHERE  id_informe_eval = v_informe;
    ELSE
        UPDATE evaluacion_equipo_informe
        SET    cap_max_original = v_o_cap, d_original = v_o_d, e_original = v_o_e,
               cap_max_ajustada = p_capacidad, d_ajustada = p_d, e_ajustada = p_e,
               ajuste_motivo = v_motivo, ajuste_specs_por = p_id_usuario, ajuste_specs_en = v_fecha_lima,
               ensayos_por_recalcular = IF(v_con_ens = 1, 1, ensayos_por_recalcular),
               ensayos_finalizado_en = IF(v_con_ens = 1, NULL, ensayos_finalizado_en),
               id_tecnico = p_id_usuario, modificado_por = p_id_usuario
        WHERE  id_informe_eval = v_informe;
    END IF;
    CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);

    -- Textos en kg sin ceros sobrantes ("20", "0.1")
    SET v_t_cap = CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(p_capacidad AS CHAR))), ' kg'),
        v_t_d   = CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(p_d AS CHAR))), ' kg'),
        v_t_e   = CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(p_e AS CHAR))), ' kg');
    SET v_detalle = CONCAT_WS('; ',
        IF(v_cambia_c = 1, CONCAT('Cap. máx ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_cap AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_cap), NULL),
        IF(v_cambia_d = 1, CONCAT('d ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_d AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_d), NULL),
        IF(v_cambia_e = 1, CONCAT('e ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_e AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_e), NULL));

    SELECT TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_nom_tec FROM usuario WHERE id_usuario = p_id_usuario LIMIT 1;
    SELECT ec.codigo_tw INTO v_codigo FROM equipo_cliente ec WHERE ec.id_equipo = p_id_equipo LIMIT 1;
    SELECT ev.emitido_por INTO v_emisor FROM evaluacion ev WHERE ev.id_evaluacion = p_id_evaluacion LIMIT 1;

    INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, id_usuario, fecha)
    VALUES (p_id_evaluacion, 'ajuste_especificaciones',
            LEFT(CONCAT(IF(v_vuelve = 1, 'Especificaciones restablecidas: ', 'Especificaciones ajustadas: '), IFNULL(v_codigo, v_nombre)), 150),
            LEFT(CONCAT(v_detalle, IF(v_vuelve = 1, '. Vuelven a los datos del equipo.', CONCAT('. Motivo: ', v_motivo))), 1000),
            p_id_usuario, v_fecha_lima);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('evaluacion_equipo', v_informe, 'ajustar_especificaciones', NULL, NULL,
            LEFT(CONCAT(v_nom_tec, IF(v_vuelve = 1, ' restableció', ' ajustó'), ' en la evaluación ', v_numero, ' los datos de ', IFNULL(v_codigo, v_nombre), ': ', v_detalle,
                        IF(v_vuelve = 1, '', CONCAT('. Motivo: ', v_motivo))), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo,
                        'capacidad_kg', IF(v_cambia_c = 1, JSON_ARRAY(v_cap, p_capacidad), NULL),
                        'd_kg',         IF(v_cambia_d = 1, JSON_ARRAY(v_d, p_d), NULL),
                        'e_kg',         IF(v_cambia_e = 1, JSON_ARRAY(v_e, p_e), NULL)));

    -- Aviso: quien emitió la evaluación + Jefatura de Servicio Técnico (misma regla que las alertas de campo)
    SET v_texto = LEFT(CONCAT(v_nom_tec, IF(v_vuelve = 1, ' restableció las especificaciones de ', ' ajustó las especificaciones de '), IFNULL(v_codigo, v_nombre),
                              ' (', v_numero, '): ', v_detalle, IF(v_vuelve = 1, '.', CONCAT('. Motivo: ', v_motivo, '.')),
                              ' El cambio solo vale para esta evaluación; corrige la ficha del equipo si hace falta.'), 1000);
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    CALL SP_ArmarAprobadoresMovil('servicio_tecnico');
    DROP TEMPORARY TABLE IF EXISTS tmp_destino_specs_eval;
    CREATE TEMPORARY TABLE tmp_destino_specs_eval (id_usuario BIGINT NOT NULL, PRIMARY KEY (id_usuario));
    INSERT IGNORE INTO tmp_destino_specs_eval (id_usuario) SELECT a.id_usuario FROM tmp_aprobadores a;
    IF v_emisor IS NOT NULL THEN
        INSERT IGNORE INTO tmp_destino_specs_eval (id_usuario) VALUES (v_emisor);
    END IF;
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por,
                              modulo_origen, tipo_origen, prioridad_origen)
    SELECT d.id_usuario, 5, CONCAT('Especificaciones ajustadas en la evaluación ', v_numero), v_texto,
           'evaluacion', p_id_evaluacion, NOW(), p_id_usuario, 'evaluaciones', 'ajuste_especificaciones', 'normal'
    FROM   tmp_destino_specs_eval d
    WHERE  d.id_usuario <> p_id_usuario;
    SET v_notif = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_destino_specs_eval;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           CONCAT(IF(v_vuelve = 1, 'Especificaciones restablecidas.', 'Especificaciones ajustadas.'),
                  IF(v_con_ens = 1, ' Vuelve a guardar los ensayos para recalcular el error y el EMP.', ''),
                  IF(v_notif > 0, ' Se avisó a Jefatura.', '')) AS Mensaje;
    SELECT v_cambia_c + v_cambia_d + v_cambia_e AS cambios, v_notif AS notificados, v_con_ens AS reabre_ensayos;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerTrabajoEvaluacionEquipoMovil  (App Mobile M18 — Informe de Evaluación por equipo · solo lectura)
-- Pantalla «Trabajo en el equipo» de una evaluación: datos del equipo, las 4 etapas (variables, fotos, ensayos, cabecera; las banderas las decide
-- SP_RecalcularEtapasEvaluacionEquipoMovil), lo guardado de cada una y el estado del Informe de Evaluación. Exige la evaluación EN EJECUCIÓN y asignada al técnico.
--   1. mensaje · 2. equipo y evaluación (+ clase, capacidad, d y e en kg) · 3. informe (0 o 1 fila) · 4. lecturas de ensayo vigentes · 5. fotos vigentes
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerTrabajoEvaluacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerTrabajoEvaluacionEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase  VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap    DECIMAL(14,4);
    DECLARE v_d      DECIMAL(14,4);
    DECLARE v_e      DECIMAL(14,4);
    DECLARE v_informe BIGINT DEFAULT NULL;
    DECLARE v_clase2 VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_unidad2 VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_m_cap  DECIMAL(14,4);
    DECLARE v_m_d    DECIMAL(14,4);
    DECLARE v_m_e    DECIMAL(14,4);

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 0, v_msg, v_estado, v_numero, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT i.id_informe_eval INTO v_informe
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_evaluacion = p_id_evaluacion AND i.id_equipo = p_id_equipo AND i.eliminado_en IS NULL
    ORDER BY i.id_informe_eval DESC LIMIT 1;

    -- Datos del equipo SIN el ajuste (para mostrar el valor original cuando el técnico lo ajustó)
    CALL SP_EspecEquipoMovil(p_id_equipo, v_clase2, v_unidad2, v_m_cap, v_m_d, v_m_e);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT p_id_evaluacion AS id_evaluacion, v_numero AS numero_evaluacion, v_estado AS estado,
           ec.id_equipo, ec.codigo_tw, NULLIF(ec.codigo_cliente, '') AS codigo_cliente, v_nombre AS nombre,
           NULLIF(TRIM(ec.marca), '') AS marca, NULLIF(TRIM(ec.modelo), '') AS modelo, NULLIF(TRIM(ec.num_serie), '') AS num_serie,
           v_clase AS clase, v_cap AS capacidad_max, v_d AS d, v_e AS e,
           CASE ec.clasificacion WHEN 'balanza_plataforma_industrial' THEN 'plataforma' WHEN 'bascula_camionera' THEN 'camiones'
                WHEN 'balanza_precision_analitica' THEN 'laboratorio' WHEN 'balanza_laboratorio' THEN 'laboratorio'
                WHEN 'balanza_comercial_sobremesa' THEN 'sobremesa' ELSE 'otros' END AS tipo_sugerido,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.cap_max_original, v_m_cap)) AS orig_cap,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.d_original, v_m_d))        AS orig_d,
           IF(i.cap_max_ajustada IS NULL, NULL, IFNULL(i.e_original, v_m_e))        AS orig_e,
           i.ajuste_motivo, i.ajuste_specs_en AS ajuste_en,
           NULLIF(TRIM(CONCAT(IFNULL(ua.nombre, ''), ' ', IFNULL(ua.apellido, ''))), '') AS ajuste_por
    FROM   equipo_cliente ec
    LEFT JOIN evaluacion_equipo_informe i ON i.id_informe_eval = v_informe
    LEFT JOIN usuario ua ON ua.id_usuario = i.ajuste_specs_por
    WHERE  ec.id_equipo = p_id_equipo;

    SELECT i.id_informe_eval, i.temperatura_c, i.humedad_pct, i.procedencia, i.variables_en,
           i.forma_plato, i.tipo_equipo, i.cantidad_celdas, i.ensayos_finalizado_en, i.error_critico_motivo, i.criticos, i.error_maximo,
           i.cie, i.fecha_evaluacion, i.fuente, i.enciende, i.pesa, i.detalle_condicion, i.estado_componentes, i.celdas, i.tiempo_ejecucion_min,
           i.detalle_resultado, i.resumen_resultado, i.recomendaciones, i.cabecera_en,
           i.etapa_variables, i.etapa_fotos, i.etapa_ensayos, i.etapa_cabecera, i.etapas_conformes,
           i.ensayos_por_recalcular, i.numero, i.resultado_global, i.generado_en
    FROM   evaluacion_equipo_informe i
    WHERE  i.id_informe_eval = v_informe;

    SELECT n.tipo, n.grupo, n.orden, n.carga, n.lectura, n.error, n.tolerancia, n.resultado, n.critico
    FROM   evaluacion_equipo_ensayo n
    WHERE  n.id_informe_eval = v_informe AND n.eliminado_en IS NULL
    ORDER BY n.tipo, n.grupo, n.orden, n.id_ensayo;

    SELECT f.id_foto, f.codigo, f.numero, f.intento, f.capturado_en, f.comentario
    FROM   evaluacion_equipo_foto f
    WHERE  f.id_evaluacion = p_id_evaluacion AND f.id_equipo = p_id_equipo AND f.eliminado_en IS NULL
    ORDER BY f.codigo, f.numero, f.id_foto;
END$$

DELIMITER ;

-- ============================================================
-- SP_FinalizarEquipoEvaluacionMovil  (App Mobile M18 — Informe de Evaluación por equipo · cierre del equipo · escritura)
-- «Finalizar trabajo en equipo» de una evaluación: Hard Stop de las 4 etapas y generación del Informe de Evaluación del equipo.
--   - Acceso: SP_ContextoEvaluacionEquipoMovil (evaluación EN EJECUCIÓN, técnico responsable o apoyo, equipo de la evaluación).
--   - Con alguna etapa pendiente responde la regla 1 «No es posible finalizar el trabajo en el equipo» con las etapas que faltan (decide
--     SP_RecalcularEtapasEvaluacionEquipoMovil, la única fuente de verdad de las etapas).
--   - Con las 4 conformes genera el informe: número IE-####-AAAA (correlativo anual de evaluacion_informe_secuencia, año de Lima), resultado global
--     'fuera' si hay lecturas fuera del EMP y 'dentro' si no. Queda en auditoria_evento y en el historial de la evaluación.
--   - Idempotente: si el informe ya estaba generado responde éxito con el mismo número (repetida = 1).
-- Resultados: 1 mensaje; 2 (id_informe_eval, numero, generado_en, resultado_global, repetida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_FinalizarEquipoEvaluacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_FinalizarEquipoEvaluacionMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_id_equipo     BIGINT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero_ev VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_generado TINYINT DEFAULT 0;
    DECLARE v_var      TINYINT DEFAULT 0;
    DECLARE v_fot      TINYINT DEFAULT 0;
    DECLARE v_ens      TINYINT DEFAULT 0;
    DECLARE v_cab      TINYINT DEFAULT 0;
    DECLARE v_criticos INT DEFAULT 0;
    DECLARE v_pend     VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT '';
    DECLARE v_anio     INT;
    DECLARE v_ultimo   INT DEFAULT NULL;
    DECLARE v_numero   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_global   VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_gen_en   DATETIME;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 OR IFNULL(p_id_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, 1, v_msg, v_estado, v_numero_ev, v_nombre, v_clase, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_AsegurarInformeEvaluacionEquipoMovil(p_id_usuario, p_id_evaluacion, p_id_equipo, v_informe, v_generado);

    -- Reintento: el informe ya estaba generado
    IF v_generado = 1 THEN
        SELECT i.numero, i.generado_en, i.resultado_global INTO v_numero, v_gen_en, v_global FROM evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, CONCAT('Informe de Evaluación ', v_numero, ' ya generado.') AS Mensaje;
        SELECT v_informe AS id_informe_eval, v_numero AS numero, v_gen_en AS generado_en, v_global AS resultado_global, 1 AS repetida;
        LEAVE proc;
    END IF;

    CALL SP_RecalcularEtapasEvaluacionEquipoMovil(v_informe);
    SELECT i.etapa_variables, i.etapa_fotos, i.etapa_ensayos, i.etapa_cabecera, i.criticos INTO v_var, v_fot, v_ens, v_cab, v_criticos
    FROM   evaluacion_equipo_informe i WHERE i.id_informe_eval = v_informe;

    IF v_var = 0 THEN SET v_pend = CONCAT(v_pend, IF(v_pend = '', '', ', '), 'Variables ambientales'); END IF;
    IF v_fot = 0 THEN SET v_pend = CONCAT(v_pend, IF(v_pend = '', '', ', '), 'Registro fotográfico'); END IF;
    IF v_ens = 0 THEN SET v_pend = CONCAT(v_pend, IF(v_pend = '', '', ', '), 'Ensayos y Calibración'); END IF;
    IF v_cab = 0 THEN SET v_pend = CONCAT(v_pend, IF(v_pend = '', '', ', '), 'Cabecera del informe'); END IF;
    IF v_pend <> '' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('No es posible finalizar el trabajo en el equipo. Pendiente: ', v_pend, '.') AS Mensaje; LEAVE proc;
    END IF;

    -- Número IE-####-AAAA (año de Lima; la fila del año se bloquea: dos equipos a la vez esperan su turno)
    SET v_anio = YEAR(NOW());
    SELECT s.ultimo INTO v_ultimo FROM evaluacion_informe_secuencia s WHERE s.anio = v_anio ORDER BY s.id_secuencia LIMIT 1 FOR UPDATE;
    IF v_ultimo IS NULL THEN
        INSERT INTO evaluacion_informe_secuencia (anio, ultimo) VALUES (v_anio, 0);
        SET v_ultimo = 0;
    END IF;
    SET v_ultimo = v_ultimo + 1;
    UPDATE evaluacion_informe_secuencia SET ultimo = v_ultimo WHERE anio = v_anio;
    SET v_numero = CONCAT('IE-', LPAD(v_ultimo, 4, '0'), '-', v_anio);
    SET v_global = IF(v_criticos > 0, 'fuera', 'dentro');
    SET v_gen_en = NOW();

    UPDATE evaluacion_equipo_informe
    SET    numero = v_numero, resultado_global = v_global, generado_en = v_gen_en, generado_por = p_id_usuario, id_tecnico = p_id_usuario, modificado_por = p_id_usuario
    WHERE  id_informe_eval = v_informe;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('evaluacion_equipo', v_informe, 'generar_informe_evaluacion', 'borrador', 'generado',
            LEFT(CONCAT('Informe de Evaluación ', v_numero, ' de ', v_nombre, ' (', v_numero_ev, '): ', IF(v_criticos > 0, 'con lecturas fuera del EMP.', 'dentro del EMP.')), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_evaluacion', p_id_evaluacion, 'id_equipo', p_id_equipo, 'numero', v_numero));

    INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario, fecha)
    VALUES (p_id_evaluacion, 'informe', 'Informe de Evaluación generado',
            LEFT(CONCAT(v_numero, ' · ', v_nombre, IF(v_criticos > 0, ' · con lecturas fuera del EMP', '')), 1000), v_estado, v_estado, p_id_usuario, v_gen_en);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Informe de Evaluación ', v_numero, ' generado.') AS Mensaje;
    SELECT v_informe AS id_informe_eval, v_numero AS numero, v_gen_en AS generado_en, v_global AS resultado_global, 0 AS repetida;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerEvaluacionesMovil  (App Mobile M18 — Evaluaciones de Servicio Técnico · solo lectura)
-- Las evaluaciones del técnico que inició sesión: programadas o en ejecución, donde es el responsable o el apoyo (la intranet ya las programa con
-- fecha y técnico: NO pasan por Programación ni crean OS). Mientras estén en borrador, finalizadas o anuladas no se listan; si la intranet
-- reprograma a otro técnico, la evaluación deja de salir en esta lista sola.
--   1. mensaje · 2. evaluaciones · 3. equipos de esas evaluaciones (nombre del equipo = igual que los objetivos de la OS)
--      con sus etapas conformes (0 a 4) y el Informe de Evaluación generado (informe_generado, numero_informe) — M18 Informe de Evaluación por equipo.
-- iniciada_en = la hora en que el técnico la inició (la de la acción, aunque se haya registrado sin señal); NULL si aún no se inicia.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerEvaluacionesMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerEvaluacionesMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    IF IFNULL(p_id_usuario, 0) <= 0 OR NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT e.id_evaluacion,
           e.numero_evaluacion,
           rq.numero                                                   AS numero_rq,
           COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social)    AS cliente,
           sc.nombre                                                   AS sede,
           NULLIF(TRIM(sc.direccion_exacta), '')                       AS direccion,
           e.recojo_equipos,
           e.fecha_evaluacion,
           e.estado,
           IF(e.id_tecnico_responsable = p_id_usuario, 'responsable', 'apoyo') AS rol,
           NULLIF(TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))), '') AS responsable,
           NULLIF(TRIM(CONCAT(IFNULL(ua.nombre, ''), ' ', IFNULL(ua.apellido, ''))), '') AS apoyo,
           NULLIF(TRIM(e.observaciones_internas), '')                  AS observaciones,
           IF(e.estado = 'en_ejecucion',
              (SELECT MAX(h.fecha) FROM evaluacion_historial h WHERE h.id_evaluacion = e.id_evaluacion AND h.tipo = 'inicio'), NULL) AS iniciada_en
    FROM   evaluacion e
    LEFT JOIN requerimiento rq ON rq.id_requerimiento = e.id_rq
    LEFT JOIN cliente       c  ON c.id_cliente        = e.id_cliente
    LEFT JOIN sede_cliente  sc ON sc.id_sede          = e.id_sede
    LEFT JOIN usuario       ut ON ut.id_usuario       = e.id_tecnico_responsable
    LEFT JOIN usuario       ua ON ua.id_usuario       = e.id_tecnico_apoyo
    WHERE  e.eliminado_en IS NULL
      AND  e.estado IN ('programada', 'en_ejecucion')
      AND  (e.id_tecnico_responsable = p_id_usuario OR e.id_tecnico_apoyo = p_id_usuario)
    ORDER BY (e.estado = 'en_ejecucion') DESC, e.fecha_evaluacion, e.id_evaluacion;

    SELECT ee.id_evaluacion,
           ee.id_equipo,
           ec.codigo_tw,
           NULLIF(ec.codigo_cliente, '')                               AS codigo_cliente,
           LEFT(COALESCE(NULLIF(TRIM(su.descripcion), ''), tc.String1, ec.clasificacion, 'Equipo'), 150) AS nombre,
           NULLIF(TRIM(ec.marca), '')                                  AS marca,
           NULLIF(TRIM(ec.modelo), '')                                 AS modelo,
           NULLIF(TRIM(ec.num_serie), '')                              AS num_serie,
           IFNULL(inf.etapas_conformes, 0)                             AS etapas_conformes,
           IF(inf.numero IS NULL, 0, 1)                                AS informe_generado,
           inf.numero                                                  AS numero_informe
    FROM   evaluacion e
    JOIN   evaluacion_equipo ee ON ee.id_evaluacion = e.id_evaluacion AND ee.eliminado_en IS NULL
    JOIN   equipo_cliente    ec ON ec.id_equipo     = ee.id_equipo
    LEFT JOIN suministros    su ON su.id_suministro = ec.id_suministro
    LEFT JOIN tabla_maestra  tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
    LEFT JOIN evaluacion_equipo_informe inf ON inf.id_evaluacion = ee.id_evaluacion AND inf.id_equipo = ee.id_equipo AND inf.eliminado_en IS NULL
    WHERE  e.eliminado_en IS NULL
      AND  e.estado IN ('programada', 'en_ejecucion')
      AND  (e.id_tecnico_responsable = p_id_usuario OR e.id_tecnico_apoyo = p_id_usuario)
    ORDER BY ee.id_evaluacion, ee.id_evaluacion_equipo;
END$$

DELIMITER ;

-- ============================================================
-- SP_CambiarEstadoEvaluacionMovil  (App Mobile M18 — Evaluaciones de Servicio Técnico · escritura)
-- El técnico (responsable o apoyo) inicia o finaliza una evaluación que la intranet dejó programada.
--   iniciar   : programada -> en_ejecucion        (historial tipo 'inicio')
--   finalizar : en_ejecucion -> finalizada        (historial tipo 'finalizacion', con la observación opcional)
--               libera los equipos: equipo_cliente.estado_operativo pasa a NULL solo si siguen en 'evaluacion' y no están en otra evaluación activa
--               (programada o en ejecución), igual que al anular desde la intranet.
--   - Repetir una acción ya aplicada (reintento de la app tras perder la señal) responde éxito sin duplicar nada ("repetida").
--   - El técnico sale del token y debe ser el responsable o el apoyo de la evaluación VIGENTE: si la intranet la reprogramó a otro técnico o la anuló
--     mientras el teléfono estaba sin señal, la acción se rechaza con un mensaje claro y la app la descarta avisando.
--   - Sin señal: la app guarda la acción con la hora en que se tocó (p_capturado_utc, UTC del teléfono; solo se respeta si no es futura
--     —tolerancia 5 min— ni tiene más de 24 h); esa hora queda en evaluacion_historial.fecha (hora de Lima).
--   - Finalizar exige que TODOS los equipos de la evaluación tengan generado su Informe de Evaluación (SP_FinalizarEquipoEvaluacionMovil); si falta alguno, regla 1 con su lista.
--   - No crea OS ni programación. No toca la ficha de la intranet (observaciones_internas): la observación del técnico queda en el historial.
-- Resultados: 1 mensaje; 2 (id_evaluacion, estado, repetida, diferida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CambiarEstadoEvaluacionMovil;

DELIMITER $$

CREATE PROCEDURE SP_CambiarEstadoEvaluacionMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_evaluacion BIGINT,
    IN p_accion        VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_observacion   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_capturado_utc DATETIME
)
proc: BEGIN
    DECLARE v_accion      VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_observacion VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_numero      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_resp        BIGINT DEFAULT NULL;
    DECLARE v_apoyo       BIGINT DEFAULT NULL;
    DECLARE v_usuario     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora_utc   DATETIME;
    DECLARE v_capt_utc    DATETIME;
    DECLARE v_diferida    TINYINT DEFAULT 0;
    DECLARE v_fecha_lima  DATETIME;
    DECLARE v_nuevo       VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_detalle     VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_pendientes  INT DEFAULT 0;
    DECLARE v_lista       VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_evaluacion, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Evaluación no encontrada.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_accion = LOWER(TRIM(IFNULL(p_accion, '')));
    IF v_accion NOT IN ('iniciar', 'finalizar') THEN
        SELECT 1 AS IdTipoMensaje, 'La acción no es válida.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(p_observacion, '')) > 500 THEN
        SELECT 1 AS IdTipoMensaje, 'La observación puede tener hasta 500 caracteres.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_observacion = IF(v_accion = 'finalizar', NULLIF(TRIM(IFNULL(p_observacion, '')), ''), NULL);

    -- Hora de la acción: la del servidor, salvo una guardada sin conexión (la hora del teléfono, sin futuro ni más de 24 h)
    SET v_ahora_utc = UTC_TIMESTAMP();
    SET v_capt_utc  = v_ahora_utc;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora_utc - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora_utc + INTERVAL 5 MINUTE THEN
        SET v_capt_utc = LEAST(p_capturado_utc, v_ahora_utc);
    END IF;
    SET v_diferida   = IF(v_capt_utc < v_ahora_utc - INTERVAL 2 MINUTE, 1, 0);
    SET v_fecha_lima = v_capt_utc - INTERVAL 5 HOUR;

    START TRANSACTION;

    -- La fila se bloquea: dos acciones a la vez (o una de la intranet) esperan su turno
    SELECT e.estado, e.numero_evaluacion, e.id_tecnico_responsable, e.id_tecnico_apoyo INTO v_estado, v_numero, v_resp, v_apoyo
    FROM   evaluacion e
    WHERE  e.id_evaluacion = p_id_evaluacion AND e.eliminado_en IS NULL
    FOR UPDATE;

    IF v_estado IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'La evaluación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF p_id_usuario <> IFNULL(v_resp, 0) AND p_id_usuario <> IFNULL(v_apoyo, 0) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La evaluación ', v_numero, ' ya no está asignada a tu usuario.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Reintento de una acción ya aplicada
    IF (v_accion = 'iniciar' AND v_estado = 'en_ejecucion') OR (v_accion = 'finalizar' AND v_estado = 'finalizada') THEN
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, CONCAT('Evaluación ', v_numero, IF(v_accion = 'iniciar', ' iniciada.', ' finalizada.')) AS Mensaje;
        SELECT p_id_evaluacion AS id_evaluacion, v_estado AS estado, 1 AS repetida, v_diferida AS diferida;
        LEAVE proc;
    END IF;

    IF v_estado = 'anulada' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La evaluación ', v_numero, ' fue anulada.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_estado = 'borrador' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La evaluación ', v_numero, ' aún no está programada.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_accion = 'iniciar' AND v_estado <> 'programada' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('La evaluación ', v_numero, ' ya está finalizada.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_accion = 'finalizar' AND v_estado <> 'en_ejecucion' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Primero inicia la evaluación ', v_numero, '.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Finalizar exige el Informe de Evaluación generado de CADA equipo (el técnico los cierra uno a uno desde «Trabajo en el equipo»)
    IF v_accion = 'finalizar' THEN
        SELECT COUNT(*), LEFT(GROUP_CONCAT(COALESCE(NULLIF(ec.codigo_tw, ''), ec.codigo_cliente, CONCAT('equipo ', ee.id_equipo)) ORDER BY ee.id_evaluacion_equipo SEPARATOR ', '), 300)
        INTO   v_pendientes, v_lista
        FROM   evaluacion_equipo ee
        JOIN   equipo_cliente ec ON ec.id_equipo = ee.id_equipo
        WHERE  ee.id_evaluacion = p_id_evaluacion AND ee.eliminado_en IS NULL
          AND  NOT EXISTS (SELECT 1 FROM evaluacion_equipo_informe i
                           WHERE i.id_evaluacion = ee.id_evaluacion AND i.id_equipo = ee.id_equipo AND i.eliminado_en IS NULL AND i.numero IS NOT NULL);
        IF v_pendientes > 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje,
                   CONCAT('No es posible finalizar la evaluación ', v_numero, ': falta generar el Informe de Evaluación de ',
                          IF(v_pendientes = 1, 'este equipo: ', CONCAT('estos ', v_pendientes, ' equipos: ')), v_lista, '.') AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    SELECT LEFT(TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))), 200) INTO v_usuario FROM usuario WHERE id_usuario = p_id_usuario;
    SET v_nuevo = IF(v_accion = 'iniciar', 'en_ejecucion', 'finalizada');

    UPDATE evaluacion SET estado = v_nuevo, modificado_por = p_id_usuario WHERE id_evaluacion = p_id_evaluacion;

    IF v_accion = 'finalizar' THEN
        UPDATE equipo_cliente ec
        JOIN   evaluacion_equipo ee ON ee.id_equipo = ec.id_equipo AND ee.id_evaluacion = p_id_evaluacion AND ee.eliminado_en IS NULL
        SET    ec.estado_operativo = NULL, ec.UsuMod = LEFT(CONCAT('auto: evaluacion ', v_numero, ' finalizada'), 100), ec.FchMod = NOW()
        WHERE  ec.estado_operativo = 'evaluacion'
          AND  NOT EXISTS (SELECT 1 FROM evaluacion_equipo e2
                           JOIN   evaluacion ev2 ON ev2.id_evaluacion = e2.id_evaluacion
                           WHERE  e2.id_equipo = ec.id_equipo AND e2.eliminado_en IS NULL AND ev2.eliminado_en IS NULL
                             AND  ev2.id_evaluacion <> p_id_evaluacion AND ev2.estado IN ('programada', 'en_ejecucion'));
    END IF;

    SET v_detalle = CONCAT(IF(v_accion = 'iniciar', 'Iniciada', 'Finalizada'), ' por ', IFNULL(v_usuario, 'el técnico'), ' desde la app móvil',
                           IF(v_diferida = 1, ' (registrada sin señal y enviada después)', ''), '.',
                           IF(v_observacion IS NULL, '', CONCAT(' Observación: ', v_observacion)));
    INSERT INTO evaluacion_historial (id_evaluacion, tipo, titulo, descripcion, estado_anterior, estado_nuevo, id_usuario, fecha)
    VALUES (p_id_evaluacion, IF(v_accion = 'iniciar', 'inicio', 'finalizacion'),
            IF(v_accion = 'iniciar', 'Evaluación iniciada', 'Evaluación finalizada'),
            LEFT(v_detalle, 1000), v_estado, v_nuevo, p_id_usuario, v_fecha_lima);

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Evaluación ', v_numero, IF(v_accion = 'iniciar', ' iniciada.', ' finalizada.')) AS Mensaje;
    SELECT p_id_evaluacion AS id_evaluacion, v_nuevo AS estado, 0 AS repetida, v_diferida AS diferida;
END$$

DELIMITER ;

SELECT 'Informe de Evaluación por equipo' AS verificacion,
       IF((SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()
           AND TABLE_NAME IN ('evaluacion_equipo_informe', 'evaluacion_equipo_ensayo', 'evaluacion_equipo_foto', 'evaluacion_informe_secuencia')) = 4
          AND (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evaluacion_equipo_informe'
               AND COLUMN_NAME IN ('cap_max_ajustada', 'd_ajustada', 'e_ajustada', 'cap_max_original', 'd_original', 'e_original', 'ajuste_motivo', 'ajuste_specs_por', 'ajuste_specs_en', 'ensayos_por_recalcular')) = 10
          AND (SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_TYPE = 'PROCEDURE'
               AND ROUTINE_NAME IN ('SP_ContextoEvaluacionEquipoMovil', 'SP_AsegurarInformeEvaluacionEquipoMovil', 'SP_RecalcularEtapasEvaluacionEquipoMovil',
                   'SP_GuardarVariablesEvaluacionEquipoMovil', 'SP_GuardarEnsayosEvaluacionEquipoMovil', 'SP_GuardarCabeceraEvaluacionEquipoMovil',
                   'SP_ObtenerFotosEvaluacionEquipoMovil', 'SP_RegistrarFotoEvaluacionEquipoMovil', 'SP_QuitarFotoEvaluacionEquipoMovil',
                   'SP_ObtenerArchivoFotoEvaluacionEquipoMovil', 'SP_ObtenerTrabajoEvaluacionEquipoMovil', 'SP_FinalizarEquipoEvaluacionMovil',
                   'SP_ObtenerEvaluacionesMovil', 'SP_CambiarEstadoEvaluacionMovil', 'SP_GuardarEspecificacionesEvaluacionEquipoMovil')) = 15
          AND (SELECT COUNT(*) FROM evaluacion_informe_secuencia) >= 10, 'OK', 'REVISAR') AS estado;
