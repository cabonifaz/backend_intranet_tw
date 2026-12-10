-- ============================================================
-- Actualización del equipo por diferencia en la placa (App Mobile).
-- No crea ni cambia tablas ni toca datos. Solo procedimientos. IDEMPOTENTE.
-- Requiere _aplicar_reemplazo_equipo_aprobacion.sql. Ejecutar COMPLETO en DBeaver (Alt+X) sobre total_weight_stg.
-- ============================================================

-- ============================================================
-- SP_EvaluarPlacaForzada  (App Mobile — qué cambiaría al aprobar una foto de placa forzada · SOLO LECTURA)
--   Aplica solo si la foto de placa está forzada, vigente y la IA leyó una serie DISTINTA a la del equipo (regla de SP_RegistrarEvidenciaMovil).
--   p_id_otro: equipo registrado del mismo cliente (mismo cliente o RUC) que tiene esa serie. NULL = no existe: se corrige la ficha actual.
--   p_texto: lo que se le muestra a Jefatura antes de decidir.
-- Sin resultados: solo parámetros de salida.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_EvaluarPlacaForzada;

DELIMITER $$

CREATE PROCEDURE SP_EvaluarPlacaForzada(
    IN  p_id_evidencia BIGINT,
    OUT p_aplica       TINYINT,
    OUT p_id_os        BIGINT,
    OUT p_id_equipo    BIGINT,
    OUT p_id_otro      BIGINT,
    OUT p_serie        VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_marca        VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_modelo       VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_capacidad    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_texto        VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_json      LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cliente   BIGINT DEFAULT NULL;
    DECLARE v_ruc       VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_serie_act VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_marca_act VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_mod_act   VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_codigo    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cap_ia    VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_cap_act   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_d         VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_verif     VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_token     VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_kg        DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_mayor_kg  DECIMAL(18,7) DEFAULT NULL;
    DECLARE v_txt       VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro_cod  VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_otro_nom  VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_i         INT DEFAULT 1;

    SET p_aplica = 0, p_id_os = NULL, p_id_equipo = NULL, p_id_otro = NULL, p_serie = NULL, p_marca = NULL, p_modelo = NULL, p_capacidad = NULL, p_texto = NULL;

    SELECT f.id_os, f.id_equipo, f.resultado_ia
    INTO   p_id_os, p_id_equipo, v_json
    FROM   evidencia_fotografica f
    WHERE  f.id_evidencia = p_id_evidencia AND f.codigo = 'placa' AND f.override_aprobado = 1 AND f.vigente = 1 AND f.eliminado_en IS NULL
      AND  f.motivo_rechazo_ia LIKE 'La serie de la placa (%) no coincide con la del equipo%';
    IF p_id_equipo IS NULL OR v_json IS NULL OR JSON_VALID(v_json) = 0 THEN
        LEAVE proc;
    END IF;

    SET p_serie  = LEFT(IF(JSON_TYPE(JSON_EXTRACT(v_json, '$.serie')) = 'STRING', NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.serie'))), ''), NULL), 80);
    SET p_marca  = LEFT(IF(JSON_TYPE(JSON_EXTRACT(v_json, '$.marca')) = 'STRING', NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.marca'))), ''), NULL), 80);
    SET p_modelo = LEFT(IF(JSON_TYPE(JSON_EXTRACT(v_json, '$.modelo')) = 'STRING', NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.modelo'))), ''), NULL), 80);
    SET v_cap_ia = LEFT(LOWER(IF(JSON_TYPE(JSON_EXTRACT(v_json, '$.capacidad')) = 'STRING', NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(v_json, '$.capacidad'))), ''), NULL)), 200);

    SELECT NULLIF(TRIM(ec.num_serie), ''), ec.marca, ec.modelo, ec.codigo_tw INTO v_serie_act, v_marca_act, v_mod_act, v_codigo
    FROM   equipo_cliente ec WHERE ec.id_equipo = p_id_equipo;
    IF p_serie IS NULL OR UPPER(REGEXP_REPLACE(IFNULL(p_serie, ''), '[^A-Za-z0-9]', '')) = '' OR UPPER(REGEXP_REPLACE(IFNULL(p_serie, ''), '[^A-Za-z0-9]', '')) = UPPER(REGEXP_REPLACE(IFNULL(v_serie_act, ''), '[^A-Za-z0-9]', '')) THEN
        LEAVE proc;     -- sin serie legible, o la ficha ya se corrigió
    END IF;
    SET p_aplica = 1;

    SELECT os.id_cliente, NULLIF(TRIM(c.ruc), '') INTO v_cliente, v_ruc
    FROM   orden_servicio os LEFT JOIN cliente c ON c.id_cliente = os.id_cliente
    WHERE  os.id_os = p_id_os;

    SELECT ec.id_equipo, ec.codigo_tw, TRIM(CONCAT(IFNULL(ec.marca, ''), ' ', IFNULL(ec.modelo, '')))
    INTO   p_id_otro, v_otro_cod, v_otro_nom
    FROM   equipo_cliente ec
    WHERE  ec.SoftDelete = 0 AND ec.id_equipo <> p_id_equipo
      AND  (ec.id_cliente = v_cliente
            OR (v_ruc IS NOT NULL AND ec.id_cliente IN (SELECT c2.id_cliente FROM cliente c2 WHERE NULLIF(TRIM(c2.ruc), '') = v_ruc)))
      AND  UPPER(REGEXP_REPLACE(IFNULL(ec.num_serie, ''), '[^A-Za-z0-9]', '')) = UPPER(REGEXP_REPLACE(IFNULL(p_serie, ''), '[^A-Za-z0-9]', ''))
    ORDER BY (ec.es_activo = 1) DESC, (UPPER(REGEXP_REPLACE(IFNULL(ec.marca, ''), '[^A-Za-z0-9]', '')) = UPPER(REGEXP_REPLACE(IFNULL(p_marca, ''), '[^A-Za-z0-9]', ''))) DESC, (UPPER(REGEXP_REPLACE(IFNULL(ec.modelo, ''), '[^A-Za-z0-9]', '')) = UPPER(REGEXP_REPLACE(IFNULL(p_modelo, ''), '[^A-Za-z0-9]', ''))) DESC, ec.id_equipo
    LIMIT 1;

    IF p_id_otro IS NOT NULL THEN
        SET p_texto = LEFT(CONCAT('Al aprobar, el equipo del servicio cambia de ', IFNULL(v_codigo, 'actual'), ' a ', IFNULL(v_otro_cod, 'el de la placa'),
                                  IF(IFNULL(v_otro_nom, '') = '', '', CONCAT(' (', v_otro_nom, ')')), ', N/S ', p_serie,
                                  ': las fotos y datos ya registrados pasan a ese equipo.'), 500);
        LEAVE proc;
    END IF;

    -- Capacidad: la mayor cantidad con unidad que se lee en la placa, solo si difiere de la actual
    IF v_cap_ia IS NOT NULL THEN
        cantidades: LOOP
            SET v_token = REGEXP_SUBSTR(v_cap_ia, '[0-9]+(( [0-9]{3})+|(,[0-9]{3})+)?([.,][0-9]+)? *(mg|kg|g|t)(?![a-z])', 1, v_i);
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
    IF v_mayor_kg IS NOT NULL THEN
        CALL SP_PesosEquipo(p_id_equipo, v_cap_act, v_d, v_verif);
        CALL SP_TextoPesoKg(CONCAT(CAST(v_mayor_kg AS CHAR), ' kg'), NULL, v_txt);
        IF NOT (v_txt <=> v_cap_act) THEN
            SET p_capacidad = LEFT(v_txt, 40);
        END IF;
    END IF;

    IF UPPER(REGEXP_REPLACE(IFNULL(p_marca, ''), '[^A-Za-z0-9]', '')) IN ('', UPPER(REGEXP_REPLACE(IFNULL(v_marca_act, ''), '[^A-Za-z0-9]', ''))) THEN SET p_marca = NULL; END IF;
    IF UPPER(REGEXP_REPLACE(IFNULL(p_modelo, ''), '[^A-Za-z0-9]', '')) IN ('', UPPER(REGEXP_REPLACE(IFNULL(v_mod_act, ''), '[^A-Za-z0-9]', ''))) THEN SET p_modelo = NULL; END IF;

    SET p_texto = LEFT(CONCAT('Ningún equipo del cliente tiene la serie ', p_serie, ': al aprobar se corrige la ficha de ', IFNULL(v_codigo, 'este equipo'),
                              ' · N/S ', IFNULL(v_serie_act, '—'), ' → ', p_serie,
                              IF(p_marca IS NULL, '', CONCAT(' · marca ', IFNULL(v_marca_act, '—'), ' → ', p_marca)),
                              IF(p_modelo IS NULL, '', CONCAT(' · modelo ', IFNULL(v_mod_act, '—'), ' → ', p_modelo)),
                              IF(p_capacidad IS NULL, '', CONCAT(' · capacidad ', IFNULL(v_cap_act, '—'), ' → ', p_capacidad))), 500);
END$$

DELIMITER ;

-- ============================================================
-- SP_AplicarPlacaForzada  (App Mobile — Jefatura aprobó una foto de placa de otro equipo · escritura, dentro de la transacción de quien la llama)
--   Si la serie es de otro equipo registrado del cliente: ese equipo pasa a ser el del objetivo y recibe todo lo registrado en la OS.
--   Si no existe: se corrigen serie, marca, modelo y capacidad de la ficha actual con lo leído en la placa.
--   En ambos casos queda en equipo_historial (lo muestra la app en el historial del equipo).
--   Salida: p_error (no se puede aplicar: no se aprueba) · p_aviso (lo que se hizo). Ambos NULL = la placa no cambia nada.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AplicarPlacaForzada;

DELIMITER $$

CREATE PROCEDURE SP_AplicarPlacaForzada(
    IN  p_id_evidencia BIGINT,
    IN  p_id_jefe      BIGINT,
    OUT p_error        VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_aviso        VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_aplica    TINYINT DEFAULT 0;
    DECLARE v_id_os     BIGINT;
    DECLARE v_id_eq     BIGINT;
    DECLARE v_id_otro   BIGINT;
    DECLARE v_serie     VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_marca     VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_modelo    VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_capacidad VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_texto     VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero    VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_jefe      VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_motivo    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_codigo    VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_otro_cod  VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_otro_act  TINYINT DEFAULT 1;
    DECLARE v_id_oe     BIGINT DEFAULT NULL;
    DECLARE v_dup       BIGINT DEFAULT NULL;
    DECLARE v_dup_usado TINYINT DEFAULT 0;
    DECLARE v_id_prog   BIGINT DEFAULT NULL;
    DECLARE v_n_prog    INT DEFAULT 0;
    DECLARE v_serie_act VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_marca_act VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_mod_act   VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap_act   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_d         VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_verif     VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_sumin     BIGINT DEFAULT NULL;
    DECLARE v_sumin_manda TINYINT DEFAULT 0;

    SET p_error = NULL, p_aviso = NULL;

    CALL SP_EvaluarPlacaForzada(p_id_evidencia, v_aplica, v_id_os, v_id_eq, v_id_otro, v_serie, v_marca, v_modelo, v_capacidad, v_texto);
    IF IFNULL(v_aplica, 0) = 0 THEN
        LEAVE proc;
    END IF;

    SELECT os.numero INTO v_numero FROM orden_servicio os WHERE os.id_os = v_id_os;
    SELECT LEFT(TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))), 100) INTO v_jefe FROM usuario u WHERE u.id_usuario = p_id_jefe;
    SET v_motivo = LEFT(CONCAT('Diferencia en la placa en ', v_numero, ', aprobada por ', IFNULL(v_jefe, 'Jefatura')), 300);
    SELECT codigo_tw INTO v_codigo FROM equipo_cliente WHERE id_equipo = v_id_eq;

    IF v_id_otro IS NOT NULL THEN
        -- ── Cambio de equipo ────────────────────────────────────────────────
        SELECT ec.codigo_tw, IF(ec.es_activo = 0 OR ec.estado = 'inactivo', 0, 1) INTO v_otro_cod, v_otro_act
        FROM   equipo_cliente ec WHERE ec.id_equipo = v_id_otro;
        IF v_otro_act = 0 THEN
            SET p_error = LEFT(CONCAT('La placa es de ', v_otro_cod, ', que está inactivo: actívalo en la intranet o rechaza la foto.'), 250);
            LEAVE proc;
        END IF;
        SELECT MAX(oe.id) INTO v_id_oe FROM os_equipo oe WHERE oe.id_os = v_id_os AND oe.id_equipo = v_id_eq AND oe.eliminado_en IS NULL;
        IF v_id_oe IS NULL THEN
            SET p_error = 'El equipo ya no está en la orden de servicio.';
            LEAVE proc;
        END IF;

        -- Si el otro equipo ya es un objetivo (visible o con trabajo registrado) no se puede juntar: se rechaza la foto
        SELECT pr.id_programacion INTO v_id_prog FROM programacion pr
        WHERE  pr.id_os = v_id_os AND pr.estado <> 'cancelada' AND pr.eliminado_en IS NULL
        ORDER BY pr.id_programacion DESC LIMIT 1;
        SELECT COUNT(*) INTO v_n_prog FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.eliminado_en IS NULL;
        SELECT MAX(oe.id) INTO v_dup FROM os_equipo oe WHERE oe.id_os = v_id_os AND oe.id_equipo = v_id_otro AND oe.eliminado_en IS NULL;
        IF v_dup IS NOT NULL THEN
            SELECT IF(IFNULL(oe.estado_ejecucion, 'pendiente') <> 'pendiente' OR oe.ingresado_en_campo = 1 OR v_n_prog = 0
                      OR EXISTS (SELECT 1 FROM programacion_equipo pe WHERE pe.id_programacion = v_id_prog AND pe.id_equipo = v_id_otro AND pe.eliminado_en IS NULL)
                      OR EXISTS (SELECT 1 FROM os_equipo_ingreso i WHERE i.id_os_equipo = oe.id)
                      OR EXISTS (SELECT 1 FROM evidencia_fotografica f WHERE f.id_os = v_id_os AND f.id_equipo = v_id_otro AND f.eliminado_en IS NULL), 1, 0)
            INTO   v_dup_usado
            FROM   os_equipo oe WHERE oe.id = v_dup;
            IF v_dup_usado = 1 THEN
                SET p_error = LEFT(CONCAT('La placa es de ', v_otro_cod, ', que ya es otro objetivo de esta OS: rechaza la foto para que se tome la del equipo correcto.'), 250);
                LEAVE proc;
            END IF;
            UPDATE os_equipo SET eliminado_en = NOW() WHERE id = v_dup;     -- fila oculta sin trabajo
        END IF;

        -- El QR que se vinculó en este servicio está pegado en el equipo realmente trabajado
        UPDATE equipo_qr q
        SET    q.id_equipo = v_id_otro
        WHERE  q.id_equipo = v_id_eq AND q.eliminado_en IS NULL
          AND  EXISTS (SELECT 1 FROM evidencia_fotografica f
                       WHERE  f.id_os = v_id_os AND f.id_equipo = v_id_eq AND f.codigo = 'qr' AND f.eliminado_en IS NULL
                         AND  JSON_UNQUOTE(JSON_EXTRACT(f.resultado_ia, '$.vinculado')) IN ('true', '1')
                         AND  LEFT(TRIM(JSON_UNQUOTE(JSON_EXTRACT(f.resultado_ia, '$.qr'))), 300) = q.texto);

        UPDATE os_equipo SET id_equipo = v_id_otro, ingresado_en_campo = 1 WHERE id = v_id_oe;
        DELETE FROM os_equipo_etapa WHERE id_os = v_id_os AND id_equipo = v_id_otro;   -- restos de la fila oculta (clave única)
        UPDATE evidencia_fotografica SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE informe_tecnico SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE os_equipo_etapa SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE os_equipo_observacion SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE variable_ambiental SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE lectura_informe_fisico_movil SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE repuesto_instalado SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE correlativo_metrologia SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE ticket_metrologia SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE asistente_consulta SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;
        UPDATE alerta_predictiva SET id_equipo = v_id_otro WHERE id_os = v_id_os AND id_equipo = v_id_eq;

        INSERT INTO equipo_historial (id_equipo, campo_modificado, valor_anterior, valor_nuevo, motivo, registrado_por, registrado_en)
        VALUES (v_id_eq,   'Equipo del servicio', v_codigo, v_otro_cod, v_motivo, p_id_jefe, NOW()),
               (v_id_otro, 'Equipo del servicio', v_codigo, v_otro_cod, v_motivo, p_id_jefe, NOW());
        SET p_aviso = LEFT(CONCAT('El equipo del servicio cambió de ', v_codigo, ' a ', v_otro_cod, ' según la placa.'), 300);
    ELSE
        -- ── Corrección de la ficha ──────────────────────────────────────────
        SELECT ec.num_serie, ec.marca, ec.modelo, ec.id_suministro,
               IF(ec.bloqueado_para_servicios = 0 AND EXISTS (SELECT 1 FROM suministros su WHERE su.id_suministro = ec.id_suministro AND su.eliminado_en IS NULL
                                                                 AND NULLIF(TRIM(su.alcance), '') IS NOT NULL), 1, 0)
        INTO   v_serie_act, v_marca_act, v_mod_act, v_sumin, v_sumin_manda
        FROM   equipo_cliente ec WHERE ec.id_equipo = v_id_eq;
        CALL SP_PesosEquipo(v_id_eq, v_cap_act, v_d, v_verif);

        INSERT INTO equipo_historial (id_equipo, campo_modificado, valor_anterior, valor_nuevo, motivo, registrado_por, registrado_en)
        VALUES (v_id_eq, 'N/S (placa)', v_serie_act, v_serie, v_motivo, p_id_jefe, NOW());
        IF v_marca IS NOT NULL THEN
            INSERT INTO equipo_historial (id_equipo, campo_modificado, valor_anterior, valor_nuevo, motivo, registrado_por, registrado_en)
            VALUES (v_id_eq, 'Marca (placa)', v_marca_act, v_marca, v_motivo, p_id_jefe, NOW());
        END IF;
        IF v_modelo IS NOT NULL THEN
            INSERT INTO equipo_historial (id_equipo, campo_modificado, valor_anterior, valor_nuevo, motivo, registrado_por, registrado_en)
            VALUES (v_id_eq, 'Modelo (placa)', v_mod_act, v_modelo, v_motivo, p_id_jefe, NOW());
        END IF;
        IF v_capacidad IS NOT NULL THEN
            INSERT INTO equipo_historial (id_equipo, campo_modificado, valor_anterior, valor_nuevo, motivo, registrado_por, registrado_en)
            VALUES (v_id_eq, 'Capacidad (placa)', v_cap_act, v_capacidad, v_motivo, p_id_jefe, NOW());
            -- El alcance del suministro vinculado taparía la capacidad de la placa: se desvincula y queda anotado
            IF v_sumin_manda = 1 THEN
                INSERT INTO equipo_historial (id_equipo, campo_modificado, valor_anterior, valor_nuevo, motivo, registrado_por, registrado_en)
                VALUES (v_id_eq, 'Suministro vinculado', CAST(v_sumin AS CHAR), 'Sin vincular', v_motivo, p_id_jefe, NOW());
            END IF;
        END IF;

        UPDATE equipo_cliente
        SET    num_serie      = v_serie,
               marca          = COALESCE(v_marca, marca),
               modelo         = COALESCE(v_modelo, modelo),
               alcance_maximo = COALESCE(v_capacidad, alcance_maximo),
               id_suministro  = IF(v_capacidad IS NOT NULL AND v_sumin_manda = 1, NULL, id_suministro),
               UsuMod         = v_jefe,
               FchMod         = NOW()
        WHERE  id_equipo = v_id_eq;
        SET p_aviso = LEFT(CONCAT('Se corrigió la ficha de ', v_codigo, ' con los datos de la placa (N/S ', v_serie, ').'), 300);
    END IF;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', v_id_os, 'actualizar_equipo_por_placa', v_codigo, IFNULL(v_otro_cod, v_codigo), LEFT(p_aviso, 300), p_id_jefe, NOW(),
            JSON_OBJECT('id_evidencia', p_id_evidencia, 'id_equipo_anterior', v_id_eq, 'id_equipo_nuevo', v_id_otro, 'serie_placa', v_serie));
END$$

DELIMITER ;

-- HU-52 (Sprint 5) El encargado aprueba o rechaza una evidencia FORZADA (HU-12: la IA la rechazó y el técnico la aceptó con un motivo).
--   Pueden resolver: el encargado del área de la RQ de la OS (Jefe de Servicio Técnico / Jefe de Metrología o el supervisor de Metrología), la supervisión
--   general (Jefe o Coordinador de Operaciones, supervisor de Operaciones) y los administradores. El de la otra área NO.
--   La evidencia debe ser de ESA OS (p_id_os NULL/0 = la de la evidencia, desde la app), estar forzada y sin revisar.
--   Comentario hasta 500 caracteres, obligatorio al rechazar (la intranet lo exige siempre en su caso de uso).
--   Rechazar no borra la foto: queda registrada la decisión y se avisa al técnico para que vuelva a tomarla.
--   Notifica al técnico y deja el registro en auditoria_evento. Requiere la migración 113.
-- Resultado: 1 fila (IdTipoMensaje, Mensaje).
DROP PROCEDURE IF EXISTS SP_ResolverEvidenciaForzada;

DELIMITER $$

CREATE PROCEDURE SP_ResolverEvidenciaForzada(
    IN p_id_jefe      BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_evidencia BIGINT,
    IN p_aprobar      TINYINT,
    IN p_comentario   VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_jefe       VARCHAR(210) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cargo_jefe VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area_jefe  VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_general    TINYINT DEFAULT 0;
    DECLARE v_numero     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cliente    VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area       VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id         BIGINT;
    DECLARE v_revision   VARCHAR(12)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_tecnico    BIGINT;
    DECLARE v_codigo     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_com        VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_aprobar    TINYINT DEFAULT 0;
    DECLARE v_nuevo      VARCHAR(12)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_error      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_aviso      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    SELECT TRIM(CONCAT(IFNULL(u.nombre, ''), ' ', IFNULL(u.apellido, ''))),
           IFNULL(c.String1, NULLIF(u.cargo, '')),
           COALESCE(IF(c.String2 LIKE 'jefe\_%' AND c.String3 IN ('servicio_tecnico', 'metrologia'), c.String3, NULL),
                    IF(u.rol_sistema = 'supervisor' AND u.area = 'metrologia', 'metrologia', NULL)),
           (u.cargo IN ('jefe_operaciones', 'coordinador_operaciones') OR u.rol_sistema IN ('administrador', 'admin')
            OR (u.rol_sistema = 'supervisor' AND u.area = 'operaciones'))
    INTO   v_jefe, v_cargo_jefe, v_area_jefe, v_general
    FROM   usuario u
    LEFT JOIN tabla_maestra c ON c.IdMaestro = 80 AND c.IdEmpresa = 1 AND c.String2 = u.cargo
    WHERE  u.id_usuario = p_id_jefe AND u.eliminado_en IS NULL AND u.estado = 'activo'
    LIMIT 1;

    -- Regla Área + Rol (SP_ResolverAprobadorMovil): reemplaza el área / alcance general calculado por el cargo
    IF v_jefe IS NOT NULL THEN
        CALL SP_ResolverAprobadorMovil(p_id_jefe, v_area_jefe, v_general);
    END IF;
    IF v_jefe IS NULL OR (v_area_jefe IS NULL AND IFNULL(v_general, 0) = 0) THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el encargado del área (Servicio Técnico o Metrología) puede resolver la evidencia forzada.' AS Mensaje;
        LEAVE proc;
    END IF;

    SET v_com = NULLIF(TRIM(IFNULL(p_comentario, '')), '');
    SET v_aprobar = IF(IFNULL(p_aprobar, 0) = 1, 1, 0);
    SET v_nuevo   = IF(v_aprobar = 1, 'aprobada', 'rechazada');
    IF (v_aprobar = 0 AND v_com IS NULL) OR CHAR_LENGTH(IFNULL(v_com, '')) > 500 THEN
        SELECT 1 AS IdTipoMensaje, IF(v_com IS NULL, 'Indica el motivo del rechazo.', 'El comentario admite hasta 500 caracteres.') AS Mensaje;
        LEAVE proc;
    END IF;

    -- Desde la app llega solo el id de la evidencia: la OS se toma de la evidencia
    IF IFNULL(p_id_os, 0) <= 0 THEN
        SELECT MAX(id_os) INTO p_id_os FROM evidencia_fotografica WHERE id_evidencia = p_id_evidencia AND eliminado_en IS NULL;
    END IF;

    START TRANSACTION;

    SELECT os.numero, COALESCE(NULLIF(cl.nombre_comercial, ''), cl.razon_social), asr.area_usuario
    INTO   v_numero, v_cliente, v_area
    FROM   orden_servicio os
    LEFT JOIN cliente            cl  ON cl.id_cliente       = os.id_cliente
    LEFT JOIN expediente_digital ed  ON ed.id_expediente    = os.id_expediente
    LEFT JOIN requerimiento      rq  ON rq.id_requerimiento = ed.id_requerimiento
    LEFT JOIN area_servicio_rq   asr ON asr.id_area_rq      = rq.id_area
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
    FOR UPDATE;

    IF v_numero IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Orden de servicio no encontrada.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT f.id_evidencia, f.revision_jefe, COALESCE(f.id_usuario_override, f.id_usuario), f.codigo
    INTO   v_id, v_revision, v_tecnico, v_codigo
    FROM   evidencia_fotografica f
    WHERE  f.id_evidencia = p_id_evidencia AND f.id_os = p_id_os AND f.eliminado_en IS NULL AND f.override_aprobado = 1
    FOR UPDATE;

    IF v_id IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'La evidencia forzada no existe en este servicio.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_revision IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Esta evidencia ya fue revisada (quizá por otra persona).' AS Mensaje;
        LEAVE proc;
    END IF;
    IF IFNULL(v_general, 0) = 0 AND v_area IS NOT NULL AND v_area <> v_area_jefe THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Este servicio no es de tu área: lo revisa el encargado del área indicada en la RQ.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- Foto de placa de otro equipo: al aprobarla se actualiza el equipo del servicio (SP_AplicarPlacaForzada)
    IF v_aprobar = 1 AND v_codigo = 'placa' THEN
        CALL SP_AplicarPlacaForzada(v_id, p_id_jefe, v_error, v_aviso);
        IF v_error IS NOT NULL THEN
            ROLLBACK;
            SELECT 1 AS IdTipoMensaje, v_error AS Mensaje;
            LEAVE proc;
        END IF;
    END IF;

    UPDATE evidencia_fotografica
    SET    revision_jefe = v_nuevo, revisado_jefe_por = p_id_jefe, revisado_jefe_en = NOW(), comentario_jefe = v_com, modificado_por = p_id_jefe
    WHERE  id_evidencia = v_id;

    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT v_tecnico, 5,
           IF(v_aprobar = 1, 'Evidencia forzada aprobada', 'Evidencia forzada rechazada'),
           LEFT(CONCAT(v_numero, IF(v_cliente IS NULL, '', CONCAT(' · ', v_cliente)), ' · ', v_jefe,
                       IF(v_cargo_jefe IS NULL, '', CONCAT(' (', v_cargo_jefe, ')')),
                       IF(v_aprobar = 1, ' aprobó la evidencia "', ' rechazó la evidencia "'), IFNULL(v_codigo, 'foto'), '".',
                       IF(v_aprobar = 1, CONCAT(IF(v_aviso IS NULL, '', CONCAT(' ', v_aviso)), IF(v_com IS NULL, '', CONCAT(' Comentario: ', v_com))), CONCAT(' Vuelve a tomarla. Motivo: ', v_com))), 3000),
           'orden_servicio', p_id_os, NOW(), p_id_jefe
    FROM   DUAL
    WHERE  v_tecnico IS NOT NULL AND v_tecnico <> p_id_jefe;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('orden_servicio', p_id_os, 'resolver_evidencia_forzada', 'pendiente', v_nuevo,
            LEFT(CONCAT(v_jefe, IF(v_aprobar = 1, ' aprobó', ' rechazó'), ' la evidencia forzada "', IFNULL(v_codigo, 'foto'), '".',
                        IF(v_com IS NULL, '', CONCAT(' ', v_com))), 900),
            p_id_jefe, NOW(), JSON_OBJECT('id_evidencia', v_id, 'codigo', v_codigo, 'area', v_area));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, IF(v_aprobar = 1, CONCAT('Evidencia forzada aprobada.', IF(v_aviso IS NULL, '', CONCAT(' ', v_aviso))), 'Evidencia forzada rechazada: se avisó al técnico.') AS Mensaje;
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
               CAST(NULL AS CHAR(20)) AS codigo_programacion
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
               CAST(NULL AS CHAR(20)) AS codigo_programacion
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
                         CONCAT('N/S ', NULLIF(TRIM(en.num_serie), '')), NULLIF(TRIM(en.ubicacion_especifica), '')) AS descripcion,
               CAST(NULL AS CHAR(300)) AS motivo_sin_foto, CAST(NULL AS DECIMAL(12,2)) AS monto_ia, CAST(NULL AS SIGNED) AS coincide_ia,
               CAST(NULL AS CHAR(20)) AS codigo_programacion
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
               g.monto, COALESCE(g.fecha_gasto, g.fecha_solicitud) AS fecha_gasto, g.descripcion, g.motivo_sin_foto, g.monto_ia, g.coincide_ia,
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

SELECT 'Actualización por placa (debe ser 4)' AS verificacion, COUNT(*) AS valor
FROM   information_schema.ROUTINES
WHERE  ROUTINE_SCHEMA = DATABASE()
  AND  (ROUTINE_NAME IN ('SP_EvaluarPlacaForzada', 'SP_AplicarPlacaForzada')
        OR (ROUTINE_NAME = 'SP_ResolverEvidenciaForzada'      AND ROUTINE_DEFINITION LIKE '%SP_AplicarPlacaForzada%')
        OR (ROUTINE_NAME = 'SP_ObtenerAprobacionDetalleMovil' AND ROUTINE_DEFINITION LIKE '%SP_EvaluarPlacaForzada%'));
