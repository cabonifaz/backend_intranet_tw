using System.Security.Cryptography;
using System.Text.RegularExpressions;
using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Aplicacion.Servicios;

namespace TW.Intranet.Aplicacion.CasosDeUso;

// ── Firma del cliente por enlace y QR ─────────────────────────────────────────

public static class ReglasEnlaceFirma
{
    public const string NoDisponible = "Este enlace ya no está disponible.";
    private static readonly Regex Forma = new("^[A-Za-z0-9_-]{43}$", RegexOptions.Compiled);

    public static bool TokenValido(string? token) => token is { Length: 43 } && Forma.IsMatch(token);

    /// <summary>32 bytes aleatorios en base64 para URL (43 caracteres): no se puede adivinar.</summary>
    public static string NuevoToken() => Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}

/// <summary>El técnico pide el enlace de su servicio para mostrarlo como QR o compartirlo.</summary>
public class CrearEnlaceFirmaMovilCasoDeUso(IFirmaEnlaceRepositorio repositorio, IGeneradorQr qr)
{
    /// <summary>Sin clave: conformidad de la constancia. Con clave: solo los informes de ese responsable. idProgramacion: la visita (programación parcial).</summary>
    public async Task<RespuestaDto<EnlaceFirmaMovilDto>> EjecutarAsync(long idUsuario, long idOs, string urlBase, string? clave = null, CancellationToken ct = default,
                                                                      long? idProgramacion = null)
    {
        if (idUsuario <= 0 || idOs <= 0) return new(1, "Servicio no encontrado.");
        if (clave is not null && !EntradaFirmaMovil.ClaveValida(clave)) return new(1, "El responsable no es válido.");
        var token = ReglasEnlaceFirma.NuevoToken();
        var r = clave is null ? await repositorio.CrearAsync(idUsuario, idOs, token, ct, idProgramacion)
                              : await repositorio.CrearResponsableAsync(idUsuario, idOs, clave, token, ct, idProgramacion);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        var url = $"{urlBase.TrimEnd('/')}/firma/{r.Datos.Token}";
        return new(2, r.Mensaje, new EnlaceFirmaMovilDto(url, Convert.ToBase64String(qr.Png(url)), r.Datos.VenceEn, r.Datos.NumeroOs));
    }
}

/// <summary>Datos de la página pública: solo mientras el enlace sirva.</summary>
public class ObtenerFirmaPublicaCasoDeUso(IFirmaEnlaceRepositorio repositorio)
{
    public Task<RespuestaDto<ContextoFirmaPublicaDto>> EjecutarAsync(string? token, CancellationToken ct = default) =>
        ReglasEnlaceFirma.TokenValido(token)
            ? repositorio.ObtenerAsync(token!, ct)
            : Task.FromResult(new RespuestaDto<ContextoFirmaPublicaDto>(1, ReglasEnlaceFirma.NoDisponible));
}

