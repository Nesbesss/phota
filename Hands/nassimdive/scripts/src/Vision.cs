// build.ps1 includes every .cs file. Only build-vision.ps1 needs this entry point.
#if NASSIMDIVE_VISION
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;

namespace Nassimdive
{
    // One-shot stdin JPEG / stdout JSON, or a bounded stream of independent frames.
    internal static class Vision
    {
        // Compare ink and background within a recognized line. This is an
        // optional ambiguity check for repeated row actions, never a test of
        // whether an input is authorized. Ignore JPEG extrema at the edges.
        static int Spread(byte[] pixels, int width, int x, int y, int right, int bottom)
        {
            var levels = new int[256];
            int total = 0;
            for (int j = y; j < bottom; ++j)
            {
                int offset = (j * width + x) * 4;
                for (int i = x; i < right; ++i, offset += 4)
                {
                    int value = (19 * pixels[offset] + 183 * pixels[offset + 1] + 54 * pixels[offset + 2]) >> 8;
                    ++levels[value];
                    ++total;
                }
            }
            int low = 0, high = 255, trim = total / 12;
            while (low < 255 && (trim -= levels[low]) >= 0) ++low;
            trim = total / 12;
            while (high > 0 && (trim -= levels[high]) >= 0) --high;
            return Math.Max(0, high - low);
        }

        static bool Valid(int width, int height, int length)
        {
            return width >= 16 && height >= 16 && width <= 4096 && height <= 4096 &&
                length >= 32 && length <= 7000000;
        }

