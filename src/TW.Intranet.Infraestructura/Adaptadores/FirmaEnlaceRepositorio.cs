using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Firma del cliente por enlace y QR.</summary>
public class FirmaEnlaceRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), IFirmaEnlaceRepositorio
{
    public Task<RespuestaDto<EnlaceFirmaDto>> CrearAsync(long idUsuario, long idOs, string token, CancellationToken ct, long? idProgramacion = null) =>
        CrearConAsync("SP_CrearEnlaceFirmaMovil", idUsuario, idOs, null, token, idProgramacion, ct);

    public Task<RespuestaDto<EnlaceFirmaDto>> CrearResponsableAsync(long idUsuario, long idOs, string clave, string token, CancellationToken ct, long? idProgramacion = null) =>
        CrearConAsync("SP_CrearEnlaceFirmaResponsableMovil", idUsuario, idOs, clave, token, idProgramacion, ct);

    private Task<RespuestaDto<EnlaceFirmaDto>> CrearConAsync(string sp, long idUsuario, long idOs, string? clave, string token, long? idProgramacion, CancellationToken ct) =>
        EjecutarAsync<EnlaceFirmaDto>(sp,
            p =>
            {
                p.AddWithValue("p_id_usuario", idUsuario);
                p.AddWithValue("p_id_os",      idOs);
                if (clave is not null) p.AddWithValue("p_clave", clave);
                p.AddWithValue("p_token",      token);
                p.AddWithValue("p_id_programacion", idProgramacion is > 0 ? idProgramacion.Value : DBNull.Value);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<EnlaceFirmaDto>(1, "No se pudo crear el enlace.");
                return new RespuestaDto<EnlaceFirmaDto>(2, mensaje,
                    new EnlaceFirmaDto(Texto(r, "token") ?? string.Empty, FechaHora(r, "vence_en"), Texto(r, "numero_os") ?? string.Empty));
            }, ct);

    public Task<RespuestaDto<ContextoFirmaPublicaDto>> ObtenerAsync(string token, CancellationToken ct) =>
        EjecutarAsync<ContextoFirmaPublicaDto>("SP_ObtenerFirmaPublica",
            p => p.AddWithValue("p_token", token),
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<ContextoFirmaPublicaDto>(1, "Este enlace ya no está disponible.");
                var tipo = Texto(r, "tipo") ?? "conformidad";
                var clave = Texto(r, "clave");
                var idOs = EnteroLargo(r, "id_os");
                var idUsuario = EnteroLargo(r, "id_usuario");
                var numero = Texto(r, "numero_os") ?? string.Empty;
                var cliente = Texto(r, "cliente");
                var contacto = Texto(r, "contacto_nombre");
                var idProgramacion = EnteroLargoNulo(r, "id_programacion");

                await r.NextResultAsync(ct);
                var informes = new List<InformeFirmaPublicaDto>();
                while (await r.ReadAsync(ct))
                    informes.Add(new InformeFirmaPublicaDto(EnteroLargo(r, "id_os_equipo"), Texto(r, "numero_informe"), Texto(r, "equipo"), Texto(r, "codigo_equipo")));
                return new RespuestaDto<ContextoFirmaPublicaDto>(2, mensaje,
                    new ContextoFirmaPublicaDto(idOs, idUsuario, clave, new FirmaPublicaDto(tipo, numero, cliente, contacto, informes), idProgramacion));
            }, ct);

    public Task<RespuestaDto<FirmanteEnlaceDto>> FirmarAsync(string token, string trazos, string hash, string nombre, string? ip, CancellationToken ct) =>
        EjecutarAsync<FirmanteEnlaceDto>("SP_FirmarEnlaceCliente",
            p =>
            {
                p.AddWithValue("p_token",  token);
                p.AddWithValue("p_trazos", trazos);
                p.AddWithValue("p_hash",   hash);
                p.AddWithValue("p_nombre", nombre);
                p.AddWithValue("p_ip",     Valor(ip));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<FirmanteEnlaceDto>(1, "No se pudo registrar la firma.");
                return new RespuestaDto<FirmanteEnlaceDto>(2, mensaje, new FirmanteEnlaceDto(EnteroLargo(r, "id_os"), EnteroLargo(r, "id_usuario"),
                    EnteroLargoNulo(r, "id_programacion")));
            }, ct);
}
