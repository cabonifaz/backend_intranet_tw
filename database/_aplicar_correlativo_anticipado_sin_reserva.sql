-- ============================================================
-- Correlativo anticipado como única vía para trabajar sin señal
-- Ejecutar en DBeaver (Alt+X) sobre total_weight_stg ANTES de desplegar el backend. Idempotente.
--   · SP_GenerarReservaCorrelativosMovil: ya no genera la reserva diaria (misma firma; responde generados = 0).
-- ============================================================

-- ============================================================
-- SP_GenerarReservaCorrelativosMovil  (App Mobile HU-34 — YA NO genera la reserva diaria de correlativos)
-- El correlativo lo escribe a mano el Jefe de Metrología y el trabajo sin señal se apoya SOLO en el correlativo ANTICIPADO que él asigna antes de que el técnico
-- llegue a planta (SP_SolicitarCorrelativoAnticipadoMovil + SP_AsignarCorrelativoMovil). Por eso este SP se mantiene (misma firma, para no romper a la app instalada) pero
-- no genera nada: responde éxito con generados = 0 y tecnicos = 0. Los correlativos ya reservados antes de este cambio quedan como están (no se borran).
-- Resultados: 1 mensaje (2 éxito) · 2 generados, tecnicos.
-- ============================================================
DROP PROCEDURE IF EXISTS SP_GenerarReservaCorrelativosMovil;

DELIMITER $$

CREATE PROCEDURE SP_GenerarReservaCorrelativosMovil(
    IN p_id_usuario BIGINT,
    IN p_modo       VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
)
proc: BEGIN
    SELECT 2 AS IdTipoMensaje, 'Los correlativos ya no se reservan por día: se usa el correlativo anticipado que asigna Metrología.' AS Mensaje;
    SELECT 0 AS generados, 0 AS tecnicos;
END$$

DELIMITER ;
