namespace TW.Intranet.Aplicacion.Dtos;

/// <summary>
/// #4512 — Texto base activo y predeterminado de una categoría (SP_ObtenerTextoBasePredeterminado).
/// Convención para correos: Nombre = asunto, TextoClausula = cuerpo.
/// </summary>
public record TextoBasePredeterminadoDto(long IdTextoBase, string CodigoCorto, string Nombre, string TextoClausula);

/// <summary>Texto base ya resuelto (variables reemplazadas). CuerpoHtml listo para el correo; Cuerpo en texto plano para el PDF.</summary>
public record TextoBaseResueltoDto(long IdTextoBase, string Asunto, string Cuerpo, string CuerpoHtml);
