using System.Globalization;
using System.Text.Json;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ── App Mobile M18 — Informe de Evaluación por equipo ─────────────────────────────────────────────
// Etapas por equipo evaluado: Variables ambientales · Registro fotográfico (sin foto del informe) · Ensayos y Calibración · Cabecera del informe.
// Al cerrar el equipo se genera su «Informe de Evaluación» (IE-####-AAAA). Las reglas de acceso, de etapas y de cálculo viven en los SP; aquí solo la validación de forma.

/// <summary>Validación de la entrada del Informe de Evaluación y el armado de las etapas (lo que el SP deja como banderas).</summary>
public static class EntradaEvaluacionEquipoMovil
{
    public const int MaxDetalleResultado = 3000;
    public const int MinDetalleResultado = 10;
    public const int MaxResumenResultado = 1000;
    public const int MaxRecomendaciones  = 2000;
    public const int MaxCie              = 40;
    public const int MaxDetalleCondicion = 1000;
    public const int MaxCeldas           = 20;
    public const int MaxCampoCelda       = 30;
    public const int MaxTiempoMin        = 9999;
    public const int TotalTomas          = 4;
    public const int MaxCeldasCamiones   = 12;

    /// <summary>Tipos de equipo del formato (los mismos de Detalle Serv. de una OS: `formato.tipo`).</summary>
    public static readonly IReadOnlySet<string> TiposEquipo = new HashSet<string> { "laboratorio", "sobremesa", "unicelda", "plataforma", "camiones", "determinadora", "otros" };

    /// <summary>Tipo normalizado (minúsculas) o null si no se envió.</summary>
    public static string? Tipo(string? t) => string.IsNullOrWhiteSpace(t) ? null : t.Trim().ToLowerInvariant();

    /// <summary>Valida el tipo de equipo y la cantidad de celdas; null si está bien.</summary>
    public static string? ValidarTipo(string? tipo, int? cantidadCeldas)
    {
        if (Tipo(tipo) is { } t && !TiposEquipo.Contains(t)) return "El tipo de equipo no es válido.";
        if (cantidadCeldas is < 1 or > MaxCeldasCamiones) return $"La cantidad de celdas debe estar entre 1 y {MaxCeldasCamiones}.";
        return null;
    }

    /// <summary>Celdas (mV, señal en vacío…) que admite el tipo: laboratorio, sobremesa y determinadora no tienen; unicelda 1; plataforma 4; camiones las que tenga; otros libre.</summary>
    public static int CeldasPermitidas(string? tipo, int? cantidadCeldas) => Tipo(tipo) switch
    {
        "laboratorio" or "sobremesa" or "determinadora" => 0,
        "unicelda" => 1,
        "plataforma" => 4,
        "camiones" => Math.Clamp(cantidadCeldas ?? MaxCeldasCamiones, 1, MaxCeldasCamiones),
        _ => MaxCeldas,
    };

    public static readonly IReadOnlyList<string> ComponentesIndicador = ["carcaza", "teclado", "conectores", "cables", "bateria", "cablePoder", "adaptador", "baseParante", "baseIndicador"];
    public static readonly IReadOnlyList<string> ComponentesPlataforma = ["estructura", "cubierta", "montMec", "patas", "pernosFij", "cajaSumat", "tarjetaSumat"];
    /// <summary>B = bueno · R = regular · M = malo · NA = no aplica.</summary>
    public static readonly IReadOnlySet<string> EstadosComponente = new HashSet<string> { "B", "R", "M", "NA" };

    /// <summary>Tomas del registro fotográfico: las 4 primeras son obligatorias; «adicional» es la falla encontrada (opcional, varias). No existe la foto del informe.</summary>
    public static readonly IReadOnlyList<(string Codigo, string Nombre)> Tomas =
        [("equipo", "Equipo completo"), ("indicador", "Indicador / display"), ("plataforma", "Plataforma"), ("placa", "Placa o serie")];
    public const string CodigoAdicional = "adicional";
    public static readonly IReadOnlySet<string> CodigosFoto = new HashSet<string> { "equipo", "indicador", "plataforma", "placa", CodigoAdicional };

