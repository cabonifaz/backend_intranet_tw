-- #4348 (SignalR, Mód 7 Expedientes) Expedientes a los que pertenece una entidad, para avisar en tiempo real que su
-- repositorio de documentos cambió (expediente.documento_agregado / expediente.documento_eliminado).
-- Ayuda de lectura: la llaman los casos de uso DESPUÉS de que la operación respondió éxito. No valida permisos ni
-- devuelve datos de negocio (solo ids).
--   p_entidad_tipo: requerimiento · propuesta · orden_compra · documento (documento_adjunto: se resuelve por su entidad;
--                   también si ya está dado de baja, para el aviso de documento quitado)
-- Resultados: 1 mensaje, 2 expedientes (id_expediente, id_requerimiento). Sin expediente = lista vacía.
DROP PROCEDURE IF EXISTS SP_ObtenerExpedientesEntidad;

DELIMITER $$

CREATE PROCEDURE SP_ObtenerExpedientesEntidad(
    IN p_entidad_tipo VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_entidad   BIGINT
)
proc: BEGIN
    DECLARE v_tipo VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_id   BIGINT;

    SET v_tipo = LOWER(TRIM(IFNULL(p_entidad_tipo, '')));
    SET v_id   = IFNULL(p_id_entidad, 0);

    IF v_tipo = 'documento' THEN
        SET v_tipo = NULL;
        SELECT d.entidad_tipo, d.id_entidad INTO v_tipo, v_id
        FROM   documento_adjunto d
        WHERE  d.id_documento = p_id_entidad
        LIMIT  1;
        SET v_tipo = IFNULL(v_tipo, '');
    END IF;

    IF v_tipo NOT IN ('requerimiento', 'propuesta', 'orden_compra') OR v_id <= 0 THEN
        SELECT 2 AS IdTipoMensaje, 'Sin expediente.' AS Mensaje;
        SELECT NULL AS id_expediente, NULL AS id_requerimiento FROM DUAL WHERE 1 = 0;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Éxito.' AS Mensaje;

    SELECT DISTINCT e.id_expediente, e.id_requerimiento
    FROM   expediente_digital e
    WHERE  e.eliminado_en IS NULL
      AND (
            (v_tipo = 'requerimiento' AND e.id_requerimiento = v_id)
         OR (v_tipo = 'propuesta'
             AND (e.id_propuesta = v_id
                  OR e.id_requerimiento = (SELECT p.id_requerimiento FROM propuesta_comercial p WHERE p.id_propuesta = v_id)))
         OR (v_tipo = 'orden_compra'
             AND (e.id_propuesta IN (SELECT oc.id_propuesta FROM orden_compra oc WHERE oc.id_oc = v_id)
                  OR e.id_propuesta IN (SELECT op.id_propuesta FROM oc_propuesta op WHERE op.id_oc = v_id AND op.eliminado_en IS NULL)
                  OR e.id_requerimiento IN (SELECT p.id_requerimiento
                                            FROM   propuesta_comercial p
                                            WHERE  p.id_propuesta IN (SELECT oc.id_propuesta FROM orden_compra oc WHERE oc.id_oc = v_id)
                                               OR  p.id_propuesta IN (SELECT op.id_propuesta FROM oc_propuesta op
                                                                      WHERE op.id_oc = v_id AND op.eliminado_en IS NULL))))
          )
    ORDER BY e.id_expediente
    LIMIT 20;
END$$

DELIMITER ;
