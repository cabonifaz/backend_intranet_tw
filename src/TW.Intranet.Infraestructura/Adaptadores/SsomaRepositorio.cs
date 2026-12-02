using MySqlConnector;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>M10 SSOMA (refactor 01/12/2026). Cada SP valida el permiso con FN_PermisoAccion.</summary>
public class SsomaRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), ISsomaRepositorio
{
    // ══════════════════════ HU-46 Catálogo de requisitos ══════════════════════

    public Task<RespuestaDto<IReadOnlyList<RequisitoSsomaDto>>> ListarRequisitosAsync(FiltrosRequisitosSsomaDto f, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<RequisitoSsomaDto>>("SP_ListarRequisitosSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_tipo",       Valor(f.Tipo));
                p.AddWithValue("p_area",       Valor(f.Area));
                p.AddWithValue("p_estado",     Valor(f.Estado));
                p.AddWithValue("p_busqueda",   Valor(f.Busqueda));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<RequisitoSsomaDto>();
                while (await r.ReadAsync(ct)) lista.Add(LeerRequisito(r));
                return new RespuestaDto<IReadOnlyList<RequisitoSsomaDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<RequisitoSsomaDto>> GuardarRequisitoAsync(long idRequisito, string? nombre, string? tipo, string? area, bool? tieneVigencia,
                                                                       int? vigenciaMeses, string? descripcion, string? estado, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RequisitoSsomaDto>("SP_GuardarRequisitoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",     idUsuario);
                p.AddWithValue("p_id_requisito",   idRequisito);
                p.AddWithValue("p_nombre",         Valor(nombre));
                p.AddWithValue("p_tipo",           Valor(tipo));
                p.AddWithValue("p_area",           Valor(area));
                p.AddWithValue("p_tiene_vigencia", tieneVigencia is null ? DBNull.Value : Bit(tieneVigencia.Value));
                p.AddWithValue("p_vigencia_meses", Valor(vigenciaMeses));
                // null = no cambia; "" = borrar (no pasa por Valor, que convertiría "" en NULL)
                p.AddWithValue("p_descripcion",    descripcion is null ? DBNull.Value : descripcion);
                p.AddWithValue("p_estado",         Valor(estado));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RequisitoSsomaDto>(2, mensaje, LeerRequisito(r))
                    : new RespuestaDto<RequisitoSsomaDto>(3, "No se pudo leer el requisito guardado.");
            }, ct);

    public Task<RespuestaDto<RequisitoSsomaEliminadoDto>> EliminarRequisitoAsync(long idRequisito, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RequisitoSsomaEliminadoDto>("SP_EliminarRequisitoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_requisito", idRequisito);
            },
            (_, mensaje) => Task.FromResult(new RespuestaDto<RequisitoSsomaEliminadoDto>(2, mensaje, new RequisitoSsomaEliminadoDto(idRequisito))), ct);

    public Task<RespuestaDto<IReadOnlyList<HistorialRequisitoSsomaDto>>> ObtenerHistorialRequisitoAsync(long idRequisito, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<HistorialRequisitoSsomaDto>>("SP_ObtenerHistorialRequisitoSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_requisito", idRequisito);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<HistorialRequisitoSsomaDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new HistorialRequisitoSsomaDto(
                        EnteroLargo(r, "id_historial"), Texto(r, "campo") ?? "", Texto(r, "valor_anterior"), Texto(r, "valor_nuevo"),
                        EnteroLargo(r, "id_usuario"), Texto(r, "usuario"), FechaHora(r, "fecha") ?? DateTime.MinValue));
                return new RespuestaDto<IReadOnlyList<HistorialRequisitoSsomaDto>>(2, mensaje, lista);
            }, ct);

    private static RequisitoSsomaDto LeerRequisito(MySqlDataReader r) => new(
        EnteroLargo(r, "id_requisito"), Texto(r, "nombre") ?? "", Texto(r, "tipo") ?? "", Texto(r, "area_responsable") ?? "",
        Booleano(r, "tiene_vigencia"), EnteroNulo(r, "vigencia_meses"), Texto(r, "descripcion"), Texto(r, "estado") ?? "",
        Entero(r, "n_celdas"), Booleano(r, "en_uso"),
        Texto(r, "creado_por"), FechaHora(r, "creado_en"), Texto(r, "modificado_por"), FechaHora(r, "modificado_en"));
}
