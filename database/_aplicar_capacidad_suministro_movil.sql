-- ============================================================
-- App Mobile — "Capacidad Máxima" toma el campo "Alcance / Capacidad" del suministro del equipo, y la capacidad, d y e van SIEMPRE en kg.
-- Ejecutar completo (DBeaver: Alt+X). Crea 5 procedimientos de apoyo y actualiza 6. No usa funciones (no requiere el privilegio SUPER).
-- No cambia datos ni tablas permanentes. Idempotente.
-- ============================================================
-- ============================================================
-- SP_PesoEnKg  (App Mobile — apoyo, NO es un endpoint · capacidad máxima, d y e SIEMPRE en kg)
-- Lee un peso escrito como texto libre y lo devuelve en kilogramos, UNA sola vez: "0,5" es decimal; "1,500" y "80 000" son miles.
-- La unidad es la escrita en el texto (mg, g, kg, t); si no tiene, la de p_texto_unidad (el alcance del equipo); si tampoco, kg. Sin número → NULL.
-- El número se arma con la parte entera y la decimal por separado: convertir directamente un texto con punto ("0.5") a DECIMAL devolvía 0 en el servidor.
-- Es un procedimiento (no una función) porque el usuario de la BD no puede crear funciones con el log binario activo (error 1419). Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PesoEnKg;

DELIMITER $$

CREATE PROCEDURE SP_PesoEnKg(
    IN  p_texto        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_texto_unidad VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_kg           DECIMAL(18,7)
)
BEGIN
    DECLARE v_txt VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT TRIM(IFNULL(p_texto, ''));
    DECLARE v_num VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ent VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_dec VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_un  VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    SET p_kg = NULL;
    SET v_num = NULLIF(REGEXP_SUBSTR(IF(REGEXP_LIKE(v_txt, '^[0-9]+,[0-9]{1,2}([^0-9]|$)'), REPLACE(v_txt, ',', '.'), REPLACE(REPLACE(v_txt, ',', ''), ' ', '')), '[0-9]+([.][0-9]+)?'), '');

    IF v_num IS NOT NULL THEN
        SET v_ent = LEFT(SUBSTRING_INDEX(v_num, '.', 1), 11);
        SET v_dec = IF(LOCATE('.', v_num) > 0, LEFT(SUBSTRING_INDEX(v_num, '.', -1), 9), '');
        SET v_un  = LOWER(COALESCE(NULLIF(REGEXP_SUBSTR(v_txt, '[A-Za-z]+'), ''), NULLIF(REGEXP_SUBSTR(IFNULL(p_texto_unidad, ''), '[A-Za-z]+'), ''), 'kg'));
        SET p_kg  = (CAST(v_ent AS UNSIGNED) + IF(v_dec = '', 0, CAST(v_dec AS UNSIGNED) / POW(10, CHAR_LENGTH(v_dec))))
                    * CASE v_un WHEN 'g' THEN 0.001 WHEN 'mg' THEN 0.000001 WHEN 't' THEN 1000 ELSE 1 END;
    END IF;
END$$

DELIMITER ;

-- ============================================================
-- SP_TextoPesoKg  (App Mobile — apoyo, NO es un endpoint · cómo se muestran la capacidad máxima, d y e)
-- El peso en kg como texto: "500 g" → "0.5 kg", "1,500 kg" → "1500 kg" (sin separador de miles ni ceros sobrantes). La lectura es la de SP_PesoEnKg.
-- Un texto sin número ("N.I") se devuelve como está; vacío → NULL. Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_TextoPesoKg;

DELIMITER $$

CREATE PROCEDURE SP_TextoPesoKg(
    IN  p_texto        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_texto_unidad VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_salida       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    DECLARE v_kg DECIMAL(18,7) DEFAULT NULL;

    CALL SP_PesoEnKg(p_texto, p_texto_unidad, v_kg);
    IF v_kg IS NULL THEN
        SET p_salida = NULLIF(TRIM(p_texto), '');
    ELSE
        SET p_salida = CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_kg AS CHAR))), ' kg');
    END IF;
END$$

DELIMITER ;

-- ============================================================
-- SP_PesosEquipo  (App Mobile — apoyo, NO es un endpoint)
-- Capacidad máxima, división mínima (d) y división de verificación de un equipo del cliente, como texto SIEMPRE en kg. Regla de la capacidad, UNA sola vez:
--   1. Equipo bloqueado para certificación y con alcance propio: manda el del equipo (solo Metrología lo cambia).
--   2. Si no, el campo "Alcance / Capacidad" del suministro enlazado al equipo (suministros.alcance).
--   3. Si el equipo no tiene suministro, o ese campo está vacío o no tiene un número legible, el "Alcance Máximo" del equipo.
-- El campo del suministro es texto libre ("5 000 kg", "hasta 30 kg · 0 a 6000 g"): se toma la MAYOR de las cantidades con unidad (mg, g, kg, t);
-- si es solo un número, se asume kg. d y la de verificación usan su propia unidad; si no la tienen, la del alcance del equipo. Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PesosEquipo;

