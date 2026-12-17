using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// App Mobile — El técnico consulta o pide el cierre de una OS / OM con objetivos sin terminar. Aquí solo se valida la entrada: quién puede pedirlo y cuándo
/// lo decide el SP, y la orden se finaliza recién cuando Jefatura aprueba (bandeja de aprobaciones, tipo "cierre").
/// </summary>
public class CierreOsMovilCasoDeUso(ICierreOsMovilRepositorio repositorio)
{
    public const int MinMotivo = 3;
    public const int MaxMotivo = 500;

    public Task<RespuestaDto<CierreOsMovilDto>> ObtenerAsync(long idUsuario, long idOs, CancellationToken ct = default) =>
        idUsuario <= 0 || idOs <= 0
            ? Task.FromResult(new RespuestaDto<CierreOsMovilDto>(1, EntradaObjetivosMovil.SinServicio))
            : repositorio.ObtenerAsync(idUsuario, idOs, ct);

    public Task<RespuestaDto<bool>> SolicitarAsync(long idUsuario, long idOs, PeticionCierreOsMovilDto? d, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idOs <= 0) return Task.FromResult(new RespuestaDto<bool>(1, EntradaObjetivosMovil.SinServicio));
        var motivo = EntradaObjetivosMovil.Limpiar(d?.Motivo);
        if (motivo is null || motivo.Length < MinMotivo)
            return Task.FromResult(new RespuestaDto<bool>(1, "Indica por qué quieres cerrar la orden sin terminar los objetivos."));
        if (motivo.Length > MaxMotivo)
            return Task.FromResult(new RespuestaDto<bool>(1, $"El motivo puede tener hasta {MaxMotivo} caracteres."));
        return repositorio.SolicitarAsync(idUsuario, idOs, motivo, ct);
    }
}
