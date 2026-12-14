-- Quita los códigos internos de historias «(HU-..)» de los textos que ve el usuario (app e intranet).
-- Ejecutar COMPLETO con Alt+X en total_weight_stg, DESPUÉS de _aplicar_firma_por_informe.sql. Solo cambia textos. IDEMPOTENTE.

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
-- SP_CatalogoEvidenciasMovil  (App Mobile HU-11 — apoyo, no es un endpoint)
-- Las 9 evidencias del registro fotográfico de un equipo, UNA sola vez, en la tabla temporal tmp_cat_evid (el que la llama la borra al terminar):
--   orden · codigo · nombre · descripcion · obligatoria (la placa y la foto inicial: "(*) obligatorias para cerrar el equipo") ·
--   medio (foto | video | qr) · id_tipo (TIPO_EVIDENCIA de la migración 01 al que se asocia cada una).
-- Todas se necesitan para "Guardar y volver" (panel completo). Solo lectura.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_CatalogoEvidenciasMovil;

DELIMITER $$

CREATE PROCEDURE SP_CatalogoEvidenciasMovil()
BEGIN
    DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;
    CREATE TEMPORARY TABLE tmp_cat_evid (
        orden INT NOT NULL, codigo VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, nombre VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        descripcion VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, obligatoria TINYINT DEFAULT 0, medio VARCHAR(6) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
        id_tipo INT NOT NULL,
        -- Los llena SP_ResumenEvidenciasMovil (una sola vez): la última toma vigente está aprobada/forzada/omitida · fue forzada · quedó rechazada
        completa TINYINT NOT NULL DEFAULT 0, forzada TINYINT NOT NULL DEFAULT 0, rechazada TINYINT NOT NULL DEFAULT 0, PRIMARY KEY (orden));
    INSERT INTO tmp_cat_evid (orden, codigo, nombre, descripcion, obligatoria, medio, id_tipo) VALUES
        (1, 'placa',      'Placa de identificación', 'Especificaciones del equipo', 1, 'foto',  1),
        (2, 'inicial',    'Inicial',                 'Estado inicial del equipo',   1, 'foto',  1),
        (3, 'encendido',  'Encendido',               'Video del display',   0, 'video', 2),
        (4, 'desmontaje', 'Desmontaje',              'Partes desmontadas',          0, 'foto',  2),
        (5, 'abierto',    'Abierto',                 'Interior del equipo',         0, 'foto',  2),
        (6, 'prueba',     'Prueba',                  'Equipo con pesas patrón',     0, 'foto',  2),
        (7, 'final',      'Final',                   'Equipo terminado y limpio',   0, 'foto',  3),
        (8, 'informe',    'Informe',                 'Foto del informe a mano',     0, 'foto',  2),
        (9, 'qr',         'QR',                      'Etiqueta QR del equipo',      0, 'qr',    1);
END$$

DELIMITER ;

