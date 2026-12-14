using System.Text.Json;
using MySqlConnector;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>#4487 M10 SSOMA · Pólizas SCTR. Cada SP valida el permiso con FN_PermisoAccion.</summary>
public class SctrSsomaRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), ISctrSsomaRepositorio
{
    public Task<RespuestaDto<ListadoSctrSsomaDto>> ListarAsync(FiltrosSctrSsomaDto f, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<ListadoSctrSsomaDto>("SP_ListarSctrSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_estado",     Valor(f.Estado));
                p.AddWithValue("p_proveedor",  Valor(f.Proveedor));
                p.AddWithValue("p_id_tecnico", Valor(f.IdTecnico));
                p.AddWithValue("p_busqueda",   Valor(f.Busqueda));
                p.AddWithValue("p_pagina",     f.Pagina);
                p.AddWithValue("p_tamano",     f.Tamano);
            },
            async (r, mensaje) =>
            {
                var total = await LeerTotalAsync(r, ct);
                await r.NextResultAsync(ct);
                var polizas = new List<PolizaSctrDto>();
                while (await r.ReadAsync(ct)) polizas.Add(LeerPoliza(r));
                await r.NextResultAsync(ct);
                var proveedores = new List<string>();
                while (await r.ReadAsync(ct)) proveedores.Add(Texto(r, "proveedor") ?? "");
                return new RespuestaDto<ListadoSctrSsomaDto>(2, mensaje, new ListadoSctrSsomaDto(polizas, total, proveedores));
            }, ct);

    public Task<RespuestaDto<FichaSctrSsomaDto>> ObtenerAsync(long idSctr, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<FichaSctrSsomaDto>("SP_ObtenerSctrSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_sctr",    idSctr);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<FichaSctrSsomaDto>(1, "Póliza SCTR no encontrada.");
                var poliza     = LeerPoliza(r);
                var anuladoPor = Texto(r, "anulado_por");

                await r.NextResultAsync(ct);
                var tecnicos = new List<TecnicoSctrDto>();
                while (await r.ReadAsync(ct))
                    tecnicos.Add(new TecnicoSctrDto(EnteroLargo(r, "id_vinculo"), EnteroLargo(r, "id_tecnico"), Texto(r, "nombre") ?? "",
                        Texto(r, "numero_documento"), Texto(r, "area"), Texto(r, "cargo"), Texto(r, "estado_usuario"), Booleano(r, "vigente"),
                        FechaHora(r, "vinculado_en"), Texto(r, "vinculado_por"), FechaHora(r, "desvinculado_en"), Texto(r, "desvinculado_por")));
                return new RespuestaDto<FichaSctrSsomaDto>(2, mensaje, new FichaSctrSsomaDto(poliza, anuladoPor, tecnicos));
            }, ct);

    public Task<RespuestaDto<SctrGuardadaDto>> GuardarAsync(long idSctr, string? proveedor, string? numeroPoliza, DateOnly? fechaInicio, DateOnly? fechaFin,
                                                            IReadOnlyList<long> idsTecnicos, string? observaciones, string? ruta, string? nombreArchivo,
                                                            string? tipoContenido, long tamanoBytes, bool soloValidar, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<SctrGuardadaDto>("SP_GuardarSctrSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario",     idUsuario);
                p.AddWithValue("p_id_sctr",        idSctr);
                p.AddWithValue("p_proveedor",      Valor(proveedor));
                p.AddWithValue("p_numero_poliza",  Valor(numeroPoliza));
                p.AddWithValue("p_fecha_inicio",   fechaInicio is null ? DBNull.Value : fechaInicio.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_fecha_fin",      fechaFin is null ? DBNull.Value : fechaFin.Value.ToDateTime(TimeOnly.MinValue));
                p.AddWithValue("p_ids_tecnicos",   JsonSerializer.Serialize(idsTecnicos));
                p.AddWithValue("p_observaciones",  Valor(observaciones));
                p.AddWithValue("p_ruta",           Valor(ruta));
                p.AddWithValue("p_nombre_archivo", Valor(nombreArchivo));
                p.AddWithValue("p_tipo_contenido", Valor(tipoContenido));
                p.AddWithValue("p_tamano_bytes",   tamanoBytes);
                p.AddWithValue("p_solo_validar",   Bit(soloValidar));
            },
            async (r, mensaje) =>
            {
                if (soloValidar) return new RespuestaDto<SctrGuardadaDto>(2, mensaje);
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<SctrGuardadaDto>(2, mensaje, new SctrGuardadaDto(EnteroLargo(r, "id_sctr"), EnteroLargoNulo(r, "id_requisito_sctr"),
                        Entero(r, "n_tecnicos"), Entero(r, "vinculados"), Entero(r, "desvinculados"), Texto(r, "estado") ?? ""))
                    : new RespuestaDto<SctrGuardadaDto>(3, "No se pudo leer la póliza guardada.");
            }, ct);

    public Task<RespuestaDto<SctrAnuladaDto>> AnularAsync(long idSctr, string? motivo, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<SctrAnuladaDto>("SP_AnularSctrSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_sctr",    idSctr);
                p.AddWithValue("p_motivo",     Valor(motivo));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<SctrAnuladaDto>(2, mensaje, new SctrAnuladaDto(EnteroLargo(r, "id_sctr"), EnteroLargoNulo(r, "id_requisito_sctr"),
                        Entero(r, "tecnicos_afectados")))
                    : new RespuestaDto<SctrAnuladaDto>(3, "No se pudo leer la póliza anulada.");
            }, ct);

    public Task<RespuestaDto<IReadOnlyList<HistorialSctrDto>>> HistorialAsync(long idSctr, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<IReadOnlyList<HistorialSctrDto>>("SP_HistorialSctrSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_sctr",    idSctr);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                var lista = new List<HistorialSctrDto>();
                while (await r.ReadAsync(ct))
                    lista.Add(new HistorialSctrDto(EnteroLargo(r, "id_historial"), Texto(r, "evento") ?? "", EnteroLargoNulo(r, "id_tecnico"),
                        Texto(r, "detalle"), EnteroLargo(r, "id_usuario"), Texto(r, "usuario"), FechaHora(r, "registrado_en") ?? DateTime.MinValue));
                return new RespuestaDto<IReadOnlyList<HistorialSctrDto>>(2, mensaje, lista);
            }, ct);

    public Task<RespuestaDto<RutaDocSsomaDto>> ObtenerArchivoAsync(long idSctr, long idUsuario, CancellationToken ct) =>
        EjecutarAsync<RutaDocSsomaDto>("SP_ObtenerArchivoSctrSsoma",
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_sctr",    idSctr);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                return await r.ReadAsync(ct)
                    ? new RespuestaDto<RutaDocSsomaDto>(2, mensaje, new RutaDocSsomaDto(Texto(r, "ruta_archivo") ?? "", Texto(r, "nombre_archivo") ?? "archivo",
                        Texto(r, "tipo_contenido") ?? "application/octet-stream"))
                    : new RespuestaDto<RutaDocSsomaDto>(1, "Póliza SCTR no encontrada.");
            }, ct);

    private static PolizaSctrDto LeerPoliza(MySqlDataReader r) => new(
        EnteroLargo(r, "id_sctr"), Texto(r, "proveedor") ?? "", Texto(r, "numero_poliza"), Fecha(r, "fecha_inicio"), Fecha(r, "fecha_fin"),
        Texto(r, "estado") ?? "", EnteroNulo(r, "dias_para_vencer"), Entero(r, "n_tecnicos"), Texto(r, "nombre_archivo"), Texto(r, "tipo_contenido"),
        EnteroLargo(r, "tamano_bytes"), Texto(r, "observaciones"), Texto(r, "motivo_anulacion"), FechaHora(r, "anulado_en"),
        Texto(r, "creado_por"), FechaHora(r, "creado_en"), Texto(r, "modificado_por"), FechaHora(r, "modificado_en"));
}
