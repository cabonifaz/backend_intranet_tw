-- Lectura con IA del informe a mano (Variables ambientales y Ensayos). Ejecutar con Alt+X (No al aviso) y redesplegar la API.
-- Reúne la migración 130 (crea la tabla lectura_informe_fisico_movil si no existe) y sus 3 procedimientos. Es idempotente: se puede ejecutar aunque ya esté aplicado.
-- No cambia ni borra datos existentes.
-- Generado de database/migrations/130_lectura_informe_fisico.sql y database/procedures/.

-- ============================================================
-- Migración 130 — App móvil: lectura con IA de la foto del informe a mano (formato de campo)
--   lectura_informe_fisico_movil guarda lo que la IA leyó de las hojas del informe a mano de un equipo: Variables ambientales (temperatura y humedad inicial/final,
--   procedencia) y Ensayos y calibración (patrón, forma del plato, pesaje y excentricidad), en JSON ya saneado por la API. NO llena nada por sí sola: la app propone esos
--   valores en Variables y Ensayos y el técnico los revisa y guarda con los endpoints de siempre (que vuelven a validar y calculan error, EMP y conformidad).
--   id_evidencia = la hoja 1 vigente que se leyó: si el técnico vuelve a tomar la foto, la lectura deja de estar vigente.
--   No cambia datos existentes. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS lectura_informe_fisico_movil (
    id_lectura   BIGINT       NOT NULL AUTO_INCREMENT,
    id_os        BIGINT       NOT NULL,
    id_equipo    BIGINT       NOT NULL,
    id_os_equipo BIGINT       NOT NULL,
    id_evidencia BIGINT       NOT NULL,
    hojas        INT          NOT NULL DEFAULT 1,
    datos        JSON         NOT NULL,
    motor        VARCHAR(80)  NULL,
    creado_en    DATETIME     NOT NULL,  -- UTC
    creado_por   BIGINT       NOT NULL,
    eliminado_en DATETIME     NULL,
    PRIMARY KEY (id_lectura),
    KEY ix_lifm_equipo (id_os, id_os_equipo, id_lectura),
    KEY ix_lifm_usuario (creado_por, creado_en)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- Verificación (solo lectura): debe ser 1
SELECT 'Tabla lectura_informe_fisico_movil creada (debe ser 1)' AS verificacion,
       (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'lectura_informe_fisico_movil') AS valor;

-- ============================================================
-- SP_ObtenerHojasInformeFisicoMovil  (App Mobile · lectura con IA del informe a mano — apoyo de la API · SOLO LECTURA)
-- Antes de llamar a la IA, la API pide aquí las hojas del informe a mano del equipo:
--   - La OS debe ser del técnico (principal u os_personal) y el equipo un objetivo de esa OS; el servicio debe llevar informe físico.
--   - Hojas = la última captura vigente de cada página de la evidencia «informe» que la IA aprobó o el técnico forzó (las rechazadas no se leen), hasta 4.
--   - Límite de uso: 5 lecturas por técnico y equipo cada 10 minutos (cada lectura llama a la IA).
-- Resultados: 1 mensaje · 2 (id_evidencia = hoja 1, hojas) · 3 hojas (pagina, ruta), por página.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerHojasInformeFisicoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerHojasInformeFisicoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_estado  VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_fisico  TINYINT DEFAULT NULL;
    DECLARE v_id_eq   BIGINT DEFAULT NULL;
    DECLARE v_recient INT DEFAULT 0;
    DECLARE v_hoja1   BIGINT DEFAULT NULL;
    DECLARE v_hojas   INT DEFAULT 0;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT os.estado, os.informe_fisico INTO v_estado, v_fisico
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT oe.id_equipo INTO v_id_eq FROM os_equipo oe WHERE oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL;
    IF v_id_eq IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El equipo no forma parte de los objetivos de este servicio.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_fisico = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Este servicio no lleva informe físico.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_recient
    FROM   lectura_informe_fisico_movil l
    WHERE  l.creado_por = p_id_usuario AND l.id_os_equipo = p_id_os_equipo AND l.creado_en >= UTC_TIMESTAMP() - INTERVAL 10 MINUTE;
    IF v_recient >= 5 THEN
        SELECT 1 AS IdTipoMensaje, 'Ya leíste este informe varias veces. Espera unos minutos para volver a leerlo.' AS Mensaje; LEAVE proc;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_hojas_inf;
    CREATE TEMPORARY TABLE tmp_hojas_inf AS
    SELECT f.pagina, f.id_evidencia, f.url_archivo AS ruta
    FROM   evidencia_fotografica f
    WHERE  f.id_evidencia IN (SELECT MAX(f2.id_evidencia) FROM evidencia_fotografica f2
                              WHERE f2.id_os = p_id_os AND f2.id_equipo = v_id_eq AND f2.codigo = 'informe'
                                AND f2.vigente = 1 AND f2.eliminado_en IS NULL AND f2.es_video = 0
                              GROUP BY f2.pagina)
      AND  (f.override_aprobado = 1 OR f.validacion_ia <> 'rechazada')
      AND  f.url_archivo NOT LIKE 'qr://%'
    ORDER BY f.pagina
    LIMIT 4;

    -- (una tabla temporal no se puede abrir dos veces en la misma consulta en MySQL: dos lecturas separadas)
    SELECT t.id_evidencia INTO v_hoja1 FROM tmp_hojas_inf t ORDER BY t.pagina LIMIT 1;
    SELECT COUNT(*) INTO v_hojas FROM tmp_hojas_inf;
    IF v_hojas = 0 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_hojas_inf;
        SELECT 1 AS IdTipoMensaje, 'Primero toma la foto del informe a mano en el Registro fotográfico (aprobada o aceptada).' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_hoja1 AS id_evidencia, v_hojas AS hojas;
    SELECT t.pagina, t.ruta FROM tmp_hojas_inf t ORDER BY t.pagina;
    DROP TEMPORARY TABLE IF EXISTS tmp_hojas_inf;
END$$

DELIMITER ;

-- ============================================================
-- SP_GuardarLecturaInformeFisicoMovil  (App Mobile · lectura con IA del informe a mano)
-- Guarda lo que la IA leyó de las hojas del informe a mano (JSON ya saneado por la API). No toca Variables ni Ensayos: esos valores solo se PROPONEN en la app.
--   Vuelve a validar que la OS sea del técnico, el equipo un objetivo de la OS y que la hoja leída sea la evidencia «informe» de ese equipo. Auditoría en auditoria_evento.
-- Resultados: 1 mensaje · 2 (id_lectura, leido_en = hora de Lima).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarLecturaInformeFisicoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarLecturaInformeFisicoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_id_evidencia BIGINT,
    IN p_hojas        INT,
    IN p_datos        LONGTEXT,
    IN p_motor        VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_id_eq   BIGINT DEFAULT NULL;
    DECLARE v_ok      INT DEFAULT 0;
    DECLARE v_lectura BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 OR IFNULL(p_id_evidencia, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_datos IS NULL OR JSON_VALID(p_datos) = 0 OR CHAR_LENGTH(p_datos) > 60000 THEN
        SELECT 1 AS IdTipoMensaje, 'La lectura del informe no es válida.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT oe.id_equipo INTO v_id_eq
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_id_eq IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_ok FROM evidencia_fotografica f
    WHERE  f.id_evidencia = p_id_evidencia AND f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'informe' AND f.eliminado_en IS NULL;
    IF v_ok = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La foto leída no es el informe a mano de este equipo.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;
    INSERT INTO lectura_informe_fisico_movil (id_os, id_equipo, id_os_equipo, id_evidencia, hojas, datos, motor, creado_en, creado_por)
    VALUES (p_id_os, v_id_eq, p_id_os_equipo, p_id_evidencia, GREATEST(1, LEAST(IFNULL(p_hojas, 1), 4)), p_datos, LEFT(p_motor, 80), UTC_TIMESTAMP(), p_id_usuario);
    SET v_lectura = LAST_INSERT_ID();

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('lectura_informe_fisico_movil', v_lectura, 'leer_informe_fisico', NULL, 'leido',
            'Lectura con IA del informe a mano (variables ambientales y ensayos) para proponer los valores en la app.',
            p_id_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'id_os_equipo', p_id_os_equipo, 'id_evidencia', p_id_evidencia, 'motor', p_motor));
    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Informe leído.' AS Mensaje;
    SELECT v_lectura AS id_lectura, CONVERT_TZ(UTC_TIMESTAMP(), '+00:00', '-05:00') AS leido_en;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerLecturaInformeFisicoMovil  (App Mobile · lectura con IA del informe a mano · SOLO LECTURA)
-- La última lectura del informe a mano del equipo, para proponer sus valores en Variables ambientales y Ensayos. Solo para el técnico de la OS.
--   vigente = 1 si la hoja leída sigue siendo la foto vigente del informe (si se volvió a tomar, hay que leerla de nuevo).
-- Resultados: 1 mensaje · 2 (0 o 1 fila: id_lectura, leido_en, hojas, vigente, datos).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerLecturaInformeFisicoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerLecturaInformeFisicoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_id_eq  BIGINT DEFAULT NULL;
    DECLARE v_actual BIGINT DEFAULT NULL;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no válido.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT oe.id_equipo INTO v_id_eq
    FROM   os_equipo oe
    JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_id_eq IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT MAX(f.id_evidencia) INTO v_actual FROM evidencia_fotografica f
    WHERE  f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'informe' AND f.pagina = 1 AND f.vigente = 1 AND f.eliminado_en IS NULL;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT l.id_lectura, CONVERT_TZ(l.creado_en, '+00:00', '-05:00') AS leido_en, l.hojas,
           IF(v_actual IS NOT NULL AND l.id_evidencia = v_actual, 1, 0) AS vigente, CAST(l.datos AS CHAR) AS datos
    FROM   lectura_informe_fisico_movil l
    WHERE  l.id_os = p_id_os AND l.id_os_equipo = p_id_os_equipo AND l.eliminado_en IS NULL
    ORDER BY l.id_lectura DESC LIMIT 1;
END$$

DELIMITER ;


-- Verificación (solo lectura): debe devolver tabla = 1 y procedimientos = 3
SELECT (SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'lectura_informe_fisico_movil') AS tabla,
       (SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE()
           AND ROUTINE_NAME IN ('SP_ObtenerHojasInformeFisicoMovil', 'SP_GuardarLecturaInformeFisicoMovil', 'SP_ObtenerLecturaInformeFisicoMovil')) AS procedimientos;
