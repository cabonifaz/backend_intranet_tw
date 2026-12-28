-- #4520 App móvil: visitas por cantidad mínima de equipos (requiere la migración 169 y FN_EquipoPendienteProgramar de Bryan ya aplicadas). Ejecutar en UNA ventana de DBeaver (Alt+X).
SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- Objetivos VISIBLES de cada OS (os_equipo): una fila (id_os_equipo) por cada equipo que ve el técnico en la lista de objetivos de la app.
-- Misma regla que SP_ArmarObjetivosMovil (si se cambia una, cambiar la otra): se ve si lo registró el técnico en campo (ingresado_en_campo = 1), si la programación
-- vigente de la OS no elige equipos (se trabajan todos) o si está entre los equipos de esa programación.
-- Programación parcial (FN_OsPorVisitas = 1): la OS se atiende en varias visitas; a nivel de OS se ven los equipos de TODAS sus programaciones activas
-- (cada visita filtra los suyos en SP_ArmarObjetivosMovil / SP_ArmarFirmasOsMovil). Sin visitas, la programación vigente = la última no cancelada, como antes.
-- #4520: si la OS tiene una visita abierta por cantidad mínima (programacion.equipos_minimos), también se ven los equipos que siguen pendientes por programar
-- (FN_EquipoPendienteProgramar = 1): el técnico los puede tomar en esa visita.
-- La usan los detalles de la intranet (Avance por equipos, detalle del servicio y contadores del seguimiento) para mostrar los mismos equipos que la app.
CREATE OR REPLACE VIEW vw_objetivo_visible AS
SELECT oe.id AS id_os_equipo
FROM   os_equipo oe
WHERE  oe.ingresado_en_campo = 1
   OR  (FN_OsPorVisitas(oe.id_os) = 0
        AND (NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                         WHERE  pe.eliminado_en IS NULL
                           AND  pe.id_programacion = (SELECT MAX(pr.id_programacion) FROM programacion pr
                                                      WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL))
             OR EXISTS  (SELECT 1 FROM programacion_equipo pe
                         WHERE  pe.eliminado_en IS NULL AND pe.id_equipo = oe.id_equipo
                           AND  pe.id_programacion = (SELECT MAX(pr.id_programacion) FROM programacion pr
                                                      WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL))))
   OR  (FN_OsPorVisitas(oe.id_os) = 1
        AND (NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                         JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
                         WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL AND pe.eliminado_en IS NULL)
             OR EXISTS  (SELECT 1 FROM programacion_equipo pe
                         JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
                         WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                           AND  pe.eliminado_en IS NULL AND pe.id_equipo = oe.id_equipo)))
   OR  (FN_OsPorVisitas(oe.id_os) = 1
        AND EXISTS (SELECT 1 FROM programacion pm
                    WHERE  pm.id_os = oe.id_os AND pm.equipos_minimos IS NOT NULL AND pm.estado <> 'cancelada' AND pm.eliminado_en IS NULL
                      AND  pm.cerrada_en IS NULL AND pm.estado_campo <> 'finalizada')
        AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1);

-- ============================================================
-- SP_ArmarObjetivosMovil  (App Mobile HU-07 — apoyo, no es un endpoint)
-- Arma, UNA sola vez, los objetivos de la OS (un objetivo = un equipo a intervenir, `os_equipo`) en la tabla temporal `tmp_obj_mov`,
-- con su estado, tiempos y lo que el técnico puede hacer. Lo usan la lista, la búsqueda por QR y las acciones (iniciar/pausar/reanudar):
-- la regla de qué botón se habilita vive solo aquí. Los SP que la llaman deben terminar con DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov.
--   Objetivos = equipos de la OS que se confirmaron en la programación vigente (sin selección, todos) + los registrados en campo (NEW).
--   estado: por_iniciar | en_ejecucion | pausado | completado | observado
--   Observados (contador) = observado + pausados que esperan aprobación de un supervisor (esos NO se pueden reanudar).
--   Tipo de intervención = el del equipo en la OS; si no lo tiene, el concepto del servicio (os_concepto: el aplicado a ese equipo o, si no hay,
--   el general de la OS, p. ej. "Servicio Mantenimiento y Calibración"); si tampoco, el tipo de servicio de la OS (TIPO_SERVICIO). Sin sigla.
--   Tiempo estimado = Num2 del tipo de intervención (TIPO_INTERVENCION_EQUIPO) o el parámetro OBJETIVO_MINUTOS_POR_DEFECTO (60).
--   Nombre = descripción del suministro del equipo ("Balanza industrial unicelda de piso"); sin suministro, su clasificación (Equipo / Instrumento / Pesa).
--   Bloqueado (no se puede seleccionar) = equipo inactivo o "En Evaluación" (en el laboratorio, no está en la planta).
--   falta_equipo = el objetivo no tiene N/S ni equipo identificado ("FALTA EQUIPO/INSTRUMENTO").
--   puede_iniciar / puede_pausar / puede_reanudar: solo con la llegada registrada y el servicio en curso (SP_EvaluarCampoMovil).
-- Programación parcial (FN_OsPorVisitas = 1): si el SP de entrada fijó la visita en la variable de sesión @tw_prog_movil, los objetivos son los
--   equipos de ESA programación (+ los registrados en campo que no están en otra visita); sin ella, los de todas las programaciones activas de
--   la OS (misma regla que vw_objetivo_visible). Sin visitas: la programación vigente = la última no cancelada, como antes.
-- #4520 (migración 169): si la visita es por CANTIDAD MÍNIMA (programacion.equipos_minimos), no tiene equipos elegidos: los objetivos son los equipos de la OS
--   que siguen pendientes por programar (FN_EquipoPendienteProgramar = 1) más los que ESA visita ya tomó (programacion_equipo, llenada por
--   SP_CambiarEstadoEquipoMovil al iniciar). Un equipo tomado por otra visita abierta o ya ejecutado en otra visita no se ofrece.
-- Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ArmarObjetivosMovil;

DELIMITER $$

CREATE PROCEDURE SP_ArmarObjetivosMovil(
    IN  p_id_os       BIGINT,
    OUT p_estado      VARCHAR(20),
    OUT p_salida_utc  DATETIME,
    OUT p_llegada_utc DATETIME,
    OUT p_habilitado  TINYINT,
    OUT p_motivo      VARCHAR(200)
)
BEGIN
    DECLARE v_id_prog   BIGINT DEFAULT NULL;
    DECLARE v_n_eq_prog INT    DEFAULT 0;
    DECLARE v_min_def   DECIMAL(18,6);
    DECLARE v_ahora_utc DATETIME;
    DECLARE v_visitas   TINYINT DEFAULT 0;
    DECLARE v_minimo    TINYINT DEFAULT 0;

    CALL SP_EvaluarCampoMovil(p_id_os, p_estado, p_salida_utc, p_llegada_utc, p_habilitado, p_motivo);
    CALL SP_LeerParametroProgramacion('OBJETIVO_MINUTOS_POR_DEFECTO', 60, v_min_def);
    SET v_ahora_utc = UTC_TIMESTAMP();
    SET v_visitas = FN_OsPorVisitas(p_id_os);

    IF v_visitas = 1 AND IFNULL(@tw_prog_movil, 0) > 0 THEN
        -- La visita que fijó el SP de entrada
        SET v_id_prog = (SELECT pr.id_programacion FROM programacion pr
                         WHERE pr.id_programacion = @tw_prog_movil AND pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL LIMIT 1);
    ELSEIF v_visitas = 0 THEN
        SELECT pr.id_programacion INTO v_id_prog
        FROM   programacion pr
        WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
        ORDER BY pr.id_programacion DESC LIMIT 1;
    END IF;

    IF v_visitas = 1 AND v_id_prog IS NOT NULL THEN
        SET v_minimo = IF(EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = v_id_prog AND pm.equipos_minimos IS NOT NULL), 1, 0);
    END IF;

    IF v_id_prog IS NOT NULL THEN
        SELECT COUNT(*) INTO v_n_eq_prog
        FROM   programacion_equipo pe
        WHERE  pe.id_programacion = v_id_prog AND pe.eliminado_en IS NULL;
    ELSEIF v_visitas = 1 THEN
        -- Por visitas sin visita fijada: todas las programaciones activas de la OS
        SELECT COUNT(*) INTO v_n_eq_prog
        FROM   programacion_equipo pe
        JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
        WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL AND pe.eliminado_en IS NULL;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
    CREATE TEMPORARY TABLE tmp_obj_mov (
        id_os_equipo BIGINT NOT NULL, id_equipo BIGINT NOT NULL, orden_clave BIGINT, numero INT DEFAULT 0,
        tipo_intervencion VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, tipo_corto VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        codigo_tw VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, codigo_cliente VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        marca VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, modelo VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        num_serie VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, ubicacion VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        estado_equipo VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, bloqueado TINYINT DEFAULT 0, en_campo TINYINT DEFAULT 0, falta_equipo TINYINT DEFAULT 0,
        estado VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, observado_cuenta TINYINT DEFAULT 0,
        tiempo_estimado_min INT, tiempo_real_min INT, iniciado_utc DATETIME,
        motivo_pausa VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, requiere_aprobacion TINYINT DEFAULT 0,
        ultima_intervencion DATE, ultima_parte VARCHAR(320) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, alertas_pendientes INT DEFAULT 0,
        puede_iniciar TINYINT DEFAULT 0, puede_pausar TINYINT DEFAULT 0, puede_reanudar TINYINT DEFAULT 0,
        PRIMARY KEY (id_os_equipo)
    );

    INSERT INTO tmp_obj_mov (id_os_equipo, id_equipo, orden_clave, tipo_intervencion, tipo_corto, nombre, codigo_tw, codigo_cliente, marca, modelo, num_serie, ubicacion,
                             estado_equipo, bloqueado, en_campo, falta_equipo, estado, observado_cuenta, tiempo_estimado_min, tiempo_real_min, iniciado_utc,
                             motivo_pausa, requiere_aprobacion, ultima_intervencion, ultima_parte, alertas_pendientes)
    SELECT oe.id, oe.id_equipo, IFNULL(oe.orden, oe.id),
           LEFT(COALESCE(ti.String1,
                         (SELECT oc.descripcion FROM os_concepto oc
                          LEFT JOIN os_concepto_equipo oce ON oce.id_os_concepto = oc.id AND oce.eliminado_en IS NULL
                          WHERE oc.id_os = oe.id_os AND oc.eliminado_en IS NULL
                            AND (oce.id_os_equipo = oe.id
                                 OR NOT EXISTS (SELECT 1 FROM os_concepto_equipo z WHERE z.id_os_concepto = oc.id AND z.eliminado_en IS NULL))
                          ORDER BY (oce.id_os_equipo = oe.id) DESC, IFNULL(oc.orden, oc.id), oc.id LIMIT 1),
                         tsv.String1), 100), NULLIF(ti.String3, ''),
           LEFT(COALESCE(NULLIF(TRIM(su.descripcion), ''), tc.String1, ec.clasificacion, 'Equipo'), 150),
           ec.codigo_tw, NULLIF(ec.codigo_cliente, ''), ec.marca, ec.modelo, NULLIF(TRIM(ec.num_serie), ''), NULLIF(ec.ubicacion_especifica, ''),
           teo.String1,
           IF(ec.es_activo = 0 OR ec.estado = 'inactivo' OR ec.estado_operativo = 'evaluacion', 1, 0),
           oe.ingresado_en_campo,
           IF(NULLIF(TRIM(ec.num_serie), '') IS NULL, 1, 0),
           CASE WHEN oe.estado_ejecucion = 'ejecutado' THEN 'completado'
                WHEN oe.pausado = 1 THEN 'pausado'
                WHEN oe.estado_ejecucion = 'observado' THEN 'observado'
                WHEN oe.estado_ejecucion = 'en_proceso' THEN 'en_ejecucion'
                ELSE 'por_iniciar' END,
           IF(oe.estado_ejecucion = 'observado' OR (oe.pausado = 1 AND oe.pausa_requiere_aprobacion = 1), 1, 0),
           COALESCE(ti.Num2, v_min_def),
           FLOOR((oe.acumulado_seg + IF(oe.reanudado_utc IS NULL, 0, GREATEST(0, TIMESTAMPDIFF(SECOND, oe.reanudado_utc, v_ahora_utc)))) / 60),
           oe.iniciado_utc,
           IF(oe.pausado = 1, oe.motivo_pausa, NULL), IF(oe.pausado = 1, oe.pausa_requiere_aprobacion, 0),
           (SELECT DATE(MAX(x.fecha_ejecucion)) FROM os_equipo x
            WHERE x.id_equipo = oe.id_equipo AND x.id_os <> oe.id_os AND x.estado_ejecucion = 'ejecutado' AND x.eliminado_en IS NULL),
           (SELECT LEFT(CONCAT(h.campo_modificado, ': ', h.valor_nuevo), 320) FROM equipo_historial h
            WHERE h.id_equipo = oe.id_equipo ORDER BY h.registrado_en DESC, h.id_historial DESC LIMIT 1),
           (SELECT COUNT(*) FROM alerta_predictiva ap WHERE ap.id_equipo = oe.id_equipo AND ap.resuelta = 0 AND ap.eliminado_en IS NULL)
    FROM   os_equipo oe
    JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
    LEFT JOIN tabla_maestra ti  ON ti.Descripcion  = 'TIPO_INTERVENCION_EQUIPO' AND ti.IdEmpresa  = 1 AND ti.Num1 = oe.id_tipo_intervencion
    LEFT JOIN orden_servicio osv ON osv.id_os = oe.id_os
    LEFT JOIN tabla_maestra tsv ON tsv.Descripcion = 'TIPO_SERVICIO' AND tsv.IdEmpresa = 1 AND tsv.Num1 = osv.id_tipo_servicio
    LEFT JOIN suministros   su  ON su.id_suministro = ec.id_suministro
    LEFT JOIN tabla_maestra tc  ON tc.IdMaestro    = 71                         AND tc.IdEmpresa  = 1 AND tc.String2 = ec.clasificacion
    LEFT JOIN tabla_maestra teo ON teo.Descripcion = 'ESTADO_OPERATIVO_EQUIPO'   AND teo.IdEmpresa = 1 AND teo.String2 = ec.estado_operativo
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  ((v_n_eq_prog = 0 AND v_minimo = 0)
            -- Visita por cantidad mínima: los equipos que siguen pendientes por programar (los tomados por la visita entran por la regla de abajo)
            OR (v_minimo = 1 AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1)
            -- Registrado en campo: sin visitas siempre; por visitas, si no quedó en otra visita
            OR (oe.ingresado_en_campo = 1
                AND (v_visitas = 0 OR v_id_prog IS NULL
                     OR NOT EXISTS (SELECT 1 FROM programacion_equipo px JOIN programacion py ON py.id_programacion = px.id_programacion
                                    WHERE py.id_os = p_id_os AND py.id_programacion <> v_id_prog AND py.estado <> 'cancelada' AND py.eliminado_en IS NULL
                                      AND px.id_equipo = oe.id_equipo AND px.eliminado_en IS NULL)))
            OR (v_id_prog IS NOT NULL
                AND EXISTS (SELECT 1 FROM programacion_equipo pe
                            WHERE pe.id_programacion = v_id_prog AND pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL))
            OR (v_id_prog IS NULL AND v_visitas = 1
                AND EXISTS (SELECT 1 FROM programacion_equipo pe JOIN programacion pr ON pr.id_programacion = pe.id_programacion
                            WHERE pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                              AND pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL)));

    SET @n_obj_mov := 0;
    UPDATE tmp_obj_mov SET numero = (@n_obj_mov := @n_obj_mov + 1) ORDER BY orden_clave, id_os_equipo;

    UPDATE tmp_obj_mov
    SET puede_iniciar   = IF(p_habilitado = 1 AND bloqueado = 0 AND estado IN ('por_iniciar', 'observado'), 1, 0),
        puede_pausar    = IF(p_habilitado = 1 AND estado = 'en_ejecucion', 1, 0),
        puede_reanudar  = IF(p_habilitado = 1 AND estado = 'pausado' AND requiere_aprobacion = 0 AND bloqueado = 0, 1, 0);
END$$

DELIMITER ;

