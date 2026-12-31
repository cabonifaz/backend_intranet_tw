using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Evaluaciones de Servicio Técnico en la app móvil (M18).</summary>
public class EvaluacionesMovilRepositorio(CadenaConexionBd conexion)
    : RepositorioSpBase(conexion), IEvaluacionesMovilRepositorio
{
    public Task<RespuestaDto<List<EvaluacionMovilDto>>> ObtenerAsync(long idUsuario, CancellationToken ct) =>
        EjecutarAsync<List<EvaluacionMovilDto>>("SP_ObtenerEvaluacionesMovil",
            p => p.AddWithValue("p_id_usuario", idUsuario),
            async (r, mensaje) =>
            {
                // 2. Evaluaciones
                var lista = new List<(long Id, EvaluacionMovilDto Base)>();
                await r.NextResultAsync(ct);
                while (await r.ReadAsync(ct))
                    lista.Add((EnteroLargo(r, "id_evaluacion"), new EvaluacionMovilDto(
                        EnteroLargo(r, "id_evaluacion"),
                        Texto(r, "numero_evaluacion") ?? string.Empty,
                        Texto(r, "numero_rq"),
                        Texto(r, "cliente"),
                        Texto(r, "sede"),
                        Texto(r, "direccion"),
                        Booleano(r, "recojo_equipos"),
                        Fecha(r, "fecha_evaluacion"),
                        Texto(r, "estado") ?? "programada",
                        Texto(r, "rol") ?? "responsable",
                        Texto(r, "responsable"),
                        Texto(r, "apoyo"),
                        Texto(r, "observaciones"),
                        FechaHora(r, "iniciada_en"),
                        new List<EquipoEvaluacionMovilDto>())));

                // 3. Equipos de esas evaluaciones
                var equipos = new Dictionary<long, List<EquipoEvaluacionMovilDto>>();
                await r.NextResultAsync(ct);
                while (await r.ReadAsync(ct))
                {
                    var id = EnteroLargo(r, "id_evaluacion");
                    if (!equipos.TryGetValue(id, out var l)) equipos[id] = l = [];
                    l.Add(new EquipoEvaluacionMovilDto(
                        EnteroLargo(r, "id_equipo"), Texto(r, "codigo_tw"), Texto(r, "codigo_cliente"),
                        Texto(r, "nombre"), Texto(r, "marca"), Texto(r, "modelo"), Texto(r, "num_serie"),
                        Entero(r, "etapas_conformes"), Booleano(r, "informe_generado"), Texto(r, "numero_informe")));
                }

                return new RespuestaDto<List<EvaluacionMovilDto>>(2, mensaje,
                    lista.Select(x => x.Base with { Equipos = equipos.GetValueOrDefault(x.Id) ?? [] }).ToList());
            }, ct);

    public Task<RespuestaDto<ResultadoEstadoEvaluacionMovilDto>> CambiarEstadoAsync(
        long idUsuario, long idEvaluacion, string accion, string? observacion, DateTime? capturadoUtc, CancellationToken ct) =>
        EjecutarAsync<ResultadoEstadoEvaluacionMovilDto>("SP_CambiarEstadoEvaluacionMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario",    idUsuario);
                p.AddWithValue("p_id_evaluacion", idEvaluacion);
                p.AddWithValue("p_accion",        accion);
                p.AddWithValue("p_observacion",   Valor(observacion));
                p.AddWithValue("p_capturado_utc", Valor(capturadoUtc));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct))
                    return new RespuestaDto<ResultadoEstadoEvaluacionMovilDto>(3, "El procedimiento no devolvió el resultado.");
                return new RespuestaDto<ResultadoEstadoEvaluacionMovilDto>(2, mensaje, new ResultadoEstadoEvaluacionMovilDto(
                    EnteroLargo(r, "id_evaluacion"), Texto(r, "estado") ?? string.Empty, Booleano(r, "repetida"), Booleano(r, "diferida")));
            }, ct);
}
