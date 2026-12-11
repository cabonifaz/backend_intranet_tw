using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// #4487 M10 SSOMA · Pólizas SCTR (modelo charla, respuesta del cliente 04/12/2026): proveedor + fecha de inicio + fecha de fin +
/// documento de sustento + 1 o varios técnicos. La póliza vigente de cada técnico se proyecta como su documento SCTR en el
/// expediente (SP_ProyectarSctrTecnicos), así el motor de validación y el resto del M10 la leen sin cambios.
/// Archivos: mismas reglas que los expedientes (PDF, imagen u Office, hasta 20 MB). Flujo: el SP valida → se guarda el archivo →
/// el SP registra; si el registro falla se borra el archivo. Tras guardar o anular se re-validan las OS afectadas por el requisito SCTR.
/// </summary>
public class PolizasSctrCasoDeUso(ISctrSsomaRepositorio repositorio, ExpedientesSsomaCasoDeUso archivos, MotorValidacionSsoma motor)
{
    public static readonly string[] Estados = ["vigente", "por_vencer", "vencida", "anulada"];
    public const int MaxTecnicos = 300;

    public Task<RespuestaDto<ListadoSctrSsomaDto>> ListarAsync(FiltrosSctrSsomaDto f, long idUsuario, CancellationToken ct = default)
    {
        var estado = ReglasSsoma.Codigo(f.Estado);
        var error  = ReglasSsoma.ValidarCodigo(estado, Estados, "Estado");
        if (error is not null) return Task.FromResult(new RespuestaDto<ListadoSctrSsomaDto>(1, error));
        static string? Corto(string? v, int max) => string.IsNullOrWhiteSpace(v) ? null : v.Trim()[..Math.Min(v.Trim().Length, max)];
        return repositorio.ListarAsync(f with
        {
            Estado = estado, Proveedor = Corto(f.Proveedor, 200), Busqueda = Corto(f.Busqueda, 100),
            IdTecnico = f.IdTecnico is > 0 ? f.IdTecnico : null, Pagina = Math.Max(f.Pagina, 1), Tamano = Math.Clamp(f.Tamano, 0, 500),
        }, idUsuario, ct);
    }

    public Task<RespuestaDto<FichaSctrSsomaDto>> ObtenerAsync(long idSctr, long idUsuario, CancellationToken ct = default) =>
        idSctr <= 0
            ? Task.FromResult(new RespuestaDto<FichaSctrSsomaDto>(1, "Póliza SCTR no encontrada."))
            : repositorio.ObtenerAsync(idSctr, idUsuario, ct);

    /// <summary>Crea (idSctr 0, archivo obligatorio) o edita (idSctr &gt; 0, archivo opcional). idsTecnicos = lista completa.</summary>
    public async Task<RespuestaDto<SctrGuardadaDto>> GuardarAsync(long idSctr, string? proveedor, string? numeroPoliza, DateOnly? fechaInicio,
                                                                 DateOnly? fechaFin, IReadOnlyList<long>? idsTecnicos, string? observaciones,
                                                                 ExpedientesSsomaCasoDeUso.ArchivoEntrada? archivo, long idUsuario,
                                                                 CancellationToken ct = default)
    {
        if (idSctr < 0) return new(1, "Póliza SCTR no encontrada.");
        var tecnicos = (idsTecnicos ?? []).Distinct().ToList();
        if (tecnicos.Any(id => id <= 0)) return new(1, "Uno o más técnicos no son válidos.");
        if (tecnicos.Count == 0) return new(1, "Vincula al menos un técnico a la póliza.");
        if (tecnicos.Count > MaxTecnicos) return new(1, $"Una póliza admite hasta {MaxTecnicos} técnicos.");
        if (idSctr == 0 && archivo is null) return new(1, "Adjunta el documento de sustento de la póliza.");
        if (archivo is not null && ExpedientesSsomaCasoDeUso.ValidarArchivo(archivo) is { } errorArchivo) return new(1, errorArchivo);

        var validacion = await repositorio.GuardarAsync(idSctr, proveedor, numeroPoliza, fechaInicio, fechaFin, tecnicos, observaciones,
                                                        null, null, null, 0, true, idUsuario, ct);
        if (validacion.IdTipoMensaje != 2) return validacion;

        var r = archivo is null
            ? await repositorio.GuardarAsync(idSctr, proveedor, numeroPoliza, fechaInicio, fechaFin, tecnicos, observaciones,
                                             null, null, null, 0, false, idUsuario, ct)
            : await archivos.GuardarYRegistrarAsync(archivo, idSctr > 0 ? $"ssoma/sctr/{idSctr}" : "ssoma/sctr/nuevas", (ruta, nombre, tipo) =>
                  repositorio.GuardarAsync(idSctr, proveedor, numeroPoliza, fechaInicio, fechaFin, tecnicos, observaciones,
                                           ruta, nombre, tipo, archivo.TamanoBytes, false, idUsuario, ct), ct);

        if (r.IdTipoMensaje == 2 && r.Datos?.IdRequisitoSctr is { } idRequisito)
            await motor.PorRequisitoAsync(idRequisito, "doc_tecnico", idUsuario, ct);
        return r;
    }

    public async Task<RespuestaDto<SctrAnuladaDto>> AnularAsync(long idSctr, AnularSctrSsomaDto? d, long idUsuario, CancellationToken ct = default)
    {
        if (idSctr <= 0) return new(1, "Póliza SCTR no encontrada.");
        var motivo = d?.Motivo?.Trim();
        if (string.IsNullOrEmpty(motivo) || motivo.Length < 5 || motivo.Length > 500)
            return new(1, "Indica el motivo de la anulación (de 5 a 500 caracteres).");

        var r = await repositorio.AnularAsync(idSctr, motivo, idUsuario, ct);
        if (r.IdTipoMensaje == 2 && r.Datos is { TecnicosAfectados: > 0, IdRequisitoSctr: { } idRequisito })
            await motor.PorRequisitoAsync(idRequisito, "doc_tecnico", idUsuario, ct);
        return r;
    }

    public Task<RespuestaDto<IReadOnlyList<HistorialSctrDto>>> HistorialAsync(long idSctr, long idUsuario, CancellationToken ct = default) =>
        idSctr <= 0
            ? Task.FromResult(new RespuestaDto<IReadOnlyList<HistorialSctrDto>>(1, "Póliza SCTR no encontrada."))
            : repositorio.HistorialAsync(idSctr, idUsuario, ct);

    public async Task<RespuestaDto<ArchivoDescargaDto>> AbrirArchivoAsync(long idSctr, long idUsuario, CancellationToken ct = default)
    {
        if (idSctr <= 0) return new(1, "Póliza SCTR no encontrada.");
        return await archivos.AbrirAsync(await repositorio.ObtenerArchivoAsync(idSctr, idUsuario, ct), ct);
    }
}
