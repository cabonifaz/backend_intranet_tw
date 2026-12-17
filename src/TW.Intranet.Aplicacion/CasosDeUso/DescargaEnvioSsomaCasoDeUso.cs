using System.IO.Compression;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

/// <summary>
/// #4488 (14/12/2026): el cliente abre el link del correo SSOMA y baja un ZIP con los documentos de ese envío
/// (carpetas «Empresa», «Proyecto» y «Personal/&lt;técnico&gt;»). Sin sesión: el acceso lo da el token, que vence a los 30 días.
/// El ZIP se arma en un archivo temporal que se borra al cerrarse (no carga todo en memoria).
/// </summary>
public class DescargaEnvioSsomaCasoDeUso(ISsomaRepositorio repositorio, IAlmacenArchivos almacen)
{
    public async Task<RespuestaDto<ArchivoDescargaDto>> EjecutarAsync(string? token, CancellationToken ct = default)
    {
        if (!ReglasEnlaceFirma.TokenValido(token)) return new(1, ReglasEnlaceFirma.NoDisponible);
        var r = await repositorio.ObtenerDescargaEnvioAsync(token!, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        if (r.Datos.Archivos.Count == 0) return new(1, ReglasEnlaceFirma.NoDisponible);

        var temporal = new FileStream(Path.Combine(Path.GetTempPath(), $"ssoma-{Guid.NewGuid():N}.zip"), FileMode.CreateNew, FileAccess.ReadWrite,
                                      FileShare.None, 81920, FileOptions.DeleteOnClose | FileOptions.Asynchronous);
        try
        {
            var faltantes = new List<string>();
            var usados    = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            using (var zip = new ZipArchive(temporal, ZipArchiveMode.Create, leaveOpen: true))
            {
                foreach (var a in r.Datos.Archivos)
                {
                    var carpeta = a.Tipo switch
                    {
                        "personal" => $"Personal/{Limpiar(a.Tecnico ?? "Técnico")}",
                        "empresa"  => "Empresa",
                        _          => "Proyecto",
                    };
                    var nombre  = Unico(usados, $"{carpeta}/{Limpiar(a.Requisito ?? "Documento")} - {Limpiar(a.Nombre)}");
                    await using var origen = await almacen.AbrirLecturaAsync(a.Ruta, ct);
                    if (origen is null) { faltantes.Add(nombre); continue; }
                    await using var destino = zip.CreateEntry(nombre, CompressionLevel.Fastest).Open();
                    await origen.CopyToAsync(destino, ct);
                }
                if (faltantes.Count > 0)
                {
                    await using var leeme = new StreamWriter(zip.CreateEntry("LEEME.txt").Open());
                    await leeme.WriteAsync("Estos documentos no estaban disponibles al momento de la descarga. Solicítelos a SSOMA de Total Weight:\r\n"
                                           + string.Concat(faltantes.Select(f => $"- {f}\r\n")));
                }
            }
            if (faltantes.Count == r.Datos.Archivos.Count)
            {
                await temporal.DisposeAsync();
                return new(1, "Los documentos de este enlace ya no están disponibles. Solicítelos a SSOMA de Total Weight.");
            }
            temporal.Position = 0;
            return new(2, "OK", new ArchivoDescargaDto(temporal, $"SSOMA-{Limpiar(r.Datos.Numero ?? "orden")}.zip", "application/zip"));
        }
        catch
        {
            await temporal.DisposeAsync();
            throw;
        }
    }

    /// <summary>Nombre seguro para una entrada del ZIP: sin separadores de ruta ni caracteres no válidos, máximo 120 caracteres.</summary>
    internal static string Limpiar(string valor)
    {
        var invalidos = Path.GetInvalidFileNameChars().Concat(['/', '\\', ':', '*', '?', '"', '<', '>', '|']).ToHashSet();
        var limpio = new string(valor.Trim().Select(c => invalidos.Contains(c) || char.IsControl(c) ? '_' : c).ToArray()).Trim('.', ' ');
        if (limpio.Length == 0) limpio = "documento";
        return limpio.Length > 120 ? limpio[..120] : limpio;
    }

    private static string Unico(HashSet<string> usados, string nombre)
    {
        if (usados.Add(nombre)) return nombre;
        var ext  = Path.GetExtension(nombre);
        var baseN = nombre[..^ext.Length];
        for (var i = 2; ; i++)
        {
            var otro = $"{baseN} ({i}){ext}";
            if (usados.Add(otro)) return otro;
        }
    }
}