DELIMITER $$

CREATE PROCEDURE SP_PesosEquipo(
    IN  p_id_equipo BIGINT,
    OUT p_capacidad VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_d         VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_verif     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
BEGIN
    DECLARE v_equipo    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_min       VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ver       VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sumin     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_bloqueado TINYINT DEFAULT 0;
    DECLARE v_token     VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_txt       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_kg        DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_mayor_kg  DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_i         INT DEFAULT 1;

    SET p_capacidad = NULL, p_d = NULL, p_verif = NULL;

    SELECT NULLIF(TRIM(ec.alcance_maximo), ''), ec.division_minima, ec.division_verif, NULLIF(TRIM(su.alcance), ''), IFNULL(ec.bloqueado_para_servicios, 0)
    INTO   v_equipo, v_min, v_ver, v_sumin, v_bloqueado
    FROM   equipo_cliente ec
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro AND su.eliminado_en IS NULL
    WHERE  ec.id_equipo = p_id_equipo
    LIMIT 1;

    IF v_sumin IS NOT NULL AND NOT (v_bloqueado = 1 AND v_equipo IS NOT NULL) THEN
        -- Minúsculas y espacios "duros" (al pegar desde Word o Excel) como espacios normales
        SET v_sumin = TRIM(LOWER(REPLACE(v_sumin, CONVERT(UNHEX('C2A0') USING utf8mb4), ' ')));
        IF REGEXP_LIKE(v_sumin, '^[0-9]+([ .,][0-9]+)*$') THEN
            SET v_sumin = CONCAT(v_sumin, ' kg');
        END IF;

        cantidades: LOOP
            SET v_token = REGEXP_SUBSTR(v_sumin, '[0-9]+(( [0-9]{3})+|(,[0-9]{3})+)?([.,][0-9]+)? *(mg|kg|g|t)(?![a-z])', 1, v_i);
            IF v_token IS NULL OR v_token = '' THEN
                LEAVE cantidades;
            END IF;

            CALL SP_PesoEnKg(v_token, NULL, v_kg);
            IF v_mayor_kg IS NULL OR v_kg > v_mayor_kg THEN
                SET v_mayor_kg = v_kg;
            END IF;

            SET v_i = v_i + 1;
        END LOOP;
    END IF;

    CALL SP_TextoPesoKg(IF(v_mayor_kg IS NULL, v_equipo, CONCAT(CAST(v_mayor_kg AS CHAR), ' kg')), NULL, v_txt);
    SET p_capacidad = LEFT(v_txt, 40);
    CALL SP_TextoPesoKg(v_min, v_equipo, v_txt);
    SET p_d = LEFT(v_txt, 40);
    CALL SP_TextoPesoKg(v_ver, COALESCE(v_equipo, v_min), v_txt);
    SET p_verif = LEFT(v_txt, 40);
END$$

DELIMITER ;

-- ============================================================
-- SP_PrepararPesosEquipos  (App Mobile — apoyo, NO es un endpoint)
-- Crea vacía la tabla temporal `tmp_pesos_equipo` para los listados: quien llama inserta los id_equipo, ejecuta SP_CalcularPesosEquipos, une por id_equipo
-- y termina con DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PrepararPesosEquipos;

DELIMITER $$

CREATE PROCEDURE SP_PrepararPesosEquipos()
BEGIN
    DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo;
    CREATE TEMPORARY TABLE tmp_pesos_equipo (
        id_equipo BIGINT NOT NULL,
        capacidad VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        d         VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        verif     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        listo     TINYINT NOT NULL DEFAULT 0,
        PRIMARY KEY (id_equipo));
END$$

DELIMITER ;

-- ============================================================
-- SP_CalcularPesosEquipos  (App Mobile — apoyo, NO es un endpoint)
-- Completa capacidad, d y división de verificación (en kg, SP_PesosEquipo) de cada id_equipo insertado en `tmp_pesos_equipo` (SP_PrepararPesosEquipos).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CalcularPesosEquipos;

DELIMITER $$

CREATE PROCEDURE SP_CalcularPesosEquipos()
BEGIN
    DECLARE v_id    BIGINT DEFAULT NULL;
    DECLARE v_cap   VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_d     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    equipos: LOOP
        SET v_id = (SELECT MIN(id_equipo) FROM tmp_pesos_equipo WHERE listo = 0);
        IF v_id IS NULL THEN
            LEAVE equipos;
        END IF;

        CALL SP_PesosEquipo(v_id, v_cap, v_d, v_verif);
        UPDATE tmp_pesos_equipo SET capacidad = v_cap, d = v_d, verif = v_verif, listo = 1 WHERE id_equipo = v_id;
    END LOOP;
END$$

DELIMITER ;

-- ============================================================
-- SP_EspecEquipoMovil  (App Mobile HU-10 / HU-15 — apoyo, NO es un endpoint)
-- Especificaciones metrológicas de un equipo, UNA sola vez: clase de exactitud, unidad, capacidad máxima, d y e (división de verificación; si no tiene,
-- la división mínima). La capacidad máxima, d y e se trabajan SIEMPRE en kg: los textos los leen SP_PesosEquipo y SP_PesoEnKg (cada valor con su propia unidad;
-- si d o e no la tienen, la del alcance del equipo). Lo usan SP_ContextoEnsayoMovil (Ensayos y Calibración) y SP_GuardarCabeceraInformeMovil (EMP de la
-- prueba de una falla). Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EspecEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_EspecEquipoMovil(
    IN  p_id_equipo BIGINT,
    OUT p_clase     VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_unidad    VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_cap_max   DECIMAL(14,4),
    OUT p_d         DECIMAL(14,4),
    OUT p_e         DECIMAL(14,4)
)
BEGIN
    DECLARE v_cap   VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_d     VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_igual TINYINT DEFAULT 0;
    DECLARE v_kg    DECIMAL(18,7) DEFAULT NULL;

    SET p_clase = NULL, p_unidad = 'kg', p_cap_max = NULL, p_d = NULL, p_e = NULL;

    SELECT UPPER(NULLIF(TRIM(ec.clase_exactitud), '')), IFNULL(ec.division_verif_igual, 0)
    INTO   p_clase, v_igual
    FROM   equipo_cliente ec WHERE ec.id_equipo = p_id_equipo;

    CALL SP_PesosEquipo(p_id_equipo, v_cap, v_d, v_verif);
    CALL SP_PesoEnKg(v_cap, NULL, v_kg);
    SET p_cap_max = v_kg;
    CALL SP_PesoEnKg(v_d, NULL, v_kg);
    SET p_d = v_kg;
    CALL SP_PesoEnKg(IF(v_igual = 1, NULL, v_verif), NULL, v_kg);
    SET p_e = COALESCE(v_kg, p_d);
    SET p_unidad = 'kg';
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerCabeceraInformeMovil  (App Mobile HU-15 — Cabecera del informe: Datos · Detalle Serv. · Observación y pruebas · solo lectura)
-- Todo lo que muestran las 3 pestañas de la cabecera del informe del equipo (informe_tecnico y sus hijas, migraciones 93 / 100 / 104). El técnico sale del token; el
-- contexto (OS suya, Hard Stop de llegada, equipo iniciado) lo valida SP_ContextoEquipoMovil, UNA sola vez; el tipo de orden OS / OM, SP_TipoOrdenMovil.
--   Datos: N° de informe (NNNN-AAAA al generar; antes NULL), RQ, orden, cliente (empresa, dirección, contacto), equipo (marca, modelo, serie, código, capacidad, d, e,
--     COD TW, ubicación, clase), datos del informe (propuesta, comercial, técnico, fecha, horas, tipo de servicio) y "Quién atiende en planta" (lo guardado o, si no hay,
--     el contacto de la OS).
--   puede_editar = el equipo está EN EJECUCIÓN y el informe aún no se generó (HU-16). Sin informe todavía, todo sale vacío: se crea al primer guardado.
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 checklist de Detalle Serv. (catálogo CHECKLIST_SERVICIO del tipo OS / OM, con lo marcado) · 4 recomendaciones ·
--   5 fallas · 6 fotos de las fallas · 7 pruebas de las fallas · 8 ensayos de HU-10 (Pruebas generales, formato resumido) · 9 opciones (tipos de equipo, clasificación y
--   componente de las fallas).
--   p_previo = 1 (HU-18, descarga por adelantado con señal): usa SP_ContextoEquipoPrevioMovil (sin el Hard Stop de la llegada ni el de "equipo iniciado"); puede_editar sale 0 mientras el
--   equipo no esté en ejecución. 0 = el comportamiento de siempre.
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

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    IF IFNULL(p_previo, 0) = 1 THEN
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
           it.error_critico_motivo AS error_critico, it.ensayos_finalizado_en AS ensayos_finalizados_en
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
    SELECT o.id_observacion, o.codigo, o.orden, o.clasificacion, o.componente, o.titulo AS componente_nombre, o.detalle_extra AS clasificacion_nombre,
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
-- SP_ObtenerConstanciaMovil  (App Mobile HU-17 — "Constancia de servicio", "Falta una firma" y "Servicio cerrado" · solo lectura)
-- Datos de la constancia de una OS del técnico. El estado de firmas de los informes lo arma SP_ArmarFirmasOsMovil (una sola vez).
-- Resultados: 1 mensaje · 2 cabecera (1 fila) · 3 equipos intervenidos (los informes completos) · 4 responsables que faltan firmar.
--   Cabecera: cliente, dirección fiscal, contacto en planta (nombre, cargo, teléfono, correo), RQ, OS, fecha (Lima) y el resumen de informes (firmados de N) ·
--     la firma del cliente (modo, quién firmó, cuándo, trazos; foto = hay formato físico) · generada_en · cerrada_en · envío (en_espera | enviado | error |
--     desactivado | sin_correo, a qué correo y cuándo) · puede_generar (hay firma del cliente y al menos un informe completo) · envio_activo (parámetro
--     CONSTANCIA_ENVIO_CORREO = 1: el caso de uso envía la constancia al correo del contacto al cerrar el servicio).
--   Equipo: marca, modelo, serie, capacidad, d y e (división mínima y de verificación), ubicación, procedencia (variables ambientales HU-09) y el certificado
--     del informe (informe_tecnico.numero_certificado, HU-14).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerConstanciaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerConstanciaMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_msg   VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
        DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);

    -- Capacidad, d y e de los equipos de la constancia, siempre en kg
    CALL SP_PrepararPesosEquipos();
    INSERT IGNORE INTO tmp_pesos_equipo (id_equipo) SELECT e.id_equipo FROM tmp_fm_inf e WHERE e.completo = 1 AND e.id_equipo IS NOT NULL;
    CALL SP_CalcularPesosEquipos();

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT os.id_os AS id_os, v_num AS numero_os, COALESCE(NULLIF(c.nombre_comercial, ''), c.razon_social) AS cliente, c.direccion_fiscal AS direccion,
           cc.nombres AS contacto_nombre, cc.cargo AS contacto_cargo, NULLIF(TRIM(cc.telefono_movil), '') AS contacto_telefono, NULLIF(TRIM(cc.correo), '') AS contacto_correo,
           (SELECT rq.numero FROM expediente_digital ed JOIN requerimiento rq ON rq.id_requerimiento = ed.id_requerimiento WHERE ed.id_expediente = os.id_expediente LIMIT 1) AS numero_rq,
           DATE_FORMAT(CONVERT_TZ(UTC_TIMESTAMP(), '+00:00', '-05:00'), '%Y-%m-%d') AS fecha,
           v_inf AS informes, v_comp AS completos, v_firm AS firmados, v_resp AS responsables, v_ok AS resueltos,
           k.modo AS modo, k.firmante_nombre AS firmante, CONVERT_TZ(k.firmado_en, '+00:00', '-05:00') AS firmado_en, CAST(k.trazos AS CHAR) AS trazos,
           IF(k.ruta_foto IS NULL, 0, 1) AS tiene_foto,
           IF(k.firmado_en IS NULL, 0, 1) AS firmada, CONVERT_TZ(k.generada_en, '+00:00', '-05:00') AS generada_en, CONVERT_TZ(k.cerrada_en, '+00:00', '-05:00') AS cerrada_en,
           IFNULL(k.envio_estado, 'en_espera') AS envio_estado, k.envio_destino AS envio_destino, CONVERT_TZ(k.envio_en, '+00:00', '-05:00') AS envio_en, k.envio_detalle AS envio_detalle,
           IF(k.firmado_en IS NOT NULL AND v_comp > 0 AND k.cerrada_en IS NULL, 1, 0) AS puede_generar,
           IF(IFNULL((SELECT MAX(m.Num2) FROM tabla_maestra m WHERE m.Descripcion = 'PARAMETRO_PROGRAMACION' AND m.String2 = 'CONSTANCIA_ENVIO_CORREO' AND m.eliminado_en IS NULL), 0) = 1, 1, 0) AS envio_activo
    FROM   orden_servicio os
    LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN contacto_cliente cc ON cc.id_contacto = os.id_contacto AND cc.SoftDelete = 0
    LEFT JOIN os_constancia k ON k.id_os = os.id_os
    WHERE  os.id_os = p_id_os;

    SELECT e.equipo AS equipo, ec.marca AS marca, ec.modelo AS modelo, NULLIF(TRIM(ec.num_serie), '') AS serie, p.capacidad AS capacidad,
           p.d AS d, p.verif AS e, NULLIF(ec.ubicacion_especifica, '') AS ubicacion, e.codigo_equipo AS codigo,
           (SELECT va.procedencia FROM variable_ambiental va WHERE va.id_os = p_id_os AND va.id_equipo = e.id_equipo AND va.eliminado_en IS NULL ORDER BY va.id_variable DESC LIMIT 1) AS procedencia,
           it.numero_certificado AS certificado
    FROM   tmp_fm_inf e
    JOIN   equipo_cliente ec ON ec.id_equipo = e.id_equipo
    LEFT JOIN tmp_pesos_equipo p ON p.id_equipo = e.id_equipo
    LEFT JOIN informe_tecnico it ON it.id_informe = e.id_informe
    WHERE  e.completo = 1
    ORDER BY e.n;

    SELECT r.nombre AS nombre, r.cargo AS cargo, r.informes AS informes
    FROM   tmp_fm_resp r WHERE r.resuelto = 0 ORDER BY r.nombre;

    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;
    DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo;
