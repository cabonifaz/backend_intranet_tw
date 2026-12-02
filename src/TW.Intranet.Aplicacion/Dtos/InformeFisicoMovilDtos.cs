namespace TW.Intranet.Aplicacion.Dtos;

// ── App Mobile — Lectura con IA del informe a mano (formato de campo) ───────────────────────────────────────────────
// La IA lee las hojas fotografiadas del informe a mano y PROPONE los valores de Variables ambientales y Ensayos y calibración. Nada se guarda en esas etapas
// hasta que el técnico revisa y guarda con los endpoints de siempre (que validan y calculan error, EMP y conformidad).

/// <summary>Variables ambientales escritas a mano (inicial y final). Null = no se leyó con seguridad.</summary>
public record VariablesLeidasDto(decimal? TemperaturaInicial, decimal? TemperaturaFinal, decimal? HumedadInicial, decimal? HumedadFinal, string? Procedencia);

/// <summary>Una carga de pesaje: carga L e indicación I (si la hoja trae «Antes» y «Después», es la de «Después»; IndicacionAntes = la de «Antes»). Error, EMP y resultado no se leen.</summary>
public record CargaPesajeLeidaDto(decimal? Carga, decimal? Indicacion, decimal? IndicacionAntes = null);

/// <summary>Una carga de excentricidad: Lecturas = indicaciones por posición (1 centro, 2 a 5 esquinas); null = casilla vacía o ilegible.</summary>
public record GrupoExcentricidadLeidoDto(decimal? Carga, List<decimal?> Lecturas);

/// <summary>FormaPlato: rectangular | circular | triangular, o null si no se marcó. Unidad en que se escribieron las cargas (mg | g | kg | t), o null.</summary>
public record EnsayosLeidosDto(string? Patron, string? FormaPlato, List<CargaPesajeLeidaDto> Pesaje, List<GrupoExcentricidadLeidoDto> Excentricidad, string? Unidad = null);

/// <summary>Lo leído y saneado. Legibilidad: BUENA | REGULAR | MALA. Avisos = valores descartados o dudosos, para que el técnico los revise.</summary>
public record ContenidoInformeFisicoDto(string Legibilidad, VariablesLeidasDto Variables, EnsayosLeidosDto Ensayos, string? Observaciones, List<string> Avisos);

/// <summary>Una lectura guardada. Vigente = false si la foto del informe se volvió a tomar después de leerla (hay que leerla de nuevo). LeidoEn en hora de Lima.</summary>
public record LecturaInformeFisicoDto(long IdLectura, DateTime? LeidoEn, int Hojas, bool Vigente, ContenidoInformeFisicoDto Contenido);

/// <summary>Las hojas válidas del informe a mano del equipo (rutas del almacenamiento) e IdEvidencia = la hoja 1.</summary>
public record HojasInformeFisicoDto(long IdEvidencia, IReadOnlyList<string> Rutas);

/// <summary>Lo guardado en BD (JSON) antes de interpretarlo.</summary>
public record LecturaGuardadaInformeFisicoDto(long IdLectura, DateTime? LeidoEn, int Hojas, bool Vigente, string Datos);

/// <summary>Respuesta de la IA: Contenido sin sanear, o Error (la IA no está, falló o la imagen no es el informe).</summary>
public record ResultadoLecturaInformeIa(ContenidoInformeFisicoDto? Contenido, string? Error, string? Motor);
