-- #4513 — Reenviar la propuesta al cliente (POST /api/crm/propuestas/{id}/reenviar-cliente): validación previa al correo.
--   Reglas (mismas del envío original, HU-10b, salvo el estado):
--     * La propuesta debe estar 'enviado' (en seguimiento): aceptada, rechazada, anulada o sin enviar no se reenvía.
--     * Debe ser la última versión.
--     * El usuario necesita la acción propuesta_enviar_cliente y ser el comercial autor (o tener propuesta_vb_todas).
--   No cambia nada: el estado de la propuesta sigue igual. El correo lo envía la API y lo registra SP_RegistrarEnvioPropuestaCliente.
-- Resultados: 1 mensaje · 2 eco (id_propuesta, numero, version, estado, fecha_envio_cliente, enviado_cliente_por).
DROP PROCEDURE IF EXISTS SP_ValidarReenvioPropuestaCliente;

DELIMITER $$

CREATE PROCEDURE SP_ValidarReenvioPropuestaCliente(
    IN p_id_propuesta BIGINT,
    IN p_id_usuario   BIGINT
)
proc: BEGIN
    DECLARE v_estado      VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero      VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_numero_base VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_version     INT;
    DECLARE v_autor       BIGINT;
    DECLARE v_fecha_envio DATETIME;
    DECLARE v_enviado_por BIGINT;

    SELECT estado, numero, version, COALESCE(id_responsable, id_creador), fecha_envio_cliente, enviado_cliente_por
      INTO v_estado, v_numero, v_version, v_autor, v_fecha_envio, v_enviado_por
    FROM propuesta_comercial
    WHERE id_propuesta = p_id_propuesta AND eliminado_en IS NULL;

    IF v_estado IS NULL THEN
        SELECT 1 AS IdTipoMensaje, 'Propuesta no encontrada.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF v_estado <> 'enviado' THEN
        SELECT 1 AS IdTipoMensaje,
               CONCAT('Solo se puede reenviar una propuesta ya enviada al cliente y con el seguimiento abierto. Estado actual: ', v_estado, '.') AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT numero_base INTO v_numero_base FROM propuesta_comercial WHERE numero = v_numero LIMIT 1;
    IF EXISTS (SELECT 1 FROM propuesta_comercial
               WHERE numero_base = v_numero_base AND version > v_version AND eliminado_en IS NULL) THEN
        SELECT 1 AS IdTipoMensaje, 'Solo se puede reenviar la última versión de la propuesta.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF FN_PermisoAccion(p_id_usuario, 'propuesta_enviar_cliente') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tiene permiso para enviar propuestas al cliente.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_id_usuario <> v_autor AND FN_PermisoAccion(p_id_usuario, 'propuesta_vb_todas') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'Solo el comercial responsable (o gerencia) puede reenviar la propuesta al cliente.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;
    SELECT p_id_propuesta AS id_propuesta, v_numero AS numero, v_version AS version, v_estado AS estado,
           v_fecha_envio AS fecha_envio_cliente, v_enviado_por AS enviado_cliente_por;
END$$

DELIMITER ;
