-- ============================================================
-- Diseño de la cabecera según el trabajo + descarga desde el Seguimiento de Jefatura (App Mobile).
-- No crea ni cambia tablas ni toca datos. Solo procedimientos (1 modificado y 3 nuevos). IDEMPOTENTE.
-- Ejecutar COMPLETO en DBeaver (Alt+X) sobre total_weight_stg ANTES de publicar el backend.
-- ============================================================

-- ============================================================
-- SP_ObtenerCabeceraInformeMovil  (App Mobile HU-15 — Cabecera del informe: Datos · Detalle Serv. · Observación y pruebas · solo lectura)
-- Todo lo que muestran las 3 pestañas de la cabecera del informe del equipo (informe_tecnico y sus hijas, migraciones 93 / 100 / 104). El técnico sale del token; el
-- contexto (OS suya, Hard Stop de llegada, equipo iniciado) lo valida SP_ContextoEquipoMovil, UNA sola vez; el tipo de orden OS / OM, SP_TipoOrdenMovil.
--   Datos: N° de informe (NNNN-AAAA al generar; antes NULL), RQ, orden, cliente (empresa, dirección, contacto), equipo (marca, modelo, serie, código, capacidad, d, e,
--     COD TW, ubicación, clase), datos del informe (propuesta, comercial, técnico, fecha, horas, tipo de servicio) y "Quién atiende en planta" (lo guardado o, si no hay,
--     el contacto de la OS).
--   formato = diseño de la hoja del PDF según el trabajo del equipo: preventivo o calibración → 'mantenimiento'; cualquier otro → 'servicio'. El trabajo sale del tipo
--     de intervención del equipo en la OS; si no lo tiene, del concepto del servicio; si no, del tipo de servicio de la OS.
--   puede_editar = el equipo está EN EJECUCIÓN y el informe aún no se generó (HU-16). Sin informe todavía, todo sale vacío: se crea al primer guardado.
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 checklist de Detalle Serv. (catálogo CHECKLIST_SERVICIO del tipo OS / OM, con lo marcado) · 4 recomendaciones ·
--   5 fallas · 6 fotos de las fallas · 7 pruebas de las fallas · 8 ensayos de HU-10 (Pruebas generales, formato resumido) · 9 opciones (tipos de equipo, clasificación y
--   componente de las fallas).
--   p_previo = 1 (HU-18, descarga por adelantado con señal): usa SP_ContextoEquipoPrevioMovil (sin el Hard Stop de la llegada ni el de "equipo iniciado"); puede_editar sale 0 mientras el
--   equipo no esté en ejecución. 0 = el comportamiento de siempre.
--   p_previo = 2: solo lo usa SP_ObtenerCabeceraInformeJefaturaMovil, que ya validó el alcance del jefe (aquí no se vuelve a pedir que la OS sea de p_id_usuario).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCabeceraInformeMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCabeceraInformeMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_previo       TINYINT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_eq    BIGINT DEFAULT NULL;
    DECLARE v_estado   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hab      TINYINT DEFAULT 0;
    DECLARE v_numero   INT DEFAULT NULL;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_servicio VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tipo     VARCHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT 'OS';
    DECLARE v_rq       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_gen      DATETIME DEFAULT NULL;
    DECLARE v_cap      VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_d        VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif    VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ti_cod   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ti_nom   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_concepto VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ts_cod   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ts_nom   VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_trab_cod VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_previo, 0) = 2 THEN
        SELECT oe.id_equipo, os.numero INTO v_id_eq, v_num_os
        FROM   os_equipo oe JOIN orden_servicio os ON os.id_os = oe.id_os
        WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL;
        IF v_id_eq IS NULL THEN
            SET v_msg = 'El equipo no forma parte de este servicio.';
        END IF;
    ELSEIF IFNULL(p_previo, 0) = 1 THEN
        CALL SP_ContextoEquipoPrevioMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_estado, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    ELSE
        CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_estado, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    END IF;
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_TipoOrdenMovil(p_id_os, v_tipo, v_rq);

    SELECT it.id_informe, it.generado_en INTO v_informe, v_gen
    FROM   informe_tecnico it
    WHERE  it.id_os = p_id_os AND it.id_equipo = v_id_eq AND it.eliminado_en IS NULL
    ORDER BY it.id_informe DESC LIMIT 1;

    -- Capacidad, d y e del equipo, siempre en kg
    CALL SP_PesosEquipo(v_id_eq, v_cap, v_d, v_verif);

    -- Trabajo del equipo y, con él, el diseño de la hoja
    SELECT ti.String2, ti.String1,
           (SELECT LEFT(oc.descripcion, 300) FROM os_concepto oc
            LEFT JOIN os_concepto_equipo oce ON oce.id_os_concepto = oc.id AND oce.eliminado_en IS NULL
            WHERE oc.id_os = oe.id_os AND oc.eliminado_en IS NULL
              AND (oce.id_os_equipo = oe.id
                   OR NOT EXISTS (SELECT 1 FROM os_concepto_equipo z WHERE z.id_os_concepto = oc.id AND z.eliminado_en IS NULL))
            ORDER BY (oce.id_os_equipo = oe.id) DESC, IFNULL(oc.orden, oc.id), oc.id LIMIT 1),
           tsv.String2, tsv.String1
    INTO   v_ti_cod, v_ti_nom, v_concepto, v_ts_cod, v_ts_nom
    FROM   os_equipo oe
    JOIN   orden_servicio osv        ON osv.id_os = oe.id_os
    LEFT JOIN tabla_maestra ti       ON ti.Descripcion = 'TIPO_INTERVENCION_EQUIPO' AND ti.IdEmpresa = 1 AND ti.Num1 = oe.id_tipo_intervencion
    LEFT JOIN tabla_maestra tsv      ON tsv.Descripcion = 'TIPO_SERVICIO' AND tsv.IdEmpresa = 1 AND tsv.Num1 = osv.id_tipo_servicio
    WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os;
    SET v_trab_cod = COALESCE(v_ti_cod,
                              CASE WHEN v_concepto LIKE '%correctivo%' THEN 'MANTENIMIENTO_CORR'
                                   WHEN v_concepto LIKE '%preventivo%' OR v_concepto LIKE '%calibraci%' THEN 'MANTENIMIENTO_PREV' END,
                              v_ts_cod);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Cabecera: Datos, Detalle Serv. (JSON), Diagnóstico final
    SELECT p_id_os AS id_os, v_num_os AS numero_os, v_tipo AS tipo_orden, v_rq AS numero_rq,
           v_informe AS id_informe, it.numero_informe, IF(v_gen IS NULL, 0, 1) AS generado,
           IF(v_estado = 'en_ejecucion' AND v_hab = 1 AND v_gen IS NULL, 1, 0) AS puede_editar,
           c.razon_social AS empresa, c.ruc AS ruc, sc.direccion_exacta AS direccion,
           co.nombres AS contacto, co.cargo AS contacto_cargo, NULLIF(TRIM(co.telefono_movil), '') AS contacto_telefono, NULLIF(TRIM(co.correo), '') AS contacto_correo,
           ec.marca, ec.modelo, NULLIF(TRIM(ec.num_serie), '') AS num_serie, NULLIF(ec.codigo_cliente, '') AS codigo_cliente, ec.codigo_tw,
           v_cap AS capacidad_max, v_d AS d, IF(ec.division_verif_igual = 1, v_d, v_verif) AS e,
           NULLIF(ec.ubicacion_especifica, '') AS ubicacion, ec.clase_exactitud AS clase, ec.clasificacion AS tipo_equipo,
           pr.numero AS propuesta, NULLIF(TRIM(CONCAT(IFNULL(ucom.nombre, ''), ' ', IFNULL(ucom.apellido, ''))), '') AS comercial,
           NULLIF(TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))), '') AS tecnico,
           os.fecha_ejecucion AS fecha,
           TIME_FORMAT(COALESCE(os.hora_llegada_real, os.hora_inicio), '%H:%i') AS hora_inicio,
           TIME_FORMAT(COALESCE(os.hora_fin_real, os.hora_fin_estimada), '%H:%i') AS hora_fin,
           ts.String1 AS tipo_servicio,
           COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), co.nombres)                  AS responsable_nombre,
           COALESCE(NULLIF(TRIM(it.responsable_cargo), ''), co.cargo)                     AS responsable_cargo,
           COALESCE(NULLIF(TRIM(it.responsable_telefono), ''), NULLIF(TRIM(co.telefono_movil), '')) AS responsable_telefono,
           it.detalle_servicio, it.comentario_pruebas, IFNULL(it.sin_recomendaciones, 0) AS sin_recomendaciones, IFNULL(it.sin_fallas, 0) AS sin_fallas,
           it.severidad_general, it.estado_equipo_final,
           IFNULL(it.rev_jefatura, 0) AS rev_jefatura, IFNULL(it.requiere_precotizacion, 0) AS requiere_precotizacion,
           IFNULL(it.segunda_visita, 0) AS segunda_visita, IFNULL(it.aplica_garantia, 0) AS aplica_garantia, it.cabecera_guardada_en AS guardada_en,
           it.error_critico_motivo AS error_critico, it.ensayos_finalizado_en AS ensayos_finalizados_en,
           IF(v_trab_cod IN ('CALIBRACION', 'MANTENIMIENTO_PREV'), 'mantenimiento', 'servicio') AS formato,
           v_trab_cod AS trabajo_codigo, LEFT(COALESCE(v_ti_nom, v_concepto, v_ts_nom), 100) AS trabajo
    FROM   orden_servicio os
    JOIN   equipo_cliente ec          ON ec.id_equipo = v_id_eq
    LEFT JOIN informe_tecnico it      ON it.id_informe = v_informe
    LEFT JOIN cliente c               ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente sc         ON sc.id_sede = os.id_sede
    LEFT JOIN contacto_cliente co     ON co.id_contacto = os.id_contacto
    LEFT JOIN expediente_digital ed   ON ed.id_expediente = os.id_expediente
    LEFT JOIN propuesta_comercial pr  ON pr.id_propuesta = COALESCE(os.id_propuesta, ed.id_propuesta)
    LEFT JOIN usuario ucom            ON ucom.id_usuario = pr.id_creador
    LEFT JOIN usuario ut              ON ut.id_usuario = p_id_usuario
    LEFT JOIN tabla_maestra ts        ON ts.Descripcion = 'TIPO_SERVICIO' AND ts.IdEmpresa = 1 AND ts.Num1 = os.id_tipo_servicio
    WHERE  os.id_os = p_id_os;

    -- 3. Checklist de Detalle Serv.: el del tipo de orden (OS / OM), con lo marcado
    SELECT m.String2 AS codigo, m.String1 AS titulo, m.Num1 AS orden,
           IF(EXISTS (SELECT 1 FROM informe_procedimiento ip
                      WHERE ip.id_informe = v_informe AND ip.codigo = m.String2 AND ip.realizado = 1 AND ip.eliminado_en IS NULL), 1, 0) AS marcado
    FROM   tabla_maestra m
    WHERE  m.Descripcion = 'CHECKLIST_SERVICIO' AND m.IdEmpresa = 1 AND m.String3 = v_tipo AND m.eliminado_en IS NULL
    ORDER BY m.Num1;

    -- 4. Recomendaciones inmediatas
    SELECT r.id_recomendacion, r.codigo, r.titulo, r.descripcion, r.prioridad, r.plazo
    FROM   informe_recomendacion r
    WHERE  r.id_informe = v_informe AND r.origen = 'tecnico' AND r.eliminado_en IS NULL
    ORDER BY r.orden, r.id_recomendacion;

    -- 5. Fallas
    SELECT o.id_observacion, o.codigo, o.orden, o.clasificacion, o.componente, IF(o.componente IS NULL, NULL, o.titulo) AS componente_nombre, o.detalle_extra AS clasificacion_nombre,
           o.descripcion, o.nivel_afectacion
    FROM   informe_observacion o
    WHERE  o.id_informe = v_informe AND o.origen = 'tecnico' AND o.eliminado_en IS NULL
    ORDER BY o.orden, o.id_observacion;

    -- 6. Fotos de las fallas
    SELECT f.id_observacion, f.id_evidencia
    FROM   evidencia_fotografica f
    WHERE  f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'falla' AND f.eliminado_en IS NULL AND f.id_observacion IS NOT NULL
      AND  EXISTS (SELECT 1 FROM informe_observacion o WHERE o.id_observacion = f.id_observacion AND o.id_informe = v_informe AND o.eliminado_en IS NULL)
    ORDER BY f.id_observacion, f.id_evidencia;

    -- 7. Pruebas que justifican cada falla
    SELECT p.id_observacion, p.tipo, p.orden, p.posicion, p.carga, p.indicacion, p.error, p.emp, p.resultado
    FROM   informe_observacion_prueba p
    JOIN   informe_observacion o ON o.id_observacion = p.id_observacion
    WHERE  o.id_informe = v_informe AND o.origen = 'tecnico' AND o.eliminado_en IS NULL AND p.eliminado_en IS NULL
    ORDER BY o.orden, p.tipo, p.orden, p.id_prueba;

    -- 8. Pruebas generales (formato resumido): lo que guardó Ensayos y Calibración (HU-10)
    SELECT en.tipo, IFNULL(en.grupo, 0) AS grupo, en.orden, en.punto, en.carga, en.lectura, en.error, en.tolerancia, en.resultado, en.critico
    FROM   informe_ensayo en
    WHERE  en.id_informe = v_informe AND en.origen = 'tecnico' AND en.eliminado_en IS NULL
    ORDER BY (en.tipo = 'excentricidad'), en.grupo, en.orden, en.id_ensayo;

    -- 9. Opciones de las listas
    SELECT 'tipo_equipo' AS lista, m.String2 AS codigo, m.String1 AS nombre, NULL AS padre
    FROM   tabla_maestra m WHERE m.Descripcion = 'CLASIFICACION_EQUIPO' AND m.IdEmpresa = 1 AND m.eliminado_en IS NULL
    UNION ALL
    SELECT 'clasificacion', m.String2, m.String1, NULL
    FROM   tabla_maestra m WHERE m.Descripcion = 'CLASIFICACION_FALLA' AND m.IdEmpresa = 1 AND m.eliminado_en IS NULL
    UNION ALL
    SELECT 'componente', m.String2, m.String1, m.String3
    FROM   tabla_maestra m WHERE m.Descripcion = 'COMPONENTE_FALLA' AND m.IdEmpresa = 1 AND m.eliminado_en IS NULL
    ORDER BY lista, nombre;
