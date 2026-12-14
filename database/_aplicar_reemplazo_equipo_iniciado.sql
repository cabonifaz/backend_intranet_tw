-- App móvil · Cambiar el equipo de un objetivo ya iniciado (con aprobación de Jefatura): al aprobar empieza de cero.
-- Ejecutar COMPLETO con Alt+X en total_weight_stg ANTES de publicar la app. No cambia datos (solo procedimientos). IDEMPOTENTE.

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
-- Resultados: 1 mensaje; 2 (id_os_equipo, id_equipo, codigo_tw, marca, modelo, num_serie, codigo_cliente, ubicacion, reemplaza_id_os_equipo, reemplaza_codigo_tw, reemplaza_nombre).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AgregarEquipoExistenteOsMovil;

DELIMITER $$

CREATE PROCEDURE SP_AgregarEquipoExistenteOsMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT,
    IN p_codigo     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_solo_verificar TINYINT,
    IN p_id_os_equipo_objetivo BIGINT
)
proc: BEGIN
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

    CALL SP_EvaluarCampoMovil(p_id_os, v_estado_os, v_salida_utc, v_llegada_utc, v_habilitado, v_motivo_no);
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
    SELECT pr.id_programacion INTO v_id_prog
    FROM   programacion pr
    WHERE  pr.id_os = p_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
    ORDER BY pr.id_programacion DESC LIMIT 1;
    SELECT COUNT(*) INTO v_n_prog FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.eliminado_en IS NULL;

    -- Con objetivo elegido, el escaneado no puede ser su equipo actual ni el de otro objetivo de la lista
    IF IFNULL(p_id_os_equipo_objetivo, 0) > 0 AND EXISTS (SELECT 1 FROM os_equipo oe
               WHERE oe.id_os = p_id_os AND oe.id_equipo = v_id_equipo AND oe.eliminado_en IS NULL
                 AND (v_n_prog = 0 OR oe.ingresado_en_campo = 1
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
-- SP_ResolverReemplazoEquipoMovil  (App Mobile — Jefatura aprueba o rechaza el reemplazo de un equipo de la OS · escritura)
--   Solo el encargado del área de la RQ o la supervisión general (SP_ResolverAprobadorMovil).
--   Al aprobar, el equipo escaneado ocupa el lugar del equipo del objetivo (no se suma un objetivo), siempre que no esté finalizado ni tenga informe generado.
--   Si ya tenía trabajo (iniciado, ingreso, fotos, ensayos…) EMPIEZA DE CERO: lo del equipo anterior se da de baja (soft delete) y el objetivo pasa a una fila
--   nueva "por iniciar", para que nada guardado sin señal en el teléfono con el id anterior caiga en el equipo nuevo.
--   Rechazar exige un motivo. Se notifica a los técnicos de la OS y queda en la auditoría.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ResolverReemplazoEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ResolverReemplazoEquipoMovil(
    IN p_id_jefe      BIGINT,
    IN p_id_solicitud BIGINT,
    IN p_aprobar      TINYINT,
    IN p_comentario   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_jefe        VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_area_jefe   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_general     TINYINT DEFAULT 0;
    DECLARE v_id_os       BIGINT DEFAULT NULL;
    DECLARE v_numero      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado_os   VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_principal   BIGINT DEFAULT NULL;
    DECLARE v_area_os     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_estado      VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_obj      BIGINT DEFAULT NULL;
    DECLARE v_id_ant      BIGINT DEFAULT NULL;
    DECLARE v_id_nuevo    BIGINT DEFAULT NULL;
    DECLARE v_id_tecnico  BIGINT DEFAULT NULL;
    DECLARE v_cod_ant     VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cod_nuevo   VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_vigente     TINYINT DEFAULT 0;
    DECLARE v_activo      TINYINT DEFAULT 0;
    DECLARE v_dup         BIGINT DEFAULT NULL;
    DECLARE v_id_dest     BIGINT DEFAULT NULL;
    DECLARE v_com         VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aprobar     TINYINT DEFAULT 0;
    DECLARE v_empezado    TINYINT DEFAULT 0;
    DECLARE v_nuevo       VARCHAR(12)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SET v_aprobar = IF(IFNULL(p_aprobar, 0) = 1, 1, 0);
    SET v_com     = NULLIF(TRIM(IFNULL(p_comentario, '')), '');
    SET v_nuevo   = IF(v_aprobar = 1, 'aprobada', 'rechazada');

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))) INTO v_jefe
    FROM   usuario u WHERE u.id_usuario = p_id_jefe AND u.eliminado_en IS NULL AND u.estado = 'activo';
    IF v_jefe IS NOT NULL THEN
        CALL SP_ResolverAprobadorMovil(p_id_jefe, v_area_jefe, v_general);
        SET v_general = IFNULL(v_general, 0);
    END IF;
    IF v_jefe IS NULL OR (v_area_jefe IS NULL AND v_general = 0) THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el encargado del área puede resolver el reemplazo de equipos.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_aprobar = 0 AND (v_com IS NULL OR CHAR_LENGTH(v_com) < 3) THEN
        SELECT 1 AS IdTipoMensaje, 'Indica el motivo por el que no autorizas el reemplazo.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT MAX(r.id_os) INTO v_id_os FROM reemplazo_equipo_os r WHERE r.id_solicitud = p_id_solicitud AND r.eliminado_en IS NULL;
    IF v_id_os IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'No se encontró la solicitud de reemplazo.' AS Mensaje;
        LEAVE proc;
    END IF;

    START TRANSACTION;

    SELECT os.numero, os.estado, os.id_tecnico_principal INTO v_numero, v_estado_os, v_principal
    FROM   orden_servicio os WHERE os.id_os = v_id_os AND os.eliminado_en IS NULL
    FOR UPDATE;
    IF v_numero IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Orden de servicio no encontrada.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT r.estado, r.id_os_equipo, r.id_equipo_anterior, r.id_equipo_nuevo, r.id_tecnico
    INTO   v_estado, v_id_obj, v_id_ant, v_id_nuevo, v_id_tecnico
    FROM   reemplazo_equipo_os r WHERE r.id_solicitud = p_id_solicitud AND r.eliminado_en IS NULL
    FOR UPDATE;
    IF v_estado <> 'pendiente' THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta solicitud ya la resolvió otra persona.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_area_os = (SELECT asr.area_usuario
                     FROM   orden_servicio os
                     JOIN   expediente_digital ed ON ed.id_expediente    = os.id_expediente
                     JOIN   requerimiento      rq ON rq.id_requerimiento = ed.id_requerimiento
                     JOIN   area_servicio_rq  asr ON asr.id_area_rq      = rq.id_area
                     WHERE  os.id_os = v_id_os LIMIT 1);
    IF v_general = 0 AND v_area_os IS NOT NULL AND v_area_os <> v_area_jefe THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Este servicio no es de tu área: lo autoriza el encargado del área indicada en la RQ.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_cod_ant   = (SELECT codigo_tw FROM equipo_cliente WHERE id_equipo = v_id_ant);
    SET v_cod_nuevo = (SELECT codigo_tw FROM equipo_cliente WHERE id_equipo = v_id_nuevo);

    IF v_aprobar = 1 THEN
        IF v_estado_os IN ('finalizada', 'anulada') THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'El servicio ya está cerrado: rechaza la solicitud.' AS Mensaje;
            LEAVE proc;
        END IF;
        SELECT IF(COUNT(*) > 0, 1, 0) INTO v_vigente
        FROM   os_equipo oe
        WHERE  oe.id = v_id_obj AND oe.id_os = v_id_os AND oe.eliminado_en IS NULL AND oe.id_equipo = v_id_ant
          AND  IFNULL(oe.estado_ejecucion, 'pendiente') <> 'ejecutado'
          AND  NOT EXISTS (SELECT 1 FROM informe_tecnico it WHERE it.id_os = v_id_os AND it.id_equipo = v_id_ant AND it.generado_en IS NOT NULL AND it.eliminado_en IS NULL);
        IF v_vigente = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, 'El objetivo ya se finalizó o cambió de equipo: ya no se puede reemplazar, rechaza la solicitud.' AS Mensaje;
            LEAVE proc;
        END IF;
        SELECT IF(COUNT(*) > 0, 1, 0) INTO v_activo
        FROM   equipo_cliente ec
        WHERE  ec.id_equipo = v_id_nuevo AND ec.SoftDelete = 0
          AND  IF(ec.es_activo = 0 OR ec.estado = 'inactivo' OR ec.estado_operativo = 'evaluacion', 0, 1) = 1
          AND  IFNULL(ec.estado, '') <> 'borrador';
        IF v_activo = 0 THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, CONCAT(IFNULL(v_cod_nuevo, 'El equipo escaneado'), ' ya no está activo: rechaza la solicitud.') AS Mensaje;
            LEAVE proc;
        END IF;

        -- ¿El objetivo ya tenía algo registrado con el equipo anterior?
        SELECT IF(IFNULL(oe.estado_ejecucion, 'pendiente') <> 'pendiente' OR oe.iniciado_utc IS NOT NULL
                  OR EXISTS (SELECT 1 FROM os_equipo_ingreso i WHERE i.id_os_equipo = oe.id)
                  OR EXISTS (SELECT 1 FROM informe_tecnico it WHERE it.id_os = v_id_os AND it.id_equipo = v_id_ant AND it.eliminado_en IS NULL)
                  OR EXISTS (SELECT 1 FROM evidencia_fotografica f WHERE f.id_os = v_id_os AND f.id_equipo = v_id_ant AND f.eliminado_en IS NULL), 1, 0)
        INTO   v_empezado
        FROM   os_equipo oe WHERE oe.id = v_id_obj;

        -- Empieza de cero: lo del equipo anterior en esta OS deja de contar (queda en la base, dado de baja)
        UPDATE informe_tecnico SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE evidencia_fotografica SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE variable_ambiental SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE repuesto_instalado SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE os_equipo_observacion SET eliminado_en = NOW() WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE lectura_informe_fisico_movil SET eliminado_en = NOW() WHERE id_os = v_id_os AND id_equipo = v_id_ant AND eliminado_en IS NULL;
        UPDATE os_equipo_ingreso SET eliminado_en = NOW() WHERE id_os_equipo = v_id_obj AND eliminado_en IS NULL;
        DELETE FROM os_equipo_etapa WHERE id_os = v_id_os AND id_equipo = v_id_ant;     -- clave única: si ese equipo volviera, empieza limpio
        UPDATE ticket_metrologia SET estado = 'cancelado', modificado_en = NOW() WHERE id_os = v_id_os AND id_equipo = v_id_ant AND estado = 'solicitado' AND eliminado_en IS NULL;

        SELECT oe.id INTO v_dup FROM os_equipo oe
        WHERE  oe.id_os = v_id_os AND oe.id_equipo = v_id_nuevo AND oe.eliminado_en IS NULL AND oe.id <> v_id_obj LIMIT 1;
        IF v_dup IS NOT NULL THEN
            -- el equipo ya tenía una fila (oculta) en esta OS: se deja visible y el objetivo reemplazado sale de la OS
            UPDATE os_equipo SET ingresado_en_campo = 1 WHERE id = v_dup;
            UPDATE os_equipo SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id = v_id_obj;
            SET v_id_dest = v_dup;
        ELSEIF v_empezado = 1 THEN
            -- Objetivo nuevo en el mismo lugar de la lista, "por iniciar"
            INSERT INTO os_equipo (id_os, id_equipo, id_tipo_intervencion, orden, ingresado_en_campo, estado_ejecucion, creado_por)
            SELECT oe.id_os, v_id_nuevo, oe.id_tipo_intervencion, IFNULL(oe.orden, oe.id), 1, 'pendiente', p_id_jefe
            FROM   os_equipo oe WHERE oe.id = v_id_obj;
            SET v_id_dest = LAST_INSERT_ID();
            UPDATE os_concepto_equipo SET id_os_equipo = v_id_dest WHERE id_os_equipo = v_id_obj AND eliminado_en IS NULL;
            UPDATE os_equipo SET eliminado_en = NOW(), eliminado_por = p_id_jefe WHERE id = v_id_obj;
        ELSE
            UPDATE os_equipo SET id_equipo = v_id_nuevo, ingresado_en_campo = 1 WHERE id = v_id_obj;
            SET v_id_dest = v_id_obj;
        END IF;
    END IF;

    UPDATE reemplazo_equipo_os
    SET    estado = v_nuevo, id_jefe = p_id_jefe, resuelto_en = NOW(), comentario = v_com, modificado_por = p_id_jefe
    WHERE  id_solicitud = p_id_solicitud;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT d.id_usuario, 5,
           IF(v_aprobar = 1, 'Reemplazo de equipo aprobado', 'Reemplazo de equipo rechazado'),
           LEFT(CONCAT(v_numero, ' · ', v_jefe,
                       IF(v_aprobar = 1,
                          CONCAT(' aprobó el cambio: ', IFNULL(v_cod_nuevo, 'el equipo escaneado'), ' ocupa el lugar de ', IFNULL(v_cod_ant, 'ese equipo'), '.'),
                          CONCAT(' no aprobó cambiar ', IFNULL(v_cod_ant, 'el equipo'), ' por ', IFNULL(v_cod_nuevo, 'el escaneado'), '.')),
                       IF(v_com IS NULL, '', CONCAT(IF(v_aprobar = 1, ' Comentario: ', ' Motivo: '), v_com))), 3000),
           'orden_servicio', v_id_os, NOW(), p_id_jefe
    FROM (
        SELECT v_id_tecnico AS id_usuario FROM DUAL
        UNION
        SELECT v_principal FROM DUAL WHERE v_principal IS NOT NULL
        UNION
        SELECT op.id_usuario FROM os_personal op WHERE op.id_os = v_id_os AND op.eliminado_en IS NULL
    ) d;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('os_equipo', IFNULL(v_id_dest, v_id_obj), IF(v_aprobar = 1, 'reemplazar_equipo_objetivo', 'rechazar_reemplazo_equipo'), v_cod_ant, v_cod_nuevo,
            LEFT(CONCAT(v_jefe, IF(v_aprobar = 1, ' aprobó', ' no aprobó'), ' cambiar ', IFNULL(v_cod_ant, 'el equipo'), ' por ', IFNULL(v_cod_nuevo, 'el escaneado'), ' en ', v_numero), 300),
            p_id_jefe, NOW(), JSON_OBJECT('id_solicitud', p_id_solicitud, 'id_os', v_id_os, 'comentario', v_com));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_aprobar = 1, 'Reemplazo aprobado: el equipo ya se cambió en la OS.', 'Reemplazo no autorizado.') AS Mensaje;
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
                         CONCAT('N/S ', NULLIF(TRIM(en.num_serie), '')), NULLIF(TRIM(en.ubicacion_especifica), ''),
                         IF(r.estado = 'pendiente' AND EXISTS (SELECT 1 FROM os_equipo ox WHERE ox.id = r.id_os_equipo
                                    AND (IFNULL(ox.estado_ejecucion, 'pendiente') <> 'pendiente'
                                         OR EXISTS (SELECT 1 FROM os_equipo_ingreso ix WHERE ix.id_os_equipo = ox.id AND ix.eliminado_en IS NULL))),
                            'ATENCIÓN: el objetivo ya tiene trabajo registrado. Al aprobar se descarta y empieza de cero con el equipo escaneado.', NULL)) AS descripcion,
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

SELECT 'Cambio de equipo iniciado (debe ser 3)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.ROUTINES
WHERE  ROUTINE_SCHEMA = DATABASE()
  AND  ((ROUTINE_NAME = 'SP_AgregarEquipoExistenteOsMovil' AND ROUTINE_DEFINITION LIKE '%ya es un objetivo de esta OS%')
     OR (ROUTINE_NAME = 'SP_ResolverReemplazoEquipoMovil' AND ROUTINE_DEFINITION LIKE '%v_empezado%')
     OR (ROUTINE_NAME = 'SP_ObtenerAprobacionDetalleMovil' AND ROUTINE_DEFINITION LIKE '%empieza de cero%'));
