-- ============================================================
-- SP_ObtenerCorrelativoAnticipadoMovil  (App Mobile · Servicio Programado — "Pedir correlativo anticipado" · SOLO LECTURA)
-- Arma la pantalla para pedir el correlativo de un objetivo mientras el técnico va EN RUTA a la planta.
--   - La OS debe ser del técnico (principal u os_personal).
--   - puede_solicitar = 1 cuando ya marcó la salida (SALIDA_BASE) y la OS está en ruta, en ejecución o pausada.
--   - Cada objetivo dice si es seleccionable y, si no, por qué (completado, bloqueado, ya tiene certificado o ticket abierto).
-- Resultados: 1 mensaje · 2 cabecera (id_os, numero_os, estado, puede_solicitar, motivo) · 3 tipos de certificado (id, nombre)
--             · 4 objetivos (id_os_equipo, numero, nombre, marca, modelo, num_serie, codigo_tw, codigo_cliente, estado, seleccionable, motivo,
--               ticket, ticket_estado, correlativo, numero_certificado)
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerCorrelativoAnticipadoMovil;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerCorrelativoAnticipadoMovil(
    IN p_id_usuario BIGINT,
    IN p_id_os      BIGINT
)
proc: BEGIN
    DECLARE v_estado  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os  VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_salida  DATETIME;
    DECLARE v_llegada DATETIME;
    DECLARE v_hab     TINYINT DEFAULT 0;
    DECLARE v_mot     VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_puede   TINYINT DEFAULT 0;
    DECLARE v_motivo  VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no válido.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT os.estado, os.numero INTO v_estado, v_num_os
    FROM   orden_servicio os
    WHERE  os.id_os = p_id_os AND os.eliminado_en IS NULL
      AND  (os.id_tecnico_principal = p_id_usuario
            OR EXISTS (SELECT 1 FROM os_personal op WHERE op.id_os = os.id_os AND op.id_usuario = p_id_usuario AND op.eliminado_en IS NULL));
    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio no encontrado o no asignado a tu usuario.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarObjetivosMovil(p_id_os, v_estado, v_salida, v_llegada, v_hab, v_mot);

    IF v_estado IN ('programada', 'reprogramada') OR (v_estado = 'en_ruta' AND v_salida IS NULL) THEN
        SET v_motivo = 'Podrás pedirlo al iniciar el traslado a la planta.';
    ELSEIF v_estado NOT IN ('en_ruta', 'en_ejecucion', 'pausada') THEN
        SET v_motivo = 'El servicio ya no está en curso.';
    ELSE
        SET v_puede = 1;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT p_id_os AS id_os, v_num_os AS numero_os, v_estado AS estado, v_puede AS puede_solicitar, v_motivo AS motivo;

    SELECT m.Num1 AS id, m.String1 AS nombre
    FROM   tabla_maestra m
    WHERE  m.Descripcion = 'TIPO_CERTIFICADO_MET' AND m.IdEmpresa = 1 AND m.Num1 IS NOT NULL AND m.eliminado_en IS NULL
    ORDER BY COALESCE(m.Num2, m.Num1), m.Num1;

    SELECT x.id_os_equipo, x.numero, x.nombre, x.marca, x.modelo, x.num_serie, x.codigo_tw, x.codigo_cliente, x.estado,
           IF(v_puede = 1 AND x.motivo IS NULL, 1, 0) AS seleccionable,
           IF(v_puede = 0, v_motivo, x.motivo) AS motivo,
           x.ticket, x.ticket_estado, x.correlativo, x.numero_certificado
    FROM (
        SELECT t.id_os_equipo, t.numero, t.nombre, t.marca, t.modelo, t.num_serie, t.codigo_tw, t.codigo_cliente, t.estado,
               tk.numero AS ticket, tk.estado AS ticket_estado, tk.correlativo_asignado AS correlativo, it.numero_certificado,
               CASE
                   WHEN it.numero_certificado IS NOT NULL THEN CONCAT('Ya tiene el certificado ', it.numero_certificado, '.')
                   WHEN tk.numero IS NOT NULL             THEN CONCAT('Ya tiene el ticket ', tk.numero, ' (', tk.estado, ').')
                   WHEN t.estado = 'completado'           THEN 'Equipo completado.'
                   WHEN IFNULL(t.bloqueado, 0) = 1        THEN 'Equipo bloqueado.'
                   ELSE NULL
               END AS motivo
        FROM   tmp_obj_mov t
        LEFT JOIN ticket_metrologia tk ON tk.id_ticket_met = (
                   SELECT MAX(t2.id_ticket_met) FROM ticket_metrologia t2
                   WHERE  t2.id_os = p_id_os AND t2.id_equipo = t.id_equipo AND t2.estado IN ('solicitado', 'asignado') AND t2.eliminado_en IS NULL)
        LEFT JOIN informe_tecnico it ON it.id_informe = (
                   SELECT MAX(i2.id_informe) FROM informe_tecnico i2
                   WHERE  i2.id_os = p_id_os AND i2.id_equipo = t.id_equipo AND i2.eliminado_en IS NULL)
    ) x
    ORDER BY x.numero;

    DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
END$$

DELIMITER ;
