using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// Conformidad del cliente POR VISITA (programación parcial, fase 3, acordado con Jazir el 16/12/2026): la intranet muestra una lista
/// de N conformidades de la OS (una por programación con firma), solo lectura, con acceso al PDF de la constancia y a la foto del formato físico.
/// La captura vive en la app móvil del técnico al cerrar cada visita.
/// </summary>
public class ConformidadesOsCasoDeUso(IConformidadesOsRepositorio repositorio, IAlmacenArchivos almacen)
{
    public Task<RespuestaDto<IReadOnlyList<ConformidadVisitaDto>>> ListarAsync(long idOs, long idUsuario, CancellationToken ct = default) =>
        idOs <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<ConformidadVisitaDto>>(1, "Orden no encontrada."))
            : repositorio.ListarAsync(idOs, idUsuario, ct);

    public async Task<RespuestaDto<ArchivoDescargaDto>> ArchivoAsync(long idOs, long idConstancia, string? tipo, long idUsuario, CancellationToken ct = default)
    {
        var t = (tipo ?? "pdf").Trim().ToLowerInvariant();
        if (t is not ("pdf" or "foto")) return new(1, "El archivo pedido no es válido.");
        if (idOs <= 0 || idConstancia <= 0) return new(1, "Conformidad no encontrada.");

        var r = await repositorio.ObtenerRutaArchivoAsync(idOs, idConstancia, t, idUsuario, ct);
        if (r.IdTipoMensaje != 2 || string.IsNullOrEmpty(r.Datos)) return new(r.IdTipoMensaje, r.Mensaje);

        var s = await almacen.AbrirLecturaAsync(r.Datos, ct);
        if (s is null) return new(1, "El archivo ya no está disponible.");
        return t == "pdf"
            ? new(2, "OK", new ArchivoDescargaDto(s, $"conformidad-{idConstancia}.pdf", "application/pdf"))
            : new(2, "OK", new ArchivoDescargaDto(s, $"conformidad-{idConstancia}.jpg", "image/jpeg"));
    }
}