/// <summary>
/// PDF del informe de un equipo, para que el cliente lo lea antes de firmar: la hoja llena con lo registrado y el detalle del trabajo con sus fotos.
/// Solo los informes de la OS del enlace; los datos se leen con el técnico que creó el enlace.
/// </summary>
public class InformePublicoPdfCasoDeUso(
    ObtenerFirmaPublicaCasoDeUso firma, IInformeEquipoMovilRepositorio informes, IEvidenciasMovilRepositorio evidencias,
    IAlmacenArchivos almacen, IGeneradorInformeClientePdf pdf)
{
    public const int MaximoFotos = 30;
    private const long MaximoBytesFoto = 8 * 1024 * 1024;

    public async Task<RespuestaDto<byte[]>> EjecutarAsync(string? token, long idOsEquipo, CancellationToken ct = default)
    {
        var c = await firma.EjecutarAsync(token, ct);
        if (c.IdTipoMensaje != 2 || c.Datos is null) return new(c.IdTipoMensaje, c.Mensaje);
        if (!c.Datos.Datos.Informes.Any(i => i.IdOsEquipo == idOsEquipo)) return new(1, "Informe no encontrado.");
        var (idUsuario, idOs) = (c.Datos.IdUsuario, c.Datos.IdOs);

        var cabecera = await informes.ObtenerCabeceraAsync(idUsuario, idOs, idOsEquipo, ct, previo: true);
        if (cabecera.IdTipoMensaje != 2 || cabecera.Datos is null) return new(cabecera.IdTipoMensaje, cabecera.Mensaje);
        var panel = await evidencias.ObtenerAsync(idUsuario, idOs, idOsEquipo, ct, previo: true);
        if (panel.IdTipoMensaje != 2 || panel.Datos is null) return new(panel.IdTipoMensaje, panel.Mensaje);

        async Task<byte[]?> Imagen(long idEvidencia)
        {
            var archivo = await evidencias.ObtenerArchivoAsync(idUsuario, idOs, idOsEquipo, idEvidencia, ct);
            if (archivo.IdTipoMensaje != 2 || archivo.Datos is null) return null;
            // De un video se muestra su cuadro
            await using var s = await almacen.AbrirLecturaAsync(archivo.Datos.RutaCuadro ?? archivo.Datos.Ruta, ct);
            if (s is null) return null;
            using var memoria = new MemoryStream();
            await s.CopyToAsync(memoria, ct);
            var bytes = memoria.ToArray();
            return bytes.LongLength <= MaximoBytesFoto && EsImagen(bytes) ? bytes : null;
        }

        var fotosFalla = new Dictionary<long, byte[]>();
        foreach (var id in cabecera.Datos.Fallas.SelectMany(f => f.Fotos).Distinct().Take(MaximoFotos))
            if (await Imagen(id) is { } bytes) fotosFalla[id] = bytes;

        // Solo las tomas válidas (las rechazadas que nadie forzó no forman parte del informe) y las adicionales (de los videos, su cuadro)
        var tomas = panel.Datos.Evidencias
            .Where(e => e.IdEvidencia is not null && e.TieneFoto && e.Estado is "aprobada" or "omitida" or "forzada")
            .OrderBy(e => e.Orden)
            .Select(e => (Id: e.IdEvidencia!.Value, Titulo: e.EsVideo ? $"{e.Nombre} (imagen del video)" : e.Nombre, e.Comentario))
            .Concat(panel.Datos.Adicionales.Select(a => (Id: a.IdEvidencia, Titulo: $"Foto adicional {a.Numero}", a.Comentario)))
            .Concat((panel.Datos.Videos ?? []).Select(v => (Id: v.IdEvidencia, Titulo: $"Video adicional {v.Numero} (imagen del video)", v.Comentario)))
            .Take(MaximoFotos);
        var fotos = new List<FotoInformeClientePdf>();
        foreach (var t in tomas)
            if (await Imagen(t.Id) is { } bytes) fotos.Add(new(t.Titulo, t.Comentario, bytes));

        return new(2, "Éxito.", pdf.Generar(new DatosInformeClientePdf(cabecera.Datos, fotos, fotosFalla, DateTime.UtcNow.AddHours(-5))));
    }

    /// <summary>JPEG o PNG por sus primeros bytes: un archivo dañado no debe tumbar todo el PDF.</summary>
    private static bool EsImagen(byte[] b) =>
        b.Length > 8 && (b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF || b[0] == 0x89 && b[1] == (byte)'P' && b[2] == (byte)'N' && b[3] == (byte)'G');
}

/// <summary>
/// Firma desde el enlace: se registra y, si con eso queda todo listo, se cierra el servicio igual que desde la app (PDF y envío). La firma de un responsable
/// respeta la misma regla que en el teléfono: no puede repetir la de otro responsable.
/// </summary>
public class FirmarEnlaceClienteCasoDeUso(IFirmaEnlaceRepositorio repositorio, IFirmaConstanciaMovilRepositorio firmas, CierreServicioMovilCasoDeUso cierre)
{
    public async Task<RespuestaDto<object>> EjecutarAsync(string? token, PeticionFirmaEnlaceDto? d, string? ip, CancellationToken ct = default)
    {
        if (!ReglasEnlaceFirma.TokenValido(token)) return new(1, ReglasEnlaceFirma.NoDisponible);
        var nombre = EntradaFirmaMovil.Nombre(d?.Nombre);
        if (nombre is null) return new(1, "Escribe tu nombre (de 3 a 150 caracteres).");
        var trazos = d?.Trazos is { } t ? t.GetRawText() : null;
        var (leidos, error) = ComparadorFirmas.Leer(trazos);
        if (leidos is null) return new(1, error ?? "La firma no es válida.");

        var c = await repositorio.ObtenerAsync(token!, ct);
        if (c.IdTipoMensaje != 2 || c.Datos is null) return new(c.IdTipoMensaje, c.Mensaje);
        if (c.Datos.Clave is { } clave)
        {
            var otras = await firmas.ObtenerComparablesAsync(c.Datos.IdUsuario, c.Datos.IdOs, clave, ct, c.Datos.IdProgramacion);
            if (otras.IdTipoMensaje != 2 || otras.Datos is null) return new(otras.IdTipoMensaje, otras.Mensaje);
            if (ComparadorFirmas.MasParecida(trazos!, otras.Datos.Firmas.Select(f => (f.Nombre, f.Trazos))) is { } parecida && parecida.Pct >= otras.Datos.UmbralPct)
                return new(1, ComparadorFirmas.MensajeRechazo(parecida.Nombre, parecida.Pct));
        }

        var r = await repositorio.FirmarAsync(token!, trazos!, EntradaFirmaMovil.Hash(trazos!), nombre, ip, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        // La firma ya quedó guardada: el cierre no depende de que el cliente mantenga la página abierta
        await cierre.EjecutarAsync(r.Datos.IdUsuario, r.Datos.IdOs, CancellationToken.None, r.Datos.IdProgramacion);
        return new(2, r.Mensaje);
    }
}