-- ============================================================
-- SP_CambiarEstadoEquipoMovil  (App Mobile HU-07 — "Trabajar en el equipo" / "Pausar" / "Reanudar" · escritura)
-- El técnico inicia, pausa o reanuda el trabajo en un objetivo (equipo) de su OS.
--   - El técnico sale del token; la OS debe ser suya. Hard Stop (HU-06): solo con la llegada registrada y la OS en curso.
--   - Qué acción está permitida lo decide SP_ArmarObjetivosMovil (puede_iniciar / puede_pausar / puede_reanudar): aquí no se repite la regla.
--       iniciar  : por iniciar u observado → en ejecución. Un técnico trabaja en UN solo equipo a la vez (pausa el otro primero).
--                  El primer inicio de la OS la pasa a "en ejecución" y registra el evento INICIO_TRABAJO (la bandeja de seguimiento lo lee).
--       pausar   : en ejecución → pausado. Exige un motivo (3 a 300 caracteres). Cierra el tramo de tiempo y registra el evento PAUSA.
--       reanudar : pausado → en ejecución (evento REANUDA). Si la pausa espera aprobación del supervisor, NO se puede reanudar.
--   - Repetir una acción que ya está aplicada (reintento de la app) responde éxito sin duplicar nada.
--   - Sin conexión: la app guarda la acción con la hora en que se tocó (p_capturado_utc, UTC del teléfono; solo se respeta si no es futura
--     —tolerancia 5 min— ni tiene más de 24 h) y la envía al recuperar la señal EN ORDEN; el tiempo trabajado usa esa hora.
--   - Deja el cambio de estado en auditoria_evento (entidad 'os_equipo'), que la tarjeta muestra como Campo / Anterior / Actual.
--   - Programación parcial (FN_OsPorVisitas = 1): la visita es la del EQUIPO (la programación activa de la OS que lo incluye, la del técnico
--     primero; sin equipos elegidos o equipo de campo, la del técnico de hoy). El Hard Stop y los botones se evalúan con esa visita
--     (@tw_prog_movil); el primer inicio pone la VISITA en_ejecucion y SP_RecalcularEstadoOsProgramaciones deriva la OS. Sin cambio de firma.
--   - #4520 (visita por cantidad mínima, programacion.equipos_minimos): al INICIAR un equipo que la visita aún no tiene, queda registrado en programacion_equipo de esa
--     visita (el técnico "toma" el equipo; puede pasarse del mínimo). La visita es la del técnico (SP_ResolverProgramacionTecnicoMovil). Dos técnicos no pueden tomar
--     el mismo equipo: la fila de la OS y la del equipo están bloqueadas (FOR UPDATE) hasta el COMMIT y SP_ArmarObjetivosMovil ya ofrece solo los equipos pendientes.
-- Resultados: 1 mensaje; 2 (id_os_equipo, accion, estado, repetida, diferida).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CambiarEstadoEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_CambiarEstadoEquipoMovil(
    IN p_id_usuario    BIGINT,
    IN p_id_os         BIGINT,
    IN p_id_os_equipo  BIGINT,
    IN p_accion        VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_motivo        VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_capturado_utc DATETIME
)
proc: BEGIN
    DECLARE v_accion      VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_motivo      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_salida_utc  DATETIME;
    DECLARE v_llegada_utc DATETIME;
    DECLARE v_habilitado  TINYINT;
    DECLARE v_motivo_no   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_p_iniciar   TINYINT DEFAULT 0;
    DECLARE v_p_pausar    TINYINT DEFAULT 0;
    DECLARE v_p_reanudar  TINYINT DEFAULT 0;
    DECLARE v_bloqueado   TINYINT DEFAULT 0;
    DECLARE v_req_aprob   TINYINT DEFAULT 0;
    DECLARE v_nombre      VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_otro        VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_reanudado   DATETIME;
    DECLARE v_ahora_utc   DATETIME;
    DECLARE v_capt_utc    DATETIME;
    DECLARE v_t_utc       DATETIME;
    DECLARE v_diferida    TINYINT DEFAULT 0;
    DECLARE v_repetida    TINYINT DEFAULT 0;
    DECLARE v_nuevo       VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tipo_evt    INT DEFAULT NULL;
    DECLARE v_hay_inicio  TINYINT DEFAULT 0;
    DECLARE v_cod_evt     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ant_txt     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nue_txt     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_prog        BIGINT DEFAULT NULL;
    DECLARE v_prog_msg    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado_rec  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SET @tw_prog_movil = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_accion = LOWER(TRIM(IFNULL(p_accion, '')));
    IF v_accion NOT IN ('iniciar', 'pausar', 'reanudar') THEN
        SELECT 1 AS IdTipoMensaje, 'La acción no es válida.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_motivo = NULLIF(TRIM(IFNULL(p_motivo, '')), '');
    IF v_accion = 'pausar' AND (v_motivo IS NULL OR CHAR_LENGTH(v_motivo) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo de la pausa (mínimo 3 caracteres).' AS Mensaje;
        LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(p_motivo, '')) > 300 THEN
        SELECT 1 AS IdTipoMensaje, 'El motivo puede tener hasta 300 caracteres.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Hora de la acción: la del servidor, salvo una guardada sin conexión (la hora del teléfono, sin futuro ni más de 24 h)
    SET v_ahora_utc = UTC_TIMESTAMP();
    SET v_capt_utc  = v_ahora_utc;
    IF p_capturado_utc IS NOT NULL AND p_capturado_utc >= v_ahora_utc - INTERVAL 24 HOUR AND p_capturado_utc <= v_ahora_utc + INTERVAL 5 MINUTE THEN
        SET v_capt_utc = LEAST(p_capturado_utc, v_ahora_utc);
    END IF;
    SET v_diferida = IF(v_capt_utc < v_ahora_utc - INTERVAL 2 MINUTE, 1, 0);
    SET v_t_utc    = IF(v_diferida = 1, v_capt_utc, v_ahora_utc);

    START TRANSACTION;

    -- La OS debe ser del técnico del token
    SELECT os.estado, os.numero INTO v_estado_os, v_numero_os
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op
                       WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
    FOR UPDATE;
    IF v_estado_os IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- El objetivo debe ser de esa OS (se bloquea la fila para que dos envíos no se pisen)
    SELECT oe.reanudado_utc INTO v_reanudado
    FROM   os_equipo oe
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
    FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM os_equipo oe WHERE oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El equipo no pertenece a este servicio.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Visita del equipo (programación parcial)
    IF FN_OsPorVisitas(p_id_os) = 1 THEN
        SET v_prog = (SELECT pr.id_programacion
                      FROM   os_equipo oe
                      JOIN   programacion_equipo pe ON pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL
                      JOIN   programacion pr ON pr.id_programacion = pe.id_programacion AND pr.id_os = p_id_os
                                            AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL AND pr.cerrada_en IS NULL
                      WHERE  oe.id = p_id_os_equipo
                      ORDER BY EXISTS (SELECT 1 FROM programacion_tecnico pt WHERE pt.id_programacion = pr.id_programacion
                                         AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL) DESC,
                               pr.fecha_ejecucion, pr.id_programacion
                      LIMIT 1);
        IF v_prog IS NULL THEN
            CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 0, 0, v_prog, v_prog_msg);
        END IF;
    END IF;

    -- Estado y permisos del objetivo: una sola vez, en SP_ArmarObjetivosMovil
    SET @tw_prog_movil = v_prog;
    CALL SP_ArmarObjetivosMovil(p_id_os, v_estado_os, v_salida_utc, v_llegada_utc, v_habilitado, v_motivo_no);
    SET @tw_prog_movil = NULL;
    SELECT t.estado, t.puede_iniciar, t.puede_pausar, t.puede_reanudar, t.bloqueado, t.requiere_aprobacion,
           CONCAT(IFNULL(t.codigo_cliente, IFNULL(t.num_serie, t.codigo_tw)), ' · ', IFNULL(t.nombre, 'Equipo'))
    INTO   v_estado, v_p_iniciar, v_p_pausar, v_p_reanudar, v_bloqueado, v_req_aprob, v_nombre
    FROM   tmp_obj_mov t
    WHERE  t.id_os_equipo = p_id_os_equipo;
    DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;

    IF v_llegada_utc IS NULL OR v_habilitado = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_motivo_no AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_estado IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El equipo no forma parte de los objetivos de este servicio.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Validación por acción (idempotente: lo que ya está aplicado responde éxito)
    IF v_accion = 'iniciar' THEN
        IF v_estado = 'en_ejecucion' THEN
            SET v_repetida = 1;
        ELSEIF v_estado = 'completado' THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Este equipo ya está completado.' AS Mensaje;
            LEAVE proc;
        ELSEIF v_estado = 'pausado' THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'El equipo está pausado: usa "Reanudar".' AS Mensaje;
            LEAVE proc;
        ELSEIF v_bloqueado = 1 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Este equipo está bloqueado y no se puede intervenir.' AS Mensaje;
            LEAVE proc;
        ELSEIF v_p_iniciar = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'No se puede iniciar el trabajo en este equipo.' AS Mensaje;
            LEAVE proc;
        END IF;
    ELSEIF v_accion = 'pausar' THEN
        IF v_estado = 'pausado' THEN
            SET v_repetida = 1;
        ELSEIF v_p_pausar = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Solo se puede pausar un equipo que está en ejecución.' AS Mensaje;
            LEAVE proc;
        END IF;
    ELSE
        IF v_estado = 'en_ejecucion' THEN
            SET v_repetida = 1;
        ELSEIF v_estado = 'pausado' AND v_req_aprob = 1 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Esperando aprobación de supervisor: este equipo no se puede reanudar todavía.' AS Mensaje;
            LEAVE proc;
        ELSEIF v_p_reanudar = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Solo se puede reanudar un equipo pausado.' AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    -- Un técnico trabaja en un solo equipo a la vez
    IF v_repetida = 0 AND v_accion IN ('iniciar', 'reanudar') THEN
        SELECT CONCAT(IFNULL(NULLIF(ec.codigo_cliente, ''), ec.codigo_tw), ' (', o2.numero, ')') INTO v_otro
        FROM   os_equipo x
        JOIN   equipo_cliente ec ON ec.id_equipo = x.id_equipo
        JOIN   orden_servicio o2 ON o2.id_os = x.id_os
        WHERE  x.id_usuario_ejecucion = p_id_usuario AND x.estado_ejecucion = 'en_proceso' AND x.pausado = 0
          AND  x.id <> p_id_os_equipo AND x.eliminado_en IS NULL
        LIMIT 1;
        IF v_otro IS NOT NULL THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT('Ya estás trabajando en el equipo ', v_otro, ': pausa ese equipo antes de continuar con otro.') AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    IF v_repetida = 0 THEN
        SET v_nuevo = CASE v_accion WHEN 'pausar' THEN 'pausado' ELSE 'en_ejecucion' END;
        SET v_ant_txt = CASE v_estado WHEN 'por_iniciar' THEN 'por iniciar' WHEN 'en_ejecucion' THEN 'en ejecución' WHEN 'pausado' THEN 'pausado'
                                      WHEN 'observado' THEN 'observado' ELSE v_estado END;
        SET v_nue_txt = CASE v_nuevo WHEN 'pausado' THEN 'pausado' ELSE 'en ejecución' END;

        IF v_accion = 'iniciar' THEN
            UPDATE os_equipo
            SET    estado_ejecucion = 'en_proceso', iniciado_utc = IFNULL(iniciado_utc, v_t_utc), reanudado_utc = v_t_utc,
                   pausado = 0, motivo_pausa = NULL, pausa_requiere_aprobacion = 0, id_usuario_ejecucion = p_id_usuario, modificado_por = p_id_usuario
            WHERE  id = p_id_os_equipo;

            -- #4520: visita por cantidad mínima: el equipo queda tomado por esta visita
            IF v_prog IS NOT NULL AND EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = v_prog AND pm.equipos_minimos IS NOT NULL) THEN
                INSERT INTO programacion_equipo (id_programacion, id_equipo, creado_por)
                SELECT v_prog, oe.id_equipo, p_id_usuario
                FROM   os_equipo oe
                WHERE  oe.id = p_id_os_equipo
                  AND  NOT EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_prog AND pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL);
            END IF;

            -- El primer equipo iniciado pone la OS "en ejecución" y marca el inicio del trabajo (lo lee la bandeja de seguimiento)
            IF v_prog IS NOT NULL THEN
                IF v_estado_os = 'en_ruta' THEN
                    UPDATE programacion SET estado_campo = 'en_ejecucion', modificado_por = p_id_usuario WHERE id_programacion = v_prog;
                    CALL SP_RecalcularEstadoOsProgramaciones(p_id_os, p_id_usuario, v_estado_rec);
                END IF;
            ELSEIF v_estado_os = 'en_ruta' THEN
                UPDATE orden_servicio SET estado = 'en_ejecucion', modificado_por = p_id_usuario, modificado_en = NOW() WHERE id_os = p_id_os;
            END IF;
            SELECT IF(COUNT(*) > 0, 1, 0) INTO v_hay_inicio
            FROM   evento_campo e
            JOIN   tabla_maestra m ON m.IdMaestro = 29 AND m.IdEmpresa = 1 AND m.Num1 = e.id_tipo_evento AND m.String2 = 'INICIO_TRABAJO'
            WHERE  e.id_os = p_id_os AND e.eliminado_en IS NULL AND e.timestamp_utc >= IFNULL(v_salida_utc, '1000-01-01')
              AND  (v_prog IS NULL OR e.id_programacion = v_prog);
            SET v_cod_evt = IF(v_hay_inicio = 0, 'INICIO_TRABAJO', 'REANUDA');
        ELSEIF v_accion = 'pausar' THEN
            UPDATE os_equipo
            SET    acumulado_seg = acumulado_seg + IF(reanudado_utc IS NULL, 0, GREATEST(0, TIMESTAMPDIFF(SECOND, reanudado_utc, v_t_utc))),
                   reanudado_utc = NULL, pausado = 1, motivo_pausa = v_motivo, pausa_requiere_aprobacion = 0, modificado_por = p_id_usuario
            WHERE  id = p_id_os_equipo;
            SET v_cod_evt = 'PAUSA';
        ELSE
            UPDATE os_equipo
            SET    reanudado_utc = v_t_utc, pausado = 0, motivo_pausa = NULL, pausa_requiere_aprobacion = 0, id_usuario_ejecucion = p_id_usuario,
                   modificado_por = p_id_usuario
            WHERE  id = p_id_os_equipo;
            SET v_cod_evt = 'REANUDA';
        END IF;

        -- Evento de campo (la bandeja de seguimiento lo muestra en el timeline del día)
        SELECT m.Num1 INTO v_tipo_evt FROM tabla_maestra m
        WHERE  m.IdMaestro = 29 AND m.IdEmpresa = 1 AND m.String2 = v_cod_evt AND m.eliminado_en IS NULL LIMIT 1;
        IF v_tipo_evt IS NOT NULL THEN
            INSERT INTO evento_campo (id_os, id_programacion, id_usuario, id_tipo_evento, timestamp_utc, sincronizado, notas, creado_por)
            VALUES (p_id_os, v_prog, p_id_usuario, v_tipo_evt, v_t_utc, 1,
                    LEFT(CONCAT(CASE v_accion WHEN 'iniciar' THEN 'Trabajo iniciado en ' WHEN 'pausar' THEN 'Pausa en ' ELSE 'Trabajo reanudado en ' END, v_nombre,
                                IF(v_accion = 'pausar', CONCAT('. Motivo: ', v_motivo), ''),
                                IF(v_diferida = 1, '. Registrado sin conexión y enviado después.', '')), 1000),
                    p_id_usuario);
        END IF;

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_equipo', p_id_os_equipo, CONCAT(v_accion, '_equipo'), v_ant_txt, v_nue_txt,
                LEFT(CASE v_accion WHEN 'iniciar' THEN 'Inicio' WHEN 'pausar' THEN CONCAT('Pausa: ', v_motivo) ELSE 'Reanudación' END, 300),
                p_id_usuario, NOW(),
                JSON_OBJECT('id_os', p_id_os, 'accion', v_accion, 'diferida', v_diferida = 1));
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_repetida = 1, 'El equipo ya estaba en ese estado.',
              CASE v_accion WHEN 'iniciar' THEN 'Trabajo iniciado.' WHEN 'pausar' THEN 'Equipo pausado.' ELSE 'Trabajo reanudado.' END) AS Mensaje;
    SELECT p_id_os_equipo AS id_os_equipo, v_accion AS accion,
           IF(v_accion = 'pausar', 'pausado', 'en_ejecucion') AS estado, v_repetida AS repetida, v_diferida AS diferida;
END$$

DELIMITER ;