END$$

DELIMITER ;

-- ============================================================
-- SP_ArmarInstrumentosRecepcionOmMovil  (App Mobile HU-23 Recepción de instrumentos (OM) — apoyo, NO es un endpoint)
-- Con las OM de `tmp_rom_os` (SP_ArmarOmTecnicoMovil) deja en la tabla temporal `tmp_rom_inst` los instrumentos de cada una (os_equipo no eliminados) y si ya fueron
-- RECIBIDOS: UNA sola regla de «instrumento recibido» = tiene una fila no eliminada en om_recepcion_equipo cuya recepción (om_recepcion) tampoco está eliminada.
-- Un instrumento se recibe una sola vez por OM; si hubiera más de una fila se toma la primera.
-- Columnas: id_os · id_os_equipo · id_equipo · numero (1..n dentro de la OM) · nombre · marca · modelo · serie · capacidad · codigo_cliente · codigo_tw ·
--   recibido (0/1) · id_recepcion · id_recepcion_equipo · estado_fisico · observaciones · accesorios (JSON) · fotos (n.º de fotos de la recepción) · recibido_utc.
-- El nombre sale igual que en los objetivos del servicio (suministro → clasificación → «Equipo»).
-- Quien la llame debe terminar con DROP TEMPORARY TABLE IF EXISTS tmp_rom_inst. Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ArmarInstrumentosRecepcionOmMovil;

