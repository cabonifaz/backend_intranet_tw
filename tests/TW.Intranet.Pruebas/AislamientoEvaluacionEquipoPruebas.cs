using System.Text.RegularExpressions;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Pruebas;

/// <summary>
/// App Mobile M18 — cada equipo de una evaluación se evalúa POR SEPARADO: lo que se registra en un equipo no puede tocar al otro.
/// 1) Los casos de uso envían siempre la evaluación y el equipo exactos de la petición (dos equipos de la misma evaluación no se mezclan).
/// 2) Auditoría estática de los SP (no se ejecutan contra la BD): toda lectura o cambio de fotos, ensayos e informe del equipo se acota por evaluación y equipo
///    (o por el informe del equipo), y todo SP de escritura valida primero que el equipo pertenece a la evaluación.
/// </summary>
public class AislamientoEvaluacionEquipoPruebas
{
    private class RepoRegistrador : IEvaluacionEquipoMovilRepositorio
    {
        public List<(string Metodo, long Evaluacion, long Equipo)> Llamadas { get; } = [];
        private static readonly EvidenciasEvaluacionEquipoDto Panel = new([], [], 0, 4, true);

        private Task<RespuestaDto<T>> Anotar<T>(string metodo, long ev, long eq, RespuestaDto<T> r)
        {
            Llamadas.Add((metodo, ev, eq));
            return Task.FromResult(r);
        }

        public Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> ObtenerTrabajoAsync(long u, long ev, long eq, CancellationToken ct) =>
            Anotar("trabajo", ev, eq, new RespuestaDto<TrabajoEvaluacionEquipoDto>(2, "Éxito.", new(
                new(ev, "EV-0001-2026", "en_ejecucion"), new(eq, "EQ-" + eq, null, "Balanza", null, null, null, "III", 300m, 0.1m, 0.1m, true),
                EntradaEvaluacionEquipoMovil.ArmarEtapas(false, false, false, false, 0, true), null, null, null, Panel, null, true)));

        public Task<RespuestaDto<object>> GuardarVariablesAsync(long u, long ev, long eq, decimal t, decimal h, string? p, DateTime? c, CancellationToken ct) =>
            Anotar("variables", ev, eq, new RespuestaDto<object>(2, "Guardadas."));

        public Task<RespuestaDto<object>> GuardarEspecificacionesAsync(long u, long ev, long eq, decimal cap, decimal d, decimal e, string? motivo, DateTime? c, CancellationToken ct) =>
            Anotar("especificaciones", ev, eq, new RespuestaDto<object>(2, "Ajustadas."));

        public Task<RespuestaDto<object>> GuardarEnsayosAsync(long u, long ev, long eq, string forma, string json, string? motivo, bool fin, string? tipo, int? celdas, CancellationToken ct) =>
            Anotar("ensayos", ev, eq, new RespuestaDto<object>(2, "Guardado."));

        public Task<RespuestaDto<object>> GuardarCabeceraAsync(long u, long ev, long eq, DatosCabeceraEvaluacionEquipo d, CancellationToken ct) =>
            Anotar("cabecera", ev, eq, new RespuestaDto<object>(2, "Guardada."));

        public Task<RespuestaDto<EvidenciasEvaluacionEquipoDto>> ObtenerFotosAsync(long u, long ev, long eq, CancellationToken ct) =>
            Anotar("fotos", ev, eq, new RespuestaDto<EvidenciasEvaluacionEquipoDto>(2, "Éxito.", Panel));

        public Task<RespuestaDto<ResultadoFotoEvaluacionDto>> RegistrarFotoAsync(long u, long ev, long eq, string codigo, string ruta, CapturaFotoEvaluacionDto c, CancellationToken ct) =>
            Anotar("foto", ev, eq, new RespuestaDto<ResultadoFotoEvaluacionDto>(2, "Guardada.", new(1, codigo, 1, 1, false)));

        public Task<RespuestaDto<object>> QuitarFotoAsync(long u, long ev, long eq, long idFoto, CancellationToken ct) =>
            Anotar("quitar", ev, eq, new RespuestaDto<object>(2, "Quitada."));