-- ============================================================
-- SP_RegistrarMarcacionJornadaMovil  (App Mobile HU-20 — «Reloj marcador»: marcar un paso de la jornada · escritura)
-- Marca inicio de labores, inicio/fin de refrigerio, salida de planta o fin de labores del técnico del token.
--   · Primero el «Inicio de labores». Desde ahí, refrigerio (opcional) y salida de planta en cualquier orden; durante el refrigerio solo se puede terminarlo;
--     «Fin de labores» exige la salida de planta. Una jornada finalizada no se reabre.
--   · Hora: la del teléfono (p_marcado_utc, UTC) cuando se marcó sin conexión; se valida: no puede ser del futuro (se usa la del servidor), ni de hace más
--     de 20 h, ni anterior a la marcación previa. Sin hora = la del servidor. El día es el de Lima.
--   · GPS obligatorio (rango válido, distinto de 0,0, precisión 0 a 5000 m). Lugar = la sede de cliente más cercana a 300 m o menos (si hay).
--   · Ingreso: «a tiempo» si marcó hasta JORNADA_TOLERANCIA_MIN minutos después del inicio programado; si no, «tardanza» con los minutos.
--   · Idempotente: la misma marcación del día ya registrada (reintento de la cola sin conexión) responde éxito con repetida = 1, sin duplicar.
--   · Salida de planta (HU-20): confirma que el técnico concluyó el servicio programado en ejecución. Si a sus equipos (los visibles en la app) les falta ejecutar alguno,
--     NO deja salir (regla de negocio); si están todos, la OS pasa a «finalizada» (evento de campo CIERRE, hora fin real, auditoría) y sale del Seguimiento Operativo (queda en
--     Revisión de Informes). Con otro servicio del día en ejecución la salida se puede marcar de nuevo (jornada_salida guarda cada salida; jornada_marcacion solo la primera).
--   · Salir con la firma del cliente pendiente se permite (sin señal, o el cliente ya no está en planta): SP_AvisarFirmaPendienteSalidaMovil avisa a Jefatura con la hora real.
--   · Cada marcación deja también una posición en ubicacion_tecnico: el técnico aparece de inmediato en el mapa del Seguimiento Operativo de la intranet.
--   · Programación parcial (FN_OsPorVisitas = 1): la salida de planta concluye la VISITA del día del técnico (no la OS): se exigen ejecutados
--     solo los equipos de esa visita, la visita pasa a finalizada (hora_fin_real), el evento CIERRE lleva su id_programacion y el estado de la
--     OS lo deriva SP_RecalcularEstadoOsProgramaciones (finalizada solo cuando terminan todas las visitas y no quedan equipos por programar).
-- Auditoría: auditoria_evento (jornada_marcacion). Se bloquea al usuario para serializar sus marcaciones.
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) marcación registrada y el estado siguiente.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarMarcacionJornadaMovil;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarMarcacionJornadaMovil(
    IN p_id_usuario   BIGINT,
    IN p_tipo         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_latitud      DECIMAL(10,7),
    IN p_longitud     DECIMAL(10,7),
    IN p_precision    DECIMAL(8,1),
    IN p_marcado_utc  DATETIME,
    IN p_sin_conexion TINYINT
)
proc: BEGIN
    DECLARE v_ahora_utc DATETIME;
    DECLARE v_marcado   DATETIME;
    DECLARE v_fecha     DATE;
    DECLARE v_n         INT;
    DECLARE v_estado    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_sig       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ultima    DATETIME;
    DECLARE v_estado2   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_sig2      VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_n2        INT;
    DECLARE v_visitas   TINYINT DEFAULT 0;
    DECLARE v_estado_rec VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ult2      DATETIME;
    DECLARE v_id_usr    BIGINT;
    DECLARE v_existente BIGINT DEFAULT NULL;
    DECLARE v_ini_min   DECIMAL(18,6);
    DECLARE v_tol       DECIMAL(18,6);
    DECLARE v_loc_min   INT;
    DECLARE v_dif       INT DEFAULT NULL;
    DECLARE v_punt      VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_lugar     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id        BIGINT;
    DECLARE v_nombre    VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_falta     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ini       TINYINT DEFAULT 0;
    DECLARE v_ri        TINYINT DEFAULT 0;
    DECLARE v_rf        TINYINT DEFAULT 0;
    DECLARE v_sal       TINYINT DEFAULT 0;
    DECLARE v_id_os     BIGINT DEFAULT NULL;
    DECLARE v_num_os    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_prog   BIGINT DEFAULT NULL;
    DECLARE v_n_prog    INT DEFAULT 0;
    DECLARE v_pend      INT DEFAULT 0;
    DECLARE v_min_vis   INT DEFAULT NULL;
    DECLARE v_ejec_vis  INT DEFAULT 0;
    DECLARE v_disp_vis  INT DEFAULT 0;
    DECLARE v_tipo_cie  INT DEFAULT NULL;
    DECLARE v_cerro     TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0
       OR NOT EXISTS (SELECT 1 FROM usuario u WHERE u.id_usuario = p_id_usuario AND u.eliminado_en IS NULL AND u.estado = 'activo') THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no válido.' AS Mensaje; LEAVE proc;
    END IF;
    IF IFNULL(p_tipo, '') NOT IN ('inicio_labores', 'inicio_refrigerio', 'fin_refrigerio', 'salida_planta', 'fin_labores') THEN
        SELECT 1 AS IdTipoMensaje, 'La marcación no es válida.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_latitud IS NULL OR p_longitud IS NULL OR p_latitud NOT BETWEEN -90 AND 90 OR p_longitud NOT BETWEEN -180 AND 180
       OR (p_latitud = 0 AND p_longitud = 0) THEN
        SELECT 1 AS IdTipoMensaje, 'No se pudo tomar tu ubicación. Activa el GPS e inténtalo de nuevo.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_precision IS NOT NULL AND (p_precision < 0 OR p_precision > 5000) THEN
        SELECT 1 AS IdTipoMensaje, 'La precisión de la ubicación no es válida.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_nombre = CASE p_tipo WHEN 'inicio_labores' THEN 'Inicio de labores' WHEN 'inicio_refrigerio' THEN 'Inicio de refrigerio'
                               WHEN 'fin_refrigerio' THEN 'Fin de refrigerio' WHEN 'salida_planta' THEN 'Salida de planta' ELSE 'Fin de labores' END;

    -- Hora de la marcación (la del teléfono si es creíble)
    SET v_ahora_utc = UTC_TIMESTAMP();
    SET v_marcado   = v_ahora_utc;
    IF p_marcado_utc IS NOT NULL THEN
        IF p_marcado_utc < DATE_SUB(v_ahora_utc, INTERVAL 20 HOUR) THEN
            SELECT 1 AS IdTipoMensaje, 'La marcación es demasiado antigua y no se puede registrar.' AS Mensaje; LEAVE proc;
        END IF;
        IF p_marcado_utc <= DATE_ADD(v_ahora_utc, INTERVAL 2 MINUTE) THEN SET v_marcado = p_marcado_utc; END IF;
    END IF;
    SET v_fecha = DATE(CONVERT_TZ(v_marcado, '+00:00', '-05:00'));

    START TRANSACTION;
    SELECT u.id_usuario INTO v_id_usr FROM usuario u WHERE u.id_usuario = p_id_usuario FOR UPDATE;

    -- Reintento de una marcación ya registrada
    CALL SP_EstadoJornadaMovil(p_id_usuario, v_fecha, v_n, v_estado, v_sig, v_ultima);
    SELECT IFNULL(MAX(j.tipo = 'inicio_labores'), 0), IFNULL(MAX(j.tipo = 'inicio_refrigerio'), 0), IFNULL(MAX(j.tipo = 'fin_refrigerio'), 0), IFNULL(MAX(j.tipo = 'salida_planta'), 0)
    INTO   v_ini, v_ri, v_rf, v_sal
    FROM   jornada_marcacion j WHERE j.id_usuario = p_id_usuario AND j.fecha = v_fecha;
    SELECT j.id_marcacion INTO v_existente FROM jornada_marcacion j WHERE j.id_usuario = p_id_usuario AND j.fecha = v_fecha AND j.tipo = p_tipo LIMIT 1;
    -- Salida adicional (otro servicio del día): su repetición se reconoce por la hora marcada
    IF p_tipo = 'salida_planta' AND v_sal = 1 THEN
        SET v_existente = NULL;
        SELECT s.id_salida INTO v_existente FROM jornada_salida s WHERE s.id_usuario = p_id_usuario AND s.fecha = v_fecha AND s.marcado_utc = v_marcado LIMIT 1;
        IF v_existente IS NULL THEN
            SELECT j.id_marcacion INTO v_existente FROM jornada_marcacion j WHERE j.id_usuario = p_id_usuario AND j.fecha = v_fecha AND j.tipo = 'salida_planta' AND j.marcado_utc = v_marcado LIMIT 1;
        END IF;
    END IF;
    IF v_existente IS NOT NULL THEN
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, CONCAT(v_nombre, ' ya estaba registrada.') AS Mensaje;
        SELECT p_tipo AS tipo, 1 AS repetida, v_estado AS estado, v_sig AS siguiente, NULL AS hora, NULL AS lugar, NULL AS puntualidad, NULL AS minutos_diferencia;
        LEAVE proc;
    END IF;

    -- Qué se puede marcar ahora
    IF v_sig IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Tu jornada de hoy ya finalizó.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_falta = CASE
        WHEN p_tipo <> 'inicio_labores' AND v_ini = 0 THEN 'Inicio de labores'
        WHEN p_tipo = 'fin_refrigerio' AND v_ri = 0 THEN 'Inicio de refrigerio'
        WHEN p_tipo IN ('salida_planta', 'fin_labores') AND v_ri = 1 AND v_rf = 0 THEN 'Fin de refrigerio'
        WHEN p_tipo = 'fin_labores' AND v_sig = 'salida_planta' THEN 'Salida de planta'
        WHEN p_tipo = 'fin_labores' AND v_sal = 0 THEN 'Salida de planta' END;
    IF v_falta IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Primero marca «', v_falta, '».') AS Mensaje; LEAVE proc;
    END IF;
    IF p_tipo = 'salida_planta' AND v_sal = 1 AND v_sig <> 'salida_planta' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ya marcaste la salida de planta y no tienes otro servicio en ejecución.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_ultima IS NOT NULL AND v_marcado < v_ultima THEN SET v_marcado = v_ultima; END IF;

    -- Salida de planta: el servicio programado en ejecución debe tener todos sus equipos ejecutados
    IF p_tipo = 'salida_planta' THEN
        SELECT os.id_os, os.numero INTO v_id_os, v_num_os
        FROM   orden_servicio os
        WHERE  os.eliminado_en IS NULL AND os.estado = 'en_ejecucion'
          AND  (os.id_tecnico_principal = p_id_usuario
                OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
          AND  EXISTS (SELECT 1 FROM programacion pg WHERE pg.id_os = os.id_os AND pg.estado = 'confirmada' AND pg.eliminado_en IS NULL AND pg.fecha_ejecucion = v_fecha)
        ORDER BY os.id_os LIMIT 1;
        IF v_id_os IS NOT NULL THEN
            SET v_visitas = FN_OsPorVisitas(v_id_os);
            IF v_visitas = 1 THEN
                -- La visita de hoy del técnico que está en campo
                SET v_id_prog = (SELECT pg.id_programacion FROM programacion pg
                                 JOIN   programacion_tecnico pt ON pt.id_programacion = pg.id_programacion AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL
                                 WHERE  pg.id_os = v_id_os AND pg.estado <> 'cancelada' AND pg.eliminado_en IS NULL AND pg.fecha_ejecucion = v_fecha
                                   AND  pg.estado_campo IN ('en_ejecucion', 'en_ruta')
                                 ORDER BY (pg.estado_campo = 'en_ejecucion') DESC, pg.hora_inicio, pg.id_programacion LIMIT 1);
            END IF;
            IF v_id_prog IS NULL THEN
                SELECT MAX(pg.id_programacion) INTO v_id_prog FROM programacion pg
                WHERE  pg.id_os = v_id_os AND pg.estado = 'confirmada' AND pg.eliminado_en IS NULL AND pg.fecha_ejecucion = v_fecha;
            END IF;
            SELECT COUNT(*) INTO v_n_prog FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.eliminado_en IS NULL;
            -- #4520: visita por cantidad mínima: se exigen terminar los equipos que la visita TOMÓ y cumplir el mínimo (no todos los de la OS)
            SET v_min_vis = IF(v_visitas = 1, (SELECT pg.equipos_minimos FROM programacion pg WHERE pg.id_programacion = v_id_prog), NULL);
            -- mismos equipos que ve el técnico en la app (SP_ArmarObjetivosMovil); por visitas, solo los de la visita
            SELECT COUNT(*) INTO v_pend
            FROM   os_equipo oe
            WHERE  oe.id_os = v_id_os AND oe.eliminado_en IS NULL AND IFNULL(oe.estado_ejecucion, '') <> 'ejecutado'
              AND  ((v_n_prog = 0 AND v_min_vis IS NULL) OR (oe.ingresado_en_campo = 1 AND v_visitas = 0)
                    OR EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL));
            IF v_pend > 0 THEN
                ROLLBACK;
                SELECT 1 AS IdTipoMensaje,
                       CONCAT('Aún falta ejecutar ', v_pend, IF(v_pend = 1, ' equipo', ' equipos'), ' del servicio ', v_num_os, '. Termina el trabajo antes de marcar la salida de planta.') AS Mensaje;
                LEAVE proc;
            END IF;
            IF v_min_vis IS NOT NULL THEN
                SELECT COUNT(*) INTO v_ejec_vis
                FROM   programacion_equipo pe
                JOIN   os_equipo oe ON oe.id_os = v_id_os AND oe.id_equipo = pe.id_equipo AND oe.eliminado_en IS NULL AND oe.estado_ejecucion = 'ejecutado'
                WHERE  pe.id_programacion = v_id_prog AND pe.eliminado_en IS NULL;
                SELECT COUNT(*) INTO v_disp_vis FROM os_equipo oe
                WHERE  oe.id_os = v_id_os AND oe.eliminado_en IS NULL AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1;
                -- Sin equipos disponibles que tomar, el mínimo no se puede cumplir y no se bloquea la salida
                IF v_ejec_vis < v_min_vis AND v_disp_vis > 0 THEN
                    ROLLBACK;
                    SELECT 1 AS IdTipoMensaje,
                           CONCAT('Esta visita pide atender al menos ', v_min_vis, IF(v_min_vis = 1, ' equipo', ' equipos'), ' del servicio ', v_num_os, ' y llevas ', v_ejec_vis,
                                  '. Atiende los que faltan antes de marcar la salida de planta.') AS Mensaje;
                    LEAVE proc;
                END IF;
            END IF;
        END IF;
    END IF;

    -- Ingreso: a tiempo o tardanza
    IF p_tipo = 'inicio_labores' THEN
        CALL SP_LeerParametroProgramacion('JORNADA_INICIO_MIN',     465, v_ini_min);
        CALL SP_LeerParametroProgramacion('JORNADA_TOLERANCIA_MIN', 5,   v_tol);
        SET v_loc_min = HOUR(CONVERT_TZ(v_marcado, '+00:00', '-05:00')) * 60 + MINUTE(CONVERT_TZ(v_marcado, '+00:00', '-05:00'));
        SET v_dif   = v_loc_min - CAST(v_ini_min AS SIGNED);
        SET v_punt  = IF(v_dif <= v_tol, 'a_tiempo', 'tardanza');
        SET v_dif   = GREATEST(v_dif, 0);
    END IF;

    -- Lugar: la sede de cliente más cercana (300 m o menos)
    SELECT x.lugar INTO v_lugar
    FROM (SELECT LEFT(CONCAT(c.razon_social, IF(NULLIF(sc.nombre, '') IS NULL, '', CONCAT(' – ', sc.nombre))), 200) AS lugar,
                 6371000 * 2 * ASIN(SQRT(POW(SIN(RADIANS(sc.latitud - p_latitud) / 2), 2)
                              + COS(RADIANS(p_latitud)) * COS(RADIANS(sc.latitud)) * POW(SIN(RADIANS(sc.longitud - p_longitud) / 2), 2))) AS d
          FROM sede_cliente sc
          JOIN cliente c ON c.id_cliente = sc.id_cliente
          WHERE sc.SoftDelete = 0 AND sc.latitud IS NOT NULL AND sc.longitud IS NOT NULL) x
    WHERE x.d <= 300
    ORDER BY x.d
    LIMIT 1;

    IF p_tipo = 'salida_planta' AND v_sal = 1 THEN
        SET v_id = NULL;   -- salida adicional: la marcación del día ya existe (índice único); queda registrada en jornada_salida
    ELSE
        INSERT INTO jornada_marcacion (id_usuario, fecha, tipo, marcado_utc, latitud, longitud, precision_m, lugar, puntualidad, minutos_diferencia, sin_conexion)
        VALUES (p_id_usuario, v_fecha, p_tipo, v_marcado, p_latitud, p_longitud, IF(p_precision IS NULL, NULL, ROUND(p_precision)), v_lugar, v_punt, v_dif,
                IF(IFNULL(p_sin_conexion, 0) = 1, 1, 0));
        SET v_id = LAST_INSERT_ID();
    END IF;

    IF p_tipo = 'salida_planta' THEN
        INSERT INTO jornada_salida (id_usuario, fecha, id_os, marcado_utc, latitud, longitud, precision_m, lugar, sin_conexion)
        VALUES (p_id_usuario, v_fecha, v_id_os, v_marcado, p_latitud, p_longitud, IF(p_precision IS NULL, NULL, ROUND(p_precision)), v_lugar,
                IF(IFNULL(p_sin_conexion, 0) = 1, 1, 0));
        IF v_id IS NULL THEN SET v_id = LAST_INSERT_ID(); END IF;

        IF v_id_os IS NOT NULL THEN
            SELECT t.Num1 INTO v_tipo_cie FROM tabla_maestra t WHERE t.Descripcion = 'TIPO_EVENTO_CAMPO' AND t.IdEmpresa = 1 AND t.String2 = 'CIERRE' LIMIT 1;
            IF v_tipo_cie IS NOT NULL THEN
                INSERT INTO evento_campo (id_os, id_programacion, id_usuario, id_tipo_evento, timestamp_utc, latitud, longitud, sincronizado, notas, creado_por)
                VALUES (v_id_os, IF(v_visitas = 1, v_id_prog, NULL), p_id_usuario, v_tipo_cie, v_marcado, p_latitud, p_longitud, 1,
                        IF(v_visitas = 1, 'Salida de planta marcada en el Reloj marcador: el técnico concluyó la visita.',
                                          'Salida de planta marcada en el Reloj marcador: el técnico concluyó el servicio.'), p_id_usuario);
            END IF;
            IF v_visitas = 1 AND v_id_prog IS NOT NULL THEN
                UPDATE programacion
                SET    estado_campo = 'finalizada', hora_fin_real = TIME(CONVERT_TZ(v_marcado, '+00:00', '-05:00')), modificado_por = p_id_usuario
                WHERE  id_programacion = v_id_prog;
                CALL SP_RecalcularEstadoOsProgramaciones(v_id_os, p_id_usuario, v_estado_rec);
            ELSE
                UPDATE orden_servicio
                SET    estado = 'finalizada', hora_fin_real = TIME(CONVERT_TZ(v_marcado, '+00:00', '-05:00')), modificado_por = p_id_usuario, modificado_en = NOW()
                WHERE  id_os = v_id_os;
                SET v_estado_rec = 'finalizada';
            END IF;
            INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
            VALUES ('orden_servicio', v_id_os, 'cerrar_por_salida_planta', 'en_ejecucion', v_estado_rec,
                    LEFT(CONCAT('El técnico marcó la salida de planta a las ', TIME_FORMAT(CONVERT_TZ(v_marcado, '+00:00', '-05:00'), '%H:%i'),
                                IF(v_visitas = 1, ' y concluyó la visita del servicio ', ' y concluyó el servicio '), v_num_os, '.'), 900),
                    p_id_usuario, NOW(), JSON_OBJECT('id_os', v_id_os, 'fecha', DATE_FORMAT(v_fecha, '%Y-%m-%d'),
                                                     'id_programacion', IF(v_visitas = 1, v_id_prog, NULL)));
            SET v_cerro = 1;
            -- El técnico puede salir aunque el cliente no haya firmado: se avisa a Jefatura que la firma sigue pendiente (no puede hacer fallar la marcación)
            CALL SP_AvisarFirmaPendienteSalidaMovil(p_id_usuario, v_id_os, IF(v_visitas = 1, v_id_prog, NULL), v_marcado, IFNULL(p_sin_conexion, 0));
        END IF;
    END IF;

    -- La posición queda en el seguimiento: el técnico se ve en el mapa de la intranet apenas marca
    INSERT INTO ubicacion_tecnico (id_usuario, id_os, latitud, longitud, precision_m, direccion, timestamp_utc)
    VALUES (p_id_usuario, NULL, p_latitud, p_longitud, IF(p_precision IS NULL, NULL, ROUND(p_precision)), v_lugar, v_marcado);

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('jornada_marcacion', v_id, CONCAT('marcar_', p_tipo), v_estado, NULL,
            LEFT(CONCAT(v_nombre, ' a las ', TIME_FORMAT(CONVERT_TZ(v_marcado, '+00:00', '-05:00'), '%H:%i'),
                        IF(v_punt = 'tardanza', CONCAT(' (tardanza de ', v_dif, ' min)'), ''), IF(IFNULL(p_sin_conexion, 0) = 1, ' · marcada sin conexión', ''), '.'), 300),
            p_id_usuario, NOW(), JSON_OBJECT('tipo', p_tipo, 'fecha', DATE_FORMAT(v_fecha, '%Y-%m-%d'), 'puntualidad', v_punt));

    COMMIT;

    CALL SP_EstadoJornadaMovil(p_id_usuario, v_fecha, v_n2, v_estado2, v_sig2, v_ult2);
    SELECT 2 AS IdTipoMensaje, CONCAT(v_nombre, ' registrado.',
                                      IF(v_cerro = 1,
                                         IF(v_visitas = 1 AND IFNULL(v_estado_rec, '') <> 'finalizada',
                                            CONCAT(' La visita del servicio ', v_num_os, ' quedó finalizada.'),
                                            CONCAT(' El servicio ', v_num_os, ' quedó finalizado.')), '')) AS Mensaje;
    SELECT p_tipo AS tipo, 0 AS repetida, v_estado2 AS estado, v_sig2 AS siguiente,
           TIME_FORMAT(CONVERT_TZ(v_marcado, '+00:00', '-05:00'), '%H:%i:%s') AS hora, v_lugar AS lugar, v_punt AS puntualidad, v_dif AS minutos_diferencia;
END$$

DELIMITER ;

-- ============================================================
-- SP_AgregarEquipoExistenteOsMovil  (App Mobile HU-22 — agregar a la OS un equipo YA REGISTRADO escaneando su QR / código · escritura)
-- El técnico escanea el QR de un equipo que existe en el maestro del cliente pero NO está en la lista de la OS: se agrega como objetivo de esta OS.
--   - El técnico sale del token; la OS debe ser suya. Hard Stop (HU-06): solo con la llegada registrada y la OS en curso (SP_EvaluarCampoMovil).
--   - El equipo se busca por COD TW, código del cliente o N/S (sin distinguir mayúsculas), por una URL que traiga su COD TW / código (5 o más caracteres)
--     o por la etiqueta QR de TW ya vinculada al equipo (equipo_qr). Debe ser del MISMO cliente de la OS (también se acepta el de otro registro de cliente con el mismo RUC, o un equipo sin cliente asignado).
--     Si es de OTRO cliente el mensaje dice de cuál es y, si está en una OS vigente, en cuál; solo en ese caso no se puede agregar.
--   - No se agregan equipos inactivos ni en evaluación (bloqueados) ni en borrador (pendientes de validar). Si ya está en la lista de la OS, se avisa.
--   - Queda con el mismo tipo de intervención que los demás objetivos de la OS, al final de la lista, "por iniciar". Auditoría en auditoria_evento.
--     ingresado_en_campo = 1: así lo muestra la lista de objetivos aunque no esté en la programación (SP_ArmarObjetivosMovil). La app solo lo marca como BORRADOR
--     si su COD TW es provisional (NEW-…).
--   - Si el código no corresponde a ningún equipo del cliente, la app ofrece registrarlo como equipo nuevo (NEW, con foto de la placa).
--   - p_solo_verificar = 1: hace TODAS las validaciones y devuelve los datos del equipo SIN agregarlo (id_os_equipo = 0): la app los muestra y pide confirmar;
--     solo con la confirmación vuelve a llamar con p_solo_verificar = 0 y recién entonces el equipo se registra en la OS.
--   - REEMPLAZO (no se crea un objetivo nuevo): el equipo escaneado ocupa el lugar del equipo de un objetivo; lo decide Jefatura (SP_ResolverReemplazoEquipoMovil).
--     Con objetivo indicado (p_id_os_equipo_objetivo): cualquiera que no esté finalizado ni tenga informe generado, aunque ya esté iniciado, pausado o con ingreso:
--     al aprobarse empieza de cero con el equipo nuevo. Sin indicar (ingreso de equipos): solo el primero SIN INICIAR (pendiente y sin ingreso), para no descartar
--     trabajo sin que el técnico lo elija. Si no hay ninguno se agrega como objetivo nuevo.
--     Un equipo que está en OTRA orden también se puede agregar: solo se evita repetirlo en la misma OS.
--   - Programación parcial (FN_OsPorVisitas = 1): p_id_programacion = la visita (sin valor, la del técnico de hoy). El Hard Stop y los objetivos son los
--     de esa visita y el equipo agregado queda también en programacion_equipo de la visita (si la visita eligió equipos), para que la visita lo cuente.
-- Resultados: 1 mensaje; 2 (id_os_equipo, id_equipo, codigo_tw, marca, modelo, num_serie, codigo_cliente, ubicacion, reemplaza_id_os_equipo, reemplaza_codigo_tw, reemplaza_nombre).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AgregarEquipoExistenteOsMovil;

