using TW.Intranet.Aplicacion.CasosDeUso;

namespace TW.Intranet.API.Configuracion;

/// <summary>
/// #4512 fase C (24/12/2026) — Recordatorio diario al cliente de los documentos SSOMA por vencer que ya se le enviaron.
/// Cada 10 minutos revisa la hora de Lima; desde <c>SsomaRecordatorioCliente:Hora</c> (por defecto 08:00) corre una vez por día
/// RecordatorioVencimientoClienteSsomaCasoDeUso. Repetirlo no duplica correos: cada documento se avisa una sola vez por fecha de
/// vencimiento (ssoma_recordatorio_cliente) y el SP usa GET_LOCK.
/// El enlace del ZIP usa FirmaCliente:UrlBase o, si falta, el dominio público de Railway (RAILWAY_PUBLIC_DOMAIN); sin ninguno, el correo
/// sale sin enlace. Se desactiva con <c>SsomaRecordatorioCliente:Habilitado = false</c>.
/// </summary>
public sealed class SsomaRecordatorioClienteWorker(
    IServiceScopeFactory scopes,
    IConfiguration configuracion,
    ILogger<SsomaRecordatorioClienteWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!bool.TryParse(configuracion["SsomaRecordatorioCliente:Habilitado"], out var habilitado)) habilitado = true;
        if (!habilitado)
        {
            logger.LogInformation("Recordatorio SSOMA al cliente desactivado (SsomaRecordatorioCliente:Habilitado = false).");
            return;
        }

        var hora = TimeOnly.TryParse(configuracion["SsomaRecordatorioCliente:Hora"], out var h) ? h : new TimeOnly(8, 0);
        var urlBase = configuracion["FirmaCliente:UrlBase"] is { Length: > 0 } fija ? fija
            : configuracion["RAILWAY_PUBLIC_DOMAIN"] is { Length: > 0 } dominio ? $"https://{dominio}" : null;

        try { await Task.Delay(TimeSpan.FromSeconds(60), stoppingToken); }
        catch (OperationCanceledException) { return; }

        DateOnly? ultimoDia = null;
        using var temporizador = new PeriodicTimer(TimeSpan.FromMinutes(10));
        do
        {
            var ahora = TimeZoneInfo.ConvertTimeFromUtc(DateTime.UtcNow, ZonaHorariaLima.Zona);
            var hoy   = DateOnly.FromDateTime(ahora);
            if (ultimoDia == hoy || TimeOnly.FromDateTime(ahora) < hora) continue;

            try
            {
                using var scope = scopes.CreateScope();
                var casoDeUso   = scope.ServiceProvider.GetRequiredService<RecordatorioVencimientoClienteSsomaCasoDeUso>();
                var r = await casoDeUso.EjecutarAsync(urlBase, stoppingToken);

                if (r.IdTipoMensaje != 2)
                    logger.LogWarning("Recordatorio SSOMA al cliente: {Mensaje}", r.Mensaje);
                else
                {
                    ultimoDia = hoy;
                    if (r.Datos is { Correos: > 0 } d)
                        logger.LogInformation("Recordatorio SSOMA al cliente: {Enviados} correos enviados, {Fallidos} fallidos.", d.Enviados, d.Fallidos);
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception ex)
            {
                logger.LogError(ex, "Error en el recordatorio SSOMA al cliente.");
            }
        }
        while (await EsperarAsync(temporizador, stoppingToken));
    }

    private static async Task<bool> EsperarAsync(PeriodicTimer temporizador, CancellationToken ct)
    {
        try { return await temporizador.WaitForNextTickAsync(ct); }
        catch (OperationCanceledException) { return false; }
    }
}
