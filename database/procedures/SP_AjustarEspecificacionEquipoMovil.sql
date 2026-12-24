-- ============================================================
-- SP_AjustarEspecificacionEquipoMovil  (App Mobile — Ensayos y Calibración: el técnico corrige la capacidad, d y e del equipo · escritura)
-- El técnico puede modificar la capacidad máxima, la división de escala (d) y la división de verificación (e) del equipo. El cambio se guarda en el equipo
-- (equipo_cliente.alcance_maximo, division_minima, division_verif), así que la intranet lo muestra en sus campos; deja constancia en auditoria_evento y
-- AVISA A JEFATURA (los aprobadores del área de la OS, SP_ArmarAprobadoresOsMovil; si no hay, los administradores) con el valor anterior y el nuevo.
--   - Mismo acceso que los ensayos (SP_ContextoEnsayoMovil) y el equipo EN EJECUCIÓN. Aplica también a equipos bloqueados para certificación: la alerta es el control.
--   - p_capacidad, p_d y p_e llegan en kg (como los muestra la pantalla), mayores que 0, con hasta 4 decimales; d <= e <= capacidad.
--     Solo se escribe lo que cambió. Si e queda igual a d, se marca «e igual a d» (division_verif_igual).
--   - Marca el equipo (especificacion_ajustada_en_campo = 1) para que su capacidad mande sobre la del suministro (SP_PesosEquipo).
--   - Los ensayos ya guardados conservan su error y EMP hasta que el técnico los vuelva a guardar (el servidor los recalcula con los valores nuevos).
-- Resultados: 1 mensaje; 2 (cambios, notificados).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_AjustarEspecificacionEquipoMovil;

DELIMITER $$

