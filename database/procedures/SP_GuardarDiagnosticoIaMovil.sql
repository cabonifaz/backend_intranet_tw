-- ============================================================
-- SP_GuardarDiagnosticoIaMovil  (App Mobile — Diagnóstico final elaborado por IA)
-- Guarda en el informe el diagnóstico de la IA: severidad, estado del equipo, acciones, resultado de conformidad, texto y huella de los datos. El texto va en
-- informe_tecnico.diagnostico_principal, el mismo que muestran la Revisión de Informes y los PDF de la intranet.
-- Reglas: la OS es del técnico, equipo EN EJECUCIÓN e informe aún sin generar.
-- Resultados: 1 mensaje (1 regla de negocio · 2 éxito · 3 error).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GuardarDiagnosticoIaMovil;

DELIMITER $$

CREATE PROCEDURE SP_GuardarDiagnosticoIaMovil(
    IN p_id_usuario   BIGINT,
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT,
    IN p_texto        TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_conformidad  VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_huella       CHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_severidad    VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_estado       VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_revision     TINYINT,
    IN p_precotizacion TINYINT,
    IN p_segunda_visita TINYINT
)
proc: BEGIN
    DECLARE v_msg      VARCHAR(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_id_eq    BIGINT DEFAULT NULL;
    DECLARE v_estado   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_hab      TINYINT DEFAULT 0;
    DECLARE v_numero   INT DEFAULT NULL;
    DECLARE v_nombre   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_num_os   VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_servicio VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL;
    DECLARE v_informe  BIGINT DEFAULT NULL;
    DECLARE v_gen      DATETIME DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        ROLLBACK;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_usuario, 0) <= 0 OR IFNULL(p_id_os, 0) <= 0 OR IFNULL(p_id_os_equipo, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Servicio o equipo no encontrado.' AS Mensaje; LEAVE proc;
    END IF;
    IF CHAR_LENGTH(IFNULL(TRIM(p_texto), '')) < 20 OR IFNULL(p_conformidad, '') NOT IN ('conforme', 'con_observaciones', 'no_conforme')
       OR IFNULL(p_severidad, '') NOT IN ('baja', 'media', 'alta', 'critica') OR IFNULL(p_estado, '') NOT IN ('operativo', 'con_observaciones', 'inoperativo') THEN
        SELECT 1 AS IdTipoMensaje, 'El diagnóstico no es válido.' AS Mensaje; LEAVE proc;
    END IF;

    START TRANSACTION;

    CALL SP_ContextoEquipoMovil(p_id_usuario, p_id_os, p_id_os_equipo, v_msg, v_id_eq, v_estado, v_hab, v_numero, v_nombre, v_num_os, v_servicio);
    IF v_msg IS NULL AND (v_hab = 0 OR v_estado <> 'en_ejecucion') THEN
        SET v_msg = 'El diagnóstico solo se genera con el equipo en ejecución.';
    END IF;
    IF v_msg IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, v_msg AS Mensaje; LEAVE proc;
    END IF;

    SELECT it.id_informe, it.generado_en INTO v_informe, v_gen
    FROM   informe_tecnico it
    WHERE  it.id_os = p_id_os AND it.id_equipo = v_id_eq AND it.eliminado_en IS NULL
    ORDER BY it.id_informe DESC LIMIT 1
    FOR UPDATE;
    IF v_informe IS NULL OR v_gen IS NOT NULL THEN
        ROLLBACK;
        SELECT 1 AS IdTipoMensaje, IF(v_informe IS NULL, 'Guarda primero la cabecera del informe.', 'El informe técnico ya fue generado: no se puede modificar.') AS Mensaje;
        LEAVE proc;
    END IF;

    UPDATE informe_tecnico
    SET    diagnostico_principal = TRIM(p_texto), diagnostico_origen = 'ia', diagnostico_conformidad = p_conformidad,
           diagnostico_huella = p_huella, severidad_general = p_severidad, estado_equipo_final = p_estado,
           rev_jefatura = IFNULL(p_revision, 0), requiere_precotizacion = IFNULL(p_precotizacion, 0), segunda_visita = IFNULL(p_segunda_visita, 0),
           modificado_por = p_id_usuario
    WHERE  id_informe = v_informe;

    INSERT INTO auditoria_evento (entidad_tipo, id_entidad, accion, estado_anterior, estado_nuevo, descripcion, id_usuario, registrado_en, metadata)
    VALUES ('informe_tecnico', v_informe, 'diagnostico_ia', NULL, NULL,
            LEFT(CONCAT('Diagnóstico final elaborado con IA del equipo de ', v_num_os, '.'), 300), p_id_usuario, NOW(),
            JSON_OBJECT('id_os', p_id_os, 'id_os_equipo', p_id_os_equipo, 'conformidad', p_conformidad));

    COMMIT;

    SELECT 2 AS IdTipoMensaje, 'Diagnóstico generado con IA.' AS Mensaje;
END$$

DELIMITER ;
