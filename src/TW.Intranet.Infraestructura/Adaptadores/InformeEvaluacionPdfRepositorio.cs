using MySqlConnector;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Lee lo guardado del Informe de Evaluación de un equipo para su PDF (M18).</summary>
public class InformeEvaluacionPdfRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), IInformeEvaluacionPdfRepositorio
{
    public Task<RespuestaDto<DatosInformeEvaluacionPdfDto>> ObtenerDatosAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct) =>
        LeerAsync("SP_ObtenerDatosInformeEvaluacionMovil", idUsuario, idEvaluacion, idEquipo, ct);

    public Task<RespuestaDto<DatosInformeEvaluacionPdfDto>> ObtenerDatosIntranetAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct) =>
        LeerAsync("SP_ObtenerDatosInformeEvaluacionIntranet", idUsuario, idEvaluacion, idEquipo, ct);

    private Task<RespuestaDto<DatosInformeEvaluacionPdfDto>> LeerAsync(string procedimiento, long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct) =>
        EjecutarAsync<DatosInformeEvaluacionPdfDto>(procedimiento,
            p => { p.AddWithValue("p_id_usuario", idUsuario); p.AddWithValue("p_id_evaluacion", idEvaluacion); p.AddWithValue("p_id_equipo", idEquipo); },
            async (r, mensaje) =>
            {
                // 2. Encabezado
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<DatosInformeEvaluacionPdfDto>(3, "El procedimiento no devolvió el informe.");
                var equipo = new EquipoInformeEvaluacionPdfDto(EnteroLargo(r, "id_equipo"), Texto(r, "codigo_tw"), Texto(r, "codigo_cliente"), Texto(r, "nombre_equipo"),
                    Texto(r, "marca"), Texto(r, "modelo"), Texto(r, "num_serie"), Texto(r, "ubicacion"), Texto(r, "clase"),
                    DecimalNulo(r, "capacidad_max"), DecimalNulo(r, "d"), DecimalNulo(r, "e"),
                    DecimalNulo(r, "orig_cap") is null && DecimalNulo(r, "orig_d") is null && DecimalNulo(r, "orig_e") is null
                        ? null : new EspecificacionesEvaluacionDto(DecimalNulo(r, "orig_cap"), DecimalNulo(r, "orig_d"), DecimalNulo(r, "orig_e")),
                    Texto(r, "ajuste_motivo"));
                var condiciones = new CondicionesEvaluacionDto(Texto(r, "cie"), Fecha(r, "fecha_evaluacion"), EvaluacionEquipoMovilRepositorio.BooleanoNulo(r, "fuente"),
                    EvaluacionEquipoMovilRepositorio.BooleanoNulo(r, "enciende"), EvaluacionEquipoMovilRepositorio.BooleanoNulo(r, "pesa"), Texto(r, "detalle_condicion"));
                var componentes = EvaluacionEquipoMovilRepositorio.LeerComponentes(Texto(r, "estado_componentes"));
                var celdas = EvaluacionEquipoMovilRepositorio.LeerCeldas(Texto(r, "celdas"));
                var numero = Texto(r, "numero") ?? string.Empty;
                var generadoEn = FechaHora(r, "generado_en");
                var global = Texto(r, "resultado_global");
                var numeroEvaluacion = Texto(r, "numero_evaluacion") ?? string.Empty;
                var numeroRq = Texto(r, "numero_rq");
                var recojo = Booleano(r, "recojo_equipos");
                var cliente = Texto(r, "cliente"); var ruc = Texto(r, "ruc"); var sede = Texto(r, "sede"); var direccion = Texto(r, "direccion");
                var contacto = Texto(r, "contacto"); var contactoTel = Texto(r, "contacto_telefono");
                var responsable = Texto(r, "responsable"); var apoyo = Texto(r, "apoyo"); var tecnico = Texto(r, "tecnico_informe");
                var temperatura = DecimalNulo(r, "temperatura_c"); var humedad = DecimalNulo(r, "humedad_pct"); var procedencia = Texto(r, "procedencia");
                var tiempo = EnteroNulo(r, "tiempo_ejecucion_min");
                var detalle = Texto(r, "detalle_resultado"); var resumen = Texto(r, "resumen_resultado"); var recomendaciones = Texto(r, "recomendaciones");
                var forma = Texto(r, "forma_plato") ?? "rectangular";
                var tipoEquipo = Texto(r, "tipo_equipo"); var cantidadCeldas = EnteroNulo(r, "cantidad_celdas");
                var errorMaximo = DecimalNulo(r, "error_maximo"); var criticos = Entero(r, "criticos"); var motivo = Texto(r, "error_critico_motivo");

                // 3. Lecturas de ensayo vigentes
                await r.NextResultAsync(ct);
                var pesaje = new List<LecturaPesajeEvaluacionDto>();
                var grupos = new SortedDictionary<int, GrupoExcentricidad>();
                while (await r.ReadAsync(ct))
                {
                    var orden = Entero(r, "orden");
                    var carga = DecimalNulo(r, "carga") ?? 0m;
                    var lectura = DecimalNulo(r, "lectura");
                    var critico = Booleano(r, "critico");
                    if (Texto(r, "tipo") == "pesaje")
                        pesaje.Add(new LecturaPesajeEvaluacionDto(orden, carga, lectura, DecimalNulo(r, "error"), DecimalNulo(r, "tolerancia"), Texto(r, "resultado"), critico));
                    else
                    {
                        var g = Entero(r, "grupo");
                        if (!grupos.TryGetValue(g, out var x)) grupos[g] = x = new GrupoExcentricidad(carga);
                        x.Filas[orden] = (lectura, new CalculoExcentricidadEvaluacionDto(orden, DecimalNulo(r, "error"), DecimalNulo(r, "tolerancia"), Texto(r, "resultado"), critico));
                    }
                }
                var excentricidad = grupos.Select(g => new CargaExcentricidadEvaluacionDto(g.Key, g.Value.Carga,
                    Enumerable.Range(1, g.Value.Filas.Keys.DefaultIfEmpty(0).Max()).Select(i => g.Value.Filas.TryGetValue(i, out var f) ? f.Ind : null).ToList(),
                    g.Value.Filas.Values.Select(f => f.Calc).ToList())).ToList();

                // 4. Fotos vigentes
                await r.NextResultAsync(ct);
                var fotos = new List<FotoInformeEvaluacionPdfDto>();
                while (await r.ReadAsync(ct))
                    fotos.Add(new FotoInformeEvaluacionPdfDto(EnteroLargo(r, "id_foto"), Texto(r, "codigo") ?? string.Empty, Entero(r, "numero"),
                        Texto(r, "comentario"), FechaHora(r, "capturado_en"), Texto(r, "ruta_archivo")));

                return new RespuestaDto<DatosInformeEvaluacionPdfDto>(2, mensaje, new DatosInformeEvaluacionPdfDto(
                    numero, generadoEn, global, numeroEvaluacion, numeroRq, recojo, cliente, ruc, sede, direccion, contacto, contactoTel, responsable, apoyo, tecnico,
                    equipo, temperatura, humedad, procedencia, condiciones, componentes, celdas, tiempo, detalle, resumen, recomendaciones,
                    forma, errorMaximo, criticos, motivo, pesaje, excentricidad, fotos, tipoEquipo, cantidadCeldas));
            }, ct);
}