    /// <summary>Valida las variables ambientales (mismos rangos que los servicios); null si está bien, o el mensaje para el técnico.</summary>
    public static string? ValidarVariables(PeticionVariablesEvaluacionDto? d)
    {
        if (d is null) return "Datos incompletos.";
        if (d.Temperatura is null) return "Ingresa la temperatura (°C).";
        if (d.Humedad is null) return "Ingresa la humedad relativa (%).";
        if (d.Temperatura is < -20m or > 60m) return "La temperatura debe estar entre -20 y 60 °C.";
        if (d.Humedad is < 0m or > 100m) return "La humedad relativa debe estar entre 0 y 100 %.";
        if (EntradaObjetivosMovil.Limpiar(d.Procedencia) is { Length: > 100 }) return "La procedencia puede tener hasta 100 caracteres.";
        return null;
    }

    public const int MinMotivoEspecificaciones = 3;
    public const int MaxMotivoEspecificaciones = 200;

    /// <summary>Valida el ajuste de Cap. máx, d y e (kg): mayores que 0, d ≤ e ≤ capacidad, motivo de hasta 200 caracteres. El motivo mínimo lo exige el servidor solo si difieren de los del equipo.</summary>
    public static string? ValidarEspecificaciones(PeticionEspecificacionesEvaluacionDto? d)
    {
        if (d is null) return "Datos incompletos.";
        if (d.CapMax is null || d.D is null || d.E is null || d.CapMax <= 0 || d.D <= 0 || d.E <= 0) return "La capacidad, d y e deben ser mayores que 0.";
        if (d.CapMax > 100_000_000m || d.D > 100_000_000m || d.E > 100_000_000m) return "Revisa los valores: son demasiado grandes.";
        if (d.D > d.E) return "La división de verificación (e) no puede ser menor que d.";
        if (d.E > d.CapMax) return "La división de verificación (e) no puede ser mayor que la capacidad.";
        if (EntradaObjetivosMovil.Limpiar(d.Motivo) is { Length: > MaxMotivoEspecificaciones }) return $"El motivo puede tener hasta {MaxMotivoEspecificaciones} caracteres.";
        return null;
    }

    /// <summary>Valida la cabecera; null si está bien, o el mensaje para el técnico.</summary>
    public static string? ValidarCabecera(GuardarCabeceraEvaluacionEquipoDto? d)
    {
        if (d is null) return "Datos incompletos.";
        var detalle = EntradaObjetivosMovil.Limpiar(d.DetalleResultado);
        if (detalle is null || detalle.Length < MinDetalleResultado) return $"Escribe el detalle del resultado de la evaluación (mínimo {MinDetalleResultado} caracteres).";
        if (detalle.Length > MaxDetalleResultado) return $"El detalle del resultado puede tener hasta {MaxDetalleResultado} caracteres.";
        var resumen = EntradaObjetivosMovil.Limpiar(d.ResumenResultado);
        if (resumen is null) return "Escribe el resumen del resultado (es el que ve Comercial en el presupuesto).";
        if (resumen.Length > MaxResumenResultado) return $"El resumen del resultado puede tener hasta {MaxResumenResultado} caracteres.";
        if (EntradaObjetivosMovil.Limpiar(d.Recomendaciones) is { Length: > MaxRecomendaciones }) return $"Las recomendaciones pueden tener hasta {MaxRecomendaciones} caracteres.";
        if (d.TiempoEjecucionMin is < 0 or > MaxTiempoMin) return "El tiempo de ejecución no es válido.";
        if (ValidarTipo(d.TipoEquipo, d.CantidadCeldas) is { } errTipo) return errTipo;

        var c = d.Condiciones;
        if (c is not null)
        {
            if (EntradaObjetivosMovil.Limpiar(c.Cie) is { Length: > MaxCie }) return $"El CIE puede tener hasta {MaxCie} caracteres.";
            if (EntradaObjetivosMovil.Limpiar(c.DetalleCondicion) is { Length: > MaxDetalleCondicion }) return $"El detalle de la condición puede tener hasta {MaxDetalleCondicion} caracteres.";
            if (!string.IsNullOrWhiteSpace(c.FechaEvaluacion) && Fecha(c.FechaEvaluacion) is null) return "La fecha de evaluación no es válida (usa año-mes-día).";
        }

        if (ValidarComponentes(d.EstadoComponentes?.Indicador, ComponentesIndicador) is { } e1) return e1;
        if (ValidarComponentes(d.EstadoComponentes?.Plataforma, ComponentesPlataforma) is { } e2) return e2;

        var celdas = d.Celdas ?? [];
        if (celdas.Count > MaxCeldas) return $"Se aceptan hasta {MaxCeldas} celdas.";
        if (celdas.Any(x => new[] { x.Celda, x.SenalEnVacio, x.Balanceo, x.Aislamiento }.Any(t => EntradaObjetivosMovil.Limpiar(t) is { Length: > MaxCampoCelda })))
            return $"Los datos de cada celda pueden tener hasta {MaxCampoCelda} caracteres.";
        return null;
    }

