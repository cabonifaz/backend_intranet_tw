using TW.Intranet.Aplicacion.Dtos;
using TW.Intranet.Aplicacion.Puertos;
using TW.Intranet.Infraestructura.Configuracion;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>Lectura con IA del informe a mano (App Mobile). Todo sale de procedimientos almacenados con el acceso del técnico a la OS.</summary>
public class InformeFisicoMovilRepositorio(CadenaConexionBd conexion) : RepositorioSpBase(conexion), IInformeFisicoMovilRepositorio
{
    public Task<RespuestaDto<HojasInformeFisicoDto>> ObtenerHojasAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) =>
        EjecutarAsync<HojasInformeFisicoDto>("SP_ObtenerHojasInformeFisicoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_os",        idOs);
                p.AddWithValue("p_id_os_equipo", idOsEquipo);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<HojasInformeFisicoDto>(1, "No hay foto del informe a mano.");
                var idEvidencia = EnteroLargo(r, "id_evidencia");

                await r.NextResultAsync(ct);
                var rutas = new List<string>();
                while (await r.ReadAsync(ct)) if (Texto(r, "ruta") is { Length: > 0 } ruta) rutas.Add(ruta);
                return new RespuestaDto<HojasInformeFisicoDto>(2, mensaje, new HojasInformeFisicoDto(idEvidencia, rutas));
            }, ct);

    public Task<RespuestaDto<LecturaGuardadaInformeFisicoDto>> GuardarAsync(
        long idUsuario, long idOs, long idOsEquipo, long idEvidencia, int hojas, string datosJson, string? motor, CancellationToken ct) =>
        EjecutarAsync<LecturaGuardadaInformeFisicoDto>("SP_GuardarLecturaInformeFisicoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_os",        idOs);
                p.AddWithValue("p_id_os_equipo", idOsEquipo);
                p.AddWithValue("p_id_evidencia", idEvidencia);
                p.AddWithValue("p_hojas",        hojas);
                p.AddWithValue("p_datos",        datosJson);
                p.AddWithValue("p_motor",        Valor(motor));
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<LecturaGuardadaInformeFisicoDto>(1, "No se pudo guardar la lectura del informe.");
                return new RespuestaDto<LecturaGuardadaInformeFisicoDto>(2, mensaje,
                    new LecturaGuardadaInformeFisicoDto(EnteroLargo(r, "id_lectura"), FechaHora(r, "leido_en"), hojas, true, datosJson));
            }, ct);

    public Task<RespuestaDto<LecturaGuardadaInformeFisicoDto?>> ObtenerUltimaAsync(long idUsuario, long idOs, long idOsEquipo, CancellationToken ct) =>
        EjecutarAsync<LecturaGuardadaInformeFisicoDto?>("SP_ObtenerLecturaInformeFisicoMovil",
            p =>
            {
                p.AddWithValue("p_id_usuario",   idUsuario);
                p.AddWithValue("p_id_os",        idOs);
                p.AddWithValue("p_id_os_equipo", idOsEquipo);
            },
            async (r, mensaje) =>
            {
                await r.NextResultAsync(ct);
                if (!await r.ReadAsync(ct)) return new RespuestaDto<LecturaGuardadaInformeFisicoDto?>(2, mensaje, null);
                return new RespuestaDto<LecturaGuardadaInformeFisicoDto?>(2, mensaje, new LecturaGuardadaInformeFisicoDto(
                    EnteroLargo(r, "id_lectura"), FechaHora(r, "leido_en"), Entero(r, "hojas"), Booleano(r, "vigente"), Texto(r, "datos") ?? string.Empty));
            }, ct);
}