END$$

DELIMITER ;

-- ============================================================
-- SP_ValidarServicioJefaturaMovil  (App Mobile — apoyo, no es un endpoint · SOLO LECTURA)
-- ¿El jefe puede ver este servicio? Mismo alcance que el Seguimiento del servicio (HU-30): menú de Jefatura, servicio de HOY y de su área.
-- p_mensaje NULL = puede; si no, el texto para mostrar.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ValidarServicioJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ValidarServicioJefaturaMovil(
    IN  p_id_usuario BIGINT,
    IN  p_id_os      BIGINT,
    OUT p_mensaje    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_area        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sede        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_general TINYINT DEFAULT 0;
    DECLARE v_existe      INT DEFAULT 0;

    SET p_mensaje = NULL;
    IF IFNULL(p_id_os, 0) <= 0 THEN
        SET p_mensaje = 'El servicio indicado no es válido.';
        LEAVE proc;
    END IF;
    CALL SP_ResolverJefaturaMovil(p_id_usuario, v_area, v_sede, v_aut_area, v_aut_general);
    IF v_area IS NULL THEN
        SET p_mensaje = 'Tu cargo no tiene el menú de Jefatura.';
        LEAVE proc;
    END IF;

    CALL SP_ArmarSeguimientoOperativo();
    CALL SP_ArmarAlcanceJefaturaMovil(v_area, p_id_os);
    SELECT COUNT(*) INTO v_existe FROM tmp_sg_os o JOIN tmp_jf_alc a ON a.id_os = o.id_os WHERE o.id_os = p_id_os;
    DROP TEMPORARY TABLE IF EXISTS tmp_jf_alc;
    CALL SP_LimpiarSeguimientoOperativo();
    IF v_existe = 0 THEN
        SET p_mensaje = 'El servicio no existe, no es de hoy o no pertenece a tu área.';
    END IF;
END$$

DELIMITER ;

-- ============================================================
-- SP_ListarCabecerasJefaturaMovil  (App Mobile — Seguimiento de Jefatura: equipos de la OS y si ya tienen cabecera de informe · SOLO LECTURA)
-- Resultados: 1 mensaje · 2 equipos de la OS (los mismos objetivos que ve el técnico).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarCabecerasJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ListarCabecerasJefaturaMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_msg         VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado      VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_salida_utc  DATETIME;
    DECLARE v_llegada_utc DATETIME;
    DECLARE v_hab         TINYINT;
    DECLARE v_motivo      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ValidarServicioJefaturaMovil(p_id_usuario, p_id_os, v_msg);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    CALL SP_ArmarObjetivosMovil(p_id_os, v_estado, v_salida_utc, v_llegada_utc, v_hab, v_motivo);

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT t.id_os_equipo, t.numero, t.nombre, t.marca, t.modelo, t.num_serie, t.estado,
           IF(i.id_informe IS NULL, 0, 1) AS tiene_cabecera, i.numero_informe
    FROM   tmp_obj_mov t
    LEFT JOIN informe_tecnico i ON i.id_informe = (SELECT x.id_informe FROM informe_tecnico x
                                                   WHERE x.id_os = p_id_os AND x.id_equipo = t.id_equipo AND x.eliminado_en IS NULL
                                                   ORDER BY x.id_informe DESC LIMIT 1)
    ORDER BY t.numero;
    DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerCabeceraInformeJefaturaMovil  (App Mobile — descarga de la cabecera del informe desde el Seguimiento de Jefatura · SOLO LECTURA)
-- Valida el alcance del jefe y entrega la misma cabecera que ve el técnico (SP_ObtenerCabeceraInformeMovil, p_previo = 2), a nombre de quien creó el informe.
-- Resultados: 1 mensaje; con éxito, los mismos 9 que SP_ObtenerCabeceraInformeMovil.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCabeceraInformeJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCabeceraInformeJefaturaMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_msg     VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tecnico BIGINT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ValidarServicioJefaturaMovil(p_id_usuario, p_id_os, v_msg);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SET v_tecnico = (SELECT COALESCE(it.creado_por, os.id_tecnico_principal)
                     FROM   os_equipo oe
                     JOIN   orden_servicio os  ON os.id_os = oe.id_os
                     JOIN   informe_tecnico it ON it.id_os = oe.id_os AND it.id_equipo = oe.id_equipo AND it.eliminado_en IS NULL
                     WHERE  oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL
                     ORDER BY it.id_informe DESC LIMIT 1);
    IF v_tecnico IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'El técnico todavía no registra la cabecera de este equipo.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ObtenerCabeceraInformeMovil(v_tecnico, p_id_os, p_id_os_equipo, 2);
END$$

DELIMITER ;

SELECT 'Cabecera por trabajo y Jefatura (debe ser 4)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.ROUTINES
WHERE  ROUTINE_SCHEMA = DATABASE()
  AND ((ROUTINE_NAME = 'SP_ObtenerCabeceraInformeMovil' AND ROUTINE_DEFINITION LIKE '%trabajo_codigo%')
    OR ROUTINE_NAME IN ('SP_ValidarServicioJefaturaMovil', 'SP_ListarCabecerasJefaturaMovil', 'SP_ObtenerCabeceraInformeJefaturaMovil'));