        public Task<RespuestaDto<string>> ObtenerRutaFotoAsync(long u, long ev, long eq, long idFoto, CancellationToken ct) =>
            Anotar("ruta", ev, eq, new RespuestaDto<string>(2, "Éxito.", "evaluaciones/x.jpg"));

        public Task<RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>> FinalizarEquipoAsync(long u, long ev, long eq, CancellationToken ct) =>
            Anotar("finalizar", ev, eq, new RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>(2, "Generado.", new(true, "IE-0001-2026", null, "dentro", false)));
    }

    [Fact]
    public async Task Dos_equipos_de_la_misma_evaluacion_llegan_al_repositorio_cada_uno_con_su_id()
    {
        var repo = new RepoRegistrador();
        const long evaluacion = 77, equipoA = 10, equipoB = 11;

        foreach (var eq in new[] { equipoA, equipoB })
        {
            await new GuardarVariablesEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(5, evaluacion, eq, new PeticionVariablesEvaluacionDto { Temperatura = 20, Humedad = 50, Procedencia = "Planta" });
            await new GuardarCabeceraEvaluacionEquipoMovilCasoDeUso(repo).EjecutarAsync(5, evaluacion, eq, new GuardarCabeceraEvaluacionEquipoDto());
            await new FinalizarEquipoEvaluacionMovilCasoDeUso(repo).EjecutarAsync(5, evaluacion, eq);
        }

        var variables = repo.Llamadas.Where(l => l.Metodo == "variables").Select(l => l.Equipo).ToList();
        var cierres = repo.Llamadas.Where(l => l.Metodo == "finalizar").Select(l => l.Equipo).ToList();
        Assert.Equal([equipoA, equipoB], variables);
        Assert.Equal([equipoA, equipoB], cierres);
        Assert.All(repo.Llamadas, l => Assert.Equal(evaluacion, l.Evaluacion));
        // Cada equipo recibe exactamente las mismas llamadas, ninguna con el id del otro
        Assert.Equal(repo.Llamadas.Count(l => l.Equipo == equipoA), repo.Llamadas.Count(l => l.Equipo == equipoB));
    }

    // ── Auditoría estática de los SP ──────────────────────────────────────────────────────────────

