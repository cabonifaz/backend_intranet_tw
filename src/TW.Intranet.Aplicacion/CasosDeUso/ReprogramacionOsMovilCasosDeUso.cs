using System.Globalization;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>Validación de la entrada de la reprogramación de pendientes (pública y sin dependencias: se prueba sin base de datos).</summary>
public static class ValidacionReprogramacionOs
{
    public const int MinMotivo = 3;
    public const int MaxMotivo = 500;

    public static bool TryFecha(string? texto, out DateOnly fecha) =>
        DateOnly.TryParseExact(texto?.Trim(), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out fecha);

    public static bool TryHora(string? texto, out TimeOnly hora) =>
        TimeOnly.TryParseExact(texto?.Trim(), "HH:mm", CultureInfo.InvariantCulture, DateTimeStyles.None, out hora);
}

/// <summary>
/// App Mobile — El técnico consulta si puede reprogramar lo que le quedó pendiente en su visita y propone la nueva fecha (misma OS / OM). Aquí solo se valida la entrada: quién
/// puede, cuándo y qué objetivos pendientes hay lo decide el SP; los objetivos salen de la visita recién cuando Jefatura aprueba (bandeja de aprobaciones, tipo "reprogramacion").
/// </summary>
public class ReprogramacionOsMovilCasoDeUso(IReprogramacionOsMovilRepositorio repositorio)
{
    public Task<RespuestaDto<ReprogramacionOsMovilDto>> ObtenerAsync(long idUsuario, long idOs, CancellationToken ct = default) =>
        idUsuario <= 0 || idOs <= 0
            ? Task.FromResult(new RespuestaDto<ReprogramacionOsMovilDto>(1, EntradaObjetivosMovil.SinServicio))
            : repositorio.ObtenerAsync(idUsuario, idOs, ct);

    public Task<RespuestaDto<bool>> SolicitarAsync(long idUsuario, long idOs, PeticionReprogramacionOsMovilDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idOs <= 0) return Task.FromResult(new RespuestaDto<bool>(1, EntradaObjetivosMovil.SinServicio));
        var motivo = EntradaObjetivosMovil.Limpiar(d?.Motivo);
        if (motivo is null || motivo.Length < ValidacionReprogramacionOs.MinMotivo)
            return Task.FromResult(new RespuestaDto<bool>(1, "Indica por qué reprogramas lo que quedó pendiente."));
        if (motivo.Length > ValidacionReprogramacionOs.MaxMotivo)
            return Task.FromResult(new RespuestaDto<bool>(1, $"El motivo puede tener hasta {ValidacionReprogramacionOs.MaxMotivo} caracteres."));
        if (!ValidacionReprogramacionOs.TryFecha(d?.Fecha, out var fecha))
            return Task.FromResult(new RespuestaDto<bool>(1, "Indica la fecha propuesta."));
        if (!ValidacionReprogramacionOs.TryHora(d?.HoraInicio, out var inicio) || !ValidacionReprogramacionOs.TryHora(d?.HoraFin, out var fin))
            return Task.FromResult(new RespuestaDto<bool>(1, "Indica el horario propuesto (hora de inicio y de fin)."));
        if (fin <= inicio) return Task.FromResult(new RespuestaDto<bool>(1, "La hora de fin debe ser posterior a la de inicio."));
        return repositorio.SolicitarAsync(idUsuario, idOs, fecha, inicio, fin, motivo, ct);
    }
}
