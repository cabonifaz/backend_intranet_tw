using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>HU-07 — Lista RQ derivados a Comercial o Metrología, candidatos a nueva propuesta.</summary>
public class ObtenerRqsElegiblesPropuestaCasoDeUso(IPropuestasRepositorio repositorio)
{
    public Task<RespuestaDto<IReadOnlyList<RqElegiblePropuestaDto>>> EjecutarAsync(string? q, long idUsuario, CancellationToken ct = default)
        => repositorio.ListarRqsElegiblesPropuestaAsync(string.IsNullOrWhiteSpace(q) ? null : q.Trim(), idUsuario, ct);
}