    private static string? ValidarComponentes(Dictionary<string, string?>? valores, IReadOnlyList<string> permitidos)
    {
        if (valores is null) return null;
        foreach (var (clave, valor) in valores)
        {
            if (!permitidos.Contains(clave)) return $"El componente «{clave}» no existe.";
            if (valor is not null && !EstadosComponente.Contains(valor.Trim().ToUpperInvariant())) return "El estado de un componente debe ser B, R, M o NA.";
        }
        return null;
    }

    public static DateTime? Fecha(string? texto) =>
        DateTime.TryParseExact(texto?.Trim(), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var f) ? f.Date : null;

    /// <summary>JSON de los componentes con claves ordenadas (un mismo contenido siempre da el mismo texto: el reintento de la cola es idempotente); null si no hay ninguno.</summary>
    public static string? ComponentesJson(EstadoComponentesEvaluacionEnvioDto? e)
    {
        static SortedDictionary<string, string> Limpio(Dictionary<string, string?>? x) =>
            new(x?.Where(p => !string.IsNullOrWhiteSpace(p.Value)).ToDictionary(p => p.Key, p => p.Value!.Trim().ToUpperInvariant()) ?? [], StringComparer.Ordinal);
        var indicador = Limpio(e?.Indicador);
        var plataforma = Limpio(e?.Plataforma);
        if (indicador.Count == 0 && plataforma.Count == 0) return null;
        return JsonSerializer.Serialize(new SortedDictionary<string, SortedDictionary<string, string>>(StringComparer.Ordinal) { ["indicador"] = indicador, ["plataforma"] = plataforma });
    }

    /// <summary>JSON de las celdas (en el orden recibido); null si no hay ninguna con datos.</summary>
    public static string? CeldasJson(List<CeldaEvaluacionEnvioDto>? celdas)
    {
        var filas = (celdas ?? [])
            .Select(c => new { celda = EntradaObjetivosMovil.Limpiar(c.Celda), senalEnVacio = EntradaObjetivosMovil.Limpiar(c.SenalEnVacio),
                               balanceo = EntradaObjetivosMovil.Limpiar(c.Balanceo), aislamiento = EntradaObjetivosMovil.Limpiar(c.Aislamiento) })
            .Where(c => c.celda is not null || c.senalEnVacio is not null || c.balanceo is not null || c.aislamiento is not null)
            .ToList();
        return filas.Count == 0 ? null : JsonSerializer.Serialize(filas);
    }