DELIMITER $$

CREATE PROCEDURE SP_AgregarEquipoExistenteOsMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_codigo     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_solo_verificar TINYINT,
    IN p_id_os_equipo_objetivo BIGINT,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_visita      BIGINT DEFAULT NULL;
    DECLARE v_visita_msg  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_codigo      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clave       VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_numero_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_cliente  BIGINT;
    DECLARE v_salida_utc  DATETIME;
    DECLARE v_llegada_utc DATETIME;
    DECLARE v_habilitado  TINYINT;
    DECLARE v_motivo_no   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_equipo   BIGINT DEFAULT NULL;
    DECLARE v_id_cli_eq   BIGINT DEFAULT NULL;
    DECLARE v_codigo_tw   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_activo      TINYINT DEFAULT 1;
    DECLARE v_estado_eq   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_oper        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo_interv INT DEFAULT NULL;
    DECLARE v_orden       INT DEFAULT 1;
    DECLARE v_id_oe       BIGINT DEFAULT NULL;
    DECLARE v_marca       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_modelo      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_serie       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cod_cli     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ubic        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ruc         VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro_id     BIGINT DEFAULT NULL;
    DECLARE v_otro_cod    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro_cli    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otra_os     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_obj      BIGINT DEFAULT NULL;
    DECLARE v_cod_obj     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nom_obj     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_prog     BIGINT DEFAULT NULL;
    DECLARE v_n_prog      INT DEFAULT 0;
    DECLARE v_minimo      TINYINT DEFAULT 0;
    DECLARE v_dup         BIGINT DEFAULT NULL;
    DECLARE v_id_dest     BIGINT DEFAULT NULL;
    DECLARE v_id_equipo_obj BIGINT DEFAULT NULL;
    DECLARE v_id_sol      BIGINT DEFAULT NULL;
    DECLARE v_area        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico     VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_destinos    INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje;
        LEAVE proc;
    END IF;
    SET v_codigo = UPPER(TRIM(IFNULL(p_codigo, '')));
    IF CHAR_LENGTH(v_codigo) = 0 OR CHAR_LENGTH(v_codigo) > 300 THEN
        SELECT 1 AS IdTipoMensaje, 'El código escaneado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.estado, os.numero, os.id_cliente INTO v_estado_os, v_numero_os, v_id_cliente
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op
                       WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
    FOR UPDATE;
    IF v_estado_os IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_visita = p_id_programacion;
    CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 0, 0, v_visita, v_visita_msg);
    IF v_visita_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_visita_msg AS Mensaje;
        LEAVE proc;
    END IF;

    SET @tw_prog_movil = v_visita;
    CALL SP_EvaluarCampoMovil(p_id_os, v_estado_os, v_salida_utc, v_llegada_utc, v_habilitado, v_motivo_no);
    SET @tw_prog_movil = NULL;
    IF v_habilitado = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_motivo_no AS Mensaje;
        LEAVE proc;
    END IF;

    -- RUC del cliente de la OS: un mismo cliente puede tener más de un registro y sus equipos también valen
    SELECT NULLIF(TRIM(c.ruc), '') INTO v_ruc FROM cliente c WHERE c.id_cliente = v_id_cliente;

    -- Etiqueta QR de TW (enlace corto): se reconoce si ya está vinculada a un equipo
    CALL SP_NormalizarQrMovil(p_codigo, v_clave);

    -- Primero entre los equipos del cliente de la OS (la coincidencia exacta gana sobre la que solo contiene el código)
    SELECT ec.id_equipo, ec.codigo_tw, ec.id_cliente, IF(ec.es_activo = 0 OR ec.estado = 'inactivo' OR ec.estado_operativo = 'evaluacion', 0, 1), ec.estado
    INTO   v_id_equipo, v_codigo_tw, v_id_cli_eq, v_activo, v_estado_eq
    FROM   equipo_cliente ec
    WHERE  ec.SoftDelete = 0
      AND  (ec.id_cliente = v_id_cliente OR ec.id_cliente IS NULL
            OR (v_ruc IS NOT NULL AND ec.id_cliente IN (SELECT c2.id_cliente FROM cliente c2 WHERE NULLIF(TRIM(c2.ruc), '') = v_ruc)))
      AND  (UPPER(ec.codigo_tw) = v_codigo OR UPPER(ec.codigo_cliente) = v_codigo OR UPPER(ec.num_serie) = v_codigo
            OR (CHAR_LENGTH(IFNULL(ec.codigo_tw, '')) >= 5 AND LOCATE(UPPER(ec.codigo_tw), v_codigo) > 0)
            OR (CHAR_LENGTH(IFNULL(ec.codigo_cliente, '')) >= 5 AND LOCATE(UPPER(ec.codigo_cliente), v_codigo) > 0)
            OR (v_clave IS NOT NULL AND ec.id_equipo IN (SELECT q.id_equipo FROM equipo_qr q WHERE q.clave = v_clave AND q.eliminado_en IS NULL)))
    ORDER BY (UPPER(ec.codigo_tw) = v_codigo OR UPPER(ec.codigo_cliente) = v_codigo OR UPPER(ec.num_serie) = v_codigo) DESC, ec.id_equipo
    LIMIT 1;

    IF v_id_equipo IS NULL THEN
        -- ¿Existe, pero es de otro cliente? Se dice de cuál es (y en qué OS vigente está) para que el técnico sepa por qué no se puede agregar
        SELECT ec.id_equipo, ec.codigo_tw, COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social)
        INTO   v_otro_id, v_otro_cod, v_otro_cli
        FROM   equipo_cliente ec
        LEFT JOIN cliente c ON c.id_cliente = ec.id_cliente
        WHERE  ec.SoftDelete = 0
          AND  (UPPER(ec.codigo_tw) = v_codigo OR UPPER(ec.codigo_cliente) = v_codigo OR UPPER(ec.num_serie) = v_codigo
                OR (v_clave IS NOT NULL AND ec.id_equipo IN (SELECT q.id_equipo FROM equipo_qr q WHERE q.clave = v_clave AND q.eliminado_en IS NULL)))
        ORDER BY ec.id_equipo
        LIMIT 1;
        IF v_otro_id IS NOT NULL THEN
            SELECT os.numero INTO v_otra_os
            FROM   os_equipo oe
            JOIN   orden_servicio os ON os.id_os = oe.id_os AND os.eliminado_en IS NULL AND os.estado NOT IN ('finalizada', 'anulada')
            WHERE  oe.id_equipo = v_otro_id AND oe.eliminado_en IS NULL AND oe.id_os <> p_id_os
            ORDER BY os.id_os DESC
            LIMIT 1;
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje,
                   CONCAT(IFNULL(v_otro_cod, 'Ese equipo'), ' pertenece a ', IFNULL(v_otro_cli, 'otro cliente'),
                          IF(v_otra_os IS NULL, '', CONCAT(' y está asignado a la ', v_otra_os)),
                          ': no se puede agregar a esta OS porque es de otro cliente.') AS Mensaje;
        ELSE
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'El código no corresponde a ningún equipo registrado de este cliente. Regístralo como equipo nuevo (NEW).' AS Mensaje;
        END IF;
        LEAVE proc;
    END IF;

    IF v_activo = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' está inactivo o en evaluación: no se puede agregar a la OS.') AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_estado_eq = 'borrador' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' está pendiente de validar en la intranet: aún no se puede agregar a otra OS.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Datos del equipo para mostrar en la confirmación de la app
    SELECT ec.marca, ec.modelo, ec.num_serie, ec.codigo_cliente, ec.ubicacion_especifica
    INTO   v_marca, v_modelo, v_serie, v_cod_cli, v_ubic
    FROM   equipo_cliente ec WHERE ec.id_equipo = v_id_equipo;

    -- Objetivo cuyo equipo ocupará el escaneado: el indicado por la app o, sin indicar, el primero sin iniciar (mismas reglas de visibilidad que SP_ArmarObjetivosMovil)
    IF v_visita IS NOT NULL THEN
        SET v_id_prog = v_visita;
    ELSE
        SELECT pr.id_programacion INTO v_id_prog
        FROM   programacion pr
        WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
        ORDER BY pr.id_programacion DESC LIMIT 1;
    END IF;
    SELECT COUNT(*) INTO v_n_prog FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.eliminado_en IS NULL;
    -- #4520: visita por cantidad mínima: el equipo agregado siempre queda en programacion_equipo de la visita, y los equipos pendientes por programar son objetivos
    IF v_visita IS NOT NULL AND EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = v_visita AND pm.equipos_minimos IS NOT NULL) THEN
        SET v_minimo = 1;
        SET v_n_prog = GREATEST(v_n_prog, 1);
    END IF;

    -- Con objetivo elegido, el escaneado no puede ser su equipo actual ni el de otro objetivo de la lista
    IF IFNULL(p_id_os_equipo_objetivo, 0) > 0 AND EXISTS (SELECT 1 FROM os_equipo oe
               WHERE oe.id_os = p_id_os AND oe.id_equipo = v_id_equipo AND oe.eliminado_en IS NULL
                 AND (v_n_prog = 0 OR oe.ingresado_en_campo = 1
                      OR (v_minimo = 1 AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1)
                      OR EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL))) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' ya es un objetivo de esta OS: escanea el equipo que lo va a reemplazar.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Si ya pidió cambiar un equipo por este, espera la respuesta (no se duplica la solicitud ni se agrega por otro lado)
    IF EXISTS (SELECT 1 FROM reemplazo_equipo_os r
               JOIN   os_equipo vo ON vo.id = r.id_os_equipo AND vo.eliminado_en IS NULL AND vo.id_equipo = r.id_equipo_anterior
                           AND IFNULL(vo.estado_ejecucion, 'pendiente') <> 'ejecutado'
               WHERE  r.id_os = p_id_os AND r.id_equipo_nuevo = v_id_equipo AND r.estado = 'pendiente' AND r.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' ya está en una solicitud de reemplazo pendiente: espera la respuesta de Jefatura.') AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT oe.id, oe.id_equipo, ec2.codigo_tw, LEFT(TRIM(CONCAT(IFNULL(ec2.marca, ''), ' ', IFNULL(ec2.modelo, ''))), 200)
    INTO   v_id_obj, v_id_equipo_obj, v_cod_obj, v_nom_obj
    FROM   os_equipo oe
    JOIN   equipo_cliente ec2 ON ec2.id_equipo = oe.id_equipo
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  IFNULL(oe.estado_ejecucion, 'pendiente') <> 'ejecutado'
      AND  NOT EXISTS (SELECT 1 FROM informe_tecnico it WHERE it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.generado_en IS NOT NULL AND it.eliminado_en IS NULL)
      AND  oe.id_equipo <> v_id_equipo
      AND  (IFNULL(p_id_os_equipo_objetivo, 0) = 0 OR oe.id = p_id_os_equipo_objetivo)
      AND  (v_n_prog = 0 OR oe.ingresado_en_campo = 1
            OR (v_minimo = 1 AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1)
            OR EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL))
      AND  (IFNULL(p_id_os_equipo_objetivo, 0) > 0
            OR (IFNULL(oe.estado_ejecucion, 'pendiente') = 'pendiente' AND NOT EXISTS (SELECT 1 FROM os_equipo_ingreso i WHERE i.id_os_equipo = oe.id)))
    ORDER BY EXISTS (SELECT 1 FROM reemplazo_equipo_os r
                     WHERE r.id_os_equipo = oe.id AND r.id_equipo_anterior = oe.id_equipo AND r.estado = 'pendiente' AND r.eliminado_en IS NULL),
             IFNULL(oe.orden, oe.id), oe.id
    LIMIT 1;
    IF IFNULL(p_id_os_equipo_objetivo, 0) > 0 AND v_id_obj IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Ese objetivo ya está finalizado o tiene su informe generado: no se puede cambiar su equipo.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF v_id_obj IS NOT NULL AND EXISTS (SELECT 1 FROM reemplazo_equipo_os r
                                        WHERE r.id_os_equipo = v_id_obj AND r.id_equipo_anterior = v_id_equipo_obj
                                          AND r.estado = 'pendiente' AND r.eliminado_en IS NULL) THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, CONCAT('Ya pediste reemplazar ', IFNULL(v_cod_obj, 'ese equipo'), ': espera la respuesta de Jefatura.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Solo verificar: el equipo es válido para esta OS pero NO se agrega hasta que el técnico confirme
    IF IFNULL(p_solo_verificar, 0) = 1 THEN
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' encontrado: confirma para agregarlo a la OS.') AS Mensaje;
        SELECT 0 AS id_os_equipo, v_id_equipo AS id_equipo, v_codigo_tw AS codigo_tw, v_marca AS marca, v_modelo AS modelo, v_serie AS num_serie,
               v_cod_cli AS codigo_cliente, v_ubic AS ubicacion, v_id_obj AS reemplaza_id_os_equipo, v_cod_obj AS reemplaza_codigo_tw, v_nom_obj AS reemplaza_nombre,
               IF(v_id_obj IS NULL, 0, 1) AS requiere_aprobacion;
        LEAVE proc;
    END IF;

    -- Reemplazo: NO se aplica aquí. Se crea la solicitud y Jefatura decide (SP_ResolverReemplazoEquipoMovil)
    IF v_id_obj IS NOT NULL THEN
        SELECT TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_tecnico FROM usuario WHERE id_usuario = p_id_usuario;
        SET v_area = (SELECT asr.area_usuario
                      FROM   orden_servicio os
                      JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                      JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                      JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                      WHERE  os.id_os = p_id_os LIMIT 1);

        INSERT INTO reemplazo_equipo_os (id_os, id_os_equipo, id_equipo_anterior, id_equipo_nuevo, id_tecnico, estado, area_destino, solicitado_en, creado_por)
        VALUES (p_id_os, v_id_obj, v_id_equipo_obj, v_id_equipo, p_id_usuario, 'pendiente', v_area, NOW(), p_id_usuario);
        SET v_id_sol = LAST_INSERT_ID();

        -- Destinatarios: la misma regla Área + Rol de las demás aprobaciones; si no hay nadie, los administradores
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        CALL SP_ArmarAprobadoresOsMovil(p_id_os);
        IF (SELECT COUNT(*) FROM tmp_aprobadores WHERE id_usuario <> p_id_usuario) = 0 THEN
            INSERT IGNORE INTO tmp_aprobadores (id_usuario)
            SELECT u.id_usuario FROM usuario u
            WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.rol_sistema IN ('administrador', 'admin');
        END IF;

        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        SELECT a.id_usuario, 5,
               CONCAT('Reemplazo de equipo por aprobar: ', v_numero_os),
               LEFT(CONCAT(v_tecnico, ' pide cambiar ', IFNULL(v_cod_obj, 'el equipo del objetivo'), ' por ', v_codigo_tw, ' en ', v_numero_os, ' (QR escaneado en campo).'), 3000),
               'orden_servicio', p_id_os, NOW(), p_id_usuario
        FROM   tmp_aprobadores a
        WHERE  a.id_usuario <> p_id_usuario;
        SET v_destinos = ROW_COUNT();
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        VALUES (p_id_usuario, 5, 'Solicitud de reemplazo enviada',
                LEFT(CONCAT(v_numero_os, ' · ', IFNULL(v_cod_obj, 'equipo del objetivo'), ' por ', v_codigo_tw, ' · esperando a Jefatura'), 3000),
                'orden_servicio', p_id_os, NOW(), p_id_usuario);

        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_equipo', v_id_obj, 'solicitar_reemplazo_equipo', v_cod_obj, v_codigo_tw,
                LEFT(CONCAT('El técnico pide reemplazar ', IFNULL(v_cod_obj, 'el equipo'), ' por ', v_codigo_tw, ' en ', v_numero_os), 300),
                p_id_usuario, NOW(), JSON_OBJECT('id_solicitud', v_id_sol, 'id_os', p_id_os, 'notificados', v_destinos));
        COMMIT;

        SELECT 2 AS IdTipoMensaje,
               IF(v_destinos > 0,
                  CONCAT('Solicitud enviada a Jefatura: ', v_codigo_tw, ' ocupará el lugar de ', IFNULL(v_cod_obj, 'ese equipo'), ' cuando la aprueben.'),
                  'Solicitud registrada, pero no hay un encargado activo para avisar: comunícalo a tu jefe.') AS Mensaje;
        SELECT v_id_obj AS id_os_equipo, v_id_equipo AS id_equipo, v_codigo_tw AS codigo_tw, v_marca AS marca, v_modelo AS modelo, v_serie AS num_serie,
               v_cod_cli AS codigo_cliente, v_ubic AS ubicacion, v_id_obj AS reemplaza_id_os_equipo, v_cod_obj AS reemplaza_codigo_tw, v_nom_obj AS reemplaza_nombre,
               1 AS requiere_aprobacion;
        LEAVE proc;
    END IF;

    -- Si el equipo ya tiene fila en la OS pero la lista de objetivos no lo mostraba (SP_ArmarObjetivosMovil solo muestra los de la programación o los
    -- registrados en campo), se deja visible. Si el técnico llegó aquí es porque la búsqueda en la lista no lo encontró.
    SELECT oe.id INTO v_id_oe FROM os_equipo oe WHERE oe.id_os = p_id_os AND oe.id_equipo = v_id_equipo AND oe.eliminado_en IS NULL LIMIT 1;
    IF v_id_oe IS NOT NULL THEN
        UPDATE os_equipo SET ingresado_en_campo = 1 WHERE id = v_id_oe;
        -- Por visitas: el equipo queda en la visita (si la visita eligió equipos)
        IF v_visita IS NOT NULL AND v_n_prog > 0
           AND NOT EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_visita AND pe.id_equipo = v_id_equipo AND pe.eliminado_en IS NULL) THEN
            INSERT INTO programacion_equipo (id_programacion, id_equipo, creado_por) VALUES (v_visita, v_id_equipo, p_id_usuario);
        END IF;
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_equipo', v_id_oe, 'agregar_equipo_existente', NULL, 'por iniciar',
                LEFT(CONCAT('Equipo ', v_codigo_tw, ' agregado desde campo (QR) a ', v_numero_os), 300),
                p_id_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'id_equipo', v_id_equipo, 'codigo_tw', v_codigo_tw, 'ya_estaba_en_la_os', TRUE));
        COMMIT;
        SELECT 2 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' agregado a la lista de la OS.') AS Mensaje;
        SELECT v_id_oe AS id_os_equipo, v_id_equipo AS id_equipo, v_codigo_tw AS codigo_tw, v_marca AS marca, v_modelo AS modelo, v_serie AS num_serie,
               v_cod_cli AS codigo_cliente, v_ubic AS ubicacion, NULL AS reemplaza_id_os_equipo, NULL AS reemplaza_codigo_tw, NULL AS reemplaza_nombre, 0 AS requiere_aprobacion;
        LEAVE proc;
    END IF;

    SELECT oe.id_tipo_intervencion INTO v_tipo_interv
    FROM   os_equipo oe
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL AND oe.id_tipo_intervencion IS NOT NULL
    ORDER BY oe.id LIMIT 1;
    SELECT IFNULL(MAX(IFNULL(oe.orden, oe.id)), 0) + 1 INTO v_orden
    FROM   os_equipo oe WHERE oe.id_os = p_id_os AND oe.eliminado_en IS NULL;

    INSERT INTO os_equipo (id_os, id_equipo, id_tipo_intervencion, orden, ingresado_en_campo, estado_ejecucion, creado_por)
    VALUES (p_id_os, v_id_equipo, v_tipo_interv, v_orden, 1, 'pendiente', p_id_usuario);
    SET v_id_oe = LAST_INSERT_ID();

    -- Por visitas: el equipo queda en la visita (si la visita eligió equipos)
    IF v_visita IS NOT NULL AND v_n_prog > 0 THEN
        INSERT INTO programacion_equipo (id_programacion, id_equipo, creado_por) VALUES (v_visita, v_id_equipo, p_id_usuario);
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('os_equipo', v_id_oe, 'agregar_equipo_existente', NULL, 'por iniciar',
            LEFT(CONCAT('Equipo ', v_codigo_tw, ' agregado desde campo (QR) a ', v_numero_os), 300),
            p_id_usuario, NOW(),
            JSON_OBJECT('id_os', p_id_os, 'id_equipo', v_id_equipo, 'codigo_tw', v_codigo_tw));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' agregado a la lista de la OS.') AS Mensaje;
    SELECT v_id_oe AS id_os_equipo, v_id_equipo AS id_equipo, v_codigo_tw AS codigo_tw, v_marca AS marca, v_modelo AS modelo, v_serie AS num_serie,
           v_cod_cli AS codigo_cliente, v_ubic AS ubicacion, NULL AS reemplaza_id_os_equipo, NULL AS reemplaza_codigo_tw, NULL AS reemplaza_nombre, 0 AS requiere_aprobacion;
