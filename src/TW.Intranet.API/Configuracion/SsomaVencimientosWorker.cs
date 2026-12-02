using TW.Intranet.Aplicacion.CasosDeUso;

namespace TW.Intranet.API.Configuracion;

/// <summary>
/// M10 SSOMA (refactor 01/12/2026) — job diario de vencimientos.
/// Cada 10 minutos revisa la hora de Lima; desde la hora configurada (<c>SsomaVencimientos:Hora</c>, por defecto 00:30) llama a
/// ProcesarVencimientosSsomaCasoDeUso. El SP corre una sola vez por día (marca en PARAMETROS_SSOMA + GET_LOCK), así que los
/// reintentos del mismo día y las demás instancias no repiten nada.
/// Se desactiva con <c>SsomaVencimientos:Habilitado = false</c>.
/// </summary>
public sealed class SsomaVencimientosWorker(
    IServiceScopeFactory scopes,
    IConfiguration configuracion,
    ILogger<SsomaVencimientosWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!bool.TryParse(configuracion["SsomaVencimientos:Habilitado"], out var habilitado)) habilitado = true;
        if (!habilitado)
        {
            logger.LogInformation("Job de vencimientos SSOMA desactivado (SsomaVencimientos:Habilitado = false).");
            return;
        }

        var hora = TimeOnly.TryParse(configuracion["SsomaVencimientos:Hora"], out var h) ? h : new TimeOnly(0, 30);

        try { await Task.Delay(TimeSpan.FromSeconds(45), stoppingToken); }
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
                var casoDeUso   = scope.ServiceProvider.GetRequiredService<ProcesarVencimientosSsomaCasoDeUso>();
                var r = await casoDeUso.EjecutarAsync(false, stoppingToken);

                if (r.IdTipoMensaje != 2)
                    logger.LogWarning("Vencimientos SSOMA: {Mensaje}", r.Mensaje);
                else
                {
                    ultimoDia = hoy;
                    if (r.Datos is { YaEjecutado: false } d)
                        logger.LogInformation("Vencimientos SSOMA: {PorVencer} por vencer, {Vencidos} vencidos, {Notif} notificaciones, {Cambios} OS cambiaron de estado.",
                                              d.NPorVencer, d.NVencidos, d.NNotificaciones, d.NOsCambiaron);
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception ex)
            {
                logger.LogError(ex, "Error en el job de vencimientos SSOMA.");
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
