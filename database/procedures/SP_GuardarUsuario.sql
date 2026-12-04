-- HU-83 — Crear (p_id_usuario = 0) o editar un usuario
--   p_password_hash: NULL = no cambia la contraseña (solo en edición)
--   p_area:           código de AREA_USUARIO (79)
--   p_sede_operativa: código de SEDE_OPERATIVA_TW (69); si no se envía, 'lima_central'
--   p_anexo / p_troncal / p_fecha_nacimiento: contacto interno (reunión 02-oct)
--   p_rol_sistema: nivel (administrador | supervisor | usuario | visor)
--   p_id_supervisor: se ignora; el supervisor se calcula solo (SP_RecalcularSupervisores)
--   p_nombre_usuario: usuario de la app móvil (App Mobile HU-01). La ficha lo gestiona para TODAS las áreas (Servicio Técnico
--                     lo sugiere y los demás lo dejan en blanco si no usarán la app). El menú de la app sale del cargo (HU-28).
--                       - con valor ........ lo asigna (único entre vigentes) y habilita el canal: intranet -> todos.
--                       - vacío en edición . si el usuario tenía usuario de app, quita el acceso
--                                            (todos -> intranet) y cierra la sesión de la app.
--                       - vacío en otro caso no toca nombre_usuario ni canal_acceso.
--   Requiere la migración 75 (columna usuario.nombre_usuario).
DROP PROCEDURE IF EXISTS SP_GuardarUsuario;

DELIMITER $$

