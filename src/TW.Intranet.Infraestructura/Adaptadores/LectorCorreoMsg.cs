using System.Buffers.Binary;
using System.Text;

namespace TW.Intranet.Infraestructura.Adaptadores;

/// <summary>
/// #4516 — Lee un correo de Outlook (.msg) sin librerías externas. El .msg es un archivo compuesto OLE (CFB): sectores encadenados por
/// una FAT, un directorio de entradas y un mini-stream para los flujos chicos. Cada propiedad del mensaje es un flujo
/// "__substg1.0_PPPPTTTT" (PPPP = propiedad, TTTT = tipo: 001F texto UTF-16, 001E texto de 8 bits, 0102 binario).
/// Solo se leen las propiedades del mensaje principal (hijos directos de la raíz), no las de los adjuntos.
/// Devuelve null si el archivo no tiene la estructura esperada (el llamador usa entonces la extracción de texto aproximada).
/// </summary>
internal static class LectorCorreoMsg
{
    public record CorreoMsg(string? De, string? CorreoDe, string? Para, string? Asunto, string? Cuerpo, string? CuerpoHtml);

    private const uint FinCadena = 0xFFFFFFFE;
    private const uint SectorLibre = 0xFFFFFFFF;
    private const int MaximoSectores = 1 << 20;

    private record Entrada(string Nombre, byte Tipo, uint Izquierda, uint Derecha, uint Hijo, uint Inicio, long Tamano);

    public static CorreoMsg? Leer(byte[] d)
    {
        try { return LeerInterno(d); }
        catch (Exception ex) when (ex is IndexOutOfRangeException or ArgumentException or OverflowException or InvalidDataException)
        {
            return null;
        }
    }

