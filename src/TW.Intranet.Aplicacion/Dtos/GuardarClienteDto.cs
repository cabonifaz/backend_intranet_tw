using System.ComponentModel.DataAnnotations;

namespace TW.Intranet.Aplicacion.Dtos;

public record GuardarClienteDto(
    long     IdCliente,
    [Required]                                   string   TipoDocumento,
    [Required][StringLength(11, MinimumLength = 11)] string   Ruc,
    // Segmento / Industria (catálogo 58): opcional desde la reunión con el cliente del 14/12 (no lo usan). Si no llega,
    // se conserva el valor que ya tenía el cliente.
    [StringLength(50)]                           string?  TipoCliente,
    [Required][StringLength(300)]                string   RazonSocial,
    [StringLength(300)]                          string?  NombreComercial,
    [Required]                                   string   CondicionFiscal,
    [Required]                                   string   CondicionContribuyente,
    string?  CondicionPago,
    [Range(0, double.MaxValue)] decimal? LineaCreditoUsd,
    [StringLength(30)]          string?  TelefonoCentral,
    [StringLength(500)]         string?  DomicilioFiscal,
    bool     EsVip,
    string?  ReglaVip,
    [Range(0, 100)] decimal? DescuentoVipPct,
    string?  PatronMasasAsignado,
    bool     SsomaPolizaSctr,
    bool     SsomaCamioneta4x4,
    bool     SsomaInduccionSsoma,
    bool     SsomaExamenMedico,
    [StringLength(1000)] string?  SsomaNotas,
    int?     IdCategoria,
    /// <summary>
    /// Comercial de la cartera (null o 0 = quitar). Solo se aplica si el usuario tiene la acción
    /// cartera_asignar; si no, se ignora y queda el valor actual.
    /// </summary>
    long?    IdComercialCartera = null
    // Las áreas del cliente se manejan por su CRUD propio (POST /clientes/{id}/areas),
    // ya no viajan en el DTO de guardar cliente (migración 37).
);