CREATE PROCEDURE SP_GuardarUsuario(
    IN p_id_usuario                     BIGINT,
    IN p_nombre                         VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_apellido                       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_tipo_documento                 VARCHAR(20)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_numero_documento               VARCHAR(15)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_correo                         VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_telefono                       VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_anexo                          VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_troncal                        VARCHAR(10)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_fecha_nacimiento               DATE,
    IN p_cargo                          VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_area                           VARCHAR(60)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_nombre_usuario                 VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_rol_sistema                   VARCHAR(80)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_sede_operativa                 VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_id_supervisor                  BIGINT,
    IN p_habilitado_firma_inacal        TINYINT,
    IN p_numero_registro_inacal         VARCHAR(50)  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_fecha_expiracion_certificacion DATE,
    IN p_requiere_induccion_sctr        TINYINT,
    IN p_password_hash                  VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN p_forzar_cambio_contrasena       TINYINT,
    IN p_enviar_credenciales_correo     TINYINT,
    IN p_autenticacion_2fa              TINYINT,
    IN p_guardar_como_borrador          TINYINT,
    IN p_id_usuario_ejecutor            BIGINT
)
proc: BEGIN
    DECLARE v_id              BIGINT;
    DECLARE v_nombre_usuario  VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_area_anterior   VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_canal_anterior  VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_usuario_anterior VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_asignar_app     TINYINT DEFAULT 0;
    DECLARE v_quitar_app      TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        GET DIAGNOSTICS CONDITION 1
            @err_msg  = MESSAGE_TEXT,
            @err_code = MYSQL_ERRNO;
        SELECT 3 AS IdTipoMensaje,
               CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    -- ── Validaciones ─────────────────────────────────────────────────────
    IF EXISTS (
        SELECT 1 FROM usuario
        WHERE correo = p_correo
          AND eliminado_en IS NULL
          AND (p_id_usuario = 0 OR id_usuario <> p_id_usuario)
    ) THEN
        SELECT 1 AS IdTipoMensaje, 'El correo ya está registrado para otro usuario.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM tabla_maestra
        WHERE IdMaestro = 68 AND IdEmpresa = 1 AND String2 = p_rol_sistema
    ) THEN
        SELECT 1 AS IdTipoMensaje, 'El rol seleccionado no es válido.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF IFNULL(p_troncal, '') <> '' AND NOT EXISTS (
        SELECT 1 FROM tabla_maestra WHERE IdMaestro = 84 AND IdEmpresa = 1 AND String2 = p_troncal
    ) THEN
        SELECT 1 AS IdTipoMensaje, 'La troncal seleccionada no es válida.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_area IS NOT NULL AND p_area <> '' AND NOT EXISTS (
        SELECT 1 FROM tabla_maestra
        WHERE IdMaestro = 79 AND IdEmpresa = 1 AND String2 = p_area
    ) THEN
        SELECT 1 AS IdTipoMensaje, 'El área seleccionada no es válida.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_sede_operativa IS NOT NULL AND p_sede_operativa <> '' AND NOT EXISTS (
        SELECT 1 FROM tabla_maestra
        WHERE IdMaestro = 69 AND IdEmpresa = 1 AND String2 = p_sede_operativa
    ) THEN
        SELECT 1 AS IdTipoMensaje, 'La sede operativa seleccionada no es válida.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_id_supervisor IS NOT NULL AND p_id_usuario <> 0 AND p_id_supervisor = p_id_usuario THEN
        SELECT 1 AS IdTipoMensaje, 'Un usuario no puede ser su propio supervisor.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_id_usuario = 0 AND (p_password_hash IS NULL OR p_password_hash = '') THEN
        SELECT 1 AS IdTipoMensaje, 'La contraseña temporal es obligatoria para un usuario nuevo.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_id_usuario <> 0 AND NOT EXISTS (
        SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND eliminado_en IS NULL
    ) THEN
        SELECT 1 AS IdTipoMensaje, 'Usuario no encontrado.' AS Mensaje;
        LEAVE proc;
    END IF;

    -- ── Acceso a la app móvil (App Mobile HU-01) ─────────────────────────
    SET v_nombre_usuario = NULLIF(LOWER(TRIM(IFNULL(p_nombre_usuario, ''))), '');

    IF p_id_usuario <> 0 THEN
        SELECT area, canal_acceso, nombre_usuario
        INTO   v_area_anterior, v_canal_anterior, v_usuario_anterior
        FROM   usuario
        WHERE  id_usuario = p_id_usuario AND eliminado_en IS NULL;
    END IF;

    IF v_nombre_usuario IS NOT NULL THEN
        IF v_canal_anterior = 'extranet' THEN
            SELECT 1 AS IdTipoMensaje, 'Los usuarios del portal del cliente no pueden usar la app de campo.' AS Mensaje;
            LEAVE proc;
        END IF;

        IF EXISTS (
            SELECT 1 FROM usuario
            WHERE nombre_usuario = v_nombre_usuario
              AND eliminado_en IS NULL
              AND (p_id_usuario = 0 OR id_usuario <> p_id_usuario)
        ) THEN
            SELECT 1 AS IdTipoMensaje,
                   CONCAT('El usuario "', v_nombre_usuario, '" ya está asignado a otra persona.') AS Mensaje;
            LEAVE proc;
        END IF;

        SET v_asignar_app = 1;
    ELSEIF p_id_usuario <> 0 AND v_usuario_anterior IS NOT NULL THEN
        SET v_quitar_app = 1;
    END IF;

    -- ── Cargo homogéneo (2026-12-03): siempre el CÓDIGO de CARGO_USUARIO (80), que es lo que leen la app (HU-28) y los SPs.
    --    Si llega la etiqueta ("Jefe de Metrología", "jefe de metrologia"…) se cambia por su código; vacío = NULL.
    --    Un texto que no está en el catálogo se guarda tal cual (no se rechaza para no romper fichas antiguas).
    --    La intercalación ignora mayúsculas: "Desarrollador" se guarda como el código exacto 'desarrollador'.
    SET p_cargo = NULLIF(TRIM(IFNULL(p_cargo, '')), '');
    IF p_cargo IS NOT NULL THEN
        SET p_cargo = COALESCE((SELECT MIN(String2) FROM tabla_maestra
                                WHERE IdMaestro = 80 AND IdEmpresa = 1 AND (String2 = p_cargo OR String1 = p_cargo)), p_cargo);
    END IF;

    START TRANSACTION;

    IF p_id_usuario = 0 THEN
        INSERT INTO usuario (
            nombre, apellido, tipo_documento, numero_documento, correo,
            telefono, anexo, troncal, fecha_nacimiento, cargo, area, nombre_usuario, rol_sistema, sede_operativa,
            id_supervisor, habilitado_firma_inacal, numero_registro_inacal,
            fecha_expiracion_certificacion, requiere_induccion_sctr,
            password_hash, forzar_cambio_contrasena, enviar_credenciales_correo,
            autenticacion_2fa, canal_acceso, estado, creado_en, creado_por
        ) VALUES (
            p_nombre, p_apellido, p_tipo_documento, p_numero_documento, p_correo,
            p_telefono, NULLIF(p_anexo, ''), NULLIF(p_troncal, ''), p_fecha_nacimiento, p_cargo, NULLIF(p_area, ''), v_nombre_usuario, p_rol_sistema,
            COALESCE(NULLIF(p_sede_operativa, ''), 'lima_central'),
            p_id_supervisor, IFNULL(p_habilitado_firma_inacal, 0), p_numero_registro_inacal,
            p_fecha_expiracion_certificacion, IFNULL(p_requiere_induccion_sctr, 0),
            p_password_hash, IFNULL(p_forzar_cambio_contrasena, 0), IFNULL(p_enviar_credenciales_correo, 1),
            IFNULL(p_autenticacion_2fa, 0), IF(v_asignar_app = 1, 'todos', 'intranet'),
            IF(p_guardar_como_borrador = 1, 'borrador', 'activo'),
            NOW(), p_id_usuario_ejecutor
        );
        SET v_id = LAST_INSERT_ID();
    ELSE
        UPDATE usuario SET
            nombre                         = p_nombre,
            apellido                       = p_apellido,
            tipo_documento                 = p_tipo_documento,
            numero_documento               = p_numero_documento,
            correo                         = p_correo,
            telefono                       = p_telefono,
            anexo                          = NULLIF(p_anexo, ''),
            troncal                        = NULLIF(p_troncal, ''),
            fecha_nacimiento               = p_fecha_nacimiento,
            cargo                          = p_cargo,
            area                           = NULLIF(p_area, ''),
            nombre_usuario                 = CASE
                                                 WHEN v_asignar_app = 1 THEN v_nombre_usuario
                                                 WHEN v_quitar_app  = 1 THEN NULL
                                                 ELSE nombre_usuario
                                             END,
            canal_acceso                   = CASE
                                                 WHEN v_asignar_app = 1 THEN IF(canal_acceso = 'intranet', 'todos', canal_acceso)
                                                 WHEN v_quitar_app  = 1 THEN IF(canal_acceso = 'todos', 'intranet', canal_acceso)
                                                 ELSE canal_acceso
                                             END,
            rol_sistema                    = p_rol_sistema,
            sede_operativa                 = COALESCE(NULLIF(p_sede_operativa, ''), sede_operativa, 'lima_central'),
            id_supervisor                  = p_id_supervisor,
            habilitado_firma_inacal        = IFNULL(p_habilitado_firma_inacal, 0),
            numero_registro_inacal         = p_numero_registro_inacal,
            fecha_expiracion_certificacion = p_fecha_expiracion_certificacion,
            requiere_induccion_sctr        = IFNULL(p_requiere_induccion_sctr, 0),
            password_hash                  = COALESCE(NULLIF(p_password_hash, ''), password_hash),
            forzar_cambio_contrasena       = IFNULL(p_forzar_cambio_contrasena, 0),
            enviar_credenciales_correo     = IFNULL(p_enviar_credenciales_correo, 1),
            autenticacion_2fa              = IFNULL(p_autenticacion_2fa, 0),
            estado = CASE
                         WHEN p_guardar_como_borrador = 1 THEN 'borrador'
                         WHEN estado = 'borrador'         THEN 'activo'
                         ELSE estado
                     END,
            modificado_en                  = NOW(),
            modificado_por                 = p_id_usuario_ejecutor
        WHERE id_usuario = p_id_usuario;
        SET v_id = p_id_usuario;

        -- Sin usuario de app no hay sesión de app (igual que SP_AsignarAccesoMovil al deshabilitar).
        IF v_quitar_app = 1 THEN
            UPDATE sesion_usuario
            SET    activo            = 0,
                   fecha_revocacion  = NOW(),
                   motivo_revocacion = 'ACCESO_DESHABILITADO',
                   modificado_en     = NOW(),
                   modificado_por    = p_id_usuario_ejecutor
            WHERE  id_usuario      = p_id_usuario
              AND  id_canal_acceso = 2
              AND  activo          = 1;
        END IF;
    END IF;

    COMMIT;

    -- NOTA: SP_RecalcularSupervisores fue eliminado en el refactor de VB (bandeja compartida
    -- por área + rol). La columna usuario.id_supervisor ya no se usa para VB — todos los
    -- supervisores/administradores del área del comercial son el equipo aprobador.

    SELECT 2 AS IdTipoMensaje,
           IF(p_id_usuario = 0, 'Usuario registrado correctamente.', 'Usuario actualizado correctamente.') AS Mensaje;
    SELECT v_id AS id_usuario;
END$$

DELIMITER ;