    private static CorreoMsg? LeerInterno(byte[] d)
    {
        ReadOnlySpan<byte> firma = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
        if (d.Length < 512 || !d.AsSpan(0, 8).SequenceEqual(firma)) return null;

        int desplazamiento = BinaryPrimitives.ReadUInt16LittleEndian(d.AsSpan(0x1E));
        if (desplazamiento is not (9 or 12)) return null;
        var tamSector = 1 << desplazamiento;
        var tamMini   = 1 << BinaryPrimitives.ReadUInt16LittleEndian(d.AsSpan(0x20));
        var dirInicio     = U32(d, 0x30);
        var corteMini     = U32(d, 0x38);
        var miniFatInicio = U32(d, 0x3C);
        var difatInicio   = U32(d, 0x44);
        var nDifat        = U32(d, 0x48);
        if (tamMini is <= 0 or > 4096) return null;

        // 1. Sectores de la FAT: 109 en la cabecera y el resto en la cadena DIFAT
        var sectoresFat = new List<uint>();
        for (var k = 0; k < 109; k++)
        {
            var s = U32(d, 0x4C + k * 4);
            if (s == SectorLibre || s == FinCadena) break;
            sectoresFat.Add(s);
        }
        var porSector = tamSector / 4;
        var sid = difatInicio;
        for (var k = 0; k < nDifat && sid != FinCadena && sid != SectorLibre && k < 10_000; k++)
        {
            var o = Desplazamiento(sid, tamSector, d.Length);
            for (var e = 0; e < porSector - 1; e++)
            {
                var s = U32(d, o + e * 4);
                if (s != SectorLibre && s != FinCadena) sectoresFat.Add(s);
            }
            sid = U32(d, o + (porSector - 1) * 4);
        }
        if (sectoresFat.Count == 0 || sectoresFat.Count * porSector > MaximoSectores) return null;

        var fat = new uint[sectoresFat.Count * porSector];
        for (var k = 0; k < sectoresFat.Count; k++)
        {
            var o = Desplazamiento(sectoresFat[k], tamSector, d.Length);
            for (var e = 0; e < porSector; e++) fat[k * porSector + e] = U32(d, o + e * 4);
        }

        byte[] LeerCadena(uint inicio, long tope)
        {
            using var ms = new MemoryStream();
            var actual = inicio;
            for (var pasos = 0; actual != FinCadena && actual != SectorLibre && pasos < fat.Length && ms.Length < tope; pasos++)
            {
                if (actual >= fat.Length) break;
                var o = Desplazamiento(actual, tamSector, d.Length);
                ms.Write(d, o, Math.Min(tamSector, d.Length - o));
                actual = fat[actual];
            }
            return ms.ToArray();
        }

        // 2. Directorio (entradas de 128 bytes)
        var dir = LeerCadena(dirInicio, 64L * 1024 * 1024);
        var entradas = new List<Entrada>(dir.Length / 128);
        for (var o = 0; o + 128 <= dir.Length; o += 128)
        {
            int largoNombre = BinaryPrimitives.ReadUInt16LittleEndian(dir.AsSpan(o + 0x40));
            var nombre = largoNombre is >= 2 and <= 64 ? Encoding.Unicode.GetString(dir, o, largoNombre - 2) : "";
            entradas.Add(new Entrada(nombre, dir[o + 0x42], U32(dir, o + 0x44), U32(dir, o + 0x48), U32(dir, o + 0x4C),
                                     U32(dir, o + 0x74), U32(dir, o + 0x78)));
        }
        if (entradas.Count == 0 || entradas[0].Tipo != 5) return null;
        var raiz = entradas[0];

        // 3. Mini-stream (flujos de menos de corteMini bytes) y su mini-FAT
        var miniStream = LeerCadena(raiz.Inicio, raiz.Tamano);
        var miniFatBytes = miniFatInicio is FinCadena or SectorLibre ? Array.Empty<byte>() : LeerCadena(miniFatInicio, 64L * 1024 * 1024);
        var miniFat = new uint[miniFatBytes.Length / 4];
        for (var k = 0; k < miniFat.Length; k++) miniFat[k] = U32(miniFatBytes, k * 4);

        byte[] LeerFlujo(Entrada e)
        {
            if (e.Tamano <= 0) return [];
            if (e.Tamano >= corteMini) return Recortar(LeerCadena(e.Inicio, e.Tamano), e.Tamano);
            using var ms = new MemoryStream();
            var actual = e.Inicio;
            for (var pasos = 0; actual != FinCadena && actual != SectorLibre && pasos < miniFat.Length && ms.Length < e.Tamano; pasos++)
            {
                var o = (long)actual * tamMini;
                if (actual >= miniFat.Length || o + tamMini > miniStream.Length) break;
                ms.Write(miniStream, (int)o, tamMini);
                actual = miniFat[actual];
            }
            return Recortar(ms.ToArray(), e.Tamano);
        }

        // 4. Hijos directos de la raíz (árbol por izquierda/derecha a partir del hijo de la raíz)
        var propiedades = new Dictionary<string, Entrada>(StringComparer.OrdinalIgnoreCase);
        var pila = new Stack<uint>();
        var vistos = new HashSet<uint>();
        if (raiz.Hijo < entradas.Count) pila.Push(raiz.Hijo);
        while (pila.Count > 0)
        {
            var i = pila.Pop();
            if (i >= entradas.Count || !vistos.Add(i)) continue;
            var e = entradas[(int)i];
            if (e.Tipo == 2 && e.Nombre.StartsWith("__substg1.0_", StringComparison.OrdinalIgnoreCase)) propiedades.TryAdd(e.Nombre[12..], e);
            if (e.Izquierda < entradas.Count) pila.Push(e.Izquierda);
            if (e.Derecha < entradas.Count) pila.Push(e.Derecha);
        }

        string? Texto(string propiedad)
        {
            if (propiedades.TryGetValue(propiedad + "001F", out var u)) return Limpiar(Encoding.Unicode.GetString(LeerFlujo(u)));
            if (propiedades.TryGetValue(propiedad + "001E", out var a)) return Limpiar(Encoding.Latin1.GetString(LeerFlujo(a)));
            return null;
        }

        string? html = null;
        if (propiedades.TryGetValue("10130102", out var h))
        {
            var bytes = LeerFlujo(h);
            try { html = new UTF8Encoding(false, true).GetString(bytes); }
            catch (DecoderFallbackException) { html = Encoding.Latin1.GetString(bytes); }
            html = Limpiar(html);
        }

        var correo = new CorreoMsg(Texto("0C1A"), Texto("5D01") ?? Texto("0C1F"), Texto("0E04"), Texto("0037"), Texto("1000"), html);
        return correo.Cuerpo is null && correo.CuerpoHtml is null && correo.Asunto is null ? null : correo;
    }

    private static uint U32(byte[] b, int o) => BinaryPrimitives.ReadUInt32LittleEndian(b.AsSpan(o, 4));

    private static int Desplazamiento(uint sid, int tamSector, int largo)
    {
        var o = ((long)sid + 1) * tamSector;
        if (o < 0 || o >= largo) throw new InvalidDataException("Sector fuera del archivo.");
        return (int)o;
    }

    private static byte[] Recortar(byte[] b, long tamano) => b.Length > tamano ? b[..(int)tamano] : b;

    private static string? Limpiar(string s)
    {
        s = s.Replace("\0", "").Trim();
        return s.Length == 0 ? null : s;
    }
}