END$$

DELIMITER ;

-- ============================================================
-- SP_RegistrarEquipoNuevoMovil  (App Mobile HU-07 — "Equipo nuevo (NEW)" · escritura)
-- El técnico registra en campo un equipo que no está en la lista de la O/S ("Registrar y seleccionar").
--   - El técnico sale del token; la OS debe ser suya. Hard Stop (HU-06): solo con la llegada registrada y la OS en curso (SP_EvaluarCampoMovil).
--   - Obligatorios: N/S, código del cliente, marca (del catálogo MARCA_SUMINISTRO), modelo, tipo de equipo (suministro activo de clase
--     equipo / instrumento / pesa), ubicación y la foto de la placa (solo cámara; la valida y guarda el back antes de llamar a este SP).
--   - El cliente y la sede salen de la OS. La clasificación sale de la clase del suministro.
--   - Si el equipo YA existe en el maestro del cliente (mismo N/S + marca + modelo) NO se duplica: se agrega a esta O/S como objetivo
--     (ya_existia = 1, la foto no se usa). Si ya está en la lista de esta O/S: no se agrega otra vez (responde cuál es), salvo que lo haya
--     registrado el mismo técnico en esta O/S (reintento de la app): responde éxito con el ya registrado (ya_registrado = 1).
--   - Equipo creado: equipo_cliente en estado 'borrador' (pendiente de aprobación de la intranet) con COD TW PROVISIONAL "NEW-000123";
--     la intranet asigna el COD TW definitivo (EQ-TW-AAAA-NNNN) al aprobar el registro. Queda marcado registrado_en_campo, con la O/S y la
--     foto de la placa. El objetivo (os_equipo) queda con ingresado_en_campo = 1 y el mismo tipo de intervención que los demás de la O/S.
--   - Avisa por notificación a los supervisores/administradores del área del técnico y a su jefe (jefe_<área>); si no hay, a los administradores.
--   - Deja el registro en auditoria_evento (equipo_cliente y os_equipo).
--   - p_capacidad, p_division_d, p_division_e (opcionales, "30 kg" / "5 g"): capacidad máxima, división de escala (d) y de verificación (e) del equipo que se crea.
--   - p_id_os_equipo_objetivo (opcional): el equipo va dirigido a ESE objetivo de la O/S. No se agrega a la lista: se crea la solicitud de reemplazo y Jefatura
--     decide (SP_ResolverReemplazoEquipoMovil), igual que al escanear un QR. Vale cualquier objetivo que no esté finalizado ni tenga informe generado.
-- Resultados: 1 mensaje; 2 (id_os_equipo, id_equipo, codigo_tw, ya_existia, ya_registrado, foto_guardada, notificados, requiere_aprobacion).
--   foto_guardada = 1 solo si el equipo se creó con esa foto (si no, el back borra el archivo).
-- Programación parcial (FN_OsPorVisitas = 1): p_id_programacion = la visita (sin valor, la del técnico de hoy). El Hard Stop es el de esa visita y
--   el equipo queda también en programacion_equipo de la visita (si la visita eligió equipos), para que la visita lo cuente.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_RegistrarEquipoNuevoMovil;

DELIMITER $$

CREATE PROCEDURE SP_RegistrarEquipoNuevoMovil(
    IN p_id_usuario     BIGINT,
    IN p_id_os          BIGINT,
    IN p_num_serie      VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_codigo_cliente VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_marca          VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_modelo         VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_suministro  BIGINT,
    IN p_ubicacion      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_foto_placa     VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_programacion BIGINT,
    IN p_id_os_equipo_objetivo BIGINT,
    IN p_capacidad      VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_division_d     VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_division_e     VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_visita      BIGINT DEFAULT NULL;
    DECLARE v_visita_msg  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_serie       VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_codigo_cli  VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_marca       VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_modelo      VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_marca_cat   VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ubicacion   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_numero_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_cliente  BIGINT;
    DECLARE v_id_sede     BIGINT;
    DECLARE v_salida_utc  DATETIME;
    DECLARE v_llegada_utc DATETIME;
    DECLARE v_habilitado  TINYINT;
    DECLARE v_motivo_no   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase       VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_equipo   BIGINT DEFAULT NULL;
    DECLARE v_codigo_tw   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_oe       BIGINT DEFAULT NULL;
    DECLARE v_oe_campo    TINYINT DEFAULT 0;
    DECLARE v_oe_orden    INT DEFAULT NULL;
    DECLARE v_oe_usuario  BIGINT DEFAULT NULL;
    DECLARE v_ya_existia  TINYINT DEFAULT 0;
    DECLARE v_ya_reg      TINYINT DEFAULT 0;
    DECLARE v_foto_ok     TINYINT DEFAULT 0;
    DECLARE v_tipo_interv INT DEFAULT NULL;
    DECLARE v_orden       INT DEFAULT 1;
    DECLARE v_area        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_login       VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_nombre_tec  VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_texto       VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_notif       INT DEFAULT 0;
    DECLARE v_cap         VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_d           VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_e           VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_objetivo    BIGINT DEFAULT 0;
    DECLARE v_id_obj      BIGINT DEFAULT NULL;
    DECLARE v_id_equipo_obj BIGINT DEFAULT NULL;
    DECLARE v_cod_obj     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_sol      BIGINT DEFAULT NULL;
    DECLARE v_area_os     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_destinos    INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_serie      = TRIM(IFNULL(p_num_serie, ''));
    SET v_codigo_cli = TRIM(IFNULL(p_codigo_cliente, ''));
    SET v_marca      = TRIM(IFNULL(p_marca, ''));
    SET v_modelo     = TRIM(IFNULL(p_modelo, ''));
    SET v_ubicacion  = TRIM(IFNULL(p_ubicacion, ''));

    IF v_serie = '' THEN
        SELECT 1 AS IdTipoMensaje, 'Ingresa el N/S del equipo.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_codigo_cli = '' THEN
        SELECT 1 AS IdTipoMensaje, 'Ingresa el código del equipo.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_marca = '' THEN
        SELECT 1 AS IdTipoMensaje, 'Selecciona la marca.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_modelo = '' THEN
        SELECT 1 AS IdTipoMensaje, 'Ingresa el modelo.' AS Mensaje; LEAVE proc;
    END IF;
    IF IFNULL(p_id_suministro, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Selecciona el tipo de equipo.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_ubicacion = '' THEN
        SELECT 1 AS IdTipoMensaje, 'Ingresa la ubicación del equipo.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(p_num_serie, '')) > 80 OR CHAR_LENGTH(IFNULL(p_codigo_cliente, '')) > 80
       OR CHAR_LENGTH(IFNULL(p_modelo, '')) > 80 OR CHAR_LENGTH(IFNULL(p_ubicacion, '')) > 200 THEN
        SELECT 1 AS IdTipoMensaje, 'Algún dato supera el largo permitido (N/S, código y modelo: 80; ubicación: 200).' AS Mensaje; LEAVE proc;
    END IF;
    IF NULLIF(TRIM(IFNULL(p_foto_placa, '')), '') IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Toma la foto de la placa del equipo (solo cámara).' AS Mensaje; LEAVE proc;
    END IF;

    SET v_objetivo = IFNULL(p_id_os_equipo_objetivo, 0);
    SET v_cap = NULLIF(TRIM(IFNULL(p_capacidad, '')), '');
    SET v_d   = NULLIF(TRIM(IFNULL(p_division_d, '')), '');
    SET v_e   = NULLIF(TRIM(IFNULL(p_division_e, '')), '');
    IF (v_cap IS NOT NULL AND NOT REGEXP_LIKE(v_cap, '^[0-9]+([.][0-9]+)? (mg|g|kg|t)$'))
       OR (v_d IS NOT NULL AND NOT REGEXP_LIKE(v_d, '^[0-9]+([.][0-9]+)? (mg|g|kg|t)$'))
       OR (v_e IS NOT NULL AND NOT REGEXP_LIKE(v_e, '^[0-9]+([.][0-9]+)? (mg|g|kg|t)$')) THEN
        SELECT 1 AS IdTipoMensaje, 'Revisa la capacidad, d y e: cada una es un número con su unidad (mg, g, kg o t).' AS Mensaje; LEAVE proc;
    END IF;

    -- La marca debe ser una del catálogo (se guarda con el nombre del catálogo)
    SELECT t.String1 INTO v_marca_cat
    FROM   tabla_maestra t
    WHERE  t.Descripcion = 'MARCA_SUMINISTRO' AND t.IdEmpresa = 1 AND t.eliminado_en IS NULL AND t.String1 = v_marca
    LIMIT 1;
    IF v_marca_cat IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La marca no está en el catálogo: elige una de la lista.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_marca = v_marca_cat;

    -- El tipo de equipo es un suministro activo de clase equipo / instrumento / pesa
    SELECT su.clase INTO v_clase
    FROM   suministros su
    WHERE  su.id_suministro = p_id_suministro AND su.eliminado_en IS NULL AND su.estado = 'activo' AND su.clase IN ('equipo', 'instrumento', 'pesa');
    IF v_clase IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El tipo de equipo elegido no existe o no está activo.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    -- La OS debe ser del técnico del token (se bloquea la fila: dos envíos seguidos no se pisan)
    SELECT os.estado, os.numero, os.id_cliente, os.id_sede INTO v_estado_os, v_numero_os, v_id_cliente, v_id_sede
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op
                       WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
    FOR UPDATE;
    IF v_estado_os IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    -- Visita (programación parcial)
    SET v_visita = p_id_programacion;
    CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 0, 0, v_visita, v_visita_msg);
    IF v_visita_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_visita_msg AS Mensaje; LEAVE proc;
    END IF;

    -- Hard Stop (HU-06): una sola vez, en SP_EvaluarCampoMovil
    SET @tw_prog_movil = v_visita;
    CALL SP_EvaluarCampoMovil(p_id_os, v_estado_os, v_salida_utc, v_llegada_utc, v_habilitado, v_motivo_no);
    SET @tw_prog_movil = NULL;
    IF v_habilitado = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_motivo_no AS Mensaje; LEAVE proc;
    END IF;

    SELECT u.correo, u.area, TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_login, v_area, v_nombre_tec
    FROM   usuario u WHERE u.id_usuario = p_id_usuario LIMIT 1;

    -- ¿El equipo ya existe en el maestro del cliente? (misma regla que SP_GuardarEquipoCliente: serie + marca + modelo)
    SELECT ec.id_equipo, ec.codigo_tw INTO v_id_equipo, v_codigo_tw
    FROM   equipo_cliente ec
    WHERE  ec.id_cliente = v_id_cliente AND ec.SoftDelete = 0
      AND  ec.num_serie = v_serie AND ec.marca = v_marca AND ec.modelo = v_modelo
    ORDER BY ec.id_equipo LIMIT 1;

    IF v_id_equipo IS NOT NULL THEN
        SET v_ya_existia = 1;
        SELECT oe.id, oe.ingresado_en_campo, oe.orden, oe.creado_por INTO v_id_oe, v_oe_campo, v_oe_orden, v_oe_usuario
        FROM   os_equipo oe
        WHERE  oe.id_os = p_id_os AND oe.id_equipo = v_id_equipo AND oe.eliminado_en IS NULL
        LIMIT 1;

        IF v_id_oe IS NOT NULL THEN
            IF v_oe_campo = 1 AND v_oe_usuario = p_id_usuario THEN
                -- Reintento de la app: ya lo registró este técnico en esta O/S
                SET v_ya_reg = 1;
            ELSE
                ROLLBACK;
                SELECT 1 AS IdTipoMensaje,
                       CONCAT('Este equipo ya está en la lista de la O/S (', v_codigo_tw, '): búscalo y selecciónalo.') AS Mensaje;
                LEAVE proc;
            END IF;
        END IF;
    END IF;

    IF v_id_equipo IS NOT NULL AND v_ya_reg = 0 THEN
        -- Reintento de la app: la solicitud para ese objetivo ya se envió
        SELECT r.id_os_equipo INTO v_id_obj
        FROM   reemplazo_equipo_os r
        JOIN   os_equipo vo ON vo.id = r.id_os_equipo AND vo.eliminado_en IS NULL AND vo.id_equipo = r.id_equipo_anterior
        WHERE  r.id_os = p_id_os AND r.id_equipo_nuevo = v_id_equipo AND r.estado = 'pendiente' AND r.eliminado_en IS NULL
        LIMIT 1;
        IF v_id_obj IS NOT NULL THEN
            ROLLBACK;
            IF v_id_obj = v_objetivo THEN
                SELECT 2 AS IdTipoMensaje, 'Ya enviaste la solicitud para este equipo: espera la respuesta de Jefatura.' AS Mensaje;
                SELECT v_id_obj AS id_os_equipo, v_id_equipo AS id_equipo, v_codigo_tw AS codigo_tw, 1 AS ya_existia, 1 AS ya_registrado,
                       0 AS foto_guardada, 0 AS notificados, 1 AS requiere_aprobacion;
            ELSE
                SELECT 1 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' ya está en una solicitud de reemplazo pendiente: espera la respuesta de Jefatura.') AS Mensaje;
            END IF;
            LEAVE proc;
        END IF;
    END IF;

    IF v_objetivo > 0 AND v_ya_reg = 0 THEN
        IF v_id_equipo IS NOT NULL AND EXISTS (SELECT 1 FROM equipo_cliente ec WHERE ec.id_equipo = v_id_equipo
                AND (ec.es_activo = 0 OR ec.estado = 'inactivo' OR ec.estado_operativo = 'evaluacion'
                     OR (ec.estado = 'borrador' AND NOT (IFNULL(ec.registrado_en_campo, 0) = 1 AND IFNULL(ec.id_os_registro, 0) = p_id_os)))) THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT(v_codigo_tw, ' está inactivo, en evaluación o pendiente de validar: no puede ocupar el lugar de otro equipo.') AS Mensaje;
            LEAVE proc;
        END IF;

        SELECT oe.id, oe.id_equipo, ec2.codigo_tw INTO v_id_obj, v_id_equipo_obj, v_cod_obj
        FROM   os_equipo oe
        JOIN   equipo_cliente ec2 ON ec2.id_equipo = oe.id_equipo
        WHERE  oe.id = v_objetivo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
          AND  IFNULL(oe.estado_ejecucion, 'pendiente') <> 'ejecutado'
          AND  NOT EXISTS (SELECT 1 FROM informe_tecnico it WHERE it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.generado_en IS NOT NULL AND it.eliminado_en IS NULL)
        LIMIT 1;
        IF v_id_obj IS NULL THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'Ese objetivo ya está finalizado o tiene su informe generado: elige otro.' AS Mensaje;
            LEAVE proc;
        END IF;
        IF EXISTS (SELECT 1 FROM reemplazo_equipo_os r
                   WHERE r.id_os_equipo = v_id_obj AND r.id_equipo_anterior = v_id_equipo_obj AND r.estado = 'pendiente' AND r.eliminado_en IS NULL) THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT('Ya pediste reemplazar ', IFNULL(v_cod_obj, 'ese equipo'), ': espera la respuesta de Jefatura.') AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    IF v_ya_reg = 0 THEN
        -- Mismo tipo de intervención que los demás objetivos de la O/S (la intranet lo puede cambiar); el orden va al final
        SELECT oe.id_tipo_intervencion INTO v_tipo_interv
        FROM   os_equipo oe
        WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL AND oe.id_tipo_intervencion IS NOT NULL
        ORDER BY oe.id LIMIT 1;
        SELECT IFNULL(MAX(IFNULL(oe.orden, oe.id)), 0) + 1 INTO v_orden
        FROM   os_equipo oe WHERE oe.id_os = p_id_os AND oe.eliminado_en IS NULL;

        IF v_id_equipo IS NULL THEN
            -- COD TW provisional (único): la intranet asigna el definitivo al aprobar el registro
            INSERT INTO equipo_cliente (
                codigo_tw, num_serie, id_cliente, id_sede, codigo_cliente, clasificacion, marca, modelo, ubicacion_especifica,
                es_pre_revisado, bloqueado_para_servicios, id_suministro, estado_operativo, es_activo, estado,
                alcance_maximo, division_minima, division_verif, division_verif_igual,
                usuario_registro, SoftDelete, UsuCre, FchCre, registrado_en_campo, id_os_registro, foto_placa_url)
            VALUES (
                CONCAT('NEW-', UUID_SHORT()), v_serie, v_id_cliente, v_id_sede, v_codigo_cli, v_clase, v_marca, v_modelo, v_ubicacion,
                0, 0, p_id_suministro, NULL, 1, 'borrador',
                v_cap, v_d, v_e, IF(v_e IS NULL OR v_e <=> v_d, 1, 0),
                v_login, 0, v_login, NOW(), 1, p_id_os, TRIM(p_foto_placa));
            SET v_id_equipo = LAST_INSERT_ID();
            SET v_codigo_tw = CONCAT('NEW-', LPAD(v_id_equipo, 6, '0'));
            UPDATE equipo_cliente SET codigo_tw = v_codigo_tw WHERE id_equipo = v_id_equipo;
            SET v_foto_ok = 1;
        END IF;

        IF v_objetivo > 0 THEN
            -- Va dirigido a un objetivo: la O/S no cambia todavía, se pide el reemplazo a Jefatura
            SET v_id_oe = v_id_obj;
            SET v_area_os = (SELECT asr.area_usuario
                             FROM   orden_servicio os
                             JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                             JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                             JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                             WHERE  os.id_os = p_id_os LIMIT 1);
            INSERT INTO reemplazo_equipo_os (id_os, id_os_equipo, id_equipo_anterior, id_equipo_nuevo, id_tecnico, estado, area_destino, solicitado_en, creado_por)
            VALUES (p_id_os, v_id_obj, v_id_equipo_obj, v_id_equipo, p_id_usuario, 'pendiente', v_area_os, NOW(), p_id_usuario);
            SET v_id_sol = LAST_INSERT_ID();

            DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
            CALL SP_ArmarAprobadoresOsMovil(p_id_os);
            IF (SELECT COUNT(*) FROM tmp_aprobadores WHERE id_usuario <> p_id_usuario) = 0 THEN
                INSERT IGNORE INTO tmp_aprobadores (id_usuario)
                SELECT u.id_usuario FROM usuario u
                WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.rol_sistema IN ('administrador', 'admin');
            END IF;
            INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
            SELECT a.id_usuario, 5,
                   CONCAT('Reemplazo de equipo por aprobar: ', v_numero_os),
                   LEFT(CONCAT(v_nombre_tec, ' pide cambiar ', IFNULL(v_cod_obj, 'el equipo del objetivo'), ' por ', v_codigo_tw, ' en ', v_numero_os, ' (equipo ingresado manualmente en campo).'), 3000),
                   'orden_servicio', p_id_os, NOW(), p_id_usuario
            FROM   tmp_aprobadores a
            WHERE  a.id_usuario <> p_id_usuario;
            SET v_destinos = ROW_COUNT();
            DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;

            INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
            VALUES (p_id_usuario, 5, 'Solicitud de reemplazo enviada',
                    LEFT(CONCAT(v_numero_os, ' · ', IFNULL(v_cod_obj, 'equipo del objetivo'), ' por ', v_codigo_tw, ' · esperando a Jefatura'), 3000),
                    'orden_servicio', p_id_os, NOW(), p_id_usuario);

            INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
            VALUES ('os_equipo', v_id_obj, 'solicitar_reemplazo_equipo', v_cod_obj, v_codigo_tw,
                    LEFT(CONCAT('El técnico pide reemplazar ', IFNULL(v_cod_obj, 'el equipo'), ' por ', v_codigo_tw, ' en ', v_numero_os), 300),
                    p_id_usuario, NOW(), JSON_OBJECT('id_solicitud', v_id_sol, 'id_os', p_id_os, 'notificados', v_destinos));
        ELSE
            INSERT INTO os_equipo (id_os, id_equipo, id_tipo_intervencion, orden, ingresado_en_campo, estado_ejecucion, creado_por)
            VALUES (p_id_os, v_id_equipo, v_tipo_interv, v_orden, 1, 'pendiente', p_id_usuario);
            SET v_id_oe = LAST_INSERT_ID();

            -- Por visitas: el equipo queda en la visita (si la visita eligió equipos)
            -- #4520: en una visita por cantidad mínima (programacion.equipos_minimos) siempre queda en la visita
            IF v_visita IS NOT NULL
               AND (EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_visita AND pe.eliminado_en IS NULL)
                    OR EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = v_visita AND pm.equipos_minimos IS NOT NULL))
               AND NOT EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_visita AND pe.id_equipo = v_id_equipo AND pe.eliminado_en IS NULL) THEN
                INSERT INTO programacion_equipo (id_programacion, id_equipo, creado_por) VALUES (v_visita, v_id_equipo, p_id_usuario);
            END IF;

            INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
            VALUES ('os_equipo', v_id_oe, 'registrar_equipo_campo', NULL, 'por iniciar',
                    LEFT(CONCAT(IF(v_ya_existia = 1, 'Equipo ya registrado agregado desde campo a ', 'Equipo nuevo registrado desde campo en '), v_numero_os,
                                ': N/S ', v_serie, ' · ', v_marca, ' ', v_modelo, ' · ', v_ubicacion), 900),
                    p_id_usuario, NOW(),
                    JSON_OBJECT('id_os', p_id_os, 'id_equipo', v_id_equipo, 'codigo_tw', v_codigo_tw, 'ya_existia', v_ya_existia = 1));
        END IF;

        IF v_ya_existia = 0 THEN
            INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
            VALUES ('equipo_cliente', v_id_equipo, 'registrar_equipo_campo', NULL, 'borrador',
                    LEFT(CONCAT('Registrado desde la app móvil en ', v_numero_os, ' por ', v_nombre_tec, ': pendiente de aprobación (COD TW provisional ', v_codigo_tw, ').'), 900),
                    p_id_usuario, NOW(),
                    JSON_OBJECT('id_os', p_id_os, 'num_serie', v_serie, 'marca', v_marca, 'modelo', v_modelo, 'id_suministro', p_id_suministro));

            -- Aviso para aprobar el registro: supervisores/administradores del área del técnico y su jefe; si no hay, administradores
            SET v_texto = LEFT(CONCAT(v_nombre_tec, ' registró un equipo nuevo en la O/S ', v_numero_os, ' (N/S ', v_serie, ' · ', v_marca, ' ', v_modelo,
                                      '). Falta aprobar el registro y asignar su COD TW.'), 500);
            -- Regla Área + Rol (SP_ArmarAprobadoresOsMovil)
            CALL SP_ArmarAprobadoresOsMovil(p_id_os);
            INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
            SELECT a.id_usuario, 5, 'Equipo nuevo por aprobar', v_texto, 'equipo_cliente', v_id_equipo, NOW(), p_id_usuario
            FROM   tmp_aprobadores a
            WHERE  a.id_usuario <> p_id_usuario;
            SET v_notif = ROW_COUNT();
            DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
            IF v_notif = 0 THEN
                INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
                SELECT u.id_usuario, 5, 'Equipo nuevo por aprobar', v_texto, 'equipo_cliente', v_id_equipo, NOW(), p_id_usuario
                FROM   usuario u
                WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_usuario
                  AND  u.rol_sistema IN ('administrador', 'admin');
                SET v_notif = ROW_COUNT();
            END IF;
        END IF;
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           CASE WHEN v_ya_reg = 1 THEN 'Ya registraste este equipo.'
                WHEN v_id_sol IS NOT NULL AND v_destinos > 0 THEN CONCAT('Solicitud enviada a Jefatura: ', v_codigo_tw, ' ocupará el lugar de ', IFNULL(v_cod_obj, 'ese equipo'), ' cuando la aprueben.')
                WHEN v_id_sol IS NOT NULL THEN 'Solicitud registrada, pero no hay un encargado activo para avisar: comunícalo a tu jefe.'
                WHEN v_ya_existia = 1 THEN 'El equipo ya estaba registrado en el sistema: se agregó a esta O/S.'
                ELSE 'Equipo registrado. El COD TW lo asigna la intranet al aprobar el registro.' END AS Mensaje;
    SELECT v_id_oe AS id_os_equipo, v_id_equipo AS id_equipo, v_codigo_tw AS codigo_tw, v_ya_existia AS ya_existia, v_ya_reg AS ya_registrado,
           v_foto_ok AS foto_guardada, v_notif AS notificados, IF(v_id_sol IS NULL, 0, 1) AS requiere_aprobacion;
