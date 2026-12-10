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
    public async Task<RespuestaDto<EnlaceFirmaMovilDto>> EjecutarAsync(long idUsuario, long idOs, string urlBase, CancellationToken ct = default)
    {
        if (idUsuario <= 0 || idOs <= 0) return new(1, "Servicio no encontrado.");
        var r = await repositorio.CrearAsync(idUsuario, idOs, ReglasEnlaceFirma.NuevoToken(), ct);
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

/// <summary>PDF del informe de un equipo, para que el cliente lo lea antes de firmar. Solo los informes de la OS del enlace.</summary>
public class InformePublicoPdfCasoDeUso(ObtenerFirmaPublicaCasoDeUso firma, GenerarFormatoCampoMovilCasoDeUso hoja)
{
    public async Task<RespuestaDto<byte[]>> EjecutarAsync(string? token, long idOsEquipo, CancellationToken ct = default)
    {
        var c = await firma.EjecutarAsync(token, ct);
        if (c.IdTipoMensaje != 2 || c.Datos is null) return new(c.IdTipoMensaje, c.Mensaje);
        if (!c.Datos.Datos.Informes.Any(i => i.IdOsEquipo == idOsEquipo)) return new(1, "Informe no encontrado.");
        return await hoja.EjecutarAsync(c.Datos.IdUsuario, c.Datos.IdOs, idOsEquipo, ct);
    }
}

/// <summary>El cliente firma desde el enlace: se registra la firma y se cierra el servicio igual que desde la app (PDF y envío).</summary>
public class FirmarEnlaceClienteCasoDeUso(IFirmaEnlaceRepositorio repositorio, CierreServicioMovilCasoDeUso cierre)
{
    public async Task<RespuestaDto<object>> EjecutarAsync(string? token, PeticionFirmaEnlaceDto? d, string? ip, CancellationToken ct = default)
    {
        if (!ReglasEnlaceFirma.TokenValido(token)) return new(1, ReglasEnlaceFirma.NoDisponible);
        var nombre = EntradaFirmaMovil.Nombre(d?.Nombre);
        if (nombre is null) return new(1, "Escribe tu nombre (de 3 a 150 caracteres).");
        var trazos = d?.Trazos is { } t ? t.GetRawText() : null;
        var (leidos, error) = ComparadorFirmas.Leer(trazos);
        if (leidos is null) return new(1, error ?? "La firma no es válida.");

        var r = await repositorio.FirmarAsync(token!, trazos!, EntradaFirmaMovil.Hash(trazos!), nombre, ip, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null) return new(r.IdTipoMensaje, r.Mensaje);
        // La firma ya quedó guardada: el cierre no depende de que el cliente mantenga la página abierta
        await cierre.EjecutarAsync(r.Datos.IdUsuario, r.Datos.IdOs, CancellationToken.None);
        return new(2, r.Mensaje);
    }
}
