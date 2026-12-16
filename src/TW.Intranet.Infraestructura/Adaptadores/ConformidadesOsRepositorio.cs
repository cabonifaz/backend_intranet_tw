using MySqlConnector;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Conformidades del cliente por visita (migración 153). Cada SP valida el permiso con FN_PermisoAccion.</summary>
public class ConformidadesOsRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), IConformidadesOsRepositorio
{
    private static int? EntNulo(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToInt32(r[col]);
    private static long? LargoNulo(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToInt64(r[col]);
    private static bool Si(MySqlDataReader r, string col) => r[col] is not DBNull && Convert.ToInt64(r[col]) != 0;
    private static DateTime? FH(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToDateTime(r[col]);
    private static string? Tx(MySqlDataReader r, string col) => r[col] is DBNull ? null : Convert.ToString(r[col]);

    public Task<RespuestaDto<IReadOnlyList<ConformidadVisitaDto>>> ListarAsync(long idOs, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<ConformidadVisitaDto>>("SP_ListarConformidadesOs",
            p => { p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_os", idOs); },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var filas = new List<ConformidadVisitaDto>();
                while (await r.ReadAsync(ct))
                    filas.Add(new ConformidadVisitaDto(Convert.ToInt64(r["id_constancia"]), LargoNulo(r, "id_programacion"), Tx(r, "codigo_programacion"),
                        EntNulo(r, "n_visita"), FH(r, "fecha_visita"), Tx(r, "hora_inicio"), Tx(r, "tecnicos"), EntNulo(r, "n_equipos"),
                        Tx(r, "modo"), Tx(r, "firmante"), FH(r, "firmado_en"), Tx(r, "trazos"), Si(r, "tiene_firma"), Si(r, "tiene_foto"), Si(r, "tiene_pdf"),
                        FH(r, "generada_en"), FH(r, "cerrada_en"), Tx(r, "envio_estado"), Tx(r, "envio_destino"), FH(r, "envio_en")));
                return new RespuestaDto<IReadOnlyList<ConformidadVisitaDto>>(2, mensaje, filas);
            }, ct);

    public Task<RespuestaDto<string>> ObtenerRutaArchivoAsync(long idOs, long idConstancia, string tipo, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<string>("SP_ObtenerArchivoConformidadOs",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os", idOs);
                p.AddWithValue("p_id_constancia", idConstancia);
                p.AddWithValue("p_tipo", tipo);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<string>(1, "Archivo no encontrado.");
                return new RespuestaDto<string>(2, mensaje, Tx(r, "ruta") ?? string.Empty);
            }, ct);
}