DELIMITER $$

CREATE PROCEDURE SP_ArmarInstrumentosRecepcionOmMovil()
BEGIN
    DROP TEMPORARY TABLE IF EXISTS tmp_rom_inst;
    CREATE TEMPORARY TABLE tmp_rom_inst (
        id_os BIGINT NOT NULL,
        id_os_equipo BIGINT NOT NULL,
        id_equipo BIGINT NOT NULL,
        numero INT NOT NULL,
        nombre VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL,
        marca VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        modelo VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        serie VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        capacidad VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        codigo_cliente VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        codigo_tw VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        recibido TINYINT NOT NULL DEFAULT 0,
        id_recepcion BIGINT NULL,
        id_recepcion_equipo BIGINT NULL,
        estado_fisico VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        observaciones VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        accesorios JSON NULL,
        fotos INT NOT NULL DEFAULT 0,
        recibido_utc DATETIME NULL,
        PRIMARY KEY (id_os_equipo));

    INSERT INTO tmp_rom_inst (id_os, id_os_equipo, id_equipo, numero, nombre, marca, modelo, serie, capacidad, codigo_cliente, codigo_tw,
                              recibido, id_recepcion, id_recepcion_equipo, estado_fisico, observaciones, accesorios, fotos, recibido_utc)
    SELECT oe.id_os, oe.id, oe.id_equipo,
           ROW_NUMBER() OVER (PARTITION BY oe.id_os ORDER BY IFNULL(oe.orden, oe.id), oe.id),
           LEFT(REPLACE(COALESCE(NULLIF(TRIM(su.descripcion), ''), tc.String1, ec.clasificacion, 'Equipo'), '|', ' '), 150),
           ec.marca, ec.modelo, NULLIF(TRIM(ec.num_serie), ''), NULL, NULLIF(ec.codigo_cliente, ''), ec.codigo_tw,
           IF(re.id_recepcion_equipo IS NULL, 0, 1), re.id_recepcion, re.id_recepcion_equipo, re.estado_fisico, re.observaciones, re.accesorios,
           (SELECT COUNT(*) FROM om_recepcion_foto f WHERE f.id_recepcion_equipo = re.id_recepcion_equipo AND f.eliminado_en IS NULL),
           r.recibido_utc
    FROM   os_equipo oe
    JOIN   tmp_rom_os o ON o.id_os = oe.id_os
    JOIN   equipo_cliente ec ON ec.id_equipo = oe.id_equipo
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro
    LEFT JOIN tabla_maestra tc ON tc.IdMaestro = 71 AND tc.IdEmpresa = 1 AND tc.String2 = ec.clasificacion
    LEFT JOIN (SELECT x.id_os_equipo, MIN(x.id_recepcion_equipo) AS id_recepcion_equipo
               FROM   om_recepcion_equipo x
               JOIN   om_recepcion xr ON xr.id_recepcion = x.id_recepcion AND xr.eliminado_en IS NULL
               WHERE  x.eliminado_en IS NULL
               GROUP BY x.id_os_equipo) pr ON pr.id_os_equipo = oe.id
    LEFT JOIN om_recepcion_equipo re ON re.id_recepcion_equipo = pr.id_recepcion_equipo
    LEFT JOIN om_recepcion r ON r.id_recepcion = re.id_recepcion
    WHERE  oe.eliminado_en IS NULL;

    -- Capacidad de cada instrumento, siempre en kg
    CALL SP_PrepararPesosEquipos();
    INSERT IGNORE INTO tmp_pesos_equipo (id_equipo) SELECT id_equipo FROM tmp_rom_inst;
    CALL SP_CalcularPesosEquipos();
    UPDATE tmp_rom_inst i JOIN tmp_pesos_equipo p ON p.id_equipo = i.id_equipo SET i.capacidad = p.capacidad;
    DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo;
