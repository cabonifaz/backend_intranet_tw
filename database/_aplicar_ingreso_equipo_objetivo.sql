-- App móvil · Ingreso de equipos: equipo nuevo dirigido a un objetivo de la OS (con aprobación de Jefatura) y con capacidad, d y e.
-- Ejecutar COMPLETO con Alt+X en total_weight_stg y publicar el back enseguida (el SP de equipo nuevo recibe parámetros nuevos). No cambia datos (solo procedimientos). IDEMPOTENTE.

-- ============================================================
-- SP_PesosEquipo  (App Mobile — apoyo, NO es un endpoint)
-- Capacidad máxima, división mínima (d) y división de verificación de un equipo del cliente, como texto SIEMPRE en kg. Regla de la capacidad, UNA sola vez:
--   1. Equipo con alcance propio y bloqueado para certificación (solo Metrología lo cambia) o registrado en campo (lo escribió el técnico al registrarlo): manda el del equipo.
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
    DECLARE v_campo     TINYINT DEFAULT 0;
    DECLARE v_token     VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_txt       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_kg        DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_mayor_kg  DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_i         INT DEFAULT 1;

    SET p_capacidad = NULL, p_d = NULL, p_verif = NULL;

    SELECT NULLIF(TRIM(ec.alcance_maximo), ''), ec.division_minima, ec.division_verif, NULLIF(TRIM(su.alcance), ''), IFNULL(ec.bloqueado_para_servicios, 0), IFNULL(ec.registrado_en_campo, 0)
    INTO   v_equipo, v_min, v_ver, v_sumin, v_bloqueado, v_campo
    FROM   equipo_cliente ec
    LEFT JOIN suministros su ON su.id_suministro = ec.id_suministro AND su.eliminado_en IS NULL
    WHERE  ec.id_equipo = p_id_equipo
    LIMIT 1;

    IF v_sumin IS NOT NULL AND NOT ((v_bloqueado = 1 OR v_campo = 1) AND v_equipo IS NOT NULL) THEN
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
            IF v_visita IS NOT NULL
               AND EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_visita AND pe.eliminado_en IS NULL)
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
-- SP_ResolverReemplazoEquipoMovil  (App Mobile — Jefatura aprueba o rechaza el reemplazo de un equipo de la OS · escritura)
--   Solo el encargado del área de la RQ o la supervisión general (SP_ResolverAprobadorMovil).
--   Al aprobar, el equipo escaneado ocupa el lugar del equipo del objetivo (no se suma un objetivo), siempre que no esté finalizado ni tenga informe generado.
--   Si ya tenía trabajo (iniciado, ingreso, fotos, ensayos…) EMPIEZA DE CERO: lo del equipo anterior se da de baja (soft delete) y el objetivo pasa a una fila
--   nueva "por iniciar", para que nada guardado sin señal en el teléfono con el id anterior caiga en el equipo nuevo.
--   Rechazar exige un motivo. Se notifica a los técnicos de la OS y queda en la auditoría.
--   Programación parcial: las programaciones activas de la OS que tenían el equipo anterior pasan a tener el nuevo (programacion_equipo).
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
          -- un equipo en borrador solo vale si es el equipo nuevo que el técnico registró en esta misma OS
          AND  (IFNULL(ec.estado, '') <> 'borrador' OR (ec.registrado_en_campo = 1 AND ec.id_os_registro = v_id_os));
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

        -- Programación parcial: las visitas (activas) que tenían el equipo reemplazado pasan a tener el nuevo
        UPDATE programacion_equipo pe
        JOIN   programacion pr ON pr.id_programacion = pe.id_programacion AND pr.id_os = v_id_os
                              AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
        SET    pe.id_equipo = v_id_nuevo, pe.modificado_por = p_id_jefe
        WHERE  pe.id_equipo = v_id_ant AND pe.eliminado_en IS NULL
          AND  NOT EXISTS (SELECT 1 FROM (SELECT px.id_programacion FROM programacion_equipo px
                                          WHERE px.id_equipo = v_id_nuevo AND px.eliminado_en IS NULL) y
                           WHERE y.id_programacion = pe.id_programacion);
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
