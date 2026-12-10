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