END$$

DELIMITER ;

-- ============================================================
-- SP_ArmarFirmasOsMovil  (App Mobile HU-17 — apoyo, NO es un endpoint)
-- Arma, UNA sola vez, el estado de firmas de los informes técnicos de una OS en dos tablas temporales (quien la llame debe terminar con
-- DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf, tmp_fm_resp):
--   tmp_fm_inf  : un informe por objetivo de la OS (os_equipo visible, con equipo): numero_informe, equipo, código, completo (informe GENERADO — HU-15/HU-16 — y con el
--                 responsable "Quién atiende en planta"), motivo del INCOMPLETO, responsable (nombre, cargo, teléfono), clave y si está firmado.
--   tmp_fm_resp : quién firma cada informe completo (clave = MD5 de nombre, cargo y N° interno del informe: cada informe tiene SU firma y uno nuevo nace pendiente), su firma
--                 (dispositivo / fisico / ausente), la hora, los trazos y si está "resuelto" (firmado, o cliente ausente con el plazo de aceptación tácita vencido).
--   Aceptación tácita: plazo = FIRMA_ACEPTACION_TACITA_HORAS (48 por defecto) desde que se generó el PRIMER informe (informe_tecnico.generado_en, UTC);
--   p_segundos = lo que queda (0 si ya venció; NULL si no hay informes generados).
--   Listo (p_listo = 1) = hay informes, TODOS completos y TODOS los responsables resueltos.
-- p_id_programacion (programación parcial, conformidad por visita): NULL = toda la OS (como siempre). Con valor = solo los objetivos de esa
--   visita (equipos de programacion_equipo de esa programación; si la programación no eligió equipos, todos los objetivos visibles de la OS).
-- Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ArmarFirmasOsMovil;

DELIMITER $$

