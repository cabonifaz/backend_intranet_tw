-- ============================================================
-- SP_ComentarEvidenciaMovil  (App Mobile — comentario opcional de una foto del registro fotográfico · escritura)
-- El técnico escribe, cambia o borra (texto vacío) el comentario de una de sus fotos, hasta 200 caracteres, mientras el equipo siga en ejecución.
-- Se guarda en evidencia_fotografica.descripcion, que es la que ya muestran el detalle del informe técnico de la intranet, su PDF y la revisión de Jefatura.
-- La lectura del QR no es una foto: no lleva comentario. Acceso: SP_ContextoEquipoMovil (OS del técnico, Hard Stop). Deja el registro en auditoria_evento.
-- Resultados: 1 mensaje.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ComentarEvidenciaMovil;

DELIMITER $$

CREATE PROCEDURE SP_ComentarEvidenciaMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_id_evidencia BIGINT,
    IN p_comentario   TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id_eq    BIGINT;
    DECLARE v_est_eq   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_hab      TINYINT;
    DECLARE v_numero   INT;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_servicio VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_existe   BIGINT DEFAULT NULL;
    DECLARE v_codigo   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_anterior VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_nuevo    TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_obj_mov;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 OR IFNULL(p_id_evidencia, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    SET v_nuevo = NULLIF(TRIM(IFNULL(p_comentario, '')), '');
    IF CHAR_LENGTH(IFNULL(v_nuevo, '')) > 200 THEN
        SELECT 1 AS IdTipoMensaje, 'El comentario puede tener hasta 200 caracteres.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_est_eq, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    IF v_msg IS NULL AND (v_hab = 0 OR v_est_eq <> 'en_ejecucion') THEN
        SET v_msg = IF(v_est_eq = 'pausado', 'El equipo está pausado: reanúdalo para comentar las fotos.',
                       IF(v_est_eq = 'completado', 'Este equipo ya está completado.', 'El servicio ya no está en curso: no se pueden comentar las fotos.'));
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT f.id_evidencia, f.codigo, f.descripcion INTO v_existe, v_codigo, v_anterior
    FROM   evidencia_fotografica f
    WHERE  f.id_evidencia = p_id_evidencia AND f.id_os = p_id_os AND f.id_equipo = v_id_eq AND f.id_informe IS NULL
      AND  f.url_archivo NOT LIKE 'qr://%' AND f.eliminado_en IS NULL
    FOR UPDATE;

    IF v_existe IS NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, 'Foto no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    IF NOT (v_anterior <=> v_nuevo) THEN
        UPDATE evidencia_fotografica SET descripcion = v_nuevo, modificado_por = p_id_usuario WHERE id_evidencia = p_id_evidencia;
        INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
        VALUES ('os_equipo', p_id_os_equipo, 'comentar_evidencia', NULL, IF(v_nuevo IS NULL, 'borrado', 'guardado'),
                LEFT(CONCAT('Comentario de la evidencia ', IFNULL(v_codigo, ''), ' de ', v_num_os, IF(v_nuevo IS NULL, ' borrado.', ' guardado.')), 900),
                p_id_usuario, NOW(), JSON_OBJECT('id_evidencia', p_id_evidencia, 'codigo', v_codigo));
    END IF;

    COMMIT;
    SELECT 2 AS IdTipoMensaje, IF(v_nuevo IS NULL, 'Comentario borrado.', 'Comentario guardado.') AS Mensaje;
END$$

DELIMITER ;
