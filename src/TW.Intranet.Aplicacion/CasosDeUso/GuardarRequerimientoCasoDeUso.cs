using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;

namespace TW.Intranet.Aplicacion.CasosDeUso;

public class GuardarRequerimientoCasoDeUso(ICrmRepositorio repo, INotificadorTiempoReal notificador)
{
    public async Task<RespuestaDto<long>> EjecutarAsync(
        GuardarRequerimientoComandoDto comando, long idUsuario, CancellationToken ct)
    {
        var r = await repo.GuardarRequerimientoAsync(comando, idUsuario, ct);

        // #4348 tiempo real (Mód 4): refrescar la bandeja de RQ y la ficha abierta
        if (r.IdTipoMensaje == 2 && r.Datos > 0)
        {
            if (comando.IdRequerimiento <= 0)
                await notificador.RqCreadoAsync(r.Datos, comando.IdCliente);
            else
                await notificador.RqActualizadoAsync(r.Datos, "datos");
        }
        return r;
    }
}