    private static string CarpetaProcedimientos()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null)
        {
            var ruta = Path.Combine(dir.FullName, "database", "procedures");
            if (Directory.Exists(ruta)) return ruta;
            dir = dir.Parent;
        }
        throw new DirectoryNotFoundException("No se encontró database/procedures desde la carpeta de pruebas.");
    }

    private static IEnumerable<(string Archivo, string Sentencia)> Sentencias(string patronArchivo)
    {
        foreach (var archivo in Directory.GetFiles(CarpetaProcedimientos(), patronArchivo))
        {
            var texto = Regex.Replace(File.ReadAllText(archivo), @"--[^\r\n]*", "");
            foreach (var s in texto.Split(';'))
                yield return (Path.GetFileName(archivo), Regex.Replace(s, @"\s+", " ").Trim());
        }
    }

    [Fact]
    public void Las_fotos_se_leen_y_cambian_siempre_por_evaluacion_y_equipo()
    {
        var sinAcotar = Sentencias("SP_*EvaluacionEquipoMovil.sql")
            .Where(x => Regex.IsMatch(x.Sentencia, @"(UPDATE|FROM|JOIN)\s+evaluacion_equipo_foto\b", RegexOptions.IgnoreCase))
            .Where(x => !Regex.IsMatch(x.Sentencia, @"id_equipo\s*=\s*(p_id_equipo|v_eq)\b", RegexOptions.IgnoreCase))
            .Select(x => x.Archivo + ": " + x.Sentencia[..Math.Min(90, x.Sentencia.Length)])
            .ToList();
        Assert.Empty(sinAcotar);
    }

    [Fact]
    public void Los_ensayos_se_leen_y_cambian_siempre_por_el_informe_del_equipo()
    {
        var sinAcotar = Sentencias("SP_*Evaluacion*.sql")
            .Where(x => Regex.IsMatch(x.Sentencia, @"(UPDATE|FROM|JOIN|DELETE FROM)\s+evaluacion_equipo_ensayo\b", RegexOptions.IgnoreCase))
            .Where(x => !Regex.IsMatch(x.Sentencia, @"id_informe_eval\s*=\s*(v_informe|p_id_informe)\b", RegexOptions.IgnoreCase))
            .Select(x => x.Archivo + ": " + x.Sentencia[..Math.Min(90, x.Sentencia.Length)])
            .ToList();
        Assert.Empty(sinAcotar);
    }

    [Fact]
    public void Todo_SP_que_escribe_pide_el_contexto_del_equipo_y_la_evaluacion()
    {
        foreach (var archivo in new[]
                 {
                     "SP_GuardarVariablesEvaluacionEquipoMovil", "SP_GuardarEspecificacionesEvaluacionEquipoMovil", "SP_GuardarEnsayosEvaluacionEquipoMovil",
                     "SP_GuardarCabeceraEvaluacionEquipoMovil", "SP_RegistrarFotoEvaluacionEquipoMovil", "SP_QuitarFotoEvaluacionEquipoMovil", "SP_FinalizarEquipoEvaluacionMovil",
                 })
        {
            var texto = File.ReadAllText(Path.Combine(CarpetaProcedimientos(), archivo + ".sql"));
            Assert.Matches(@"CALL\s+SP_ContextoEvaluacionEquipoMovil\(\s*p_id_usuario,\s*p_id_evaluacion,\s*p_id_equipo,\s*1,", texto);
            Assert.Matches(@"CALL\s+SP_AsegurarInformeEvaluacionEquipoMovil\(\s*p_id_usuario,\s*p_id_evaluacion,\s*p_id_equipo,", texto);
        }
    }

    [Fact]
    public void El_contexto_exige_que_el_equipo_sea_de_la_evaluacion_y_el_informe_se_busca_por_ambos()
    {
        var contexto = File.ReadAllText(Path.Combine(CarpetaProcedimientos(), "SP_ContextoEvaluacionEquipoMovil.sql"));
        Assert.Matches(@"ee\.id_evaluacion\s*=\s*p_id_evaluacion\s+AND\s+ee\.id_equipo\s*=\s*p_id_equipo", contexto);
        Assert.Contains("El equipo no forma parte de esta evaluación.", contexto);

        var asegurar = File.ReadAllText(Path.Combine(CarpetaProcedimientos(), "SP_AsegurarInformeEvaluacionEquipoMovil.sql"));
        Assert.Matches(@"i\.id_evaluacion\s*=\s*p_id_evaluacion\s+AND\s+i\.id_equipo\s*=\s*p_id_equipo", asegurar);
    }

    [Fact]
    public void El_recalculo_de_etapas_usa_solo_los_datos_del_informe_y_las_fotos_de_su_equipo()
    {
        var texto = File.ReadAllText(Path.Combine(CarpetaProcedimientos(), "SP_RecalcularEtapasEvaluacionEquipoMovil.sql"));
        Assert.Matches(@"f\.id_evaluacion\s*=\s*v_ev\s+AND\s+f\.id_equipo\s*=\s*v_eq", texto);
        Assert.Matches(@"WHERE\s+id_informe_eval\s*=\s*p_id_informe", texto);
    }

    [Fact]
    public void La_lista_y_el_detalle_unen_el_informe_por_evaluacion_y_equipo()
    {
        foreach (var archivo in new[] { "SP_ObtenerEvaluacionesMovil", "SP_ObtenerDetalleEvaluacion", "SP_CambiarEstadoEvaluacionMovil" })
        {
            var texto = File.ReadAllText(Path.Combine(CarpetaProcedimientos(), archivo + ".sql"));
            Assert.Matches(@"id_evaluacion\s*=\s*ee\.id_evaluacion\s+AND\s+(x|inf|i)\.id_equipo\s*=\s*ee\.id_equipo", texto);
        }
    }

    [Fact]
    public void El_numero_del_informe_sale_de_una_secuencia_bloqueada()
    {
        var texto = File.ReadAllText(Path.Combine(CarpetaProcedimientos(), "SP_FinalizarEquipoEvaluacionMovil.sql"));
        Assert.Matches(@"FROM evaluacion_informe_secuencia s WHERE s\.anio = v_anio ORDER BY s\.id_secuencia LIMIT 1 FOR UPDATE", texto);
    }
}
