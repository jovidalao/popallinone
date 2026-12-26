using System.Buffers.Binary;
using System.IO.Compression;

namespace PopAllInOne.Tests;

/// Reads and writes PNG files where there is no Windows: 8 bits a channel, with or without opacity.
public static class TestPng
{
    public static void Use() => (Pixels.ToPng, Pixels.Decode) = (Write, Read);

    public static Pixels ReadFile(string path) => Read(File.ReadAllBytes(path));

    private static byte[] Write(Pixels picture)
    {
        using var body = new MemoryStream();
        using (var zip = new ZLibStream(body, CompressionLevel.Fastest, leaveOpen: true))
            for (var y = 0; y < picture.Height; y++)
            {
                var row = picture.Row(y).ToArray();
                for (var i = 0; i < row.Length; i += 4) (row[i], row[i + 2]) = (row[i + 2], row[i]);
                zip.WriteByte(0);
                zip.Write(row);
            }
        using var file = new MemoryStream();
        file.Write([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
        void Chunk(string name, byte[] data)
        {
            byte[] all = [.. System.Text.Encoding.ASCII.GetBytes(name), .. data];
            var number = new byte[4];
            BinaryPrimitives.WriteInt32BigEndian(number, data.Length);
            file.Write(number);
            file.Write(all);
            BinaryPrimitives.WriteUInt32BigEndian(number, Crc(all));
            file.Write(number);
        }
        var head = new byte[13];
        BinaryPrimitives.WriteInt32BigEndian(head, picture.Width);
        BinaryPrimitives.WriteInt32BigEndian(head.AsSpan(4), picture.Height);
        (head[8], head[9]) = (8, 6);
        Chunk("IHDR", head);
        Chunk("IDAT", body.ToArray());
        Chunk("IEND", []);
        return file.ToArray();
    }

    private static uint Crc(byte[] data)
    {
        var crc = 0xFFFFFFFF;
        foreach (var b in data)
        {
            crc ^= b;
            for (var i = 0; i < 8; i++) crc = (crc & 1) != 0 ? crc >> 1 ^ 0xEDB88320 : crc >> 1;
        }
        return ~crc;
    }

    private static Pixels Read(byte[] file)
    {
        var size = Pixels.SizeOfPng(file);
        if (size.IsEmpty || file[24] != 8 || file[25] is not (2 or 6) || file[28] != 0) throw new InvalidDataException("a kind of PNG that these tests do not read");
        using var body = new MemoryStream();
        for (var at = 8; at < file.Length;)
        {
            var length = BinaryPrimitives.ReadInt32BigEndian(file.AsSpan(at));
            if (file.AsSpan(at + 4, 4).SequenceEqual("IDAT"u8)) body.Write(file, at + 8, length);
            at += length + 12;
        }
        body.Position = 0;
        using var zip = new ZLibStream(body, CompressionMode.Decompress);
        var step = file[25] == 6 ? 4 : 3;
        var (row, above, picture) = (new byte[size.Width * step], new byte[size.Width * step], new Pixels(size.Width, size.Height));
        for (var y = 0; y < size.Height; y++)
        {
            var filter = zip.ReadByte();
            zip.ReadExactly(row);
            for (var i = 0; i < row.Length; i++)
            {
                int left = i >= step ? row[i - step] : 0, up = above[i], corner = i >= step ? above[i - step] : 0;
                int a = Math.Abs(up - corner), b = Math.Abs(left - corner), c = Math.Abs(left + up - 2 * corner);
                row[i] += (byte)(filter switch { 1 => left, 2 => up, 3 => (left + up) / 2, 4 => a <= b && a <= c ? left : b <= c ? up : corner, _ => 0 });
            }
            var to = picture.Row(y);
            for (var x = 0; x < size.Width; x++) (to[x * 4], to[x * 4 + 1], to[x * 4 + 2], to[x * 4 + 3]) = (row[x * step + 2], row[x * step + 1], row[x * step], step == 4 ? row[x * step + 3] : (byte)255);
            row.CopyTo(above, 0);
        }
        return picture;
    }
}
