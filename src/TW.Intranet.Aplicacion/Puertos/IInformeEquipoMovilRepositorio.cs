using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.Aplicacion.Puertos;

/// <summary>Cabecera del informe y Hard Stop de cierre del trabajo en el equipo (App Mobile HU-15 / HU-16).</summary>
public interface IInformeEquipoMovilRepositorio
{
    /// <summary>previo = true: descarga por adelantado con señal (HU-18), sin los Hard Stop de la llegada ni de "equipo iniciado"; solo lectura.</summary>
    Task<RespuestaDto<CabeceraInformeMovilDto>> ObtenerCabeceraAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct, bool previo = false);

    /// <summary>Equipos de la OS para el Seguimiento de Jefatura (el procedimiento valida el alcance del jefe).</summary>
    Task<RespuestaDto<List<CabeceraJefaturaMovilDto>>> ListarCabecerasJefaturaAsync(long idUsuario, long idOs, CancellationToken ct);

    /// <summary>La cabecera de un equipo vista por el jefe: la misma del técnico, con el alcance validado en el procedimiento.</summary>
    Task<RespuestaDto<CabeceraInformeMovilDto>> ObtenerCabeceraJefaturaAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct);

    /// <summary>json: las secciones de la cabecera que se guardan, ya validadas por el caso de uso (el SP vuelve a validar y calcula E, EMP y conformidad).</summary>
    Task<RespuestaDto<ResultadoGuardarCabeceraMovilDto>> GuardarCabeceraAsync(long idUsuario, long idOs, long idOsEquipo, string json, CancellationToken ct);

    Task<RespuestaDto<object>> GuardarDiagnosticoIaAsync(long idUsuario, long idOs, long idOsEquipo, string texto, string conformidad, string huella, CancellationToken ct);

    Task<RespuestaDto<FotoFallaMovilDto>> RegistrarFotoFallaAsync(
        long idUsuario, long idOs, long idOsEquipo, string rutaArchivo, decimal? latitud, decimal? longitud, decimal? precision, DateTime? capturadoUtc, CancellationToken ct);

    Task<RespuestaDto<CierreEquipoMovilDto>> ValidarCierreAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct);

    Task<RespuestaDto<InformeGeneradoMovilDto>> GenerarInformeAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct);
}