CREATE PROCEDURE SP_AjustarEspecificacionEquipoMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_capacidad    DECIMAL(14,4),
    IN p_d            DECIMAL(14,4),
    IN p_e            DECIMAL(14,4)
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_eq    BIGINT;
    DECLARE v_est_eq   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_hab      TINYINT;
    DECLARE v_numero   INT;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_clase    VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_unidad   VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_cap      DECIMAL(14,4);
    DECLARE v_d        DECIMAL(14,4);
    DECLARE v_e        DECIMAL(14,4);
    DECLARE v_igual    TINYINT DEFAULT 0;
    DECLARE v_e_final  DECIMAL(14,4);
    DECLARE v_cambia_c TINYINT DEFAULT 0;
    DECLARE v_cambia_d TINYINT DEFAULT 0;
    DECLARE v_cambia_e TINYINT DEFAULT 0;
    DECLARE v_cambios  INT DEFAULT 0;
    DECLARE v_codigo   VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_login    VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nom_tec  VARCHAR(220) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_t_cap    VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_t_d      VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_t_e      VARCHAR(40)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_detalle  VARCHAR(600) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT '';
    DECLARE v_texto    VARCHAR(900) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_notif    INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF p_capacidad IS NULL OR p_d IS NULL OR p_e IS NULL OR p_capacidad <= 0 OR p_d <= 0 OR p_e <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'La capacidad, d y e deben ser mayores que 0.' AS Mensaje; LEAVE proc;
    END IF;
    IF p_capacidad > 100000000 OR p_d > 100000000 OR p_e > 100000000 THEN
        SELECT 1 AS IdTipoMensaje, 'Revisa los valores: son demasiado grandes.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ContextoEnsayoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_est_eq, v_hab, v_numero, v_nombre, v_num_os, v_clase, v_unidad, v_cap, v_d, v_e);
    IF v_msg IS NOT NULL THEN
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;
    IF v_est_eq <> 'en_ejecucion' OR v_hab <> 1 THEN
        SELECT 1 AS IdTipoMensaje, 'Inicia el equipo (en ejecución) para modificar sus datos.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT IFNULL(ec.division_verif_igual, 0), ec.codigo_tw INTO v_igual, v_codigo FROM equipo_cliente ec WHERE ec.id_equipo = v_id_eq LIMIT 1;

    -- Con «e igual a d» y sin tocar e, e acompaña a d
    SET v_e_final = p_e;
    IF v_igual = 1 AND v_e IS NOT NULL AND ABS(p_e - v_e) < 0.00005 THEN
        SET v_e_final = p_d;
    END IF;

    IF p_d > v_e_final THEN
        SELECT 1 AS IdTipoMensaje, 'La división de verificación (e) no puede ser menor que d.' AS Mensaje; LEAVE proc;
    END IF;
    IF v_e_final > p_capacidad THEN
        SELECT 1 AS IdTipoMensaje, 'La división de verificación (e) no puede ser mayor que la capacidad.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_cambia_c = IF(v_cap IS NULL OR ABS(p_capacidad - v_cap) >= 0.00005, 1, 0),
        v_cambia_d = IF(v_d   IS NULL OR ABS(p_d - v_d)           >= 0.00005, 1, 0),
        v_cambia_e = IF(v_e   IS NULL OR ABS(v_e_final - v_e)     >= 0.00005, 1, 0);
    IF v_cambia_c + v_cambia_d + v_cambia_e = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No hay cambios en la capacidad, d ni e.' AS Mensaje; LEAVE proc;
    END IF;

    -- Valores como texto en kg, sin ceros sobrantes ("20", "0.1")
    SET v_t_cap = CONCAT(IF(LOCATE('.', CAST(p_capacidad AS CHAR)) > 0, TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(p_capacidad AS CHAR))), CAST(p_capacidad AS CHAR)), ' kg'),
        v_t_d   = CONCAT(IF(LOCATE('.', CAST(p_d AS CHAR))         > 0, TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(p_d AS CHAR))),         CAST(p_d AS CHAR)),         ' kg'),
        v_t_e   = CONCAT(IF(LOCATE('.', CAST(v_e_final AS CHAR))   > 0, TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_e_final AS CHAR))),   CAST(v_e_final AS CHAR)),   ' kg');

    SELECT correo, TRIM(CONCAT(IFNULL(nombre, ''), ' ', IFNULL(apellido, ''))) INTO v_login, v_nom_tec FROM usuario WHERE id_usuario = p_id_usuario LIMIT 1;

    START TRANSACTION;

    UPDATE equipo_cliente SET
        alcance_maximo       = IF(v_cambia_c = 1, v_t_cap, alcance_maximo),
        division_minima      = IF(v_cambia_d = 1, v_t_d,   division_minima),
        division_verif       = IF(v_cambia_e = 1, v_t_e,   division_verif),
        division_verif_igual = IF(v_cambia_e = 1 OR v_cambia_d = 1, IF(ABS(p_d - v_e_final) < 0.00005, 1, 0), division_verif_igual),
        especificacion_ajustada_en_campo = 1,
        UsuMod               = v_login,
        FchMod               = NOW()
    WHERE id_equipo = v_id_eq;

    SET v_cambios = v_cambia_c + v_cambia_d + v_cambia_e;
    SET v_detalle = CONCAT_WS('; ',
        IF(v_cambia_c = 1, CONCAT('capacidad ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_cap AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_cap), NULL),
        IF(v_cambia_d = 1, CONCAT('d ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_d AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_d), NULL),
        IF(v_cambia_e = 1, CONCAT('e ', IFNULL(CONCAT(TRIM(TRAILING '.' FROM TRIM(TRAILING '0' FROM CAST(v_e AS CHAR))), ' kg'), 'sin dato'), ' → ', v_t_e), NULL));

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('equipo_cliente', v_id_eq, 'ajustar_especificacion_campo', NULL, NULL,
            LEFT(CONCAT(v_nom_tec, ' modificó en campo los datos de ', IFNULL(v_codigo, v_nombre), ' (', v_num_os, '): ', v_detalle), 900),
            p_id_usuario, NOW(),
            JSON_OBJECT('id_os', p_id_os, 'id_os_equipo', p_id_os_equipo,
                        'capacidad_kg', IF(v_cambia_c = 1, JSON_ARRAY(v_cap, p_capacidad), NULL),
                        'd_kg',         IF(v_cambia_d = 1, JSON_ARRAY(v_d, p_d), NULL),
                        'e_kg',         IF(v_cambia_e = 1, JSON_ARRAY(v_e, v_e_final), NULL)));

    -- Aviso a Jefatura: aprobadores del área de la OS; si no hay ninguno, los administradores
    SET v_texto = LEFT(CONCAT(v_nom_tec, ' modificó los datos de ', IFNULL(v_codigo, v_nombre), ' en ', v_num_os, ': ', v_detalle,
                              '. Revisa que el cambio sea correcto; ya se ve en la ficha del equipo en la intranet.'), 900);
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    CALL SP_ArmarAprobadoresOsMovil(p_id_os);
    INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
    SELECT a.id_usuario, 5, 'Datos del equipo modificados en campo', v_texto, 'orden_servicio', p_id_os, NOW(), p_id_usuario
    FROM   tmp_aprobadores a
    WHERE  a.id_usuario <> p_id_usuario;
    SET v_notif = ROW_COUNT();
    DROP TEMPORARY TABLE IF EXISTS tmp_aprobadores;
    IF v_notif = 0 THEN
        INSERT INTO notificacion (id_usuario_destino, id_canal, titulo, cuerpo, entidad_tipo, id_entidad, fecha_creacion, creado_por)
        SELECT u.id_usuario, 5, 'Datos del equipo modificados en campo', v_texto, 'orden_servicio', p_id_os, NOW(), p_id_usuario
        FROM   usuario u
        WHERE  u.eliminado_en IS NULL AND u.estado = 'activo' AND u.id_usuario <> p_id_usuario AND u.rol_sistema IN ('administrador', 'admin');
        SET v_notif = ROW_COUNT();
    END IF;

    COMMIT;

    SELECT 2 AS IdTipoMensaje,
           IF(v_notif > 0, 'Datos del equipo actualizados. Jefatura fue avisada.', 'Datos del equipo actualizados.') AS Mensaje;
    SELECT v_cambios AS cambios, v_notif AS notificados;
END$$

DELIMITER ;
