using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Informe de Evaluación por equipo en la app móvil (M18): variables, fotos, ensayos, cabecera y cierre del equipo.</summary>
public interface IEvaluacionEquipoMovilRepositorio
{
    Task<RespuestaDto<TrabajoEvaluacionEquipoDto>> ObtenerTrabajoAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct);

    Task<RespuestaDto<object>> GuardarVariablesAsync(
        long idUsuario, long idEvaluacion, long idEquipo, decimal temperatura, decimal humedad, string? procedencia, DateTime? capturadoUtc, CancellationToken ct);

    Task<RespuestaDto<object>> GuardarEspecificacionesAsync(
        long idUsuario, long idEvaluacion, long idEquipo, decimal capacidad, decimal d, decimal e, string? motivo, DateTime? capturadoUtc, CancellationToken ct);

    Task<RespuestaDto<object>> GuardarEnsayosAsync(
        long idUsuario, long idEvaluacion, long idEquipo, string forma, string json, string? motivo, bool finalizar, string? tipoEquipo, int? cantidadCeldas, CancellationToken ct);

    Task<RespuestaDto<object>> GuardarCabeceraAsync(
        long idUsuario, long idEvaluacion, long idEquipo, DatosCabeceraEvaluacionEquipo datos, CancellationToken ct);

    Task<RespuestaDto<EvidenciasEvaluacionEquipoDto>> ObtenerFotosAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct);

    Task<RespuestaDto<ResultadoFotoEvaluacionDto>> RegistrarFotoAsync(
        long idUsuario, long idEvaluacion, long idEquipo, string codigo, string rutaArchivo, CapturaFotoEvaluacionDto captura, CancellationToken ct);

    Task<RespuestaDto<object>> QuitarFotoAsync(long idUsuario, long idEvaluacion, long idEquipo, long idFoto, CancellationToken ct);

    Task<RespuestaDto<string>> ObtenerRutaFotoAsync(long idUsuario, long idEvaluacion, long idEquipo, long idFoto, CancellationToken ct);

    Task<RespuestaDto<ResultadoFinalizarEquipoEvaluacionDto>> FinalizarEquipoAsync(long idUsuario, long idEvaluacion, long idEquipo, CancellationToken ct);
}

/// <summary>Cabecera ya validada y lista para el SP (componentes y celdas como JSON con claves ordenadas).</summary>
public record DatosCabeceraEvaluacionEquipo(
    string?   Cie,
    DateTime? FechaEvaluacion,
    bool?     Fuente,
    bool?     Enciende,
    bool?     Pesa,
    string?   DetalleCondicion,
    string?   ComponentesJson,
    string?   CeldasJson,
    int?      TiempoEjecucionMin,
    string    DetalleResultado,
    string    ResumenResultado,
    string?   Recomendaciones,
    string?   TipoEquipo = null,
    int?      CantidadCeldas = null);