        static string Recognize(OcrEngine reader, byte[] jpeg, int width, int height, bool spread, bool nativeSpread)
        {
            using (var stream = new InMemoryRandomAccessStream())
            {
                stream.WriteAsync(WinRt.Buffer(jpeg)).TaskFor().GetAwaiter().GetResult();
                stream.Seek(0);
                var decoder = BitmapDecoder.CreateAsync(BitmapDecoder.JpegDecoderId, stream)
                    .TaskFor().GetAwaiter().GetResult();
                if (decoder.PixelWidth != width || decoder.PixelHeight != height) return null;

                // Enlarge small UI text after the controller downscales a client shot.
                int edge = Math.Max(width, height);
                double scale = Math.Min(OcrEngine.MaxImageDimension, Math.Max(edge, Math.Min(2400, edge * 2))) / (double)edge;
                if (nativeSpread) scale = Math.Min(1.0, scale);
                var transform = new BitmapTransform {
                    ScaledWidth = (uint)Math.Round(width * scale),
                    ScaledHeight = (uint)Math.Round(height * scale),
                    InterpolationMode = BitmapInterpolationMode.Cubic
                };
                using (var bitmap = decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8,
                    BitmapAlphaMode.Ignore, transform, ExifOrientationMode.IgnoreExifOrientation,
                    ColorManagementMode.DoNotColorManage).TaskFor().GetAwaiter().GetResult())
                {
                    var result = reader.RecognizeAsync(bitmap).TaskFor().GetAwaiter().GetResult();
                    double sx = width / (double)bitmap.PixelWidth, sy = height / (double)bitmap.PixelHeight;
                    byte[] pixels = null;
                    if (spread)
                    {
                        var data = decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8,
                            BitmapAlphaMode.Ignore, new BitmapTransform(), ExifOrientationMode.IgnoreExifOrientation,
                            ColorManagementMode.DoNotColorManage).TaskFor().GetAwaiter().GetResult();
                        pixels = data.DetachPixelData();
                        if (pixels.Length != 4 * width * height) return null;
                    }
                    var rows = new List<object>();
                    foreach (var line in result.Lines)
                    {
                        if (line.Words.Count == 0 || String.IsNullOrWhiteSpace(line.Text)) continue;
                        // As in ReadText, enclose every word. Use shot-relative top left,
                        // never desktop coordinates or the center of a clickable target.
                        if (rows.Count >= 200) break;
                        var words=line.Words.Where(w=>w.BoundingRect.Width>0 && w.BoundingRect.Height>0).ToArray();
                        if(words.Length==0) continue;
                        int x = Math.Max(0, (int)Math.Floor(words.Min(w => w.BoundingRect.Left) * sx));
                        int y = Math.Max(0, (int)Math.Floor(words.Min(w => w.BoundingRect.Top) * sy));
                        int right = Math.Min(width, (int)Math.Ceiling(words.Max(w => w.BoundingRect.Right) * sx));
                        int bottom = Math.Min(height, (int)Math.Ceiling(words.Max(w => w.BoundingRect.Bottom) * sy));
                        if (x >= right || y >= bottom) continue;
                        if (pixels == null)
                            rows.Add(new { type = "Text", name = line.Text, x, y, w = right - x, h = bottom - y });
                        else
                            rows.Add(new { type = "Text", name = line.Text, x, y, w = right - x, h = bottom - y,
                                spread = Spread(pixels, width, x, y, right, bottom) });
                    }
                    if (rows.Count == 0) return null;
                    return new JavaScriptSerializer().Serialize(new { rows, language = reader.RecognizerLanguage.LanguageTag });
                }
            }
        }

        // Protocol SV01: little-endian uint32 id, width, height, length, mode,
        // then JPEG. Reply: id, byte length, UTF-8 JSON (zero bytes on OCR failure).
        // Only the recognizer survives a request. No capture or desktop session.
        static int Serve(BinaryReader input, OcrEngine reader)
        {
            const int idleMs = 15000;
            using (var idle = new System.Threading.Timer(_ => Environment.Exit(0), null, idleMs, -1))
            using (var output = new BinaryWriter(Console.OpenStandardOutput()))
            {
                output.Write(Encoding.ASCII.GetBytes("SV01"));
                output.Flush();
                for (;;)
                {
                    var header = input.ReadBytes(20);
                    if (header.Length == 0) return 0;
                    if (header.Length != 20) return 1;
                    uint id = BitConverter.ToUInt32(header, 0);
                    int width = BitConverter.ToInt32(header, 4), height = BitConverter.ToInt32(header, 8);
                    int length = BitConverter.ToInt32(header, 12), mode = BitConverter.ToInt32(header, 16);
                    if (id == 0 || !Valid(width, height, length) || mode < 0 || mode > 2) return 1;
                    var jpeg = input.ReadBytes(length);
                    if (jpeg.Length != length) return 1;
                    idle.Change(-1, -1);
                    byte[] bytes = null;
                    try
                    {
                        string json = Recognize(reader, jpeg, width, height, mode != 0, mode == 2);
                        if (json != null) bytes = Encoding.UTF8.GetBytes(json);
                    }
                    catch (Exception) { /* Reject this frame. The next request has a fresh decoder. */ }
                    int count = bytes != null && bytes.Length <= 1024 * 1024 ? bytes.Length : 0;
                    output.Write(id);
                    output.Write(count);
                    if (count != 0) output.Write(bytes);
                    output.Flush();
                    idle.Change(idleMs, -1);
                }
            }
        }

        static int Main(string[] args)
        {
            try
            {
                using (var input = new BinaryReader(Console.OpenStandardInput()))
                {
                    bool worker = args.Length == 1 && args[0] == "--worker";
                    int width = worker ? 0 : int.Parse(args[0]), height = worker ? 0 : int.Parse(args[1]);
                    int length = worker ? 0 : int.Parse(args[2]);
                    if (!worker && !Valid(width, height, length)) return 1;
                    var reader = OcrEngine.TryCreateFromUserProfileLanguages();
                    if (reader == null) return 1;
                    if (worker) return Serve(input, reader);

                    var jpeg = input.ReadBytes(length);
                    if (jpeg.Length != length) return 1;
                    bool nativeSpread = args.Length == 4 && args[3] == "native-spread";
                    bool spread = nativeSpread || args.Length == 4 && args[3] == "spread";
                    var json = Recognize(reader, jpeg, width, height, spread, nativeSpread);
                    if (json == null) return 1;
                    Console.OutputEncoding = new UTF8Encoding(false);
                    Console.Write(json);
                    return 0;
                }
            }
            catch (Exception) { return 1; }
        }
    }
}
#endif
