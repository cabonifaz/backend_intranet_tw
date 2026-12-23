using TW.Intranet.Aplicacion.CasosDeUso;

namespace TW.Intranet.API.Configuracion;

/// <summary>
/// Observación 4515 (18/12/2026) — Llamadas automáticas semanales del seguimiento comercial.
/// Cada <c>AccionesAutomaticasSeguimiento:IntervaloMinutos</c> (15 por defecto) ejecuta SP_ProcesarAccionesAutomaticasSeguimiento:
/// avisa al comercial cuando la semana post-envío está por culminar sin seguimiento registrado y marca vencidas las que pasaron su fecha.
/// GET_LOCK en el SP evita el doble proceso si algún día hay varias instancias.
/// Se desactiva con <c>AccionesAutomaticasSeguimiento:Habilitado = false</c>.
/// </summary>
public sealed class AccionesAutomaticasSeguimientoWorker(
    IServiceScopeFactory scopes,
    IConfiguration configuracion,
    ILogger<AccionesAutomaticasSeguimientoWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!bool.TryParse(configuracion["AccionesAutomaticasSeguimiento:Habilitado"], out var habilitado)) habilitado = true;
        if (!habilitado)
        {
            logger.LogInformation("Acciones automáticas de seguimiento desactivadas (AccionesAutomaticasSeguimiento:Habilitado = false).");
            return;
        }

        var minutos = int.TryParse(configuracion["AccionesAutomaticasSeguimiento:IntervaloMinutos"], out var m) ? Math.Clamp(m, 1, 720) : 15;

        // Espera inicial para no competir con el arranque de la API ni con el worker de recordatorios
        try { await Task.Delay(TimeSpan.FromSeconds(40), stoppingToken); }
        catch (OperationCanceledException) { return; }

        using var temporizador = new PeriodicTimer(TimeSpan.FromMinutes(minutos));
        do
        {
            try
            {
                using var scope = scopes.CreateScope();
                var casoDeUso   = scope.ServiceProvider.GetRequiredService<ProcesarAccionesAutomaticasSeguimientoCasoDeUso>();
                var r = await casoDeUso.EjecutarAsync(stoppingToken);

                if (r.IdTipoMensaje != 2)
                    logger.LogWarning("Acciones automáticas de seguimiento: {Mensaje}", r.Mensaje);
                else if (r.Datos is { } d && (d.Avisos + d.Vencidas + d.Realizadas + d.Canceladas) > 0)
                    logger.LogInformation("Acciones automáticas de seguimiento: {Avisos} avisos, {Vencidas} vencidas, {Realizadas} realizadas, {Canceladas} canceladas.",
                                          d.Avisos, d.Vencidas, d.Realizadas, d.Canceladas);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception ex)
            {
                logger.LogError(ex, "Error al procesar las acciones automáticas de seguimiento.");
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
