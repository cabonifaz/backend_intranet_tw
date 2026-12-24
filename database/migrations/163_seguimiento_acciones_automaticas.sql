-- ============================================================
-- Migración 163 · Seguimiento comercial con acciones automáticas semanales (observación 4515 del cliente, 18-12-2026)
--   1. seguimiento_accion_automatica: al enviar la propuesta al cliente, SP_EnviarPropuestaCliente programa una llamada de seguimiento
--      por semana (semanas 1 a 4: envío + 7, 14, 21 y 28 días), además de la primera llamada de +5 min que ya existía.
--      Cada fila es la acción de UNA semana: [inicio_semana, fecha_accion]. Se da por realizada si el comercial registra cualquier
--      seguimiento (manual) en esa ventana. El worker (SP_ProcesarAccionesAutomaticasSeguimiento) avisa al comercial cuando faltan
--      SEGUIMIENTO_DIAS_AVISO_ANTICIPADO días y aún no hay registro, y la marca vencida si pasa la fecha sin registro.
--      Al cerrar el seguimiento (aceptación o rechazo) o anular la propuesta, las pendientes quedan canceladas.
--   2. Parámetros en PARAMETRO_PROPUESTA (valor en Num2): SEGUIMIENTO_SEMANAS_AUTOMATICAS = 4, SEGUIMIENTO_DIAS_ENTRE_ACCIONES = 7,
--      SEGUIMIENTO_DIAS_AVISO_ANTICIPADO = 3.
--   Los avisos van a notificacion con modulo_origen seguimiento y tipo_origen recordatorio (los tipos del Centro de Notificaciones
--   son fijos, no hay catálogo en tabla_maestra). No cambia datos existentes. IDEMPOTENTE.
-- ============================================================
CREATE TABLE IF NOT EXISTS seguimiento_accion_automatica (
    id_accion_auto            BIGINT       NOT NULL AUTO_INCREMENT,
    id_propuesta              BIGINT       NOT NULL,
    semana                    TINYINT      NOT NULL,
    inicio_semana             DATETIME     NOT NULL,
    fecha_accion              DATETIME     NOT NULL,
    id_tipo_accion            INT          NULL,
    id_prioridad              INT          NULL,
    id_responsable            BIGINT       NOT NULL,
    estado                    ENUM('pendiente','realizada','vencida','cancelada') NOT NULL DEFAULT 'pendiente',
    id_seguimiento_realizada  BIGINT       NULL,
    id_notif_anticipado       BIGINT       NULL,
    notificado_anticipado_en  DATETIME     NULL,
    id_notif_vencida          BIGINT       NULL,
    notificado_vencida_en     DATETIME     NULL,
    resuelto_en               DATETIME     NULL,
    creado_en                 DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por                BIGINT       NULL,
    modificado_en             DATETIME     NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por            BIGINT       NULL,
    eliminado_en              DATETIME     NULL,
    eliminado_por             BIGINT       NULL,
    PRIMARY KEY (id_accion_auto),
    KEY ix_seg_auto_propuesta (id_propuesta, estado),
    KEY ix_seg_auto_estado (estado, fecha_accion)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

SET @id_param := (SELECT MAX(IdMaestro) FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA');

SET @n_param := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA');
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2)
SELECT 1, @id_param, 'PARAMETRO_PROPUESTA', @n_param + 1, 4,
       'Semanas de seguimiento con llamada automática tras enviar la propuesta al cliente', 'SEGUIMIENTO_SEMANAS_AUTOMATICAS'
FROM DUAL
WHERE @id_param IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA' AND String2 = 'SEGUIMIENTO_SEMANAS_AUTOMATICAS');

SET @n_param := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA');
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2)
SELECT 1, @id_param, 'PARAMETRO_PROPUESTA', @n_param + 1, 7,
       'Días entre las llamadas automáticas de seguimiento', 'SEGUIMIENTO_DIAS_ENTRE_ACCIONES'
FROM DUAL
WHERE @id_param IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA' AND String2 = 'SEGUIMIENTO_DIAS_ENTRE_ACCIONES');

SET @n_param := (SELECT IFNULL(MAX(Num1), 0) FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA');
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, Num2, String1, String2)
SELECT 1, @id_param, 'PARAMETRO_PROPUESTA', @n_param + 1, 3,
       'Días antes de la llamada semanal en que se avisa al comercial si aún no registró seguimiento', 'SEGUIMIENTO_DIAS_AVISO_ANTICIPADO'
FROM DUAL
WHERE @id_param IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA' AND String2 = 'SEGUIMIENTO_DIAS_AVISO_ANTICIPADO');

SELECT 'Migración 163 · tabla seguimiento_accion_automatica (debe ser 1)' AS verificacion, COUNT(*) AS valor
FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'seguimiento_accion_automatica'
UNION ALL
SELECT 'Migración 163 · parámetros (debe ser 3)', COUNT(*)
FROM tabla_maestra WHERE Descripcion = 'PARAMETRO_PROPUESTA'
  AND String2 IN ('SEGUIMIENTO_SEMANAS_AUTOMATICAS', 'SEGUIMIENTO_DIAS_ENTRE_ACCIONES', 'SEGUIMIENTO_DIAS_AVISO_ANTICIPADO');
