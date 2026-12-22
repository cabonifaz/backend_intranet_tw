-- ============================================================
-- SP_ObtenerAvanceOmCertificados  (M17 · uso interno del back, NO es un endpoint)
-- Avance de una OM para los eventos en tiempo real (om.avance y equipo.finalizado). La API lo llama solo DESPUÉS de una
-- acción ya validada y confirmada por su propio SP (subir, reemplazar o enviar certificados; cerrar ensayos o guardar el
-- N° de certificado en la app), por eso no valida permiso: devuelve solo contadores, sin datos del cliente.
-- p_id_os: la orden (si no es una OM emitida, es_om = 0 y no se emite nada).
-- p_id_os_equipo (opcional): el equipo de la acción; listo_para_subir = ensayos cerrados, N° de certificado guardado en la app
--   y sin certificado subido (lo mismo que puede_subir en SP_ArmarBaseCertificadosOm).
-- Resultados: 1 mensaje · 2 es_om, numero_om, n_equipos, n_calibrados, n_subidos, n_enviados, listo_para_subir, resultado
--             (conforme / no_conforme del equipo, null si no cerró ensayos).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_ObtenerAvanceOmCertificados;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerAvanceOmCertificados(
    IN p_id_os        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF IFNULL(p_id_os, 0) <= 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Orden no encontrada.' AS Mensaje; LEAVE proc;
    END IF;

    CALL SP_ArmarBaseCertificadosOm(p_id_os);

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT IF(EXISTS (SELECT 1 FROM orden_servicio os WHERE os.id_os = p_id_os AND os.tipo = 'OM' AND os.eliminado_en IS NULL
                                                     AND os.estado NOT IN ('borrador', 'anulada')), 1, 0) AS es_om,
           (SELECT os.numero FROM orden_servicio os WHERE os.id_os = p_id_os) AS numero_om,
           COUNT(t.id_os_equipo)                                AS n_equipos,
           IFNULL(SUM(t.calibrado), 0)                          AS n_calibrados,
           IFNULL(SUM(t.id_certificado_om IS NOT NULL), 0)      AS n_subidos,
           IFNULL(SUM(t.enviado_al_cliente_en IS NOT NULL), 0)  AS n_enviados,
           IFNULL(MAX(t.id_os_equipo = p_id_os_equipo AND t.puede_subir = 1), 0) AS listo_para_subir,
           MAX(CASE WHEN t.id_os_equipo = p_id_os_equipo AND t.calibrado = 1
                    THEN IF(t.resultado_global = 'fuera' OR t.error_critico = 1, 'no_conforme', 'conforme') END) AS resultado
    FROM   tmp_cert_eq t;

    DROP TEMPORARY TABLE IF EXISTS tmp_cert_eq;
END$$

DELIMITER ;
