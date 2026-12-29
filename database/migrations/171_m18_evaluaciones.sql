-- ============================================================
-- 171 · M18 Evaluaciones de Servicio Técnico (HU-102 a HU-104, pedido de Jazir 28/12/2026, refinamiento con el cliente 21/12)
-- La ficha de Evaluación ya programa (fecha + técnico responsable + apoyo opcional): NO pasa por Mód 8 Programación.
--   evaluacion           una por RQ activa (lo valida el SP, sin UNIQUE). Número EV-####-AAAA (correlativo que reinicia cada año).
--                        Estados: borrador -> programada -> en_ejecucion -> finalizada · anulada (desde borrador o programada).
--   evaluacion_equipo    equipos del cliente (equipo_cliente) de la evaluación.
--   evaluacion_historial línea de tiempo del detalle.
-- App móvil (Cristopher): la intranet deja la evaluación en 'programada' con id_servicio NULL. La app deberá:
--   1. listar las evaluaciones programadas del técnico (responsable o apoyo) y fijar id_servicio si crea su propio registro;
--   2. mover el estado con un SP propio (sugerido SP_CambiarEstadoEvaluacionMovil: programada -> en_ejecucion -> finalizada),
--      registrando evaluacion_historial y liberando equipo_cliente.estado_operativo = evaluacion al finalizar.
-- Estado operativo del equipo: al emitir, los equipos sin movimiento (estado_operativo NULL) pasan a 'evaluacion'; al anular o
--   quitarlos de la evaluación vuelven a NULL (solo si siguen en 'evaluacion' y no están en otra evaluación activa).
-- Permisos: módulo evaluaciones · evaluacion_bandeja (ver, nivel 1) · evaluacion_gestionar (registrar, editar, emitir,
--   reprogramar y anular, nivel 2). Motivos de anulación: catálogo MOTIVO_ANULACION_EVALUACION (IdMaestro dinámico).
-- Idempotente.
-- ============================================================

CREATE TABLE IF NOT EXISTS evaluacion (
    id_evaluacion          BIGINT        NOT NULL AUTO_INCREMENT,
    numero_evaluacion      VARCHAR(20)   NOT NULL,
    id_rq                  BIGINT        NOT NULL,
    id_cliente             BIGINT        NOT NULL,
    id_sede                BIGINT        NOT NULL,
    recojo_equipos         TINYINT(1)    NOT NULL DEFAULT 0,
    id_tecnico_responsable BIGINT        NULL,
    id_tecnico_apoyo       BIGINT        NULL,
    fecha_evaluacion       DATE          NULL,
    estado                 ENUM('borrador','programada','en_ejecucion','finalizada','anulada') NOT NULL DEFAULT 'borrador',
    observaciones_internas TEXT          NULL,
    id_servicio            BIGINT        NULL,
    emitido_en             DATETIME      NULL,
    emitido_por            BIGINT        NULL,
    id_motivo_anulacion    INT           NULL,
    comentario_anulacion   VARCHAR(500)  NULL,
    anulado_en             DATETIME      NULL,
    anulado_por            BIGINT        NULL,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por             BIGINT        NULL,
    modificado_en          DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
    modificado_por         BIGINT        NULL,
    eliminado_en           DATETIME      NULL,
    eliminado_por          BIGINT        NULL,
    PRIMARY KEY (id_evaluacion),
    KEY ix_evaluacion_rq (id_rq),
    KEY ix_evaluacion_estado_fecha (estado, fecha_evaluacion),
    KEY ix_evaluacion_numero (numero_evaluacion)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS evaluacion_equipo (
    id_evaluacion_equipo   BIGINT        NOT NULL AUTO_INCREMENT,
    id_evaluacion          BIGINT        NOT NULL,
    id_equipo              BIGINT        NOT NULL,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_por             BIGINT        NULL,
    eliminado_en           DATETIME      NULL,
    eliminado_por          BIGINT        NULL,
    PRIMARY KEY (id_evaluacion_equipo),
    KEY ix_evaluacion_equipo_ev (id_evaluacion),
    KEY ix_evaluacion_equipo_eq (id_equipo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS evaluacion_historial (
    id_historial           BIGINT        NOT NULL AUTO_INCREMENT,
    id_evaluacion          BIGINT        NOT NULL,
    tipo                   VARCHAR(30)   NOT NULL,
    titulo                 VARCHAR(150)  NOT NULL,
    descripcion            VARCHAR(1000) NULL,
    estado_anterior        VARCHAR(20)   NULL,
    estado_nuevo           VARCHAR(20)   NULL,
    id_usuario             BIGINT        NULL,
    fecha                  DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    creado_en              DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_historial),
    KEY ix_evaluacion_historial_ev (id_evaluacion, fecha)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 85, 'MODULO_SISTEMA',
       (SELECT IFNULL(MAX(t.Num1), 0) FROM tabla_maestra t WHERE t.IdMaestro = 85 AND t.IdEmpresa = 1) + 1,
       'Evaluaciones de Servicio Técnico: registro, programación, bandeja y detalle', 'evaluaciones', 'servicio_tecnico'
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra WHERE IdMaestro = 85 AND IdEmpresa = 1 AND String2 = 'evaluaciones');

INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2, String3)
SELECT 1, 88, 'ACCION_SISTEMA', v.nivel, v.nombre, v.codigo, 'evaluaciones'
FROM (
    SELECT 1 AS nivel, 'Ver la bandeja y el detalle de las evaluaciones de Servicio Técnico (HU-103 y HU-104)' AS nombre,
           'evaluacion_bandeja' AS codigo UNION ALL
    SELECT 2, 'Registrar, editar, emitir, reprogramar y anular evaluaciones de Servicio Técnico (HU-102)', 'evaluacion_gestionar'
) v
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.IdMaestro = 88 AND t.IdEmpresa = 1 AND t.String2 = v.codigo);