    /// <summary>
    /// Las 4 etapas con su estado. Las banderas las decide el servidor (SP_RecalcularEtapasEvaluacionEquipoMovil); aquí solo se les pone nombre y detalle.
    /// Ensayos queda «bloqueado» hasta guardar las variables y si el equipo no tiene clase de exactitud o e.
    /// </summary>
    public static List<EtapaEvaluacionEquipoDto> ArmarEtapas(bool variables, bool fotos, bool ensayos, bool cabecera, int tomasCompletas, bool evaluable, bool ensayosPorRecalcular = false)
    {
        var ensayosEstado = ensayos ? "conforme" : !variables || !evaluable ? "bloqueado" : "pendiente";
        var ensayosDetalle = ensayos ? null
            : !variables ? "Primero registra las variables ambientales."
            : !evaluable ? "El equipo no tiene clase de exactitud o división e registradas: complétalas en la ficha del equipo."
            : ensayosPorRecalcular ? "Cambiaste la capacidad, d o e: vuelve a guardar y finalizar el pesaje y la excentricidad para recalcular el error y el EMP."
            : "Completa y finaliza el pesaje y la excentricidad.";
        return
        [
            new("variables", "Variables ambientales", variables ? "conforme" : "pendiente", variables ? null : "Registra la temperatura y la humedad."),
            new("fotos", "Registro fotográfico", fotos ? "conforme" : "pendiente", fotos ? null : $"Faltan {TotalTomas - tomasCompletas} de {TotalTomas} tomas obligatorias."),
            new("ensayos", "Ensayos y Calibración", ensayosEstado, ensayosDetalle),
            new("cabecera", "Cabecera del informe", cabecera ? "conforme" : "pendiente", cabecera ? null : "Escribe el detalle y el resumen del resultado."),
        ];
    }
}

/// <summary>Trabajo del equipo en la evaluación: etapas, lo guardado de cada una y el estado del Informe de Evaluación. Exige la evaluación en ejecución y asignada al técnico.</summary>
public class ObtenerTrabajoEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio)
{
    public Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> EjecutarAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct = default) =>
        idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0
            ? Task.FromResult(new RespuestaDto<TrabajoEvaluacionEquipoDto>(1, "Evaluación o equipo no encontrado."))
            : repositorio.ObtenerTrabajoAsync(idUsuario, idEvaluacion, idEquipo, ct);
}

/// <summary>Variables ambientales del equipo (también sin señal: la app manda la hora de captura). Devuelve el trabajo actualizado.</summary>
public class GuardarVariablesEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio)
{
    public async Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> EjecutarAsync(
        long idUsuario, long idEvaluacion, long idEquipo, PeticionVariablesEvaluacionDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0) return new(1, "Evaluación o equipo no encontrado.");
        if (EntradaEvaluacionEquipoMovil.ValidarVariables(d) is { } error) return new(1, error);

        var r = await repositorio.GuardarVariablesAsync(idUsuario, idEvaluacion, idEquipo, d!.Temperatura!.Value, d.Humedad!.Value,
            EntradaObjetivosMovil.Limpiar(d.Procedencia), RegistrarLlegadaMovilCasoDeUso.CapturaUtc(d.CapturadoEn), ct);
        if (r.IdTipoMensaje != 2) return new(r.IdTipoMensaje, r.Mensaje);
        var trabajo = await repositorio.ObtenerTrabajoAsync(idUsuario, idEvaluacion, idEquipo, ct);
        return new(2, r.Mensaje, trabajo.IdTipoMensaje == 2 ? trabajo.Datos : null);
    }
}

/// <summary>
/// El técnico ajusta Cap. máx, d y e del equipo SOLO en esta evaluación (no cambia la ficha del equipo). El servidor exige el motivo si difieren de los del equipo, reabre
/// los ensayos ya guardados para que se recalculen, deja el historial y avisa a quien emitió la evaluación y a Jefatura de Servicio Técnico. Devuelve el trabajo actualizado.
/// </summary>
public class GuardarEspecificacionesEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio)
{
    public async Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> EjecutarAsync(
        long idUsuario, long idEvaluacion, long idEquipo, PeticionEspecificacionesEvaluacionDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0) return new(1, "Evaluación o equipo no encontrado.");
        if (EntradaEvaluacionEquipoMovil.ValidarEspecificaciones(d) is { } error) return new(1, error);