CREATE PROCEDURE SP_ArmarFirmasOsMovil(
    IN  p_id_os    BIGINT,
    IN  p_id_programacion BIGINT,
    OUT p_horas    INT,
    OUT p_vence    DATETIME,
    OUT p_segundos INT,
    OUT p_n_inf    INT,
    OUT p_n_comp   INT,
    OUT p_n_firm   INT,
    OUT p_n_resp   INT,
    OUT p_n_ok     INT,
    OUT p_listo    TINYINT
)
BEGIN
    DECLARE v_primero DATETIME DEFAULT NULL;
    DECLARE v_ahora   DATETIME DEFAULT UTC_TIMESTAMP();

    SELECT IFNULL(MAX(m.Num2), 48) INTO p_horas
    FROM   tabla_maestra m WHERE m.Descripcion = 'PARAMETRO_PROGRAMACION' AND m.String2 = 'FIRMA_ACEPTACION_TACITA_HORAS' AND m.eliminado_en IS NULL;
    IF p_horas < 1 OR p_horas > 720 THEN SET p_horas = 48; END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    CREATE TEMPORARY TABLE tmp_fm_inf (
        n              INT NOT NULL AUTO_INCREMENT,
        id_os_equipo   BIGINT,
        id_equipo      BIGINT,
        id_informe     BIGINT NULL,
        numero_informe VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        equipo         VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        codigo_equipo  VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        completo       TINYINT NOT NULL DEFAULT 0,
        motivo         VARCHAR(160) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        resp_nombre    VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        resp_cargo     VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        resp_telefono  VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        clave          CHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        generado_en    DATETIME NULL,
        firmado        TINYINT NOT NULL DEFAULT 0,
        PRIMARY KEY (n)
    );

    INSERT INTO tmp_fm_inf (id_os_equipo, id_equipo, id_informe, numero_informe, equipo, codigo_equipo, completo, motivo, resp_nombre, resp_cargo, resp_telefono, clave, generado_en)
    SELECT oe.id, oe.id_equipo, it.id_informe, it.numero_informe,
           LEFT(COALESCE(NULLIF(TRIM(su.descripcion), ''), ec.clasificacion), 200), COALESCE(NULLIF(ec.codigo_cliente, ''), ec.codigo_tw),
           IF(it.id_informe IS NOT NULL AND COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), NULLIF(TRIM(cc.nombres), '')) IS NOT NULL, 1, 0),
           CASE WHEN it.id_informe IS NULL THEN 'Falta finalizar el trabajo en el equipo'
                WHEN COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), NULLIF(TRIM(cc.nombres), '')) IS NULL THEN 'Falta «Quién atiende en planta» en la cabecera del informe'
                ELSE NULL END,
           -- «Quién atiende en planta»: lo guardado en la cabecera o, si el técnico no lo tocó, el contacto de la OS (lo mismo que muestra la pestaña Datos)
           COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), NULLIF(TRIM(cc.nombres), '')),
           IF(NULLIF(TRIM(it.responsable_nombre), '') IS NULL, NULLIF(TRIM(cc.cargo), ''), NULLIF(TRIM(it.responsable_cargo), '')),
           IF(NULLIF(TRIM(it.responsable_nombre), '') IS NULL, NULLIF(TRIM(cc.telefono_movil), ''), NULLIF(TRIM(it.responsable_telefono), '')),
           IF(it.id_informe IS NOT NULL AND COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), NULLIF(TRIM(cc.nombres), '')) IS NOT NULL,
              MD5(CONCAT(LOWER(TRIM(COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), cc.nombres))), '|',
                         LOWER(TRIM(IFNULL(IF(NULLIF(TRIM(it.responsable_nombre), '') IS NULL, cc.cargo, it.responsable_cargo), ''))), '|', it.id_informe)), NULL),
           it.generado_en
    FROM   os_equipo oe
    JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
    JOIN   orden_servicio osr ON osr.id_os = oe.id_os
    LEFT JOIN contacto_cliente cc ON cc.id_contacto = osr.id_contacto AND cc.SoftDelete = 0
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro
    LEFT JOIN informe_tecnico it ON it.id_informe = (SELECT MAX(x.id_informe) FROM informe_tecnico x
                                                     WHERE x.id_os = oe.id_os AND x.id_equipo = oe.id_equipo AND x.eliminado_en IS NULL AND x.generado_en IS NOT NULL)
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL AND oe.id_equipo IS NOT NULL
      -- un informe por objetivo (los mismos equipos que ve el técnico), no por cada fila oculta. Por visita: los equipos de esa programación
      AND  ((p_id_programacion IS NULL AND EXISTS (SELECT 1 FROM vw_objetivo_visible vv WHERE vv.id_os_equipo = oe.id))
            OR (p_id_programacion IS NOT NULL
                AND (EXISTS (SELECT 1 FROM programacion_equipo pe
                             WHERE pe.id_programacion = p_id_programacion AND pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL)
                     -- #4520: una visita por cantidad mínima sin equipos tomados no tiene informes (no cae a "todos los de la OS")
                     OR (NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                                     WHERE pe.id_programacion = p_id_programacion AND pe.eliminado_en IS NULL)
                         AND NOT EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = p_id_programacion AND pm.equipos_minimos IS NOT NULL)
                         AND EXISTS (SELECT 1 FROM vw_objetivo_visible vv WHERE vv.id_os_equipo = oe.id)))))
    ORDER BY oe.id;

    -- Aceptación tácita: desde el primer informe generado
    SELECT MIN(i.generado_en) INTO v_primero FROM tmp_fm_inf i WHERE i.completo = 1;
    SET p_vence = IF(v_primero IS NULL, NULL, v_primero + INTERVAL p_horas HOUR);
    SET p_segundos = IF(p_vence IS NULL, NULL, GREATEST(0, TIMESTAMPDIFF(SECOND, v_ahora, p_vence)));

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
    CREATE TEMPORARY TABLE tmp_fm_resp (
        clave        CHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL,
        nombre       VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        cargo        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        telefono     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        n_informes   INT NOT NULL DEFAULT 0,
        informes     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        modo         VARCHAR(12)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        firmado      TINYINT NOT NULL DEFAULT 0,
        ausente      TINYINT NOT NULL DEFAULT 0,
        resuelto     TINYINT NOT NULL DEFAULT 0,
        firmado_en   DATETIME NULL,
        firmante     VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        motivo       VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        trazos       JSON NULL,
        PRIMARY KEY (clave)
    );
    INSERT INTO tmp_fm_resp (clave, nombre, cargo, telefono, n_informes, informes)
    SELECT i.clave, MIN(i.resp_nombre), MIN(i.resp_cargo), MIN(i.resp_telefono), COUNT(*),
           LEFT(GROUP_CONCAT(i.numero_informe ORDER BY i.numero_informe SEPARATOR ' · '), 300)
    FROM   tmp_fm_inf i
    WHERE  i.completo = 1
    GROUP BY i.clave;

    UPDATE tmp_fm_resp r
    JOIN   os_firma_responsable f ON f.id_os = p_id_os AND f.clave = r.clave
    SET    r.modo = f.modo, r.firmado = IF(f.modo IN ('dispositivo', 'fisico'), 1, 0), r.ausente = IF(f.modo = 'ausente', 1, 0),
           r.firmado_en = f.firmado_en, r.firmante = f.nombre_firmante, r.motivo = f.motivo, r.trazos = f.trazos;
    UPDATE tmp_fm_resp SET resuelto = IF(firmado = 1 OR (ausente = 1 AND IFNULL(p_segundos, 1) = 0), 1, 0);
    UPDATE tmp_fm_inf i JOIN tmp_fm_resp r ON r.clave = i.clave SET i.firmado = r.firmado;

    SELECT COUNT(*), IFNULL(SUM(completo), 0), IFNULL(SUM(firmado), 0) INTO p_n_inf, p_n_comp, p_n_firm FROM tmp_fm_inf;
    SELECT COUNT(*), IFNULL(SUM(resuelto), 0) INTO p_n_resp, p_n_ok FROM tmp_fm_resp;
    SET p_listo = IF(p_n_inf > 0 AND p_n_comp = p_n_inf AND p_n_resp > 0 AND p_n_ok = p_n_resp, 1, 0);
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerServiciosProgramadosMovil  (App Mobile HU-03 — Agenda de servicios)
-- Lista de servicios (OS) del técnico que inició sesión, para la app de campo.
--   p_filtro   : 'todos' | 'hoy' | 'pendientes' | 'en_ejecucion'   (vacío = todos)
--   p_busqueda : texto libre sobre N° de OS, RQ, OM o cliente     (vacío = sin filtro)
-- Mismo universo que el menú (HU-02): OS vigentes desde hoy (o en curso) donde el
-- técnico es principal o integra el personal (os_personal).
-- Programación parcial (FN_OsPorVisitas = 1): UNA FILA POR VISITA (programación activa y sin cerrar donde el técnico está en programacion_tecnico),
--   con id_programacion, codigo_programacion, n_visita y total_visitas. Fecha, horario, estado (programacion.estado_campo), responsable,
--   técnicos y objetivos son los de la visita; la visita sale de la agenda cuando se cierra (programacion.cerrada_en). Sin visitas: una fila
--   por OS con id_programacion NULL, como antes.
-- Estado general de la tarjeta:
--   BLOQUEADO : OS bloqueada, expediente con bloqueo sin resolver o SSOMA bloqueado.
--   PENDIENTE : el cliente aún NO confirmó la programación, o está programado para una fecha posterior a hoy. Se ve completo (solo BLOQUEADO deshabilita el detalle).
--   LISTO     : el cliente aceptó (os.confirmacion_cliente) y llegó el día programado (hoy o antes: servicio en curso o atrasado).
--   (SSOMA se muestra aparte en la tarjeta; no cambia LISTO/PENDIENTE.)
-- "Hoy" = fecha de Lima (UTC-5), calculada desde UTC; es la misma regla de SP_ObtenerSalidaHabilitadaMovil.
-- La regla de BLOQUEADO está también en SP_ObtenerBloqueoServicioMovil (la usa el detalle): si se cambia, cambiar las dos.
-- alerta_predictiva: texto de la alerta sin resolver de mayor prioridad (máx. 120 caracteres); alertas_predictivas, la cantidad.
--   No se listan los servicios ya CERRADOS (constancia por OS firmada y cerrada), aunque la OS siga programada/en curso en el sistema.
-- pendiente_conformidad = todos los objetivos (de la fila) con informe generado y sin cerrar (falta la firma del cliente); se listan aunque haya pasado
--   la fecha o la orden figure finalizada (sin visitas: mientras tengan informes de los últimos 30 días).
-- Solo lectura. Usa CTE (sin tablas temporales).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerServiciosProgramadosMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerServiciosProgramadosMovil(
    IN p_id_usuario BIGINT,
    IN p_filtro     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_filtro   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_busqueda VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_hoy      DATE;

    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_hoy      = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    SET v_filtro   = LOWER(TRIM(IFNULL(p_filtro, '')));
    SET v_busqueda = NULLIF(TRIM(IFNULL(p_busqueda, '')), '');

    IF v_filtro NOT IN ('', 'todos', 'hoy', 'pendientes', 'en_ejecucion') THEN
        SELECT 1 AS IdTipoMensaje, 'Filtro no válido. Use todos, hoy, pendientes o en_ejecucion.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    WITH os_tecnico AS (
        SELECT os.*, FN_OsPorVisitas(os.id_os) AS por_visitas
        FROM   orden_servicio os
        WHERE  os.eliminado_en IS NULL
          AND  os.estado IN ('programada', 'en_ruta', 'en_ejecucion', 'pausada', 'reprogramada', 'bloqueada', 'finalizada')
          AND  NOT EXISTS (SELECT 1 FROM os_constancia k WHERE k.id_os = os.id_os AND k.id_programacion IS NULL AND k.cerrada_en IS NOT NULL)
          -- Por visitas: cada visita decide; sin visitas: vigentes, y además las que tienen informes recientes (pueden esperar la conformidad)
          AND  (FN_OsPorVisitas(os.id_os) = 1
                OR (os.estado <> 'finalizada' AND (os.fecha_ejecucion >= v_hoy OR os.estado IN ('en_ruta', 'en_ejecucion', 'pausada')))
                OR EXISTS (SELECT 1 FROM informe_tecnico ir WHERE ir.id_os = os.id_os AND ir.eliminado_en IS NULL
                             AND ir.generado_en >= UTC_TIMESTAMP() - INTERVAL 30 DAY))
          AND  (os.id_tecnico_principal = p_id_usuario
                OR EXISTS (SELECT 1 FROM os_personal op
                           WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL)
                OR EXISTS (SELECT 1 FROM programacion_tecnico pt JOIN programacion px ON px.id_programacion = pt.id_programacion
                           WHERE px.id_os = os.id_os AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL
                             AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL))
    ),
    -- Filas de la agenda: una por OS (sin visitas) o una por visita del técnico (por visitas)
    filas AS (
        SELECT o.id_os, CAST(NULL AS SIGNED) AS id_programacion, o.fecha_ejecucion, o.hora_inicio, o.hora_fin_estimada,
               o.estado AS estado_os, o.id_tecnico_principal,
               IF(o.estado <> 'finalizada' AND (o.fecha_ejecucion >= v_hoy OR o.estado IN ('en_ruta', 'en_ejecucion', 'pausada')), 1, 0) AS vigente
        FROM   os_tecnico o
        WHERE  o.por_visitas = 0
          AND  (o.id_tecnico_principal = p_id_usuario
                OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = o.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL))
        UNION ALL
        SELECT o.id_os, pr.id_programacion, pr.fecha_ejecucion, pr.hora_inicio, pr.hora_fin_estimada,
               CASE WHEN o.estado = 'bloqueada' THEN 'bloqueada'
                    WHEN pr.estado_campo = 'en_ejecucion' AND o.estado = 'pausada' THEN 'pausada'
                    ELSE pr.estado_campo END,
               pr.id_tecnico_principal,
               IF(pr.estado_campo <> 'finalizada' AND (pr.fecha_ejecucion >= v_hoy OR pr.estado_campo IN ('en_ruta', 'en_ejecucion')), 1, 0)
        FROM   os_tecnico o
        JOIN   programacion pr ON pr.id_os = o.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL AND pr.cerrada_en IS NULL
        WHERE  o.por_visitas = 1
          AND  EXISTS (SELECT 1 FROM programacion_tecnico pt
                       WHERE pt.id_programacion = pr.id_programacion AND pt.id_usuario = p_id_usuario AND pt.eliminado_en IS NULL)
    ),
    -- Objetivos de cada fila. Sin visitas: equipos de la OS confirmados en las programaciones (sin selección, todos).
    -- Por visitas: los equipos de esa programación (sin selección, todos los de la OS).
    objetivos AS (
        SELECT f.id_os, f.id_programacion, oe.id_equipo
        FROM   filas f
        JOIN   os_equipo oe ON oe.id_os = f.id_os AND oe.eliminado_en IS NULL
        WHERE  (f.id_programacion IS NULL
                AND (NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                                 JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
                                 WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                                   AND  pe.eliminado_en IS NULL)
                     OR EXISTS (SELECT 1 FROM programacion_equipo pe
                                JOIN   programacion pr ON pr.id_programacion = pe.id_programacion
                                WHERE  pr.id_os = oe.id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
                                  AND  pe.eliminado_en IS NULL AND pe.id_equipo = oe.id_equipo)))
           OR  (f.id_programacion IS NOT NULL
                AND ((NOT EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = f.id_programacion AND pe.eliminado_en IS NULL)
                      AND NOT EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = f.id_programacion AND pm.equipos_minimos IS NOT NULL))
                     OR EXISTS (SELECT 1 FROM programacion_equipo pe
                                WHERE pe.id_programacion = f.id_programacion AND pe.eliminado_en IS NULL AND pe.id_equipo = oe.id_equipo)
                     -- #4520: visita por cantidad mínima: los equipos tomados + los que siguen pendientes por programar
                     OR (EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = f.id_programacion AND pm.equipos_minimos IS NOT NULL)
                         AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1)))
    ),
    detalle AS (
        SELECT os.id_os,
               f.id_programacion,
               pr.codigo                                                   AS codigo_programacion,
               IF(f.id_programacion IS NULL, NULL,
                  (SELECT COUNT(*) FROM programacion p2
                   WHERE  p2.id_os = os.id_os AND p2.estado <> 'cancelada' AND p2.eliminado_en IS NULL
                     AND  (p2.fecha_ejecucion, p2.hora_inicio, p2.id_programacion) <= (pr.fecha_ejecucion, pr.hora_inicio, pr.id_programacion))) AS n_visita,
               IF(f.id_programacion IS NULL, NULL,
                  (SELECT COUNT(*) FROM programacion p3
                   WHERE  p3.id_os = os.id_os AND p3.estado <> 'cancelada' AND p3.eliminado_en IS NULL)) AS total_visitas,
               os.numero                                                   AS numero_os,
               rq.numero                                                   AS numero_rq,
               (SELECT om.numero FROM orden_metrologia om
                WHERE  om.id_os = os.id_os AND om.eliminado_en IS NULL
                ORDER BY om.id_om LIMIT 1)                                 AS numero_om,
               COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social)    AS cliente,
               f.fecha_ejecucion,
               TIME_FORMAT(f.hora_inicio, '%H:%i')                         AS hora_inicio,
               TIME_FORMAT(f.hora_fin_estimada, '%H:%i')                   AS hora_fin,
               f.estado_os                                                 AS estado_os,
               s.nombre                                                    AS sede,
               (SELECT t.String1 FROM tabla_maestra t
                WHERE  t.Descripcion = 'TIPO_SERVICIO' AND t.IdEmpresa = 1 AND t.Num1 = os.id_tipo_servicio
                ORDER BY t.IdMaestro DESC LIMIT 1)                         AS tipo_servicio,
               TRIM(CONCAT(IFNULL(tp.nombre, ''), ' ', IFNULL(tp.apellido, ''))) AS responsable,
               IF(f.id_programacion IS NOT NULL,
                  (SELECT COUNT(*) FROM programacion_tecnico pt WHERE pt.id_programacion = f.id_programacion AND pt.eliminado_en IS NULL),
                  (SELECT COUNT(*) FROM os_personal op
                   WHERE  op.id_os = os.id_os AND op.eliminado_en IS NULL)
                  + IF(os.id_tecnico_principal IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM os_personal op
                                       WHERE  op.id_os = os.id_os AND op.id_usuario = os.id_tecnico_principal
                                         AND  op.eliminado_en IS NULL), 1, 0)) AS n_tecnicos,
               (SELECT COUNT(*) FROM objetivos ob WHERE ob.id_os = os.id_os AND ob.id_programacion <=> f.id_programacion) AS objetivos_total,
               (SELECT COUNT(DISTINCT ob.id_equipo) FROM objetivos ob
                JOIN   informe_tecnico it
                       ON it.id_os = os.id_os AND it.id_equipo = ob.id_equipo AND it.eliminado_en IS NULL
                      AND it.estado IN ('pendiente_revision', 'en_revision', 'aprobado')
                WHERE  ob.id_os = os.id_os AND ob.id_programacion <=> f.id_programacion) AS objetivos_completados,
               os.confirmacion_cliente                                     AS cliente_confirmado,
               f.vigente                                                   AS vigente,
               -- Trabajo terminado (informe generado en TODOS los objetivos de la fila) y sin cerrar: falta la conformidad del cliente
               IF(EXISTS (SELECT 1 FROM objetivos ob WHERE ob.id_os = os.id_os AND ob.id_programacion <=> f.id_programacion)
                  AND NOT EXISTS (SELECT 1 FROM objetivos ob WHERE ob.id_os = os.id_os AND ob.id_programacion <=> f.id_programacion
                                    AND NOT EXISTS (SELECT 1 FROM informe_tecnico ig WHERE ig.id_os = os.id_os AND ig.id_equipo = ob.id_equipo
                                                      AND ig.eliminado_en IS NULL AND ig.generado_en IS NOT NULL)), 1, 0) AS pendiente_conformidad,
               -- SSOMA: el del técnico en esta OS; si no figura en os_personal, el peor del equipo
               COALESCE(
                   (SELECT op.estado_ssoma FROM os_personal op
                    WHERE  op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL LIMIT 1),
                   (SELECT CASE WHEN SUM(op.estado_ssoma = 'bloqueado') > 0 THEN 'bloqueado'
                                WHEN SUM(op.estado_ssoma = 'pendiente') > 0 THEN 'pendiente'
                                WHEN COUNT(*) > 0 THEN 'habilitado' END
                    FROM   os_personal op WHERE op.id_os = os.id_os AND op.eliminado_en IS NULL),
                   'pendiente')                                            AS estado_ssoma,
               (SELECT COUNT(*) FROM alerta_predictiva ap
                WHERE  ap.id_os = os.id_os AND ap.resuelta = 0 AND ap.eliminado_en IS NULL) AS alertas_predictivas,
               (SELECT LEFT(ap.descripcion, 120) FROM alerta_predictiva ap
                WHERE  ap.id_os = os.id_os AND ap.resuelta = 0 AND ap.eliminado_en IS NULL
                ORDER BY ap.id_prioridad DESC, ap.fecha_generacion DESC LIMIT 1) AS alerta_predictiva,
               (SELECT eb.descripcion FROM expediente_bloqueador eb
                WHERE  eb.id_expediente = os.id_expediente AND eb.resuelto = 0
                  AND  eb.clase = 'bloqueo' AND eb.eliminado_en IS NULL
                ORDER BY eb.id_bloqueador LIMIT 1)                         AS bloqueo_expediente
        FROM   filas f
        JOIN   os_tecnico os ON os.id_os = f.id_os
        LEFT JOIN programacion       pr ON pr.id_programacion = f.id_programacion
        LEFT JOIN cliente            c  ON c.id_cliente      = os.id_cliente
        LEFT JOIN sede_cliente       s  ON s.id_sede         = os.id_sede
        LEFT JOIN usuario            tp ON tp.id_usuario     = f.id_tecnico_principal
        LEFT JOIN expediente_digital ed ON ed.id_expediente  = os.id_expediente
        LEFT JOIN requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
    ),
    con_estado AS (
        SELECT d.*,
               CASE
                   WHEN d.estado_os = 'bloqueada' OR d.bloqueo_expediente IS NOT NULL OR d.estado_ssoma = 'bloqueado'
                       THEN 'BLOQUEADO'
                   WHEN IFNULL(d.cliente_confirmado, 0) = 0
                       THEN 'PENDIENTE'
                   WHEN d.fecha_ejecucion <= v_hoy
                       THEN 'LISTO'
                   ELSE 'PENDIENTE'
               END AS estado_general,
               CASE
                   WHEN d.bloqueo_expediente IS NOT NULL THEN d.bloqueo_expediente
                   WHEN d.estado_ssoma = 'bloqueado'     THEN 'SSOMA bloqueado'
                   WHEN d.estado_os = 'bloqueada'        THEN 'Servicio bloqueado'
               END AS motivo_bloqueo
        FROM   detalle d
    )
    SELECT id_os, numero_os, numero_rq, numero_om, cliente, fecha_ejecucion, hora_inicio, estado_os,
           sede, responsable, objetivos_total, objetivos_completados, cliente_confirmado, estado_ssoma,
           alertas_predictivas, estado_general, motivo_bloqueo, hora_fin, tipo_servicio, n_tecnicos, alerta_predictiva, pendiente_conformidad,
           id_programacion, codigo_programacion, n_visita, total_visitas
    FROM   con_estado
    WHERE  (vigente = 1 OR pendiente_conformidad = 1)
      AND  (v_filtro IN ('', 'todos')
            OR (v_filtro = 'hoy'          AND fecha_ejecucion = v_hoy)
            OR (v_filtro = 'pendientes'   AND estado_general = 'PENDIENTE')
            OR (v_filtro = 'en_ejecucion' AND estado_os IN ('en_ruta', 'en_ejecucion', 'pausada')))
      AND  (v_busqueda IS NULL
            OR numero_os LIKE CONCAT('%', v_busqueda, '%')
            OR numero_rq LIKE CONCAT('%', v_busqueda, '%')
            OR numero_om LIKE CONCAT('%', v_busqueda, '%')
            OR cliente   LIKE CONCAT('%', v_busqueda, '%'))
    ORDER BY (estado_os IN ('en_ruta', 'en_ejecucion', 'pausada')) DESC, fecha_ejecucion, hora_inicio, id_os, n_visita;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerDetalleServicioMovil  (App Mobile HU-04 — Detalle del servicio)