END$$

DELIMITER ;

-- ============================================================
-- SP_ContextoCorrelativoMovil  (App Mobile HU-14 — apoyo, NO es un endpoint)
-- Valida y arma, UNA sola vez, el contexto del técnico para pedir / usar el correlativo de un equipo: la OS es suya, Hard Stop de llegada y equipo iniciado
-- (SP_ContextoEquipoMovil), los datos del equipo y el estado de su informe técnico. Deja UNA fila en la tabla temporal `tmp_cc_ctx` (quien la llame debe
-- terminar con DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx). `mensaje` trae el texto para el técnico cuando algo impide continuar (lo demás queda NULL).
--   tipo_orden: según la RQ, servicio técnico → OS, metrología → OM (igual que SP_ObtenerTrabajoEquipoMovil).
--   ens_final: cuándo se finalizaron los ensayos (HU-10). resultado: Conforme / No conforme (resultado_global que deja HU-10) o NULL.
--   tecnico_metrologia: el técnico recibe la reserva diaria de correlativos (SP_ArmarTecnicosMetrologiaMovil).
-- Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ContextoCorrelativoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ContextoCorrelativoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_eq    BIGINT DEFAULT NULL;
    DECLARE v_est_eq   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hab      TINYINT DEFAULT 0;
    DECLARE v_numero   INT DEFAULT NULL;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_servicio VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_area     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_rq       VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_final    DATETIME DEFAULT NULL;
    DECLARE v_global   VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cert     VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_critico  VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_serie    VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cod_cli  VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cod_tw   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_clase    VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_alcance  VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_es_tec   TINYINT DEFAULT 0;
    DECLARE v_d        VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_est_eq, v_hab, v_numero, v_nombre, v_num_os, v_servicio);

    IF v_msg IS NULL THEN
        SELECT asr.area_usuario, rq.numero INTO v_area, v_rq
        FROM   orden_servicio os
        JOIN   expediente_digital ed  ON ed.id_expediente = os.id_expediente
        JOIN   requerimiento      rq  ON rq.id_requerimiento = ed.id_requerimiento
        LEFT JOIN area_servicio_rq asr ON asr.id_area_rq = rq.id_area
        WHERE  os.id_os = p_id_os LIMIT 1;

        SELECT it.id_informe, it.ensayos_finalizado_en, it.resultado_global, it.numero_certificado, it.error_critico_motivo
        INTO   v_informe, v_final, v_global, v_cert, v_critico
        FROM   informe_tecnico it
        WHERE  it.id_os = p_id_os AND it.id_equipo = v_id_eq AND it.eliminado_en IS NULL
        ORDER BY it.id_informe DESC LIMIT 1;

        SELECT ec.num_serie, ec.codigo_cliente, ec.codigo_tw, ec.clase_exactitud
        INTO   v_serie, v_cod_cli, v_cod_tw, v_clase
        FROM   equipo_cliente ec WHERE ec.id_equipo = v_id_eq LIMIT 1;
        CALL SP_PesosEquipo(v_id_eq, v_alcance, v_d, v_verif);

        CALL SP_ArmarTecnicosMetrologiaMovil();
        SELECT COUNT(*) INTO v_es_tec FROM tmp_tm_tec WHERE id_usuario = p_id_usuario;
        DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_cc_ctx;
    CREATE TEMPORARY TABLE tmp_cc_ctx (
        mensaje VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        id_os BIGINT, id_os_equipo BIGINT, id_equipo BIGINT, numero_os VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        nombre_equipo VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, numero INT, estado_equipo VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        habilitado TINYINT, tipo_orden VARCHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, numero_rq VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        id_informe BIGINT NULL, ens_final DATETIME NULL, resultado VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        numero_certificado VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        num_serie VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL, codigo_cliente VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        codigo_tw VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL, clase VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
        capacidad VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL, tecnico_metrologia TINYINT);

    INSERT INTO tmp_cc_ctx
    VALUES (v_msg, p_id_os, p_id_os_equipo, v_id_eq, v_num_os, v_nombre, v_numero, v_est_eq, v_hab, IF(v_area = 'metrologia', 'OM', 'OS'), v_rq,
            v_informe, v_final,
            IF(v_final IS NULL, NULL, IF(v_global = 'fuera' OR v_critico IS NOT NULL, 'No conforme', 'Conforme')),
            v_cert, v_serie, v_cod_cli, v_cod_tw, v_clase, v_alcance, v_es_tec);
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerCorrelativosJefaturaMovil  (App Mobile HU-34 — "Correlativos · Solicitudes de los técnicos" del Jefe de Metrología · solo lectura)
-- Solo para el área de Metrología (la misma regla del menú de Jefatura: SP_ResolverJefaturaMovil); los demás reciben un mensaje.
-- Resultados: 1 mensaje · 2 KPIs (1 fila) · 3 tickets · 4 reserva por técnico.
--   KPIs: pendientes = tickets solicitados · asignados_hoy = tickets asignados (o ya usados) HOY (hora de Lima) · reservados = correlativos de la reserva diaria
--         aún libres · siguiente_sugerido = el siguiente CC-####-AAAA de la secuencia única (SP_SiguienteCorrelativoMovil, sin consumirlo) · reserva_diaria = cuántos
--         recibe cada técnico (parámetro CORRELATIVO_RESERVA_DIARIA).
--   Tickets: primero los pendientes (los más recientes arriba) y luego los asignados hoy. Equipo = código del cliente (o COD TW) y capacidad; tipo de certificado;
--         patrón = patron_ensayo del informe técnico (HU-10 aún no lo llena: queda vacío); resultado = Conforme / No conforme de los ensayos (HU-10);
--         minutos = antigüedad de la solicitud; correlativo / asignado_en / asignado_por cuando ya se asignó (hora de Lima); anticipado = 1 si el técnico lo pidió en ruta.
--   Reserva: por cada técnico de Metrología (SP_ArmarTecnicosMetrologiaMovil) con correlativos reservados o usados por confirmar: libres, codigos_libres
--         ("CC-1721-2026 · CC-1722-2026"), usados y usados_texto ("CC-1718-2026 usado · por confirmar").
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCorrelativosJefaturaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCorrelativosJefaturaMovil(
    IN p_id_usuario BIGINT
)
proc: BEGIN
    DECLARE v_area        VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_sede        VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_area    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aut_general TINYINT DEFAULT 0;
    DECLARE v_hoy         DATE;
    DECLARE v_num         INT;
    DECLARE v_cod         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_anio        SMALLINT;
    DECLARE v_reserva     INT DEFAULT 2;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    CALL SP_ResolverJefaturaMovil(p_id_usuario, v_area, v_sede, v_aut_area, v_aut_general);
    IF v_area IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_area <> 'metrologia' THEN
        SELECT 1 AS IdTipoMensaje, 'Correlativos se habilita solo para el área de Metrología.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_hoy = DATE(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    CALL SP_SiguienteCorrelativoMovil(0, v_num, v_cod, v_anio);
    SELECT IFNULL(MAX(m.Num2), 2) INTO v_reserva
    FROM   tabla_maestra m WHERE m.Descripcion = 'PARAMETRO_PROGRAMACION' AND m.String2 = 'CORRELATIVO_RESERVA_DIARIA' AND m.eliminado_en IS NULL;
    IF v_reserva < 0 OR v_reserva > 10 THEN SET v_reserva = 2; END IF;
    CALL SP_ArmarTecnicosMetrologiaMovil();
    -- Capacidad de los equipos de los tickets que se listan, siempre en kg
    CALL SP_PrepararPesosEquipos();
    INSERT IGNORE INTO tmp_pesos_equipo (id_equipo)
    SELECT t.id_equipo FROM ticket_metrologia t
    WHERE  t.eliminado_en IS NULL AND t.id_equipo IS NOT NULL
      AND  (t.estado = 'solicitado'
            OR (t.estado IN ('asignado', 'despachado') AND DATE(CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00')) = v_hoy));
    CALL SP_CalcularPesosEquipos();

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 KPIs
    SELECT (SELECT COUNT(*) FROM ticket_metrologia t WHERE t.eliminado_en IS NULL AND t.estado = 'solicitado')                                   AS pendientes,
           (SELECT COUNT(*) FROM ticket_metrologia t
            WHERE  t.eliminado_en IS NULL AND t.estado IN ('asignado', 'despachado')
              AND  DATE(CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00')) = v_hoy)                                                             AS asignados_hoy,
           (SELECT COUNT(*) FROM correlativo_metrologia c WHERE c.eliminado_en IS NULL AND c.estado = 'reservado')                             AS reservados,
           v_cod                                                                                                                                 AS siguiente_sugerido,
           v_reserva                                                                                                                             AS reserva_diaria;

    -- 3 Tickets: pendientes y asignados hoy
    SELECT t.id_ticket_met AS id_ticket, t.numero AS numero, t.estado AS estado,
           TRIM(CONCAT(IFNULL(ut.nombre, ''), ' ', IFNULL(ut.apellido, ''))) AS tecnico,
           os.numero AS numero_os,
           COALESCE(NULLIF(TRIM(su.descripcion), ''), ec.clasificacion) AS equipo,
           COALESCE(ec.codigo_cliente, ec.codigo_tw) AS codigo_equipo, pe.capacidad AS capacidad,
           tc.String1 AS tipo_certificado, t.notas AS observacion,
           (SELECT NULLIF(TRIM(it.patron_ensayo), '') FROM informe_tecnico it
            WHERE it.id_os = t.id_os AND it.id_equipo = t.id_equipo AND it.eliminado_en IS NULL ORDER BY it.id_informe DESC LIMIT 1) AS patron,
           (SELECT IF(it.ensayos_finalizado_en IS NULL, NULL, IF(it.resultado_global = 'fuera' OR it.error_critico_motivo IS NOT NULL, 'No conforme', 'Conforme'))
            FROM informe_tecnico it
            WHERE it.id_os = t.id_os AND it.id_equipo = t.id_equipo AND it.eliminado_en IS NULL ORDER BY it.id_informe DESC LIMIT 1) AS resultado,
           CONVERT_TZ(t.fecha_solicitud, '+00:00', '-05:00') AS solicitado_en,
           GREATEST(0, TIMESTAMPDIFF(MINUTE, t.fecha_solicitud, UTC_TIMESTAMP())) AS minutos,
           t.correlativo_asignado AS correlativo,
           CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00') AS asignado_en,
           TRIM(CONCAT(IFNULL(uj.nombre, ''), ' ', IFNULL(uj.apellido, ''))) AS asignado_por,
           IFNULL(t.anticipado, 0) AS anticipado
    FROM   ticket_metrologia t
    JOIN   orden_servicio os ON os.id_os = t.id_os
    LEFT JOIN equipo_cliente ec ON ec.id_equipo = t.id_equipo
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro
    LEFT JOIN tmp_pesos_equipo pe ON pe.id_equipo = t.id_equipo
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    LEFT JOIN usuario ut ON ut.id_usuario = t.id_tecnico_solicitante
    LEFT JOIN usuario uj ON uj.id_usuario = t.id_metrologo_asignado
    WHERE  t.eliminado_en IS NULL
      AND  (t.estado = 'solicitado'
            OR (t.estado IN ('asignado', 'despachado') AND DATE(CONVERT_TZ(t.fecha_asignacion, '+00:00', '-05:00')) = v_hoy))
    ORDER BY IF(t.estado = 'solicitado', 0, 1), t.fecha_solicitud DESC, t.id_ticket_met DESC
    LIMIT 60;

    -- 4 Reserva por técnico
    SELECT x.id_usuario AS id_usuario, x.nombre AS tecnico,
           SUM(x.estado = 'reservado') AS libres,
           IFNULL(GROUP_CONCAT(IF(x.estado = 'reservado', x.codigo, NULL) ORDER BY x.anio, x.numero SEPARATOR ' · '), '') AS codigos_libres,
           SUM(x.estado = 'usado') AS usados,
           IFNULL(GROUP_CONCAT(IF(x.estado = 'usado', CONCAT(x.codigo, ' usado · por confirmar'), NULL) ORDER BY x.anio, x.numero SEPARATOR ' · '), '') AS usados_texto
    FROM  (SELECT tt.id_usuario, tt.nombre, c.estado, c.codigo, c.anio, c.numero
           FROM   tmp_tm_tec tt
           JOIN   correlativo_metrologia c ON c.id_tecnico = tt.id_usuario AND c.estado IN ('reservado', 'usado') AND c.eliminado_en IS NULL
                                                    AND (c.estado = 'reservado' OR c.usado_en >= UTC_TIMESTAMP() - INTERVAL 7 DAY)) x
    GROUP BY x.id_usuario, x.nombre
    ORDER BY x.nombre
    LIMIT 50;

    DROP TEMPORARY TABLE IF EXISTS tmp_tm_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_pesos_equipo;
END$$

DELIMITER ;

-- Comprobación: lo que tiene cada equipo enlazado a un suministro y lo que mostrará la app
CALL SP_PrepararPesosEquipos();
INSERT IGNORE INTO tmp_pesos_equipo (id_equipo)
SELECT ec.id_equipo FROM equipo_cliente ec JOIN suministros su ON su.id_suministro = ec.id_suministro
WHERE  ec.SoftDelete = 0 AND NULLIF(TRIM(su.alcance), '') IS NOT NULL;
CALL SP_CalcularPesosEquipos();
SELECT ec.id_equipo, ec.codigo_tw, ec.marca, ec.modelo, su.alcance AS alcance_suministro, ec.alcance_maximo AS alcance_equipo,
       ec.bloqueado_para_servicios AS bloqueado, p.capacidad AS capacidad_en_la_app, ec.division_minima AS d_del_equipo, p.d AS d_en_la_app
FROM   tmp_pesos_equipo p
JOIN   equipo_cliente ec ON ec.id_equipo = p.id_equipo
JOIN   suministros su ON su.id_suministro = ec.id_suministro
ORDER BY ec.id_equipo DESC;