        var r = await repositorio.GuardarEspecificacionesAsync(idUsuario, idEvaluacion, idEquipo, d!.CapMax!.Value, d.D!.Value, d.E!.Value,
            EntradaObjetivosMovil.Limpiar(d.Motivo), RegistrarLlegadaMovilCasoDeUso.CapturaUtc(d.CapturadoEn), ct);
        if (r.IdTipoMensaje != 2) return new(r.IdTipoMensaje, r.Mensaje);
        var trabajo = await repositorio.ObtenerTrabajoAsync(idUsuario, idEvaluacion, idEquipo, ct);
        return new(2, r.Mensaje, trabajo.IdTipoMensaje == 2 ? trabajo.Datos : null);
    }
}

/// <summary>
/// Ensayos y Calibración del equipo: el servidor calcula error, EMP y conformidad (la app envía solo carga e indicación). Finalizar cierra la etapa; con error crítico
/// exige un motivo. Devuelve el trabajo actualizado.
/// </summary>
public class GuardarEnsayosEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio)
{
    public async Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> EjecutarAsync(
        long idUsuario, long idEvaluacion, long idEquipo, GuardarEnsayosEvaluacionEquipoDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0) return new(1, "Evaluación o equipo no encontrado.");
        if (d is null) return new(1, "Datos incompletos.");

        // Misma forma y límites que los ensayos de un servicio. El motivo del error crítico ya no se pide ni se guarda en evaluaciones: la observación sale de las lecturas.
        var comun = new GuardarEnsayosMovilDto
        {
            FormaPlato = d.Forma, Pesaje = d.Pesaje, Excentricidad = d.Excentricidad, Finalizar = d.Finalizar, Posiciones = d.Posiciones,
        };
        if (EntradaEnsayosMovil.Validar(comun) is { } error) return new(1, error);
        if (EntradaEvaluacionEquipoMovil.ValidarTipo(d.TipoEquipo, d.CantidadCeldas) is { } errorTipo) return new(1, errorTipo);

        var forma = (d.Forma ?? "rectangular").Trim().ToLowerInvariant();
        var r = await repositorio.GuardarEnsayosAsync(idUsuario, idEvaluacion, idEquipo, forma, EntradaEnsayosMovil.ArmarJson(comun),
            null, d.Finalizar, EntradaEvaluacionEquipoMovil.Tipo(d.TipoEquipo), d.CantidadCeldas, ct);
        if (r.IdTipoMensaje != 2) return new(r.IdTipoMensaje, r.Mensaje);
        var trabajo = await repositorio.ObtenerTrabajoAsync(idUsuario, idEvaluacion, idEquipo, ct);
        return new(2, r.Mensaje, trabajo.IdTipoMensaje == 2 ? trabajo.Datos : null);
    }
}

/// <summary>Cabecera del Informe de Evaluación (condiciones, estado de componentes, celdas, resultado y recomendaciones). Devuelve el trabajo actualizado.</summary>
public class GuardarCabeceraEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio)
{
    public async Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> EjecutarAsync(
        long idUsuario, long idEvaluacion, long idEquipo, GuardarCabeceraEvaluacionEquipoDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0) return new(1, "Evaluación o equipo no encontrado.");
        if (EntradaEvaluacionEquipoMovil.ValidarCabecera(d) is { } error) return new(1, error);

        var c = d!.Condiciones;
        var datos = new DatosCabeceraEvaluacionEquipo(
            EntradaObjetivosMovil.Limpiar(c?.Cie), EntradaEvaluacionEquipoMovil.Fecha(c?.FechaEvaluacion), c?.Fuente, c?.Enciende, c?.Pesa,
            EntradaObjetivosMovil.Limpiar(c?.DetalleCondicion),
            EntradaEvaluacionEquipoMovil.ComponentesJson(d.EstadoComponentes), EntradaEvaluacionEquipoMovil.CeldasJson(d.Celdas?.Take(EntradaEvaluacionEquipoMovil.CeldasPermitidas(d.TipoEquipo, d.CantidadCeldas)).ToList()), d.TiempoEjecucionMin,
            EntradaObjetivosMovil.Limpiar(d.DetalleResultado)!, EntradaObjetivosMovil.Limpiar(d.ResumenResultado)!, EntradaObjetivosMovil.Limpiar(d.Recomendaciones),
            EntradaEvaluacionEquipoMovil.Tipo(d.TipoEquipo), d.CantidadCeldas);

