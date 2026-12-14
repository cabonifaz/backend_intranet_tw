using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

public class AnularRequerimientoCasoDeUso(ICrmRepositorio repo, INotificadorTiempoReal notificador)
{
    public async Task<RespuestaDto<long>> EjecutarAsync(
        long idRequerimiento, AnularRequerimientoComandoDto comando, long idUsuario, string rol, CancellationToken ct)
    {
        var r = await repo.AnularRequerimientoAsync(idRequerimiento, comando, idUsuario, rol, ct);

        // #4348 tiempo real (Mód 4): el RQ sale de la bandeja de abiertos
        if (r.IdTipoMensaje == 2)
            await notificador.RqCerradoAsync(idRequerimiento, "anulado");
        return r;
    }
}