-- Detalle de una OS para el técnico que inició sesión. Solo lectura.
-- Seguridad: si la OS no existe o el técnico no es principal ni integra el personal,
-- responde el MISMO mensaje (no se revela si la OS existe: evita IDOR / enumeración).
-- HU-03: un servicio BLOQUEADO no entrega su detalle hasta que se levante el motivo (misma regla que la agenda, en
--   SP_ObtenerBloqueoServicioMovil). Responde IdTipoMensaje 1 con el motivo.
-- Lo que registra la intranet en "Programación Operativa" (modal Detalle de la Programación, HU-36/37/38) se refleja aquí:
--   horario (inicio–fin y duración), código y observaciones de la programación, equipo de trabajo con su SSOMA de hoy,
--   equipos confirmados para la programación, conceptos del servicio, respuestas del cliente y la línea de tiempo.
--   No se muestran los viáticos (montos de otros técnicos) ni las acciones de gestión (reprogramar, cancelar, registrar respuesta).
--   El motivo SSOMA solo se muestra para el propio técnico; de sus compañeros solo se ve el estado.
-- Resultados (el orden de los 7 primeros no cambia; los nuevos van al final):
--   1. Encabezado (IdTipoMensaje, Mensaje)
--   2. Detalle: destino, contacto, documentos (RQ / OS / OM), horario, estado y chips
--   3. Alertas predictivas sin resolver
--   4. Riesgos identificados (os_riesgo + catálogo RIESGO_OPERATIVO)
--   5. Repuestos a llevar (item_presalida tipo REPUESTO)
--   6. Historial: cambios del equipo (equipo_historial) y del servicio y su programación (auditoria_evento),
--      cada uno con su valor anterior y actual
--   7. Documentación (adjuntos de la OS y del expediente visibles para todos)
--   8. Programación vigente de la OS (0 o 1 fila): código, estado y observaciones
--   9. Equipo de trabajo (principal primero) con cargo, rol y SSOMA actual
--  10. Equipos del servicio (los confirmados en la programación; si no hay programación, los de la OS)
--  11. Conceptos del servicio
--  12. Respuestas del cliente registradas (la más reciente primero)
-- SSOMA actual: SP_EvaluarSsomaProgramacion (la misma regla del buscador y de Programar, con la fecha del servicio).
-- Programación parcial (FN_OsPorVisitas = 1): p_id_programacion = la visita (sin valor, la del técnico de hoy). Horario, fecha, estado
--   (programacion.estado_campo), programación (8), equipo de trabajo (9) y equipos (10) son los de esa visita. El detalle (2) trae
--   id_programacion. Sin visitas: la programación vigente = la última no cancelada, como antes.
-- Las tablas temporales se borran al terminar.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerDetalleServicioMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDetalleServicioMovil(
    IN p_id_usuario      BIGINT,
    IN p_id_os           BIGINT,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_prog_msg      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_visita        BIGINT       DEFAULT NULL;
    DECLARE v_hora_ini      TIME         DEFAULT NULL;
    DECLARE v_hora_fin      TIME         DEFAULT NULL;
    DECLARE v_id_expediente BIGINT;
    DECLARE v_id_cliente    BIGINT;
    DECLARE v_id_sede       BIGINT;
    DECLARE v_id_contacto   BIGINT;
    DECLARE v_id_prog       BIGINT       DEFAULT NULL;
    DECLARE v_estado_os     VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_fecha         DATE;
    DECLARE v_aplica        TINYINT      DEFAULT 0;
    DECLARE v_n_eq_prog     INT          DEFAULT 0;
    DECLARE v_minimo        TINYINT      DEFAULT 0;
    DECLARE v_bloqueo       VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;   -- primero: la limpieza de abajo genera notas que reemplazan el diagnóstico
        DROP TEMPORARY TABLE IF EXISTS tmp_mov_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 3 AS IdTipoMensaje,
               CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT os.id_expediente, os.id_cliente, os.id_sede, os.estado, os.fecha_ejecucion
    INTO   v_id_expediente, v_id_cliente, v_id_sede, v_estado_os, v_fecha
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os
      AND  os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op
                       WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));

    IF v_id_cliente IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- HU-03: el detalle de un servicio bloqueado no se entrega hasta que se levante el motivo.
    CALL SP_ObtenerBloqueoServicioMovil(p_id_os, p_id_usuario, v_bloqueo);
    IF v_bloqueo IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje,
               CONCAT('Servicio bloqueado: ', v_bloqueo, '. El detalle se habilita cuando se levante el motivo.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Contacto: principal de la sede, si no el principal del cliente, si no cualquiera activo de la sede.
    SELECT c.id_contacto INTO v_id_contacto
    FROM   contacto_cliente c
    LEFT JOIN contacto_sede cs ON cs.id_contacto = c.id_contacto AND cs.id_sede = v_id_sede
    WHERE  c.id_cliente = v_id_cliente AND c.SoftDelete = 0 AND IFNULL(c.estado, 'Activo') = 'Activo'
    ORDER BY (cs.es_principal_sede = 1) DESC,
             (cs.id_sede IS NOT NULL OR c.id_sede = v_id_sede) DESC,
             (c.es_contacto_principal = 1) DESC,
             c.id_contacto
    LIMIT 1;

    -- Visita (programación parcial) o, sin visitas, la programación vigente de la OS (la última no cancelada).
    SET v_visita = p_id_programacion;
    CALL SP_ResolverProgramacionTecnicoMovil(p_id_usuario, p_id_os, 0, 0, v_visita, v_prog_msg);
    IF v_prog_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_prog_msg AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_visita IS NOT NULL THEN
        SET v_id_prog = v_visita;
        SELECT pr.fecha_ejecucion, pr.hora_inicio, pr.hora_fin_estimada,
               CASE WHEN v_estado_os IN ('bloqueada', 'pausada') AND pr.estado_campo = 'en_ejecucion' THEN v_estado_os ELSE pr.estado_campo END
          INTO v_fecha, v_hora_ini, v_hora_fin, v_estado_os
        FROM programacion pr WHERE pr.id_programacion = v_visita;
    ELSE
        SELECT pr.id_programacion INTO v_id_prog
        FROM   programacion pr
        WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
        ORDER BY pr.id_programacion DESC
        LIMIT 1;
    END IF;

    SELECT COUNT(*) INTO v_n_eq_prog
    FROM   programacion_equipo pe
    WHERE  pe.id_programacion = v_id_prog AND pe.eliminado_en IS NULL;
    -- #4520: visita por cantidad mínima: sin equipos tomados no son "todos": son los tomados + los pendientes por programar
    SET v_minimo = IF(v_visita IS NOT NULL AND EXISTS (SELECT 1 FROM programacion pm WHERE pm.id_programacion = v_visita AND pm.equipos_minimos IS NOT NULL), 1, 0);

    -- El SSOMA solo aplica mientras la orden sigue programada y su fecha es de hoy en adelante (como en la intranet). Fecha de Lima.
    SET v_aplica = IF(v_estado_os IN ('programada', 'reprogramada') AND v_fecha IS NOT NULL
                      AND v_fecha >= DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR), 1, 0);

    -- ── Equipo de trabajo y su situación SSOMA de hoy ─────────────────────────
    DROP TEMPORARY TABLE IF EXISTS tmp_mov_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
    CREATE TEMPORARY TABLE tmp_mov_tec (id_usuario BIGINT NOT NULL, rol VARCHAR(10) NOT NULL, PRIMARY KEY (id_usuario));
    IF v_id_prog IS NOT NULL THEN
        INSERT IGNORE INTO tmp_mov_tec (id_usuario, rol)
        SELECT pt.id_usuario, pt.rol FROM programacion_tecnico pt
        WHERE  pt.id_programacion = v_id_prog AND pt.eliminado_en IS NULL;
    ELSE
        -- OS anterior a la programación operativa: el equipo sale de la propia OS.
        INSERT IGNORE INTO tmp_mov_tec (id_usuario, rol)
        SELECT os.id_tecnico_principal, 'principal' FROM orden_servicio os
        WHERE  os.id_os = p_id_os AND os.id_tecnico_principal IS NOT NULL;
        INSERT IGNORE INTO tmp_mov_tec (id_usuario, rol)
        SELECT op.id_usuario, 'apoyo' FROM os_personal op
        WHERE  op.id_os = p_id_os AND op.eliminado_en IS NULL;
    END IF;

    CREATE TEMPORARY TABLE tmp_ssoma_in (id_usuario BIGINT NOT NULL, PRIMARY KEY (id_usuario));
    INSERT INTO tmp_ssoma_in (id_usuario) SELECT id_usuario FROM tmp_mov_tec;
    CALL SP_EvaluarSsomaProgramacion(p_id_os, v_fecha);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Detalle
    SELECT os.id_os,
           os.numero                                                        AS numero_os,
           rq.numero                                                        AS numero_rq,
           (SELECT om.numero FROM orden_metrologia om
            WHERE  om.id_os = os.id_os AND om.eliminado_en IS NULL
            ORDER BY om.id_om LIMIT 1)                                      AS numero_om,
           COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social)       AS cliente,
           os.id_tipo_servicio,
           (SELECT t.String1 FROM tabla_maestra t
            WHERE  t.Descripcion = 'TIPO_SERVICIO' AND t.IdEmpresa = 1 AND t.Num1 = os.id_tipo_servicio
            ORDER BY t.IdMaestro DESC LIMIT 1)                              AS tipo_servicio,
           v_fecha                                                          AS fecha_ejecucion,
           TIME_FORMAT(IFNULL(v_hora_ini, os.hora_inicio), '%H:%i')         AS hora_inicio,
           TIME_FORMAT(IFNULL(v_hora_fin, os.hora_fin_estimada), '%H:%i')   AS hora_fin,
           IF(IFNULL(v_hora_ini, os.hora_inicio) IS NOT NULL AND IFNULL(v_hora_fin, os.hora_fin_estimada) > IFNULL(v_hora_ini, os.hora_inicio),
              ROUND(TIME_TO_SEC(TIMEDIFF(IFNULL(v_hora_fin, os.hora_fin_estimada), IFNULL(v_hora_ini, os.hora_inicio))) / 3600, 2), NULL) AS duracion_horas,
           v_estado_os                                                      AS estado_os,
           s.nombre                                                         AS sede,
           NULLIF(CONCAT_WS(', ', NULLIF(s.direccion_exacta, ''), NULLIF(s.distrito, ''), NULLIF(s.provincia, '')), '') AS direccion,
           ct.nombres                                                       AS contacto_nombre,
           ct.cargo                                                         AS contacto_cargo,
           COALESCE(NULLIF(ct.telefono_movil, ''), NULLIF(ct.telefono_anexo, '')) AS contacto_telefono,
           TRIM(CONCAT(IFNULL(tp.nombre, ''), ' ', IFNULL(tp.apellido, ''))) AS responsable,
           os.confirmacion_cliente                                          AS cliente_confirmado,
           COALESCE(
               (SELECT op.estado_ssoma FROM os_personal op
                WHERE  op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL LIMIT 1),
               (SELECT CASE WHEN SUM(op.estado_ssoma = 'bloqueado') > 0 THEN 'bloqueado'
                            WHEN SUM(op.estado_ssoma = 'pendiente') > 0 THEN 'pendiente'
                            WHEN COUNT(*) > 0 THEN 'habilitado' END
                FROM   os_personal op WHERE op.id_os = os.id_os AND op.eliminado_en IS NULL),
               'pendiente')                                                 AS estado_ssoma,
           -- Objetivos = equipos de la OS que se confirmaron en la programación (si no hay selección, todos los de la OS)
           (SELECT COUNT(*) FROM os_equipo oe
            WHERE  oe.id_os = os.id_os AND oe.eliminado_en IS NULL
              AND  EXISTS (SELECT 1 FROM vw_objetivo_visible vv WHERE vv.id_os_equipo = oe.id)
              AND  (v_visita IS NULL OR (v_n_eq_prog = 0 AND v_minimo = 0)
                    OR (v_minimo = 1 AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1)
                    OR EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_visita AND pe.id_equipo = oe.id_equipo
                                 AND pe.eliminado_en IS NULL)))                           AS objetivos_total,
           os.notas_operativas,
           v_visita                                                         AS id_programacion
    FROM   orden_servicio os
    LEFT JOIN cliente            cl ON cl.id_cliente       = os.id_cliente
    LEFT JOIN sede_cliente       s  ON s.id_sede           = os.id_sede
    LEFT JOIN programacion       pv ON pv.id_programacion  = v_visita
    LEFT JOIN usuario            tp ON tp.id_usuario       = IFNULL(pv.id_tecnico_principal, os.id_tecnico_principal)
    LEFT JOIN expediente_digital ed ON ed.id_expediente    = os.id_expediente
    LEFT JOIN requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
    LEFT JOIN contacto_cliente   ct ON ct.id_contacto      = v_id_contacto
    WHERE  os.id_os = p_id_os;

    -- 3. Alertas predictivas sin resolver
    SELECT ap.id_alerta,
           (SELECT t.String1 FROM tabla_maestra t
            WHERE  t.Descripcion = 'TIPO_ALERTA_PREDICTIVA' AND t.IdEmpresa = 1 AND t.Num1 = ap.id_tipo_alerta
            ORDER BY t.IdMaestro DESC LIMIT 1)                   AS tipo,
           ap.descripcion,
           (SELECT t.String1 FROM tabla_maestra t
            WHERE  t.Descripcion = 'PRIORIDAD' AND t.IdEmpresa = 1 AND t.Num1 = ap.id_prioridad
            ORDER BY t.IdMaestro DESC LIMIT 1)                   AS prioridad,
           NULLIF(CONCAT_WS(' · ', e.codigo_tw, NULLIF(e.modelo, '')), '') AS equipo,
           ap.fecha_generacion
    FROM   alerta_predictiva ap
    LEFT JOIN equipo e ON e.id_equipo = ap.id_equipo
    WHERE  ap.id_os = p_id_os AND ap.resuelta = 0 AND ap.eliminado_en IS NULL
    ORDER BY ap.id_prioridad DESC, ap.fecha_generacion DESC;

    -- 4. Riesgos identificados
    SELECT r.id_riesgo,
           t.String1                                            AS nombre,
           t.String2                                            AS codigo,
           t.String3                                            AS icono,
           r.observacion
    FROM   os_riesgo r
    LEFT JOIN tabla_maestra t ON t.Descripcion = 'RIESGO_OPERATIVO' AND t.IdEmpresa = 1 AND t.Num1 = r.id_riesgo
                             AND t.eliminado_en IS NULL
    WHERE  r.id_os = p_id_os AND r.eliminado_en IS NULL
    ORDER BY r.id;

    -- 5. Repuestos a llevar (asignado = confirmado por programación / almacén)
    SELECT ip.id_item,
           ip.descripcion,
           ip.confirmado                                         AS asignado
    FROM   item_presalida ip
    WHERE  ip.id_os = p_id_os AND ip.id_tipo_item = 1 AND ip.eliminado_en IS NULL
    ORDER BY ip.confirmado, ip.id_item;

    -- 6. Historial: modificación anterior y actual (equipo, servicio y programación; mismos títulos que la intranet)
    SELECT h.fecha, h.origen, h.titulo, h.referencia, h.valor_anterior, h.valor_nuevo, h.detalle, h.usuario
    FROM (
        SELECT eh.registrado_en                                              AS fecha,
               'equipo'                                                      AS origen,
               eh.campo_modificado                                           AS titulo,
               NULLIF(CONCAT_WS(' · ', e.codigo_tw, NULLIF(e.modelo, '')), '') AS referencia,
               eh.valor_anterior,
               eh.valor_nuevo,
               eh.motivo                                                     AS detalle,
               TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) AS usuario
        FROM   equipo_historial eh
        JOIN   os_equipo oe ON oe.id_equipo = eh.id_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
        LEFT JOIN equipo  e ON e.id_equipo  = eh.id_equipo
        LEFT JOIN usuario u ON u.id_usuario = eh.registrado_por
        UNION ALL
        SELECT a.registrado_en,
               'servicio',
               CASE a.accion
                   WHEN 'checklist_salida'               THEN 'Checklist de salida'
                   WHEN 'solicitar_autorizacion_salida'  THEN 'Solicitud de autorización'
                   WHEN 'visto_bueno_salida'             THEN 'Visto bueno de salida del encargado del área'
                   WHEN 'iniciar_traslado'               THEN 'Inicio de traslado'
                   WHEN 'programar_os'                   THEN 'Programación creada'
                   WHEN 'anular_os'                      THEN 'Orden anulada: programación cancelada'
                   ELSE REPLACE(a.accion, '_', ' ')
               END,
               NULL,
               a.estado_anterior,
               a.estado_nuevo,
               a.descripcion,
               TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, '')))
        FROM   auditoria_evento a
        LEFT JOIN usuario u ON u.id_usuario = a.id_usuario
        WHERE  a.entidad_tipo = 'orden_servicio' AND a.id_entidad = p_id_os
          -- cancelar_programacion se registra también sobre la programación (rama de abajo): no se duplica.
          -- derivar_ssoma trae los documentos SSOMA de todos los técnicos: no es para la app.
          AND  a.accion NOT IN ('cancelar_programacion', 'derivar_ssoma')
        UNION ALL
        SELECT a.registrado_en,
               'servicio',
               CASE a.accion
                   WHEN 'respuesta_cliente'                  THEN 'Respuesta del cliente'
                   WHEN 'cancelar_programacion'              THEN 'Programación cancelada'
                   WHEN 'solicitar_reprogramacion'           THEN 'Reprogramación solicitada'
                   WHEN 'reprogramacion_directa'             THEN 'Reprogramación (edición directa del Jefe)'
                   WHEN 'aprobar_reprogramacion'             THEN 'Reprogramación aprobada'
                   WHEN 'rechazar_reprogramacion'            THEN 'Reprogramación rechazada'
                   WHEN 'retirar_solicitud_reprogramacion'   THEN 'Solicitud de reprogramación retirada'
                   ELSE REPLACE(a.accion, '_', ' ')
               END,
               NULL,
               a.estado_anterior,
               a.estado_nuevo,
               a.descripcion,
               TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, '')))
        FROM   auditoria_evento a
        LEFT JOIN usuario u ON u.id_usuario = a.id_usuario
        WHERE  a.entidad_tipo = 'programacion'
          -- Solo los eventos de la línea de tiempo de la intranet; asignar_viaticos y cerrar_rendicion llevan montos de otros técnicos.
          AND  a.accion IN ('respuesta_cliente', 'cancelar_programacion', 'solicitar_reprogramacion', 'reprogramacion_directa',
                            'aprobar_reprogramacion', 'rechazar_reprogramacion', 'retirar_solicitud_reprogramacion')
          AND  a.id_entidad IN (SELECT pg.id_programacion FROM programacion pg
                                WHERE pg.id_os = p_id_os AND pg.eliminado_en IS NULL)
    ) h
    ORDER BY h.fecha DESC
    LIMIT 20;

    -- 7. Documentación (visibilidad 1 = interno y 5 = cliente: las ven todos)
    SELECT d.id_documento,
           d.nombre_archivo,
           (SELECT t.String1 FROM tabla_maestra t
            WHERE  t.IdMaestro = 96 AND t.IdEmpresa = 1 AND t.Num1 = d.id_tipo_documento LIMIT 1) AS tipo,
           d.version,
           d.fecha_carga
    FROM   documento_adjunto d
    WHERE  d.eliminado_en IS NULL
      AND  ((d.entidad_tipo = 'orden_servicio' AND d.id_entidad = p_id_os)
            OR (d.entidad_tipo = 'expediente' AND d.id_entidad = v_id_expediente AND d.id_visibilidad IN (1, 5)))
    ORDER BY d.fecha_carga DESC
    LIMIT 30;

    -- 8. Programación vigente (0 filas si la OS es anterior a la programación operativa)
    SELECT pr.codigo,
           pr.estado,
           CASE pr.estado WHEN 'pendiente_confirmacion' THEN 'Pendiente confirmación cliente'
                          WHEN 'confirmada'             THEN 'Programado'
                          WHEN 'cancelada'              THEN 'Cancelada' END AS estado_label,
           pr.observaciones
    FROM   programacion pr
    WHERE  pr.id_programacion = v_id_prog;

    -- 9. Equipo de trabajo (principal primero). El motivo SSOMA solo se muestra para el propio técnico.
    SELECT TRIM(CONCAT(u.nombre, ' ', u.apellido))                                           AS nombre,
           COALESCE(cg.String1, u.cargo, IF(u.area = 'metrologia', 'Metrología', 'Servicio Técnico')) AS cargo,
           t.rol,
           IF(t.id_usuario = p_id_usuario, 1, 0)                                             AS es_usuario,
           r.estado                                                                          AS ssoma_actual,
           IF(v_aplica = 1 AND t.id_usuario = p_id_usuario, NULLIF(r.motivo_bloqueo, ''), NULL) AS ssoma_motivo
    FROM   tmp_mov_tec t
    JOIN   usuario u            ON u.id_usuario = t.id_usuario
    LEFT JOIN tabla_maestra cg  ON cg.IdMaestro = 80 AND cg.IdEmpresa = 1 AND cg.String2 = u.cargo
    LEFT JOIN tmp_ssoma_res r   ON r.id_usuario = t.id_usuario
    ORDER BY t.rol = 'apoyo', u.nombre, u.apellido;

    -- 10. Equipos del servicio (confirmados en la programación; sin selección, todos los de la OS)
    SELECT ec.id_equipo, ec.codigo_tw, ec.marca, ec.modelo, ec.num_serie
    FROM   os_equipo oe
    JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
    WHERE  oe.id_os = p_id_os AND oe.eliminado_en IS NULL
      AND  EXISTS (SELECT 1 FROM vw_objetivo_visible vv WHERE vv.id_os_equipo = oe.id)
      AND  (v_visita IS NULL OR (v_n_eq_prog = 0 AND v_minimo = 0)
            OR (v_minimo = 1 AND FN_EquipoPendienteProgramar(oe.id_os, oe.id_equipo) = 1)
            OR EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_visita AND pe.id_equipo = oe.id_equipo
                         AND pe.eliminado_en IS NULL))
    ORDER BY ec.codigo_tw, ec.id_equipo;

    -- 11. Conceptos del servicio
    SELECT oc.id AS id_concepto, oc.codigo, oc.descripcion, oc.alcance
    FROM   os_concepto oc
    WHERE  oc.id_os = p_id_os AND oc.eliminado_en IS NULL
    ORDER BY IFNULL(oc.orden, oc.id);

    -- 12. Respuestas del cliente registradas (la más reciente primero)
    SELECT pc.id, pc.canal,
           CASE pc.canal WHEN 'correo' THEN 'Correo' WHEN 'whatsapp' THEN 'WhatsApp'
                         WHEN 'llamada' THEN 'Llamada' ELSE 'Presencial' END            AS canal_label,
           pc.resultado,
           CASE pc.resultado WHEN 'acepto' THEN 'Aceptó la programación'
                             WHEN 'pidio_reprogramar' THEN 'Pidió reprogramar' ELSE 'Canceló' END AS resultado_label,
           pc.comentario, pc.fecha_registro, TRIM(CONCAT(ur.nombre, ' ', ur.apellido)) AS registrado_por
    FROM   programacion_confirmacion pc
    LEFT JOIN usuario ur ON ur.id_usuario = pc.id_registrado_por
    WHERE  pc.id_programacion = v_id_prog AND pc.eliminado_en IS NULL
    ORDER BY pc.id DESC;

    DROP TEMPORARY TABLE IF EXISTS tmp_mov_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
    CALL SP_LimpiarSsomaProgramacion();
END$$

DELIMITER ;

