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