        var r = await repositorio.GuardarCabeceraAsync(idUsuario, idEvaluacion, idEquipo, datos, ct);
        if (r.IdTipoMensaje != 2) return new(r.IdTipoMensaje, r.Mensaje);
        var trabajo = await repositorio.ObtenerTrabajoAsync(idUsuario, idEvaluacion, idEquipo, ct);
        return new(2, r.Mensaje, trabajo.IdTipoMensaje == 2 ? trabajo.Datos : null);
    }
}

/// <summary>Panel del registro fotográfico del equipo (4 tomas obligatorias + fallas encontradas). Sin foto del informe.</summary>
public class ObtenerEvidenciasEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio)
{
    public Task<RespuestaDto<EvidenciasEvaluacionEquipoDto>> EjecutarAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct = default) =>
        idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0
            ? Task.FromResult(new RespuestaDto<EvidenciasEvaluacionEquipoDto>(1, "Evaluación o equipo no encontrado."))
            : repositorio.ObtenerFotosAsync(idUsuario, idEvaluacion, idEquipo, ct);
}

/// <summary>
/// El técnico toma una foto del registro fotográfico (JPEG de la cámara, hasta 6 MB). NO pasa por la IA: la evaluación no usa el validador de evidencias de los servicios.
/// Una toma obligatoria nueva reemplaza a la anterior; «adicional» = falla encontrada. Reenviar la misma toma (cola sin señal) no duplica. Devuelve el panel actualizado.
/// </summary>
public class RegistrarFotoEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio, IAlmacenArchivos almacen)
{
    public const long TamanoMaximoFotoBytes = 6 * 1024 * 1024;
    public const int MaxComentario = 200;

    public static string? Validar(string? codigo, CapturaFotoEvaluacionDto? d)
    {
        if (d is null) return "Datos incompletos.";
        if (!EntradaEvaluacionEquipoMovil.CodigosFoto.Contains((codigo ?? string.Empty).Trim().ToLowerInvariant())) return "La toma no existe en el registro fotográfico de la evaluación.";
        if (d.Latitud is { } la && (la is < -90m or > 90m) || d.Longitud is { } lo && (lo is < -180m or > 180m)) return "La ubicación GPS no es válida.";
        if (d.Precision is < 0m or > 5000m) return "La precisión del GPS no es válida.";
        if (EntradaObjetivosMovil.Limpiar(d.Comentario) is { Length: > MaxComentario }) return $"El comentario puede tener hasta {MaxComentario} caracteres.";
        return null;
    }

    public async Task<RespuestaDto<EvidenciasEvaluacionEquipoDto>> EjecutarAsync(
        long idUsuario, long idEvaluacion, long idEquipo, string? codigo, CapturaFotoEvaluacionDto? d, Stream? archivo, long tamano, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0) return new(1, "Evaluación o equipo no encontrado.");
        if (Validar(codigo, d) is { } error) return new(1, error);
        if (archivo is null || tamano <= 0) return new(1, "Falta la foto.");
        if (tamano > TamanoMaximoFotoBytes) return new(1, $"La foto no puede superar los {TamanoMaximoFotoBytes / 1024 / 1024} MB.");
        var cod = codigo!.Trim().ToLowerInvariant();

        // Acceso antes de guardar el archivo (el SP vuelve a validar todo al registrar)
        var panel = await repositorio.ObtenerFotosAsync(idUsuario, idEvaluacion, idEquipo, ct);
        if (panel.IdTipoMensaje != 2 || panel.Datos is null) return new(panel.IdTipoMensaje, panel.Mensaje);
        if (!panel.Datos.PuedeRegistrar) return new(1, "El Informe de Evaluación de este equipo ya fue generado: no se puede modificar.");

