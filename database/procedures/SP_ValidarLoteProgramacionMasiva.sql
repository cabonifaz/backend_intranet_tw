-- #4489 (M8) Programación masiva: validación de ALCANCE del lote, antes de programar. Solo lee.
-- Reglas del lote (si alguna falla se rechaza el lote entero con tipo 1, sin intentar ninguna OS):
--   permiso prog_gestionar; de 2 a 20 órdenes distintas; todas existen; todas del MISMO cliente y la MISMA sede.
-- Lo demás (estado emitida, aceptación SSOMA del cliente, SSOMA del técnico, solapamiento, equipos) lo valida
-- SP_CrearProgramacion por cada OS: si una falla, solo falla esa.
-- p_ids_os: JSON [ids de orden_servicio].
-- Resultados: 1 mensaje · 2 una fila por OS (id_os, numero, tipo, estado, id_cliente, razon_social, id_sede, sede,
--   ids_equipos = JSON con los equipos vigentes de la OS que aún no están en otra programación activa, que se usan cuando el
--   front no manda equipos para esa OS).
DROP PROCEDURE IF EXISTS SP_ValidarLoteProgramacionMasiva;

DELIMITER $$

CREATE PROCEDURE SP_ValidarLoteProgramacionMasiva(
    IN p_id_usuario BIGINT,
    IN p_ids_os     JSON
)
proc: BEGIN
    DECLARE v_n          INT DEFAULT 0;
    DECLARE v_existen    INT DEFAULT 0;
    DECLARE v_clientes   INT DEFAULT 0;
    DECLARE v_sedes      INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 @err_msg = MESSAGE_TEXT, @err_code = MYSQL_ERRNO;
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_lote;
        SELECT 3 AS IdTipoMensaje, CONCAT('[MySQL ', @err_code, '] ', @err_msg) AS Mensaje;
    END;

    IF FN_PermisoAccion(p_id_usuario, 'prog_gestionar') = 0 THEN
        SELECT 1 AS IdTipoMensaje, 'No tienes permiso para programar servicios.' AS Mensaje;
        LEAVE proc;
    END IF;

    IF p_ids_os IS NULL OR JSON_TYPE(p_ids_os) <> 'ARRAY' THEN
        SELECT 1 AS IdTipoMensaje, 'Envía la lista de órdenes a programar.' AS Mensaje;
        LEAVE proc;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_prg_lote;
    CREATE TEMPORARY TABLE tmp_prg_lote (id_os BIGINT NOT NULL, PRIMARY KEY (id_os));
    INSERT IGNORE INTO tmp_prg_lote (id_os)
    SELECT jt.id FROM JSON_TABLE(p_ids_os, '$[*]' COLUMNS (id BIGINT PATH '$')) jt
    WHERE jt.id IS NOT NULL AND jt.id > 0;

    SELECT COUNT(*) INTO v_n FROM tmp_prg_lote;
    IF v_n < 2 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_lote;
        SELECT 1 AS IdTipoMensaje, 'Selecciona al menos 2 órdenes para programar en lote.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_n > 20 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_lote;
        SELECT 1 AS IdTipoMensaje, 'La programación masiva admite hasta 20 órdenes por lote.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT COUNT(*), COUNT(DISTINCT os.id_cliente), COUNT(DISTINCT IFNULL(os.id_sede, 0))
    INTO   v_existen, v_clientes, v_sedes
    FROM   tmp_prg_lote l
    JOIN   orden_servicio os ON os.id_os = l.id_os AND os.eliminado_en IS NULL;

    IF v_existen < v_n THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_lote;
        SELECT 1 AS IdTipoMensaje, 'Una o más órdenes del lote no existen.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_clientes > 1 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_lote;
        SELECT 1 AS IdTipoMensaje, 'Todas las órdenes del lote deben ser del mismo cliente.' AS Mensaje;
        LEAVE proc;
    END IF;
    IF v_sedes > 1 THEN
        DROP TEMPORARY TABLE IF EXISTS tmp_prg_lote;
        SELECT 1 AS IdTipoMensaje, 'Todas las órdenes del lote deben ser de la misma sede.' AS Mensaje;
        LEAVE proc;
    END IF;

    SELECT 2 AS IdTipoMensaje, 'Lote válido.' AS Mensaje;

    SELECT os.id_os, os.numero, os.tipo, os.estado, os.id_cliente, c.razon_social, os.id_sede, sc.nombre AS sede,
           -- Programación parcial (14/12/2026): solo los equipos que no están en otra programación activa de la OS
           IFNULL((SELECT JSON_ARRAYAGG(oe.id_equipo) FROM os_equipo oe
                   WHERE oe.id_os = os.id_os AND oe.eliminado_en IS NULL
                     AND NOT EXISTS (SELECT 1 FROM programacion_equipo pe
                                     JOIN programacion px ON px.id_programacion = pe.id_programacion AND px.id_os = os.id_os
                                                         AND px.estado <> 'cancelada' AND px.eliminado_en IS NULL
                                     WHERE pe.id_equipo = oe.id_equipo AND pe.eliminado_en IS NULL)), JSON_ARRAY()) AS ids_equipos
    FROM   tmp_prg_lote l
    JOIN   orden_servicio os ON os.id_os = l.id_os
    LEFT JOIN cliente c       ON c.id_cliente = os.id_cliente
    LEFT JOIN sede_cliente sc ON sc.id_sede = os.id_sede
    ORDER BY os.id_os;

    DROP TEMPORARY TABLE IF EXISTS tmp_prg_lote;
END$$

DELIMITER ;
