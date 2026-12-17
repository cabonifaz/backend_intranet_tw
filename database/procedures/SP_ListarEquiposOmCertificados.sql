-- ============================================================
-- SP_ListarEquiposOmCertificados  (M17 · HU-99 Detalle de la OM, tab Equipos · lectura)
-- Equipos de la OM con su estado en M17 (creado, asignado, finalizado), si se puede subir el certificado y por qué no,
-- y las fechas del proceso (todas automáticas: vienen de la app o de la intranet; hora de Lima).
-- Filtros: p_estado (vacío/todos, creado, asignado, finalizado) · p_q (código TW, serie, marca, modelo, N° de certificado).
-- Acción emision_certificados.
-- Resultados: 1 mensaje · 2 equipos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ListarEquiposOmCertificados;

DELIMITER $$

CREATE PROCEDURE SP_ListarEquiposOmCertificados(
    IN p_id_usuario BIGINT,
    IN p_id_om      BIGINT,
    IN p_estado     VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_q          VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    DECLARE v_estado VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_q      VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para ver la emisión de certificados.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_om AND tipo = 'OM' AND eliminado_en IS NULL
                     AND estado NOT IN ('borrador', 'anulada')) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden de metrología no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    SET v_estado = LOWER(TRIM(IFNULL(p_estado, '')));
    SET v_q      = TRIM(IFNULL(p_q, ''));

    CALL SP_ArmarBaseCertificadosOm(p_id_om);

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT t.id_os_equipo, t.id_equipo, t.codigo_tw AS numero, t.nombre, t.tipo, t.marca, t.modelo, t.serie, t.alcance, t.escala,
           t.puntos_calibracion, t.id_metrologo, t.metrologo, t.estado, t.calibrado, t.en_calibracion,
           t.puede_subir AS puede_subir_certificado, t.motivo_bloqueo,
           t.numero_certificado_app, t.id_tipo_certificado, COALESCE(IF(tc.String2 = 'otro', NULLIF(t.tipo_certificado_otro, ''), NULL), tc.String1) AS tipo_certificado,
           t.id_certificado_om, t.numero_certificado,
           IF(t.ensayos_finalizado_en IS NULL, NULL,
              IF(t.resultado_global = 'fuera' OR t.error_critico = 1, 'no_conforme', 'conforme')) AS resultado,
           CONVERT_TZ(t.recibido_utc, '+00:00', '-05:00')          AS fecha_recepcion,
           CONVERT_TZ(t.iniciado_utc, '+00:00', '-05:00')          AS fecha_inicio_calibracion,
           CONVERT_TZ(t.ensayos_finalizado_en, '+00:00', '-05:00') AS fecha_fin_calibracion,
           CONVERT_TZ(t.subido_en, '+00:00', '-05:00')             AS fecha_emision_certificado,
           CONVERT_TZ(t.enviado_al_cliente_en, '+00:00', '-05:00') AS fecha_envio_cliente
    FROM   tmp_cert_eq t
    LEFT JOIN tabla_maestra tc ON tc.Descripcion = 'TIPO_CERTIFICADO_MET' AND tc.IdEmpresa = 1 AND tc.Num1 = t.id_tipo_certificado
    WHERE  (v_estado IN ('', 'todos') OR t.estado = v_estado)
      AND  (v_q = '' OR t.codigo_tw LIKE CONCAT('%', v_q, '%') OR t.serie LIKE CONCAT('%', v_q, '%')
            OR t.marca LIKE CONCAT('%', v_q, '%') OR t.modelo LIKE CONCAT('%', v_q, '%')
            OR t.numero_certificado_app LIKE CONCAT('%', v_q, '%'))
    ORDER BY t.orden, t.id_os_equipo;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
END$$

DELIMITER ;
