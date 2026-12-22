using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    // The engine lives only in the armed helper. Pixels go directly into WinRT memory.
    internal static class ReadText
    {
        static OcrEngine engine;
        static string language;
        static OcrEngine Engine(string tag)
        {
            if (engine != null && language == tag) return engine;
            var installed = OcrEngine.AvailableRecognizerLanguages;
            var chosen = installed.FirstOrDefault(x => tag.Equals(x.LanguageTag, StringComparison.OrdinalIgnoreCase));
            if (chosen == null && tag.Length == 2)
                chosen = installed.FirstOrDefault(x => x.LanguageTag.StartsWith(tag+"-", StringComparison.OrdinalIgnoreCase));
            var candidate = tag == "auto" ? OcrEngine.TryCreateFromUserProfileLanguages() :
                chosen == null ? null : OcrEngine.TryCreateFromLanguage(chosen);
            if (candidate == null)
                throw new Exception("OCR language unavailable. Installed languages: " +
                    string.Join(", ", installed.Select(x => x.LanguageTag)));
            language = tag;
            return engine = candidate;
        }

        internal sealed class Reading
        {
            public string language;
            public object bounds;
            public List<object> lines;
            public bool partial;
        }
        public static Reading Read(Bitmap image, Rectangle bounds, Map a, bool exact=false,long deadline=long.MaxValue)
        {
            var reader = Engine(Opt.Str(a,"language","auto"));
            string match = Opt.Str(a,"title","");
            int limit = Opt.Num(a,"limit",1,200,60);
            int w,h;
            var recognized = Recognize(image,reader,Opt.Num(a,"max",128,4096,4096),deadline,out w,out h);
            var lines = new List<object>();
            bool more = false;
            foreach (var line in recognized.Lines)
            {
                if (line.Words.Count == 0 || (exact ?
                    !String.Equals(line.Text,match,StringComparison.OrdinalIgnoreCase) :
                    line.Text.IndexOf(match,StringComparison.OrdinalIgnoreCase) < 0)) continue;
                int start=line.Text.IndexOf(match,StringComparison.OrdinalIgnoreCase), cursor=0;
                var words=new List<OcrWord>();
                foreach(var word in line.Words)
                {
                    if(match.Length==0 || exact)
                    {
                        if(word.BoundingRect.Width>0 && word.BoundingRect.Height>0) words.Add(word);
                        continue;
                    }
                    if(cursor>=start+match.Length) break;
                    int pos=line.Text.IndexOf(word.Text,cursor,StringComparison.OrdinalIgnoreCase);
                    if(pos<0) { words.Clear(); break; }
                    cursor=pos+word.Text.Length;
                    if(cursor>start && pos<start+match.Length &&
                        word.BoundingRect.Width>0 && word.BoundingRect.Height>0) words.Add(word);
                }
                if(words.Count==0) continue;
                var r=Span(words,bounds,w,h);
                if(r.Width<=0 || r.Height<=0) continue;
                if (lines.Count == limit) { more=true; break; }
                lines.Add(new {text=line.Text, x=r.X+r.Width/2, y=r.Y+r.Height/2, bounds=Desktop.Box(r)});
            }
            return new Reading {language=reader.RecognizerLanguage.LanguageTag,bounds=Desktop.Box(bounds),lines=lines,partial=more};
        }

        // Every run of words that contains the text, at full resolution. Runs
        // that equal the text come before longer words that only contain it.
        // Use single spaces between the words of text.
        internal static List<Capture.Spot> Find(Bitmap image,Rectangle bounds,string text)
        {
            int w,h,exact=0;
            var recognized=Recognize(image,Engine("auto"),int.MaxValue,long.MaxValue,out w,out h);
            var spots=new List<Capture.Spot>();
            foreach(var row in recognized.Lines)
            {
                var words=row.Words.Where(word=>word.BoundingRect.Width>0 && word.BoundingRect.Height>0).ToArray();
                var names=words.Select(word=>word.Text).ToArray();
                string line=string.Join(" ",names);
                int first=0,start=0,claimed=-1;
                for(int at=0;(at=line.IndexOf(text,at,StringComparison.OrdinalIgnoreCase))>=0;at+=text.Length)
                {
                    // start is the offset of word first within the joined line.
                    while(start+names[first].Length<=at) start+=names[first++].Length+1;
                    int last=first;
                    for(int end=start+names[last].Length;end<at+text.Length;end+=names[last].Length+1) last++;
                    // Repeats inside one run, such as "a" in "banana", are one place.
                    if(last==claimed) continue;
                    claimed=last;
                    var r=Span(words.Skip(first).Take(last-first+1),bounds,w,h);
                    if(r.Width<=0 || r.Height<=0) continue;
                    string found=string.Join(" ",names,first,last-first+1);
                    spots.Insert(string.Equals(found,text,StringComparison.OrdinalIgnoreCase) ? exact++ : spots.Count,
                        new Capture.Spot {Text=found,X=r.X+r.Width/2,Y=r.Y+r.Height/2,Box=r});
                }
            }
            return spots;
        }

        // Screen bounds of recognized words, clipped to the source image.
        static Rectangle Span(IEnumerable<OcrWord> words,Rectangle bounds,int w,int h)
        {
            double sx=bounds.Width/(double)w, sy=bounds.Height/(double)h;
            return Rectangle.FromLTRB(
                bounds.X+Math.Max(0,(int)Math.Floor(words.Min(word=>word.BoundingRect.Left)*sx)),
                bounds.Y+Math.Max(0,(int)Math.Floor(words.Min(word=>word.BoundingRect.Top)*sy)),
                bounds.X+Math.Min(bounds.Width,(int)Math.Ceiling(words.Max(word=>word.BoundingRect.Right)*sx)),
                bounds.Y+Math.Min(bounds.Height,(int)Math.Ceiling(words.Max(word=>word.BoundingRect.Bottom)*sy)));
        }

        static byte[] Pixels(Bitmap image)
        {
            int w=image.Width,h=image.Height;
            var pixels=new byte[checked(w*h*4)];
            // GDI+ expands 24-bit pixels here. A same-size redraw is not needed.
            var data=image.LockBits(new Rectangle(0,0,w,h),ImageLockMode.ReadOnly,PixelFormat.Format32bppRgb);
            try
            {
                if(data.Stride==w*4) Marshal.Copy(data.Scan0,pixels,0,pixels.Length);
                else for(int row=0;row<h;row++)
                    Marshal.Copy(IntPtr.Add(data.Scan0,row*data.Stride),pixels,row*w*4,w*4);
            }
            finally { image.UnlockBits(data); }
            return pixels;
        }

        static OcrResult Recognize(Bitmap image,OcrEngine reader,int max,long deadline,out int w,out int h)
        {
            max = Math.Min((int)OcrEngine.MaxImageDimension,max);
            double ratio = Math.Min(1, max / (double)Math.Max(image.Width,image.Height));
            w = Math.Max(1,(int)Math.Round(image.Width * ratio));
            h = Math.Max(1,(int)Math.Round(image.Height * ratio));
            if (w < 16 || h < 16) throw new Exception("OCR region too small. Increase the crop padding.");
            byte[] pixels;
            if (w == image.Width && h == image.Height) pixels = Pixels(image);
            else using (var rgb = new Bitmap(w,h,PixelFormat.Format32bppRgb))
            {
                using (var graphics=Graphics.FromImage(rgb)) graphics.DrawImage(image,new Rectangle(0,0,w,h));
                pixels = Pixels(rgb);
            }
            Session.Check();
            OcrResult recognized;
            var input=SoftwareBitmap.CreateCopyFromBuffer(WinRt.Buffer(pixels),BitmapPixelFormat.Bgra8,w,h,BitmapAlphaMode.Ignore);
            Task<OcrResult> pending=null;
            try
            {
                if(Session.UiTime>=deadline) throw new TimeoutException("OCR deadline reached.");
                pending=reader.RecognizeAsync(input).TaskFor();
                while(!pending.IsCompleted)
                {
                    Session.Check();
                    Session.CheckDisplay();
                    long left=deadline-Session.UiTime;
                    if(left<=0) throw new TimeoutException("OCR deadline reached.");
                    try { pending.Wait((int)Math.Min(25L,left)); }
                    catch(AggregateException) { break; } // GetAwaiter unwraps the original failure.
                }
                recognized=pending.GetAwaiter().GetResult();
            }
            finally
            {
                if(pending==null || pending.IsCompleted) input.Dispose();
                else
                {
                    // WinRT still owns the pixels when Stop or the deadline wins.
                    engine=null;
                    pending.ContinueWith(t=>{ if(t.IsFaulted) t.Exception.Handle(e=>true); input.Dispose(); },
                        TaskScheduler.Default);
                }
            }
            Session.Check();
            return recognized;
        }
    }
}
