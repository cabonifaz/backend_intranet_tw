using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TW.Intranet.API.Seguridad;
using TW.Intranet.Aplicacion.CasosDeUso;
using TW.Intranet.Aplicacion.Dtos;

namespace TW.Intranet.API.Controllers;

/// <summary>HU-07 / HU-08 / HU-09 / HU-10 / HU-11 / HU-12 — Propuestas comerciales.</summary>
[ApiController]
[Route("api/crm/propuestas")]
[Authorize]
public class PropuestasController(
    ObtenerDatosNuevaPropuestaCasoDeUso obtenerDatosNueva,
    ObtenerRqsElegiblesPropuestaCasoDeUso obtenerRqsElegibles,
    ObtenerPropuestasCasoDeUso          obtenerPropuestas,
    ObtenerPropuestaPorIdCasoDeUso      obtenerPropuestaPorId,
    GuardarPropuestaCasoDeUso           guardarPropuesta,
    ObtenerKpisPropuestasCasoDeUso      obtenerKpis,
    ObtenerDetallePropuestaCasoDeUso    obtenerDetalle,
    CrearNuevaVersionPropuestaCasoDeUso crearNuevaVersion,
    PrevisualizarDescuentoPropuestaCasoDeUso previsualizarDescuento,
    AplicarDescuentoPropuestaCasoDeUso       aplicarDescuento,
    QuitarDescuentoPropuestaCasoDeUso        quitarDescuento,
    PrevisualizarDescuentoOpcionalesCasoDeUso previsualizarDescuentoOpcionales,
    AplicarDescuentoOpcionalesCasoDeUso       aplicarDescuentoOpcionales,
    QuitarDescuentoOpcionalesCasoDeUso        quitarDescuentoOpcionales,
    PrepararVistoBuenoPropuestaCasoDeUso     prepararVistoBueno,
    EnviarVistoBuenoPropuestaCasoDeUso       enviarVistoBueno,
    PrepararAnulacionPropuestaCasoDeUso      prepararAnulacion,
    AnularPropuestaCasoDeUso                 anularPropuesta,
    PrepararEnvioClienteCasoDeUso            prepararEnvioCliente,
    EnviarPropuestaClienteCasoDeUso          enviarPropuestaCliente,
    ReenviarPropuestaClienteCasoDeUso        reenviarPropuestaCliente,
    SolicitarRevocacionVbCasoDeUso           solicitarRevocacionVb,
    GenerarPdfPropuestaCasoDeUso             generarPdf,
    GenerarPdfPreviewPropuestaCasoDeUso      generarPdfPreview) : ControllerBase
{
    private long IdUsuarioActual =>
        long.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub"), out var id)
            ? id : 0;

    private IActionResult Responder<T>(RespuestaDto<T> r, bool noEncontradoComo404 = false) =>
        r.IdTipoMensaje switch
        {
            2 => Ok(r),
            1 => noEncontradoComo404 ? NotFound(r) : BadRequest(r),
            _ => StatusCode(500, r),
        };

    /// <summary>Datos heredados del requerimiento + propuesta existente (aviso de nueva versión).</summary>
    [RequierePermiso("propuesta_guardar")]
    [HttpGet("nueva")]
    public async Task<IActionResult> ObtenerDatosNueva([FromQuery] long idRequerimiento, CancellationToken ct = default)
        => Responder(await obtenerDatosNueva.EjecutarAsync(idRequerimiento, ct), noEncontradoComo404: true);

    /// <summary>HU-07 — RQ derivados a Comercial o Metrología, activos. Alimenta el modal "Elegir RQ" al crear propuesta. ?q=</summary>
    [RequierePermiso("propuesta_guardar")]
    [HttpGet("rqs-elegibles")]
    public async Task<IActionResult> RqsElegibles([FromQuery] string? q, CancellationToken ct = default)
        => Responder(await obtenerRqsElegibles.EjecutarAsync(q, IdUsuarioActual, ct));

    /// <summary>
    /// Bandeja de propuestas (HU-08). Filtros por query string: idRequerimiento, estado (BD),
    /// grupoEstado (todas | borrador | por_vb | en_seguimiento | aceptada | rechazada | cerrada),
    /// busqueda, anio, idComercial, soloUltimaVersion (true por defecto), pagina, porPagina.
    /// </summary>
    [RequierePermiso("propuesta_ver")]
    [HttpGet]
    public async Task<IActionResult> ObtenerPropuestas([FromQuery] FiltrosPropuestasDto filtros, CancellationToken ct = default)
        => Responder(await obtenerPropuestas.EjecutarAsync(filtros, IdUsuarioActual, ct));

    /// <summary>Tarjetas resumen de la bandeja (HU-08). Filtros opcionales: anio, idComercial.</summary>
    [RequierePermiso("propuesta_ver")]
    [HttpGet("kpis")]
    public async Task<IActionResult> ObtenerKpis([FromQuery] int? anio, [FromQuery] long? idComercial, CancellationToken ct = default)
        => Responder(await obtenerKpis.EjecutarAsync(anio, idComercial, IdUsuarioActual, ct));

    /// <summary>Propuesta completa: cabecera, ítems, textos, formas de pago y equipos.</summary>
    [RequierePermiso("propuesta_ver")]
    [HttpGet("{id:long}")]
    public async Task<IActionResult> ObtenerPropuestaPorId(long id, CancellationToken ct = default)
        => Responder(await obtenerPropuestaPorId.EjecutarAsync(id, ct), noEncontradoComo404: true);

    /// <summary>
    /// HU-09 — Modal "Detalle de Propuesta": la propuesta completa más workflow de aprobación,
    /// SLA de la etapa, documentos vinculados (RQ, expediente, OC, adjuntos), versiones,
    /// actividad y la acción principal (editar | nueva_version | ninguna).
    /// </summary>
    [RequierePermiso("propuesta_ver")]
    [HttpGet("{id:long}/detalle")]
    public async Task<IActionResult> ObtenerDetalle(long id, CancellationToken ct = default)
        => Responder(await obtenerDetalle.EjecutarAsync(id, ct), noEncontradoComo404: true);

    /// <summary>
    /// Guarda la propuesta completa (borrador). IdPropuesta = 0 crea;
    /// con IdPropuestaBase crea una nueva versión. Devuelve los totales recalculados.
    /// </summary>
    [RequierePermiso("propuesta_guardar")]
    [HttpPost]
    public async Task<IActionResult> GuardarPropuesta([FromBody] GuardarPropuestaDto dto, CancellationToken ct = default)
        => Responder(await guardarPropuesta.EjecutarAsync(dto, IdUsuarioActual, ct));

    /// <summary>
    /// HU-10 — Crea la siguiente versión (borrador) de la propuesta {id}, que debe ser la última
    /// y ya no estar en borrador. Requiere motivo y descripción de cambios; copia los bloques
    /// marcados. Si {id} aún no se había enviado al cliente (pendiente de VB o aprobada) queda anulada.
    /// Devuelve el id de la nueva versión para abrir el editor.
    /// </summary>
    [RequierePermiso("propuesta_nueva_version")]
    [HttpPost("{id:long}/nueva-version")]
    public async Task<IActionResult> CrearNuevaVersion(long id, [FromBody] CrearNuevaVersionPropuestaDto dto, CancellationToken ct = default)
        => Responder(await crearNuevaVersion.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    // ── HU-11: descuento global ─────────────────────────────────────────────

    /// <summary>
    /// Calcula, sin guardar, los nuevos montos (descuento, subtotal, IGV y total) para el modal.
    /// Misma fórmula que al guardar. El motivo es opcional aquí.
    /// </summary>
    [RequierePermiso("propuesta_aplicar_descuento")]
    [HttpPost("{id:long}/descuento/previsualizar")]
    public async Task<IActionResult> PrevisualizarDescuento(long id, [FromBody] AplicarDescuentoPropuestaDto dto, CancellationToken ct = default)
        => Responder(await previsualizarDescuento.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    /// <summary>
    /// Aplica el descuento global (porcentaje o monto fijo) con motivo obligatorio.
    /// Solo propuestas en borrador. Requiere propuesta_aplicar_descuento (Jefe Comercial o administrador).
    /// </summary>
    [RequierePermiso("propuesta_aplicar_descuento")]
    [HttpPut("{id:long}/descuento")]
    public async Task<IActionResult> AplicarDescuento(long id, [FromBody] AplicarDescuentoPropuestaDto dto, CancellationToken ct = default)
        => Responder(await aplicarDescuento.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    /// <summary>Quita el descuento global. Solo propuestas en borrador.</summary>
    [RequierePermiso("propuesta_aplicar_descuento")]
    [HttpDelete("{id:long}/descuento")]
    public async Task<IActionResult> QuitarDescuento(long id, CancellationToken ct = default)
        => Responder(await quitarDescuento.EjecutarAsync(id, IdUsuarioActual, ct));

    // ── Migración 48: descuento específico de Opcionales ────────────────────

    /// <summary>Previsualiza (sin guardar) el descuento del bloque Opcionales.</summary>
    [RequierePermiso("propuesta_aplicar_descuento")]
    [HttpPost("{id:long}/descuento-opcionales/previsualizar")]
    public async Task<IActionResult> PrevisualizarDescuentoOpcionales(long id, [FromBody] AplicarDescuentoPropuestaDto dto, CancellationToken ct = default)
        => Responder(await previsualizarDescuentoOpcionales.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    /// <summary>Aplica (porcentaje o monto fijo, con motivo) el descuento del bloque Opcionales. Solo borrador.</summary>
    [RequierePermiso("propuesta_aplicar_descuento")]
    [HttpPut("{id:long}/descuento-opcionales")]
    public async Task<IActionResult> AplicarDescuentoOpcionales(long id, [FromBody] AplicarDescuentoPropuestaDto dto, CancellationToken ct = default)
        => Responder(await aplicarDescuentoOpcionales.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    /// <summary>Quita el descuento del bloque Opcionales. Solo borrador.</summary>
    [RequierePermiso("propuesta_aplicar_descuento")]
    [HttpDelete("{id:long}/descuento-opcionales")]
    public async Task<IActionResult> QuitarDescuentoOpcionales(long id, CancellationToken ct = default)
        => Responder(await quitarDescuentoOpcionales.EjecutarAsync(id, IdUsuarioActual, ct));

    // ── HU-12: envío a visto bueno ──────────────────────────────────────────

    /// <summary>
    /// Datos del modal "Enviar a Visto Bueno": validaciones del sistema, aprobador (jefe directo
    /// o su suplente vigente), SLA con fecha límite y alerta de aprobación especial. No cambia nada.
    /// </summary>
    [RequierePermiso("propuesta_enviar_vb")]
    [HttpGet("{id:long}/visto-bueno/preparar")]
    public async Task<IActionResult> PrepararVistoBueno(long id, CancellationToken ct = default)
        => Responder(await prepararVistoBueno.EjecutarAsync(id, IdUsuarioActual, ct));

    /// <summary>
    /// Envía la propuesta (borrador, última versión) a visto bueno: pasa a pendiente_vb, crea el
    /// registro de VB con su SLA y notifica al aprobador. Comentario obligatorio si requiere aprobación especial.
    /// </summary>
    [RequierePermiso("propuesta_enviar_vb")]
    [HttpPost("{id:long}/visto-bueno")]
    public async Task<IActionResult> EnviarVistoBueno(long id, [FromBody] EnviarVistoBuenoPropuestaDto? dto, CancellationToken ct = default)
        => Responder(await enviarVistoBueno.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    // ── HU-12: anulación ────────────────────────────────────────────────────

    /// <summary>Datos del modal "Anular Propuesta": impacto, si se puede anular y motivos.</summary>
    [RequierePermiso("propuesta_anular")]
    [HttpGet("{id:long}/anulacion/preparar")]
    public async Task<IActionResult> PrepararAnulacion(long id, CancellationToken ct = default)
        => Responder(await prepararAnulacion.EjecutarAsync(id, IdUsuarioActual, ct));

    /// <summary>
    /// Anula la propuesta (última versión, sin OC vinculada). Exige motivo, justificación de
    /// al menos 20 caracteres y confirmacionCritica = true. Cancela el VB pendiente.
    /// </summary>
    [RequierePermiso("propuesta_anular")]
    [HttpPost("{id:long}/anular")]
    public async Task<IActionResult> Anular(long id, [FromBody] AnularPropuestaDto dto, CancellationToken ct = default)
        => Responder(await anularPropuesta.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    // ── HU-10b: envío de propuesta aprobada al cliente ──────────────────────

    /// <summary>
    /// Marca la propuesta (estado 'aprobado') como enviada al cliente. Pasa a 'enviado',
    /// registra fecha_envio_cliente y entra al pipeline del seguimiento comercial (HU-17).
    /// </summary>
    /// <summary>
    /// Datos del modal "Enviar al Cliente": cabecera + contactos del cliente + plantillas (+ último correo enviado).
    /// Sirve también para el reenvío (#4513): con la propuesta 'enviado' responde esReenvio = true y ultimoEnvio.
    /// </summary>
    [RequierePermiso("propuesta_enviar_cliente")]
    [HttpGet("{id:long}/enviar-cliente/preparar")]
    public async Task<IActionResult> PrepararEnviarCliente(long id, CancellationToken ct = default)
        => Responder(await prepararEnvioCliente.EjecutarAsync(id, IdUsuarioActual, ct));

    [RequierePermiso("propuesta_enviar_cliente")]
    [HttpPost("{id:long}/enviar-cliente")]
    public async Task<IActionResult> EnviarCliente(long id, [FromBody] EnviarPropuestaClienteDto dto, CancellationToken ct = default)
        => Responder(await enviarPropuestaCliente.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    /// <summary>
    /// #4513 — Reenvía al cliente una propuesta ya enviada (seguimiento abierto). Mismo body y respuesta que enviar-cliente;
    /// no cambia el estado y queda en el timeline del seguimiento (correo_reenviado). Si Brevo falla: correoEnviado = false.
    /// </summary>
    [RequierePermiso("propuesta_enviar_cliente")]
    [HttpPost("{id:long}/reenviar-cliente")]
    public async Task<IActionResult> ReenviarCliente(long id, [FromBody] EnviarPropuestaClienteDto dto, CancellationToken ct = default)
        => Responder(await reenviarPropuestaCliente.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    // ── HU-13b: solicitar revocación de VB (comercial) ──────────────────────

    /// <summary>
    /// El comercial autor solicita al jefe VB revocar la aprobación anterior. Requiere motivo
    /// (mín. 10 caracteres). La propuesta pasa a 'pendiente_revocacion' y aparece de nuevo
    /// en la bandeja de VB como solicitud de revocación.
    /// </summary>
    [RequierePermiso("propuesta_solicitar_revocacion")]
    [HttpPost("{id:long}/solicitar-revocacion")]
    public async Task<IActionResult> SolicitarRevocacion(long id, [FromBody] SolicitarRevocacionVbDto? dto, CancellationToken ct = default)
        => Responder(await solicitarRevocacionVb.EjecutarAsync(id, dto, IdUsuarioActual, ct));

    // ── Vista Previa / Descarga PDF ─────────────────────────────────────────

    /// <summary>
    /// Genera el PDF comercial de la propuesta (vista previa + descarga).
    /// Reutiliza el detalle completo y lo renderiza con QuestPDF.
    /// </summary>
    [HttpGet("{id:long}/pdf")]
    public async Task<IActionResult> ObtenerPdf(long id, CancellationToken ct = default)
    {
        var r = await generarPdf.EjecutarAsync(id, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null)
            return r.IdTipoMensaje == 1 ? BadRequest(new RespuestaDto<object>(1, r.Mensaje))
                                        : StatusCode(500, new RespuestaDto<object>(3, r.Mensaje));
        return File(r.Datos, "application/pdf", $"propuesta-{id}.pdf");
    }

    /// <summary>
    /// Vista previa del PDF con el borrador del wizard sin guardar: body = mismo JSON que "Guardar" (POST /api/crm/propuestas).
    /// No persiste nada.
    /// </summary>
    [RequierePermiso("propuesta_guardar", "propuesta_ver")]
    [HttpPost("{id:long}/pdf-preview")]
    public async Task<IActionResult> ObtenerPdfPreview(long id, [FromBody] GuardarPropuestaDto borrador, CancellationToken ct = default)
    {
        var r = await generarPdfPreview.EjecutarAsync(id, borrador, ct);
        if (r.IdTipoMensaje != 2 || r.Datos is null)
            return r.IdTipoMensaje == 1 ? BadRequest(new RespuestaDto<object>(1, r.Mensaje))
                                        : StatusCode(500, new RespuestaDto<object>(3, r.Mensaje));
        return File(r.Datos, "application/pdf", $"propuesta-{id}-vista-previa.pdf");
    }
}