INSERT IGNORE INTO permiso_area_rol (area, rol, modulo, acceso, UsuMod, FchMod)
SELECT a.area, r.rol, 'evaluaciones',
       CASE
           WHEN a.area IN ('gerencia', 'ti', 'servicio_tecnico') AND r.rol = 'administrador' THEN 'administrar'
           WHEN a.area = 'servicio_tecnico' AND r.rol = 'supervisor'                         THEN 'supervisar'
           WHEN a.area = 'servicio_tecnico' AND r.rol = 'usuario'                            THEN 'editar'
           WHEN a.area IN ('servicio_tecnico', 'gerencia', 'operaciones')                    THEN 'ver'
           ELSE 'ninguno'
       END,
       'migracion_171', NOW()
FROM (SELECT 'comercial' AS area UNION ALL SELECT 'operaciones' UNION ALL SELECT 'ssoma' UNION ALL
      SELECT 'gerencia' UNION ALL SELECT 'ti' UNION ALL SELECT 'administracion' UNION ALL
      SELECT 'metrologia' UNION ALL SELECT 'servicio_tecnico' UNION ALL SELECT 'calidad') a
CROSS JOIN (SELECT 'administrador' AS rol UNION ALL SELECT 'supervisor' UNION ALL
            SELECT 'usuario' UNION ALL SELECT 'visor') r
WHERE NOT (a.area = 'ti' AND r.rol <> 'administrador');

SET @id_cat := (SELECT MAX(IdMaestro) FROM tabla_maestra WHERE Descripcion = 'MOTIVO_ANULACION_EVALUACION');
SET @id_cat := IFNULL(@id_cat, (SELECT MAX(IdMaestro) + 1 FROM tabla_maestra));
INSERT INTO tabla_maestra (IdEmpresa, IdMaestro, Descripcion, Num1, String1, String2)
SELECT 1, @id_cat, 'MOTIVO_ANULACION_EVALUACION', x.num, x.nombre, x.codigo
FROM (SELECT 1 AS num, 'El cliente canceló la evaluación' AS nombre, 'cancelacion_cliente' AS codigo UNION ALL
      SELECT 2, 'Equipos no disponibles',                    'equipos_no_disponibles' UNION ALL
      SELECT 3, 'Registro duplicado o con error',            'registro_error' UNION ALL
      SELECT 4, 'Se atenderá con una orden de servicio',     'atencion_con_os' UNION ALL
      SELECT 5, 'Otro',                                      'otro') x
WHERE NOT EXISTS (SELECT 1 FROM tabla_maestra t WHERE t.Descripcion = 'MOTIVO_ANULACION_EVALUACION' AND t.String2 = x.codigo);

SELECT 'Migración 171 M18 Evaluaciones' AS verificacion,
       IF((SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()
           AND TABLE_NAME IN ('evaluacion', 'evaluacion_equipo', 'evaluacion_historial')) = 3
          AND (SELECT COUNT(*) FROM tabla_maestra WHERE IdMaestro = 88 AND IdEmpresa = 1
               AND String2 IN ('evaluacion_bandeja', 'evaluacion_gestionar')) = 2
          AND (SELECT COUNT(*) FROM tabla_maestra WHERE Descripcion = 'MOTIVO_ANULACION_EVALUACION') >= 5
          AND EXISTS (SELECT 1 FROM permiso_area_rol WHERE modulo = 'evaluaciones'), 'OK', 'REVISAR') AS estado;
