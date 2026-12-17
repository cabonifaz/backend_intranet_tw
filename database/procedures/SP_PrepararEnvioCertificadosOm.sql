-- ============================================================
-- SP_PrepararEnvioCertificadosOm  (M17 · HU-101 Enviar certificados al cliente · lectura/validación)
-- Devuelve lo necesario para el correo (la API lo envía con los Excel adjuntos y luego llama a SP_RegistrarEnvioCertificadosOm).
--   p_id_os_equipo > 0: el certificado de ese equipo (debe estar subido; se puede volver a enviar).
--   p_id_os_equipo NULL o 0: todos los subidos que aún no se enviaron.
-- Acción emision_certificados_gestionar.
-- Resultados: 1 mensaje · 2 cabecera (numero_om, cliente, contacto, contacto_correo, usuario, correo_usuario)
--             3 certificados (id_certificado_om, id_os_equipo, numero_certificado, codigo_tw, ruta_archivo, nombre_archivo,
--               tipo_contenido, tamano_bytes).
-- ============================================================
DROP PROCEDURE IF EXISTS SP_PrepararEnvioCertificadosOm;

DELIMITER $$

CREATE PROCEDURE SP_PrepararEnvioCertificadosOm(
    IN p_id_usuario   BIGINT,
    IN p_id_om        BIGINT,
    IN p_id_os_equipo BIGINT
)
proc: BEGIN
    IF FN_PermisoAccion(p_id_usuario, 'emision_certificados_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para enviar certificados al cliente.' AS Mensaje; LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orden_servicio WHERE id_os = p_id_om AND tipo = 'OM' AND eliminado_en IS NULL
                     AND estado NOT IN ('borrador', 'anulada')) THEN
        SELECT 1 AS IdTipoMensaje, 'Orden de metrología no encontrada.' AS Mensaje; LEAVE proc;
    END IF;
    IF IFNULL(p_id_os_equipo, 0) > 0 THEN
        IF NOT EXISTS (SELECT 1 FROM certificado_om_equipo WHERE id_os = p_id_om AND id_os_equipo = p_id_os_equipo AND eliminado_en IS NULL) THEN
            SELECT 1 AS IdTipoMensaje, 'El equipo aún no tiene su certificado subido.' AS Mensaje; LEAVE proc;
        END IF;
    ELSEIF NOT EXISTS (SELECT 1 FROM certificado_om_equipo WHERE id_os = p_id_om AND eliminado_en IS NULL AND enviado_al_cliente_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'No hay certificados subidos pendientes de envío.' AS Mensaje; LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'OK' AS Mensaje;

    SELECT os.numero AS numero_om, c.razon_social AS cliente, ct.nombres AS contacto, ct.correo AS contacto_correo,
           TRIM(CONCAT(u.nombre, ' ', u.apellido)) AS usuario, u.correo AS correo_usuario
    FROM   orden_servicio os
    JOIN   cliente c ON c.id_cliente = os.id_cliente
    LEFT JOIN contacto_cliente ct ON ct.id_contacto = os.id_contacto
    LEFT JOIN usuario u ON u.id_usuario = p_id_usuario
    WHERE  os.id_os = p_id_om;

    SELECT ce.id_certificado_om, ce.id_os_equipo, ce.numero_certificado, ec.codigo_tw, ce.ruta_archivo, ce.nombre_archivo,
           ce.tipo_contenido, ce.tamano_bytes
    FROM   certificado_om_equipo ce
    JOIN   equipo_cliente ec ON ec.id_equipo = ce.id_equipo
    WHERE  ce.id_os = p_id_om AND ce.eliminado_en IS NULL
      AND  (IF(IFNULL(p_id_os_equipo, 0) > 0, ce.id_os_equipo = p_id_os_equipo, ce.enviado_al_cliente_en IS NULL))
    ORDER BY ce.numero_certificado;
END$$

DELIMITER ;