        using var m = new MemoryStream();
        await archivo.CopyToAsync(m, ct);
        if (m.Length == 0) return new(1, "La foto está vacía.");
        if (m.Length > TamanoMaximoFotoBytes) return new(1, $"La foto no puede superar los {TamanoMaximoFotoBytes / 1024 / 1024} MB.");
        var bytes = m.ToArray();
        if (!RegistrarDemoraMovilCasoDeUso.EsJpeg(bytes.AsSpan(0, Math.Min(3, bytes.Length)))) return new(1, "La foto debe ser una imagen JPEG tomada con la cámara.");

        var ruta = $"evaluaciones/{idEvaluacion}/{idEquipo}/{cod}_{DateTime.UtcNow:yyyyMMddHHmmss}_{Guid.NewGuid():N}.jpg";
        await almacen.GuardarAsync(ruta, new MemoryStream(bytes), ct);

        var captura = d! with { Comentario = EntradaObjetivosMovil.Limpiar(d.Comentario) };
        var r = await repositorio.RegistrarFotoAsync(idUsuario, idEvaluacion, idEquipo, cod, ruta, captura, ct);
        // Sin registro (o reenvío de una toma ya registrada) no deben quedar archivos huérfanos
        if (r.IdTipoMensaje != 2 || r.Datos is { Repetida: true }) await almacen.EliminarAsync(ruta, CancellationToken.None);
        if (r.IdTipoMensaje != 2) return new(r.IdTipoMensaje, r.Mensaje);

        var actualizado = await repositorio.ObtenerFotosAsync(idUsuario, idEvaluacion, idEquipo, ct);
        return new(2, r.Mensaje, actualizado.IdTipoMensaje == 2 ? actualizado.Datos : null);
    }
}

/// <summary>El técnico quita una foto ADICIONAL (falla encontrada). Las 4 tomas obligatorias se reemplazan tomando otra. Devuelve el panel actualizado.</summary>
public class QuitarFotoEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio)
{
    public async Task<RespuestaDto<EvidenciasEvaluacionEquipoDto>> EjecutarAsync(long idUsuario, long idEvaluacion, long idEquipo, long idFoto, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0 || idFoto <= 0) return new(1, "Foto no encontrada.");
        var r = await repositorio.QuitarFotoAsync(idUsuario, idEvaluacion, idEquipo, idFoto, ct);
        if (r.IdTipoMensaje != 2) return new(r.IdTipoMensaje, r.Mensaje);
        var panel = await repositorio.ObtenerFotosAsync(idUsuario, idEvaluacion, idEquipo, ct);
        return new(2, r.Mensaje, panel.IdTipoMensaje == 2 ? panel.Datos : null);
    }
}

/// <summary>El archivo (JPEG) de una foto del registro fotográfico. Solo de una evaluación del técnico.</summary>
public class ObtenerArchivoFotoEvaluacionEquipoMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio, IAlmacenArchivos almacen)
{
    public async Task<(Stream? Contenido, string? Tipo, string? Mensaje)> EjecutarAsync(
        long idUsuario, long idEvaluacion, long idEquipo, long idFoto, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0 || idFoto <= 0) return (null, null, "Foto no encontrada.");
        var r = await repositorio.ObtenerRutaFotoAsync(idUsuario, idEvaluacion, idEquipo, idFoto, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return (null, null, r.Mensaje);
        var s = await almacen.AbrirLecturaAsync(r.Datos, ct);
        return s is null ? (null, null, "El archivo de la foto ya no está disponible.") : (s, "image/jpeg", null);
    }
}

/// <summary>
/// «Finalizar trabajo en equipo» de la evaluación: Hard Stop de las 4 etapas y generación del Informe de Evaluación (IE-####-AAAA). Idempotente.
/// La evaluación solo se puede finalizar cuando todos sus equipos tienen su informe.
/// </summary>
public class FinalizarEquipoEvaluacionMovilCasoDeUso(IEvaluacionEquipoMovilRepositorio repositorio)
{
    public Task<RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>> EjecutarAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct = default) =>
        idUsuario <= 0 || idEvaluacion <= 0 || idEquipo <= 0
            ? Task.FromResult(new RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>(1, "Evaluación o equipo no encontrado."))
            : repositorio.FinalizarEquipoAsync(idUsuario, idEvaluacion, idEquipo, ct);
}
