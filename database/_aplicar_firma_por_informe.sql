-- App móvil · Firma por informe: cada informe generado tiene su propia firma; los nuevos nacen pendientes.
-- Ejecutar COMPLETO con Alt+X en total_weight_stg ANTES de publicar la app. IDEMPOTENTE.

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
-- Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ArmarFirmasOsMovil;

DELIMITER $$

CREATE PROCEDURE SP_ArmarFirmasOsMovil(
    IN  p_id_os    BIGINT,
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
           CASE WHEN it.id_informe IS NULL THEN 'Falta finalizar el trabajo en el equipo (HU-16)'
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
      AND  EXISTS (SELECT 1 FROM vw_objetivo_visible vv WHERE vv.id_os_equipo = oe.id)   -- un informe por objetivo de la OS (los mismos equipos que ve el técnico), no por cada fila oculta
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
-- SP_ObtenerFirmasComparablesMovil  (App Mobile HU-17 — apoyo del caso de uso, solo lectura)
-- Lo que necesita el servicio de similitud antes de aceptar una firma por dispositivo: el umbral (FIRMA_SIMILITUD_MAXIMA_PCT, 90 por defecto) y las firmas
-- por dispositivo YA registradas en la misma OS por OTRAS personas (nombre y trazos; las del mismo responsable en otros informes no cuentan). La comparación la hace el servicio .NET ComparadorFirmas.
-- Resultados: 1 mensaje · 2 umbral (1 fila) · 3 firmas de otros responsables.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerFirmasComparablesMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerFirmasComparablesMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_clave      VARCHAR(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg    VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_umbral INT DEFAULT 90;
    DECLARE v_nombre_resp VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cargo_resp  VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_horas INT; DECLARE v_vence DATETIME; DECLARE v_seg INT;
    DECLARE v_inf INT; DECLARE v_comp INT; DECLARE v_firm INT; DECLARE v_resp INT; DECLARE v_ok INT; DECLARE v_listo TINYINT;

    CALL SP_ContextoFirmaMovil(p_id_usuario, p_id_os, v_msg, v_num);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje;
        LEAVE proc;
    END IF;
    SELECT IFNULL(MAX(m.Num2), 90) INTO v_umbral
    FROM   tabla_maestra m WHERE m.Descripcion = 'PARAMETRO_PROGRAMACION' AND m.String2 = 'FIRMA_SIMILITUD_MAXIMA_PCT' AND m.eliminado_en IS NULL;
    IF v_umbral < 50 OR v_umbral > 100 THEN SET v_umbral = 90; END IF;

    -- De quién es la firma que se va a registrar: cada informe tiene su clave, así que la persona se reconoce por nombre y cargo
    CALL SP_ArmarFirmasOsMovil(p_id_os, v_horas, v_vence, v_seg, v_inf, v_comp, v_firm, v_resp, v_ok, v_listo);
    SELECT r.nombre, r.cargo INTO v_nombre_resp, v_cargo_resp FROM tmp_fm_resp r WHERE r.clave = p_clave;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_inf;
    DROP TEMPORARY TABLE IF EXISTS tmp_fm_resp;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT v_umbral AS umbral_pct;
    SELECT f.nombre AS nombre, CAST(f.trazos AS CHAR) AS trazos
    FROM   os_firma_responsable f
    WHERE  f.id_os = p_id_os AND f.clave <> IFNULL(p_clave, '') AND f.modo = 'dispositivo' AND f.trazos IS NOT NULL
      AND  NOT (v_nombre_resp IS NOT NULL AND TRIM(f.nombre) = TRIM(v_nombre_resp) AND TRIM(IFNULL(f.cargo, '')) = TRIM(IFNULL(v_cargo_resp, '')))
    ORDER BY f.id_firma;
END$$

DELIMITER ;

-- ============================================================
-- SP_ObtenerInformesRevisionMovil  (App Mobile HU-33 — "Informes por revisar" del Jefe de Área · solo lectura)
-- La misma bandeja de Revisión Técnica de la intranet (HU-56): SP_ArmarBaseInformes, permiso rt_bandeja, con el alcance de la app (regla ÁREA + ROL: SP_FijarAlcanceInformesMovil).
--   p_grupo (pestaña): por_revisar (vacío = por_revisar) · en_correccion · aprobados.
--     por_revisar   informes enviados por el técnico y aún sin revisar (pendiente_revision y pendiente_precotizacion de la bandeja) que NO están observados.
--     en_correccion informes OBSERVADOS por el jefe (estado observado): esperan la corrección del técnico.
--     aprobados     informes revisados (revisado / aprobado): los 30 más recientes.
--   p_busqueda (hasta 80 caracteres): N° de informe, N° de OS, cliente, técnico, equipo, código TW o N° de serie.
--   KPIs (siempre sobre TODO el alcance, sin pestaña ni búsqueda): pendientes (= por_revisar) · observados (= en_correccion) · sin_evidencias (por_revisar sin fotos) ·
--     sla_vencido (por_revisar con más horas de espera que RT_SLA_REVISION_HORAS, 48 h por defecto).
--   Orden: por_revisar → SLA vencido primero y luego los más antiguos · en_correccion → plazo más próximo · aprobados → los más recientes.
--   firmado_cliente: la OS del informe ya tiene una firma de responsable (dispositivo o formato físico, no "ausente"); el detalle muestra el estado exacto del informe.
--   Fechas: texto ISO sin zona (yyyy-MM-ddTHH:mm:ss, hora de Lima), como el resto de la app.
-- Resultados: 1 mensaje · 2 KPIs (1 fila) · 3 informes. Requiere las migraciones 93 y 121.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerInformesRevisionMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerInformesRevisionMovil(
    IN p_id_usuario BIGINT,
    IN p_grupo      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_busqueda   VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_grupo    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_busqueda VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_patron   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_tiene    TINYINT DEFAULT 0;
    DECLARE v_limite   INT DEFAULT 200;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;
        DROP TEMPORARY TABLE IF EXISTS tmp_irm;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'rt_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la revisión de informes técnicos.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_grupo = LOWER(TRIM(IFNULL(p_grupo, '')));
    IF v_grupo = '' THEN SET v_grupo = 'por_revisar'; END IF;
    IF v_grupo NOT IN ('por_revisar', 'en_correccion', 'aprobados') THEN
        SELECT 1 AS IdTipoMensaje, 'El grupo de informes no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_busqueda = NULLIF(TRIM(IFNULL(p_busqueda, '')), '');
    IF v_busqueda IS NOT NULL AND CHAR_LENGTH(v_busqueda) > 80 THEN
        SELECT 1 AS IdTipoMensaje, 'La búsqueda no puede superar los 80 caracteres.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_busqueda IS NOT NULL THEN
        SET v_patron = CONCAT('%', REPLACE(REPLACE(REPLACE(v_busqueda, '\\', '\\\\'), '%', '\\%'), '_', '\\_'), '%');
    END IF;
    IF v_grupo = 'aprobados' THEN SET v_limite = 30; END IF;

    CALL SP_FijarAlcanceInformesMovil(p_id_usuario, v_tiene);
    IF v_tiene = 0 THEN
        SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;
        SELECT 1 AS IdTipoMensaje, 'Tu cargo no tiene el menú de Jefatura.' AS Mensaje;
        LEAVE proc;
    END IF;

    CALL SP_ArmarBaseInformes(p_id_usuario, NULL);
    SET @tw_inf_usuario = NULL, @tw_inf_ver_todo = NULL, @tw_inf_area = NULL;

    DROP TEMPORARY TABLE IF EXISTS tmp_irm;
    CREATE TEMPORARY TABLE tmp_irm AS
    SELECT b.id_informe,
           b.numero_informe,
           b.numero_os,
           b.razon_social                                   AS cliente,
           b.equipo,
           b.codigo_tw,
           b.numero_serie,
           b.tecnico,
           CASE WHEN b.estado IN ('revisado', 'aprobado') THEN 'aprobados'
                WHEN b.estado = 'observado'               THEN 'en_correccion'
                ELSE 'por_revisar' END                      AS pestana,
           b.n_fotos                                        AS evidencias,
           b.n_forzadas                                     AS forzadas,
           -- La firma es de ESTE informe (la misma clave que arma SP_ArmarFirmasOsMovil)
           IF(EXISTS (SELECT 1 FROM informe_tecnico fx
                      JOIN orden_servicio fo ON fo.id_os = fx.id_os
                      LEFT JOIN contacto_cliente fc ON fc.id_contacto = fo.id_contacto AND fc.SoftDelete = 0
                      JOIN os_firma_responsable f ON f.id_os = fx.id_os AND f.clave = MD5(CONCAT(
                           LOWER(TRIM(COALESCE(NULLIF(TRIM(fx.responsable_nombre), ''), fc.nombres))), '|',
                           LOWER(TRIM(IFNULL(IF(NULLIF(TRIM(fx.responsable_nombre), '') IS NULL, fc.cargo, fx.responsable_cargo), ''))), '|', fx.id_informe))
                      WHERE fx.id_informe = b.id_informe AND f.modo IN ('dispositivo', 'fisico')), 1, 0) AS firmado_cliente,
           b.horas_espera,
           b.sla_vencido,
           c.plazo_en,
           b.fecha_revision
    FROM   tmp_rt_base b
    LEFT JOIN informe_correccion c ON c.id_informe = b.id_informe AND c.estado = 'pendiente' AND c.eliminado_en IS NULL;
    DROP TEMPORARY TABLE IF EXISTS tmp_rt_base;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2 KPIs (todo el alcance)
    SELECT IFNULL(SUM(pestana = 'por_revisar'), 0)                                     AS pendientes,
           IFNULL(SUM(pestana = 'en_correccion'), 0)                                   AS observados,
           IFNULL(SUM(pestana = 'por_revisar' AND evidencias = 0), 0)                  AS sin_evidencias,
           IFNULL(SUM(pestana = 'por_revisar' AND sla_vencido = 1), 0)                 AS sla_vencido,
           DATE_FORMAT(UTC_TIMESTAMP() - INTERVAL 5 HOUR, '%H:%i')                     AS actualizado,
           30                                                                          AS refresco_segundos
    FROM   tmp_irm;

    -- 3 Informes de la pestaña
    SELECT i.id_informe, i.numero_informe, i.numero_os, i.cliente, i.equipo, i.codigo_tw, i.tecnico,
           CASE i.pestana WHEN 'aprobados' THEN 'aprobado' ELSE i.pestana END            AS estado,
           i.evidencias, i.forzadas, i.firmado_cliente, i.horas_espera, i.sla_vencido,
           DATE_FORMAT(i.plazo_en, '%Y-%m-%dT%H:%i:%s')                                  AS plazo_en
    FROM   tmp_irm i
    WHERE  i.pestana = v_grupo
      AND  (v_patron IS NULL
            OR CONCAT_WS(' ', i.numero_informe, i.numero_os, i.cliente, i.tecnico, i.equipo, i.codigo_tw, i.numero_serie) LIKE v_patron)
    ORDER BY IF(v_grupo = 'por_revisar', i.sla_vencido, 0) DESC,
             IF(v_grupo = 'por_revisar', i.horas_espera, 0) DESC,
             IF(v_grupo = 'en_correccion', i.plazo_en, NULL) ASC,
             IF(v_grupo = 'aprobados', i.fecha_revision, NULL) DESC,
             i.id_informe DESC
    LIMIT v_limite;

    DROP TEMPORARY TABLE IF EXISTS tmp_irm;
END$$

DELIMITER ;

-- ── Datos: las firmas ya hechas se copian a los informes que EXISTÍAN cuando se firmó ──
-- Antes la firma era del responsable para toda la OS. Los informes generados DESPUÉS de firmar quedan pendientes. No borra nada; se puede repetir.
INSERT IGNORE INTO os_firma_responsable (id_os, clave, nombre, cargo, telefono, modo, trazos, hash_firma, nombre_firmante, ruta_foto, motivo, version,
                                         firmado_en, firmado_por, creado_por)
SELECT f.id_os, MD5(CONCAT(x.persona, '|', x.id_informe)), f.nombre, f.cargo, f.telefono, f.modo, f.trazos, f.hash_firma, f.nombre_firmante, f.ruta_foto,
       f.motivo, f.version, f.firmado_en, f.firmado_por, f.creado_por
FROM   os_firma_responsable f
JOIN  (SELECT it.id_os, it.id_informe, it.generado_en,
              CONCAT(LOWER(TRIM(COALESCE(NULLIF(TRIM(it.responsable_nombre), ''), cc.nombres))), '|',
                     LOWER(TRIM(IFNULL(IF(NULLIF(TRIM(it.responsable_nombre), '') IS NULL, cc.cargo, it.responsable_cargo), '')))) AS persona
       FROM   informe_tecnico it
       JOIN   orden_servicio o ON o.id_os = it.id_os
       LEFT JOIN contacto_cliente cc ON cc.id_contacto = o.id_contacto AND cc.SoftDelete = 0
       WHERE  it.eliminado_en IS NULL AND it.generado_en IS NOT NULL) x
  ON   x.id_os = f.id_os AND f.clave = MD5(x.persona) AND x.generado_en <= f.firmado_en;

SELECT 'Firma por informe (debe ser 3)' AS verificacion, COUNT(*) AS total
FROM   information_schema.ROUTINES
WHERE  ROUTINE_SCHEMA = DATABASE()
  AND ((ROUTINE_NAME = 'SP_ArmarFirmasOsMovil' AND ROUTINE_DEFINITION LIKE '%it.id_informe)), NULL)%')
    OR (ROUTINE_NAME = 'SP_ObtenerFirmasComparablesMovil' AND ROUTINE_DEFINITION LIKE '%v_nombre_resp%')
    OR (ROUTINE_NAME = 'SP_ObtenerInformesRevisionMovil' AND ROUTINE_DEFINITION LIKE '%fx.id_informe = b.id_informe%'));
