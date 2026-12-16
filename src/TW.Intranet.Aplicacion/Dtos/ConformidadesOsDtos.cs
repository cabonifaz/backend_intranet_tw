namespace TW.Intranet.Aplicacion.Dtos;

/// <summary>
/// Conformidad del cliente de UNA visita (programación) de la OS (programación parcial, fase 3). IdProgramacion NULL = constancia
/// anterior a la migración 153 en una OS con varias programaciones (no se puede atribuir a una visita).
/// Trazos: la firma por dispositivo como trazos normalizados (JSON, puntos de 0 a 1), igual que en la app; null si solo hay formato físico.
/// </summary>
public record ConformidadVisitaDto(
    long      IdConstancia,
    long?     IdProgramacion,
    string?   CodigoProgramacion,
    int?      NVisita,
    DateTime? FechaVisita,
    string?   HoraInicio,
    string?   Tecnicos,
    int?      NEquipos,
    string?   Modo,
    string?   Firmante,
    DateTime? FirmadoEn,
    string?   Trazos,
    bool      TieneFirma,
    bool      TieneFoto,
    bool      TienePdf,
    DateTime? GeneradaEn,
    DateTime? CerradaEn,
    string?   EnvioEstado,
    string?   EnvioDestino,
    DateTime? EnvioEn);