-- ============================================================
-- SP_GenerarInformeEquipoMovil  (App Mobile HU-16 — "Generar informe técnico" tras la Validación completa)
-- Con las 5 etapas conformes el técnico genera el informe técnico del equipo:
--   · el equipo pasa a COMPLETADO (os_equipo.estado_ejecucion = 'ejecutado'; se cierra su tramo de tiempo),
--   · el informe recibe su N° definitivo NNNN-AAAA de la secuencia propia (informe_secuencia, atómica; se copia también a informe_tecnico.numero, que era el borrador
--     BRR-########) y queda con generado_en / generado_por. Un informe generado es el que lista y firma la HU-17 (Firma de informes).
--   Al generarse, el informe pasa a 'pendiente_revision' con fecha_envio_revision: aparece en la bandeja «Revisión de Informes Técnicos» de la intranet (HU-56/57) para que
--   el Supervisor / Jefe de Servicio Técnico lo revise. (Antes se quedaba en 'borrador' y la intranet no lo mostraba.)
--   Reglas (una sola vez): el contexto lo valida SP_ContextoEquipoMovil (OS del técnico del token, Hard Stop de llegada, equipo iniciado); las 5 etapas
--   SP_ArmarEtapasEquipoMovil (la misma regla de SP_ValidarCierreEquipoMovil). Equipo EN EJECUCIÓN (no pausado). Idempotente: si el informe ya estaba generado
--   responde éxito con el mismo número (repetida = 1) sin tocar nada. Orden de bloqueos fijo: os_equipo → informe técnico → secuencia del año.
--   Auditoría: auditoria_evento (os_equipo y informe_tecnico).
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error) · 2 (solo éxito) id_informe, numero_informe, estado_equipo, repetida.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GenerarInformeEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_GenerarInformeEquipoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE v_msg       VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_eq     BIGINT DEFAULT NULL;
    DECLARE v_estado    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hab       TINYINT DEFAULT 0;
    DECLARE v_numero    INT DEFAULT NULL;
    DECLARE v_nombre    VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os    VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_servicio  VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_oe        BIGINT DEFAULT NULL;
    DECLARE v_informe   BIGINT DEFAULT NULL;
    DECLARE v_gen       DATETIME DEFAULT NULL;
    DECLARE v_num_inf   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_conformes INT DEFAULT 0;
    DECLARE v_anio      SMALLINT;
    DECLARE v_ultimo    INT DEFAULT 0;
    DECLARE v_n         INT;
    DECLARE v_cod       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_ahora_utc DATETIME;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_etapas_mov;
        DROP TEMPORARY TABLE IF EXISTS tmp_pend_eq;
        DROP TEMPORARY TABLE IF EXISTS tmp_cat_evid;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_estado, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    -- Bloqueos en orden fijo: el equipo (objetivo) y luego su informe
    SELECT oe.id INTO v_oe FROM os_equipo oe WHERE oe.id = p_id_os_equipo AND oe.id_os = p_id_os AND oe.eliminado_en IS NULL FOR UPDATE;
    SELECT it.id_informe, it.generado_en, it.numero_informe INTO v_informe, v_gen, v_num_inf
    FROM   informe_tecnico it
    WHERE  it.id_os = p_id_os AND it.id_equipo = v_id_eq AND it.eliminado_en IS NULL
    ORDER BY it.id_informe DESC LIMIT 1
    FOR UPDATE;

    IF v_gen IS NOT NULL THEN
        ROLLBACK;
        SELECT 2 AS IdTipoMensaje, 'El informe técnico ya estaba generado.' AS Mensaje;
        SELECT v_informe AS id_informe, v_num_inf AS numero_informe, 'completado' AS estado_equipo, 1 AS repetida;
        LEAVE proc;
    END IF;
    IF v_estado = 'pausado' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El equipo está pausado: reanúdalo para generar el informe.' AS Mensaje; LEAVE proc;
    ELSEIF v_estado <> 'en_ejecucion' OR v_hab = 0 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'El equipo debe estar en ejecución para generar el informe técnico.' AS Mensaje; LEAVE proc;
    END IF;

    -- Hard Stop: las 5 etapas conformes (la misma regla que SP_ValidarCierreEquipoMovil)
    CALL SP_ArmarEtapasEquipoMovil(p_id_os, v_id_eq, v_conformes);
    DROP TEMPORARY TABLE IF EXISTS tmp_etapas_mov;
    DROP TEMPORARY TABLE IF EXISTS tmp_pend_eq;
    IF v_informe IS NULL OR v_conformes < 5 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje,
               CONCAT('No es posible finalizar el trabajo en el equipo: ', 5 - v_conformes, IF(5 - v_conformes = 1, ' etapa está incompleta o no conforme.', ' etapas están incompletas o no conformes.'),
                      ' Revisa los pendientes.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- N° del informe: la secuencia propia del año (se salta cualquier número ya usado)
    SET v_anio = YEAR(UTC_TIMESTAMP() - INTERVAL 5 HOUR);
    INSERT IGNORE INTO informe_secuencia (anio, ultimo) VALUES (v_anio, 0);
    SELECT s.ultimo INTO v_ultimo FROM informe_secuencia s WHERE s.anio = v_anio FOR UPDATE;
    SET v_n = v_ultimo + 1;
    SET v_cod = CONCAT(LPAD(v_n, 4, '0'), '-', v_anio);
    WHILE v_n <= 9999 AND EXISTS (SELECT 1 FROM informe_tecnico x WHERE x.numero_informe = v_cod OR x.numero = v_cod) DO
        SET v_n = v_n + 1;
        SET v_cod = CONCAT(LPAD(v_n, 4, '0'), '-', v_anio);
    END WHILE;
    IF v_n > 9999 THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Se agotaron los números de informe del año.' AS Mensaje; LEAVE proc;
    END IF;
    UPDATE informe_secuencia SET ultimo = v_n WHERE anio = v_anio;

    SET v_ahora_utc = UTC_TIMESTAMP();
    UPDATE informe_tecnico
    SET    numero_informe = v_cod, numero = v_cod, generado_en = UTC_TIMESTAMP(), generado_por = p_id_usuario, modificado_por = p_id_usuario,
           estado = IF(estado = 'borrador', 'pendiente_revision', estado), fecha_envio_revision = IFNULL(fecha_envio_revision, NOW())
    WHERE  id_informe = v_informe;

    -- «Quién atiende en planta»: si el técnico no lo escribió en la cabecera, el informe queda con el contacto de la OS (el mismo que muestra la pestaña Datos)
    -- para que se pueda firmar (HU-17). Lo ya escrito no se toca.
    UPDATE informe_tecnico it
    JOIN   orden_servicio osr ON osr.id_os = it.id_os
    JOIN   contacto_cliente cc ON cc.id_contacto = osr.id_contacto AND cc.SoftDelete = 0
    SET    it.responsable_nombre   = cc.nombres,
           it.responsable_cargo    = LEFT(NULLIF(TRIM(cc.cargo), ''), 100),
           it.responsable_telefono = LEFT(NULLIF(TRIM(cc.telefono_movil), ''), 30)
    WHERE  it.id_informe = v_informe AND NULLIF(TRIM(it.responsable_nombre), '') IS NULL AND NULLIF(TRIM(cc.nombres), '') IS NOT NULL;

    -- El equipo queda COMPLETADO y se cierra su tramo de tiempo
    UPDATE os_equipo
    SET    estado_ejecucion = 'ejecutado', fecha_ejecucion = NOW(),
           acumulado_seg = acumulado_seg + IF(reanudado_utc IS NULL, 0, GREATEST(0, TIMESTAMPDIFF(SECOND, reanudado_utc, v_ahora_utc))),
           reanudado_utc = NULL, pausado = 0, motivo_pausa = NULL, pausa_requiere_aprobacion = 0, modificado_por = p_id_usuario
    WHERE  id = p_id_os_equipo;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('os_equipo', p_id_os_equipo, 'finalizar_equipo', 'en ejecución', 'completado',
            LEFT(CONCAT('Trabajo finalizado en ', IFNULL(v_nombre, 'el equipo'), ' (', v_num_os, '). Informe técnico ', v_cod, '.'), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'numero_informe', v_cod));
    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('informe_tecnico', v_informe, 'generar_informe', 'borrador', 'pendiente_revision',
            LEFT(CONCAT('Informe técnico ', v_cod, ' generado desde la app con las 5 etapas conformes; enviado a Revisión Técnica.'), 300),
            p_id_usuario, NOW(), JSON_OBJECT('id_os', p_id_os, 'id_os_equipo', p_id_os_equipo, 'numero_informe', v_cod));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, CONCAT('Informe técnico ', v_cod, ' generado.') AS Mensaje;
    SELECT v_informe AS id_informe, v_cod AS numero_informe, 'completado' AS estado_equipo, 0 AS repetida;
END$$

DELIMITER ;

-- HU-37 (Sprint 5) Detalle de la Programación (se abre desde cualquier tab de la bandeja). Solo lectura.
-- Acceso: prog_bandeja (módulo operaciones). Las acciones (registrar respuesta, reprogramar, cancelar, viáticos) vienen como
-- banderas calculadas con el usuario del token.
-- HU-38: cancelar lo permite cualquier rol con prog_gestionar (no pide aprobación); trae la solicitud de reprogramación pendiente
--   (id_solicitud_pendiente) y puede_resolver_solicitud (jefe); el historial incluye reprogramaciones, aprobaciones y la cancelación.
-- Resultados: 1 mensaje, 2 programación (datos, enlaces cruzados, próximo paso y acciones), 3 técnicos, 4 equipos reservados,
--   5 conceptos del servicio, 6 checklist de validación (4 ítems, siempre visibles), 7 alertas SSOMA sobrevenidas,
--   8 historial (timeline), 9 respuestas del cliente registradas.
-- Checklist: técnico asignado · equipos reservados · SSOMA habilitado · cronograma válido (mismo criterio que HU-36 al programar,
--   evaluado hoy: cambió algo después de programar si un documento venció, otro servicio se cruzó o la fecha ya pasó).
-- Alerta SSOMA sobrevenida: solo mientras la programación está vigente (no cancelada, orden programada o reprogramada) y su fecha
--   es de hoy en adelante. Usa SP_EvaluarSsomaProgramacion (la misma regla del buscador y de Programar) con la fecha del servicio:
--   un documento vencido, observado o que vence antes del servicio es crítico (bloquea la ejecución hasta reasignar o reprogramar);
--   uno que vence pronto es advertencia.
-- Historial: eventos de la programación y de su orden (programar, respuestas del cliente, anulación) más las solicitudes de
--   reprogramación y su resolución (os_reprogramacion), con los motivos.
-- Sin funciones almacenadas (exigen SUPER). Las tablas temporales se borran al terminar.
DROP PROCEDURE IF EXISTS SP_ObtenerDetalleProgramacion;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerDetalleProgramacion(
    IN p_id_usuario      BIGINT,
    IN p_id_programacion BIGINT
)
proc: BEGIN
    DECLARE v_id_os        BIGINT       DEFAULT NULL;
    DECLARE v_estado       VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_estado_os    VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_fecha        DATE;
    DECLARE v_ini          TIME;
    DECLARE v_fin          TIME;
    DECLARE v_creado       DATETIME;
    DECLARE v_activa       TINYINT      DEFAULT 0;
    DECLARE v_aplica       TINYINT      DEFAULT 0;
    DECLARE v_gestiona     TINYINT      DEFAULT 0;
    DECLARE v_aprueba      TINYINT      DEFAULT 0;
    DECLARE v_pendiente    BIGINT       DEFAULT NULL;
    DECLARE v_n_tec        INT          DEFAULT 0;
    DECLARE v_principal    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_n_eq_prog    INT          DEFAULT 0;
    DECLARE v_n_eq_os      INT          DEFAULT 0;
    DECLARE v_n_bloq       INT          DEFAULT 0;
    DECLARE v_motivo       VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_n_cruces     INT          DEFAULT 0;
    DECLARE v_cruces       VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_crono_ok     TINYINT      DEFAULT 1;
    DECLARE v_crono_txt    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_ultimo       VARCHAR(25)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_proximo      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;   -- primero: la limpieza de abajo genera notas que reemplazan el diagnóstico
        DROP TEMPORARY TABLE IF EXISTS tmp_det_tec;
        DROP TEMPORARY TABLE IF EXISTS tmp_det_cruce;
        DROP TEMPORARY TABLE IF EXISTS tmp_det_check;
        DROP TEMPORARY TABLE IF EXISTS tmp_det_alerta;
        DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
        CALL SP_LimpiarSsomaProgramacion();
        SELECT 3 AS IdTipoMensaje,
               CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_bandeja') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la programación operativa.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT id_os, estado, fecha_ejecucion, hora_inicio, hora_fin_estimada, creado_en
      INTO v_id_os, v_estado, v_fecha, v_ini, v_fin, v_creado
    FROM programacion
    WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL;

    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'La programación no existe.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT estado INTO v_estado_os FROM orden_servicio WHERE id_os = v_id_os;

    SET v_activa   = IF(v_estado <> 'cancelada' AND v_estado_os IN ('programada', 'reprogramada'), 1, 0);
    SET v_aplica   = IF(v_activa = 1 AND v_fecha >= CURDATE(), 1, 0);
    SET v_gestiona = IF(FN_PermisoAccion(p_id_usuario, 'prog_gestionar') = 1, 1, 0);
    SET v_aprueba  = IF(FN_PermisoAccion(p_id_usuario, 'prog_aprobar_reprogramacion') = 1, 1, 0);
    -- HU-38: solicitud de reprogramación pendiente de esta programación (también las anteriores a la HU-38, que solo traen la OS)
    SELECT MAX(rp.id_reprogramacion) INTO v_pendiente
    FROM os_reprogramacion rp
    WHERE rp.estado = 'pendiente' AND rp.eliminado_en IS NULL
      AND (rp.id_programacion = p_id_programacion OR (rp.id_programacion IS NULL AND rp.id_os = v_id_os));

    -- ── Técnicos de la programación y su situación SSOMA de hoy ───────────────
    DROP TEMPORARY TABLE IF EXISTS tmp_det_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_det_cruce;
    DROP TEMPORARY TABLE IF EXISTS tmp_det_check;
    DROP TEMPORARY TABLE IF EXISTS tmp_det_alerta;
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
    CREATE TEMPORARY TABLE tmp_det_tec (id_usuario BIGINT NOT NULL, rol VARCHAR(10) NOT NULL, PRIMARY KEY (id_usuario));
    INSERT IGNORE INTO tmp_det_tec (id_usuario, rol)
    SELECT id_usuario, rol FROM programacion_tecnico
    WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL;

    CREATE TEMPORARY TABLE tmp_ssoma_in (id_usuario BIGINT NOT NULL, PRIMARY KEY (id_usuario));
    INSERT INTO tmp_ssoma_in (id_usuario) SELECT id_usuario FROM tmp_det_tec;
    CALL SP_EvaluarSsomaProgramacion(v_id_os, v_fecha);

    SELECT COUNT(*) INTO v_n_tec FROM tmp_det_tec;
    SELECT TRIM(CONCAT(u.nombre, ' ', u.apellido)) INTO v_principal
    FROM programacion_tecnico pt JOIN usuario u ON u.id_usuario = pt.id_usuario
    WHERE pt.id_programacion = p_id_programacion AND pt.rol = 'principal' AND pt.eliminado_en IS NULL LIMIT 1;

    SELECT COUNT(*) INTO v_n_eq_prog FROM programacion_equipo WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL;
    SELECT COUNT(*) INTO v_n_eq_os   FROM os_equipo           WHERE id_os = v_id_os AND eliminado_en IS NULL;

    IF v_aplica = 1 THEN
        SELECT COUNT(*),
               GROUP_CONCAT(CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)), ': ', IFNULL(NULLIF(r.motivo_bloqueo, ''), 'documento SSOMA faltante'))
                            ORDER BY u.nombre SEPARATOR '; ')
          INTO v_n_bloq, v_motivo
        FROM tmp_ssoma_res r
        JOIN usuario u ON u.id_usuario = r.id_usuario
        WHERE r.estado IN ('bloqueado', 'pendiente');
    END IF;

    -- ── Cruces de horario con otros servicios de los mismos técnicos (dos lecturas separadas: una temporal por consulta) ──
    CREATE TEMPORARY TABLE tmp_det_cruce (numero VARCHAR(20) NOT NULL, id_usuario BIGINT NOT NULL);
    IF v_estado <> 'cancelada' THEN
        INSERT INTO tmp_det_cruce (numero, id_usuario)
        SELECT o.numero, t.id_usuario
        FROM orden_servicio o
        JOIN tmp_det_tec t ON t.id_usuario = o.id_tecnico_principal
        WHERE o.id_os <> v_id_os AND o.eliminado_en IS NULL
          AND o.estado IN ('programada', 'reprogramada', 'en_ruta', 'en_ejecucion', 'pausada', 'bloqueada')
          AND o.fecha_ejecucion = v_fecha AND o.hora_inicio < v_fin AND v_ini < o.hora_fin_estimada;
        INSERT INTO tmp_det_cruce (numero, id_usuario)
        SELECT o.numero, t.id_usuario
        FROM orden_servicio o
        JOIN os_personal pe ON pe.id_os = o.id_os AND pe.eliminado_en IS NULL
        JOIN tmp_det_tec t ON t.id_usuario = pe.id_usuario
        WHERE o.id_os <> v_id_os AND o.eliminado_en IS NULL
          AND o.estado IN ('programada', 'reprogramada', 'en_ruta', 'en_ejecucion', 'pausada', 'bloqueada')
          AND o.fecha_ejecucion = v_fecha AND o.hora_inicio < v_fin AND v_ini < o.hora_fin_estimada;
    END IF;
    SELECT COUNT(DISTINCT numero), GROUP_CONCAT(DISTINCT numero ORDER BY numero SEPARATOR ', ') INTO v_n_cruces, v_cruces FROM tmp_det_cruce;

    -- ── Cronograma válido ────────────────────────────────────────────────────
    IF v_fin <= v_ini THEN
        SET v_crono_ok = 0, v_crono_txt = 'La hora fin no es posterior a la hora de inicio.';
    ELSEIF v_n_cruces > 0 THEN
        SET v_crono_ok = 0, v_crono_txt = CONCAT('Se cruza con ', v_cruces, '.');
    ELSEIF v_activa = 1 AND v_fecha < CURDATE() THEN
        SET v_crono_ok = 0, v_crono_txt = CONCAT('La fecha ', DATE_FORMAT(v_fecha, '%d/%m/%Y'), ' ya pasó y el servicio no se ejecutó.');
    ELSE
        SET v_crono_txt = CONCAT(DATE_FORMAT(v_fecha, '%d/%m'), ' · ', TIME_FORMAT(v_ini, '%H:%i'), '-', TIME_FORMAT(v_fin, '%H:%i'));
    END IF;

    -- ── Checklist (siempre 4 ítems) ──────────────────────────────────────────
    CREATE TEMPORARY TABLE tmp_det_check (
        orden INT NOT NULL, item VARCHAR(30) NOT NULL, titulo VARCHAR(60) NOT NULL,
        cumple TINYINT NOT NULL, requiere_accion TINYINT NOT NULL, detalle VARCHAR(700) NULL
    );
    INSERT INTO tmp_det_check (orden, item, titulo, cumple, requiere_accion, detalle) VALUES
        (1, 'tecnico_asignado', 'Técnico asignado', IF(v_principal IS NULL, 0, 1), IF(v_principal IS NULL, 1, 0),
            IF(v_principal IS NULL, 'No hay técnico principal asignado.',
               CONCAT(v_principal, IF(v_n_tec > 1, CONCAT(' y ', v_n_tec - 1, ' de apoyo'), '')))),
        (2, 'equipos_reservados', 'Equipos reservados',
            IF(v_n_eq_prog > 0 OR v_n_eq_os = 0, 1, 0), IF(v_n_eq_prog > 0 OR v_n_eq_os = 0, 0, 1),
            IF(v_n_eq_prog > 0, CONCAT(v_n_eq_prog, IF(v_n_eq_prog = 1, ' equipo', ' equipos'), ' del listado de la OS'),
               IF(v_n_eq_os = 0, 'La OS no tiene equipos.', 'No hay equipos confirmados para esta programación.'))),
        (3, 'ssoma_habilitado', 'SSOMA habilitado',
            IF(v_aplica = 1 AND v_n_bloq > 0, 0, 1), IF(v_aplica = 1 AND v_n_bloq > 0, 1, 0),
            IF(v_aplica = 1 AND v_n_bloq > 0, CONCAT(v_motivo, ' — Requiere acción'),
               IF(v_aplica = 1, 'Habilitación vigente de todo el equipo', 'Sin validación (la programación ya no está vigente)'))),
        (4, 'cronograma_valido', 'Cronograma válido', v_crono_ok, IF(v_crono_ok = 1, 0, 1), v_crono_txt);

    -- ── Próximo paso ─────────────────────────────────────────────────────────
    SELECT resultado INTO v_ultimo FROM programacion_confirmacion
    WHERE id_programacion = p_id_programacion AND eliminado_en IS NULL ORDER BY id DESC LIMIT 1;

    SET v_proximo = CASE
        WHEN v_estado = 'cancelada'                          THEN 'Sin próximo paso: la programación está cancelada'
        WHEN v_aplica = 1 AND v_n_bloq > 0                   THEN 'Resolver el bloqueo SSOMA: reasignar técnico o reprogramar'
        WHEN v_ultimo = 'pidio_reprogramar' AND v_activa = 1 THEN 'Reprogramar: el cliente lo pidió'
        WHEN v_ultimo = 'cancelo'           AND v_activa = 1 THEN 'Cancelar la programación: el cliente la canceló'
        WHEN v_estado = 'pendiente_confirmacion'             THEN 'Registrar la respuesta del cliente'
        ELSE 'Ejecución en campo (Módulo 11)'
    END;

    -- 1. Header
    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    -- 2. Programación
    SELECT pr.id_programacion, pr.codigo, pr.estado,
           CASE pr.estado WHEN 'pendiente_confirmacion' THEN 'Pendiente confirmación cliente'
                          WHEN 'confirmada'             THEN 'Programado'
                          WHEN 'cancelada'              THEN 'Cancelada' END                            AS estado_label,
           os.id_os, os.numero AS numero_os, os.tipo, os.estado AS estado_os,
           os.id_expediente, e.numero AS numero_expediente,
           os.id_cliente, c.razon_social, c.ruc,
           os.id_sede, sc.nombre AS sede, sc.direccion_exacta AS ubicacion,
           COALESCE(os.id_propuesta, e.id_propuesta)                                                      AS id_propuesta,
           p.numero AS numero_propuesta, p.version AS version_propuesta,
           os.id_tipo_servicio, ts.String1 AS tipo_servicio,
           pr.fecha_ejecucion,
           TIME_FORMAT(pr.hora_inicio, '%H:%i')                                                           AS hora_inicio,
           TIME_FORMAT(pr.hora_fin_estimada, '%H:%i')                                                     AS hora_fin,
           ROUND(TIME_TO_SEC(TIMEDIFF(pr.hora_fin_estimada, pr.hora_inicio)) / 3600, 2)                   AS duracion_horas,
           pr.observaciones,
           v_principal                                                                                    AS tecnico_principal,
           v_n_tec                                                                                        AS n_tecnicos,
           v_n_eq_prog                                                                                    AS n_equipos,
           (SELECT COUNT(*) FROM os_concepto oc WHERE oc.id_os = os.id_os AND oc.eliminado_en IS NULL)    AS n_conceptos,
           v_proximo                                                                                      AS proximo_paso,
           pr.creado_en, TRIM(CONCAT(uc.nombre, ' ', uc.apellido))                                        AS creado_por_nombre,
           IF(v_aplica = 1 AND v_n_bloq > 0, 1, 0)                                                        AS bloqueo_ssoma_activo,
           -- Acciones (según los permisos del usuario del token y el estado)
           IF(v_gestiona = 1 AND v_activa = 1, 1, 0)                                                      AS puede_registrar_respuesta,
           IF(v_gestiona = 1 AND v_activa = 1, 1, 0)                                                      AS puede_reasignar,
           IF(v_activa = 1 AND (v_aprueba = 1 OR (v_gestiona = 1 AND v_pendiente IS NULL)), 1, 0)          AS puede_reprogramar,
           IF(v_aprueba = 1, 1, 0)                                                                        AS reprogramacion_directa,
           IF(v_gestiona = 1 AND v_aprueba = 0, 1, 0)                                                     AS reprogramacion_requiere_solicitud,
           IF(v_gestiona = 1 AND v_activa = 1, 1, 0)                                                      AS puede_cancelar,
           IF(v_estado = 'confirmada' AND v_activa = 1 AND v_aprueba = 1, 1, 0)                           AS puede_gestionar_viaticos,
           IF(os.id_expediente IS NOT NULL, 1, 0)                                                         AS puede_ver_expediente,
           v_pendiente                                                                                    AS id_solicitud_pendiente,
           IF(v_aprueba = 1 AND v_pendiente IS NOT NULL AND v_activa = 1, 1, 0)                           AS puede_resolver_solicitud
    FROM programacion pr
    JOIN orden_servicio os          ON os.id_os = pr.id_os
    LEFT JOIN cliente c             ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente sc       ON sc.id_sede = os.id_sede
    LEFT JOIN expediente_digital e  ON e.id_expediente = os.id_expediente
    LEFT JOIN propuesta_comercial p ON p.id_propuesta = COALESCE(os.id_propuesta, e.id_propuesta)
    LEFT JOIN tabla_maestra ts      ON ts.IdMaestro = 3 AND ts.IdEmpresa = 1 AND ts.Num1 = os.id_tipo_servicio
    LEFT JOIN usuario uc            ON uc.id_usuario = pr.creado_por
    WHERE pr.id_programacion = p_id_programacion;

    -- 3. Técnicos (principal primero) con la situación SSOMA al programar y la de hoy
    SELECT u.id_usuario, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS nombre,
           COALESCE(cg.String1, u.cargo, IF(u.area = 'metrologia', 'Metrología', 'Servicio Técnico')) AS cargo,
           pt.rol, pt.estado_ssoma AS ssoma_al_programar,
           r.estado AS ssoma_actual, IF(v_aplica = 1, NULLIF(r.motivo_bloqueo, ''), NULL) AS ssoma_motivo
    FROM programacion_tecnico pt
    JOIN usuario u            ON u.id_usuario = pt.id_usuario
    LEFT JOIN tabla_maestra cg ON cg.IdMaestro = 80 AND cg.IdEmpresa = 1 AND cg.String2 = u.cargo
    LEFT JOIN tmp_ssoma_res r  ON r.id_usuario = pt.id_usuario
    WHERE pt.id_programacion = p_id_programacion AND pt.eliminado_en IS NULL
    ORDER BY pt.rol = 'apoyo', u.nombre, u.apellido;

    -- 4. Equipos reservados
    SELECT ec.id_equipo, ec.codigo_tw, ec.marca, ec.modelo, ec.num_serie
    FROM programacion_equipo pe
    JOIN equipo_cliente ec ON ec.id_equipo = pe.id_equipo
    WHERE pe.id_programacion = p_id_programacion AND pe.eliminado_en IS NULL
    ORDER BY ec.codigo_tw, ec.id_equipo;

    -- 5. Conceptos del servicio
    SELECT oc.id AS id_os_concepto, oc.codigo, oc.descripcion, oc.alcance, IFNULL(oc.orden, oc.id) AS orden
    FROM os_concepto oc
    WHERE oc.id_os = v_id_os AND oc.eliminado_en IS NULL
    ORDER BY IFNULL(oc.orden, oc.id);

    -- 6. Checklist de validación
    SELECT item, titulo, cumple, requiere_accion, detalle FROM tmp_det_check ORDER BY orden;

    -- 7. Alertas SSOMA sobrevenidas (críticas = bloquean la ejecución; advertencias = vencen pronto).
    --    Se arman con varias sentencias: MySQL no reabre una temporal en la misma consulta (un UNION lee tmp_ssoma_det dos veces).
    CREATE TEMPORARY TABLE tmp_det_alerta (
        severidad VARCHAR(12) NOT NULL, id_usuario BIGINT NOT NULL, tecnico VARCHAR(200) NULL, requisito VARCHAR(255) NULL,
        situacion VARCHAR(20) NULL, estado_doc VARCHAR(20) NULL, fecha_vencimiento DATE NULL, dias_vencido INT NULL,
        ya_vencio TINYINT NOT NULL DEFAULT 0, mensaje VARCHAR(900) NULL
    );
    INSERT INTO tmp_det_alerta (severidad, id_usuario, tecnico, requisito, situacion, estado_doc, fecha_vencimiento, dias_vencido, ya_vencio, mensaje)
    SELECT 'critica', d.id_usuario, TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS tecnico,
           d.requisito, d.situacion, d.estado_doc, d.fecha_vencimiento,
           IF(d.fecha_vencimiento IS NOT NULL AND d.fecha_vencimiento < CURDATE(), DATEDIFF(CURDATE(), d.fecha_vencimiento), NULL) AS dias_vencido,
           IF(d.estado_doc = 'vencido' OR (d.fecha_vencimiento IS NOT NULL AND d.fecha_vencimiento < CURDATE()), 1, 0) AS ya_vencio,
           CASE WHEN d.estado_doc = 'observado'
                    THEN CONCAT('El documento ', d.requisito, ' de ', TRIM(CONCAT(u.nombre, ' ', u.apellido)), ' está observado.')
                WHEN d.estado_doc = 'vencido' OR d.fecha_vencimiento < CURDATE()
                    THEN CONCAT('El ', d.requisito, ' de ', TRIM(CONCAT(u.nombre, ' ', u.apellido)), ' venció el ',
                                IFNULL(DATE_FORMAT(d.fecha_vencimiento, '%d/%m/%Y'), '(fecha no registrada)'),
                                IF(d.fecha_vencimiento IS NULL, '', CONCAT(' (hoy +', DATEDIFF(CURDATE(), d.fecha_vencimiento), ' días)')),
                                '. La ejecución queda bloqueada hasta reasignar o reprogramar.')
                ELSE CONCAT('El ', d.requisito, ' de ', TRIM(CONCAT(u.nombre, ' ', u.apellido)), ' vence el ',
                            DATE_FORMAT(d.fecha_vencimiento, '%d/%m/%Y'), ', antes de la fecha del servicio. Reasigna o reprograma.')
           END AS mensaje
    FROM tmp_ssoma_det d
    JOIN usuario u ON u.id_usuario = d.id_usuario
    WHERE v_aplica = 1 AND d.situacion = 'bloqueado' AND d.bloquea = 1;
    INSERT INTO tmp_det_alerta (severidad, id_usuario, tecnico, requisito, situacion, estado_doc, fecha_vencimiento, dias_vencido, ya_vencio, mensaje)
    SELECT 'advertencia', d.id_usuario, TRIM(CONCAT(u.nombre, ' ', u.apellido)), d.requisito, d.situacion, d.estado_doc,
           d.fecha_vencimiento, NULL, 0,
           CONCAT('El ', d.requisito, ' de ', TRIM(CONCAT(u.nombre, ' ', u.apellido)), ' vence el ',
                  DATE_FORMAT(d.fecha_vencimiento, '%d/%m/%Y'), '; coordina su renovación con SSOMA.')
    FROM tmp_ssoma_det d
    JOIN usuario u ON u.id_usuario = d.id_usuario
    WHERE v_aplica = 1 AND d.situacion = 'por_vencer' AND d.requerido = 1;
    INSERT INTO tmp_det_alerta (severidad, id_usuario, tecnico, requisito, situacion, estado_doc, fecha_vencimiento, dias_vencido, ya_vencio, mensaje)
    SELECT 'critica', r.id_usuario, TRIM(CONCAT(u.nombre, ' ', u.apellido)),
           IF(r.bloqueado_en_otra_os = 1, 'Bloqueo SSOMA en otra orden', 'Documento SSOMA faltante'),
           IF(r.bloqueado_en_otra_os = 1, 'bloqueado', 'sin_documento'), NULL, NULL, NULL, 0,
           IF(r.bloqueado_en_otra_os = 1,
              CONCAT(TRIM(CONCAT(u.nombre, ' ', u.apellido)), ' figura bloqueado por SSOMA en otra orden activa.'),
              CONCAT('A ', TRIM(CONCAT(u.nombre, ' ', u.apellido)), ' le falta el documento que pide el cliente: ', IFNULL(r.faltantes, 'SSOMA'), '.'))
    FROM tmp_ssoma_res r
    JOIN usuario u ON u.id_usuario = r.id_usuario
    WHERE v_aplica = 1 AND (r.bloqueado_en_otra_os = 1 OR r.estado = 'pendiente');
    SELECT severidad, id_usuario, tecnico, requisito, situacion, estado_doc, fecha_vencimiento, dias_vencido, ya_vencio, mensaje
    FROM tmp_det_alerta ORDER BY severidad, tecnico, requisito;

    -- 8. Historial (timeline)
    SELECT x.fecha, x.tipo, x.titulo, x.descripcion, x.usuario, x.estado_anterior, x.estado_nuevo, x.motivo
    FROM (
        SELECT ae.registrado_en AS fecha, 1 AS ord,
               CASE ae.accion WHEN 'programar_os'   THEN 'programacion'
                              WHEN 'respuesta_cliente' THEN 'respuesta_cliente'
                              WHEN 'anular_os'      THEN 'cancelacion'
                              WHEN 'cancelar_programacion' THEN 'cancelacion'
                              WHEN 'solicitar_reprogramacion' THEN 'reprogramacion'
                              WHEN 'reprogramacion_directa' THEN 'reprogramacion'
                              WHEN 'aprobar_reprogramacion' THEN 'aprobacion'
                              WHEN 'rechazar_reprogramacion' THEN 'aprobacion'
                              WHEN 'retirar_solicitud_reprogramacion' THEN 'aprobacion'
                              ELSE 'estado' END                                       AS tipo,
               CASE ae.accion WHEN 'programar_os'   THEN 'Programación creada'
                              WHEN 'respuesta_cliente' THEN 'Respuesta del cliente'
                              WHEN 'anular_os'      THEN 'Orden anulada: programación cancelada'
                              WHEN 'cancelar_programacion' THEN 'Programación cancelada'
                              WHEN 'solicitar_reprogramacion' THEN 'Reprogramación solicitada'
                              WHEN 'reprogramacion_directa' THEN 'Reprogramación (edición directa del Jefe)'
                              WHEN 'aprobar_reprogramacion' THEN 'Reprogramación aprobada'
                              WHEN 'rechazar_reprogramacion' THEN 'Reprogramación rechazada'
                              WHEN 'retirar_solicitud_reprogramacion' THEN 'Solicitud de reprogramación retirada'
                              ELSE ae.accion END                                      AS titulo,
               ae.descripcion, TRIM(CONCAT(ua.nombre, ' ', ua.apellido))              AS usuario,
               ae.estado_anterior, ae.estado_nuevo, JSON_UNQUOTE(JSON_EXTRACT(ae.metadata, '$.motivo')) AS motivo
        FROM auditoria_evento ae
        LEFT JOIN usuario ua ON ua.id_usuario = ae.id_usuario
        WHERE (ae.entidad_tipo = 'programacion' AND ae.id_entidad = p_id_programacion)
           OR (ae.entidad_tipo = 'orden_servicio' AND ae.id_entidad = v_id_os
               AND ((ae.accion = 'programar_os'
                     AND CAST(JSON_UNQUOTE(JSON_EXTRACT(ae.metadata, '$.idProgramacion')) AS UNSIGNED) = p_id_programacion)
                    OR (ae.accion = 'anular_os' AND ae.registrado_en >= v_creado)))
        UNION ALL
        SELECT rp.fecha_solicitud, 2, 'reprogramacion', 'Reprogramación solicitada',
               CONCAT('Propone el ', DATE_FORMAT(rp.fecha_propuesta, '%d/%m/%Y'),
                      IF(rp.hora_propuesta IS NULL, '', CONCAT(' a las ', TIME_FORMAT(rp.hora_propuesta, '%H:%i'))), '. ', rp.comentario),
               TRIM(CONCAT(us.nombre, ' ', us.apellido)), NULL, NULL, mo.String1
        FROM os_reprogramacion rp
        LEFT JOIN usuario us        ON us.id_usuario = rp.id_solicitante
        LEFT JOIN tabla_maestra mo  ON mo.IdMaestro = 13 AND mo.IdEmpresa = 1 AND mo.Num1 = rp.id_motivo
        WHERE rp.id_os = v_id_os AND rp.id_programacion IS NULL AND rp.eliminado_en IS NULL AND rp.fecha_solicitud >= v_creado
        UNION ALL
        SELECT rp.fecha_resolucion, 3, 'aprobacion',
               CASE rp.estado WHEN 'aprobada' THEN 'Reprogramación aprobada' WHEN 'rechazada' THEN 'Reprogramación rechazada'
                              ELSE 'Solicitud de reprogramación cancelada' END,
               rp.comentario_resolucion, TRIM(CONCAT(ur.nombre, ' ', ur.apellido)), 'pendiente', rp.estado, mo.String1
        FROM os_reprogramacion rp
        LEFT JOIN usuario ur        ON ur.id_usuario = rp.resuelto_por
        LEFT JOIN tabla_maestra mo  ON mo.IdMaestro = 13 AND mo.IdEmpresa = 1 AND mo.Num1 = rp.id_motivo
        WHERE rp.id_os = v_id_os AND rp.id_programacion IS NULL AND rp.eliminado_en IS NULL AND rp.fecha_solicitud >= v_creado
          AND rp.estado <> 'pendiente' AND rp.fecha_resolucion IS NOT NULL
    ) x
    ORDER BY x.fecha, x.ord;

    -- 9. Respuestas del cliente registradas (la más reciente primero)
    SELECT pc.id, pc.canal,
           CASE pc.canal WHEN 'correo' THEN 'Correo' WHEN 'whatsapp' THEN 'WhatsApp'
                         WHEN 'llamada' THEN 'Llamada' ELSE 'Presencial' END            AS canal_label,
           pc.resultado,
           CASE pc.resultado WHEN 'acepto' THEN 'Aceptó la programación'
                             WHEN 'pidio_reprogramar' THEN 'Pidió reprogramar' ELSE 'Canceló' END AS resultado_label,
           pc.comentario, pc.fecha_registro, TRIM(CONCAT(ur.nombre, ' ', ur.apellido)) AS registrado_por,
           pc.informe_fisico
    FROM programacion_confirmacion pc
    LEFT JOIN usuario ur ON ur.id_usuario = pc.id_registrado_por
    WHERE pc.id_programacion = p_id_programacion AND pc.eliminado_en IS NULL
    ORDER BY pc.id DESC;

    DROP TEMPORARY TABLE IF EXISTS tmp_det_tec;
    DROP TEMPORARY TABLE IF EXISTS tmp_det_cruce;
    DROP TEMPORARY TABLE IF EXISTS tmp_det_check;
    DROP TEMPORARY TABLE IF EXISTS tmp_det_alerta;
    DROP TEMPORARY TABLE IF EXISTS tmp_ssoma_in;
    CALL SP_LimpiarSsomaProgramacion();
END$$

DELIMITER ;

-- ── Textos ya guardados: permisos, parámetros e historial ──
UPDATE tabla_maestra SET String1 = REGEXP_REPLACE(String1, ' ?\\(HU-[0-9][^()]*\\)', '') WHERE String1 REGEXP '\\(HU-[0-9]';

UPDATE auditoria_evento SET descripcion = REGEXP_REPLACE(descripcion, ' ?\\(HU-[0-9][^()]*\\)', '') WHERE descripcion REGEXP '\\(HU-[0-9]';

SELECT 'Textos con códigos HU (debe ser 0)' AS verificacion,
       (SELECT COUNT(*) FROM tabla_maestra WHERE String1 REGEXP '\\(HU-[0-9]')
     + (SELECT COUNT(*) FROM auditoria_evento WHERE descripcion REGEXP '\\(HU-[0-9]') AS total;
