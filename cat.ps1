# Meo khinh doi - desktop pet overlay cho Windows (PowerShell + WinForms + System.Drawing)
#
#   cat.bat                    chay that (double-click)
#   cat.bat --demo             hanh vi va thoai chay nhanh
#   cat.bat --png out.png      ve cac tu the ra anh roi thoat
#
# File nay PHAI luu UTF-8 co BOM (de PowerShell 5.1 doc dung tieng Viet).
# Phan ve meo (GDI+) va goi Win32 viet bang C# nho trong Add-Type cho nhe CPU;
# may trang thai, thoai, chuot viet bang PowerShell.
# CHUA KIEM CHUNG tren Windows that - xem README.

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Net.Http
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

$csharp = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

// ---------------------------------------------------------------- cua so overlay
public class CatForm : Form
{
    const int WS_EX_TOPMOST = 0x8, WS_EX_TOOLWINDOW = 0x80, WS_EX_LAYERED = 0x80000, WS_EX_NOACTIVATE = 0x08000000;
    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            // layered (anh theo tung pixel) + khong hien alt-tab + khong cuop focus
            cp.ExStyle |= WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST;
            return cp;
        }
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0021) { m.Result = (IntPtr)3; return; }   // WM_MOUSEACTIVATE -> MA_NOACTIVATE
        base.WndProc(ref m);
    }
}

public class WinInfo
{
    public long Id; public int Left, Top, Width, Height; public string Title;
}

public static class Native
{
    [StructLayout(LayoutKind.Sequential)] struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx, cy; }
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    struct BLENDFUNCTION { public byte BlendOp, BlendFlags, SourceConstantAlpha, AlphaFormat; }
    delegate bool EnumProc(IntPtr h, IntPtr lp);

    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    [DllImport("user32.dll")]
    static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr hdcDst, ref POINT pptDst, ref SIZE psize,
        IntPtr hdcSrc, ref POINT pptSrc, int crKey, ref BLENDFUNCTION pblend, int dwFlags);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int idx);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int idx, int v);
    [DllImport("user32.dll")]
    static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr lp);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out RECT r, int size);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int v, int size);

    public static void DpiAware() { try { SetProcessDPIAware(); } catch (Exception) { } }

    // Dat anh (32bpp ARGB) len cua so layered va dich cua so toi (x, y) trong 1 lan goi.
    public static void Present(IntPtr hwnd, Bitmap bmp, int x, int y)
    {
        IntPtr screenDc = GetDC(IntPtr.Zero);
        IntPtr memDc = CreateCompatibleDC(screenDc);
        IntPtr hBmp = IntPtr.Zero, old = IntPtr.Zero;
        try
        {
            hBmp = bmp.GetHbitmap(Color.FromArgb(0));
            old = SelectObject(memDc, hBmp);
            SIZE size = new SIZE(); size.cx = bmp.Width; size.cy = bmp.Height;
            POINT src = new POINT();
            POINT dst = new POINT(); dst.X = x; dst.Y = y;
            BLENDFUNCTION bf = new BLENDFUNCTION();
            bf.BlendOp = 0; bf.BlendFlags = 0; bf.SourceConstantAlpha = 255; bf.AlphaFormat = 1; // AC_SRC_OVER, AC_SRC_ALPHA
            UpdateLayeredWindow(hwnd, screenDc, ref dst, ref size, memDc, ref src, 0, ref bf, 2); // ULW_ALPHA
        }
        finally
        {
            if (old != IntPtr.Zero) SelectObject(memDc, old);
            if (hBmp != IntPtr.Zero) DeleteObject(hBmp);
            DeleteDC(memDc);
            ReleaseDC(IntPtr.Zero, screenDc);
        }
    }

    // Click-through: bat/tat WS_EX_TRANSPARENT (chuot xuyen xuong cua so ben duoi).
    public static void SetClickThrough(IntPtr hwnd, bool on)
    {
        int ex = GetWindowLong(hwnd, -20);
        int want = on ? (ex | 0x20) : (ex & ~0x20);
        if (want != ex) SetWindowLong(hwnd, -20, want);
    }

    public static void KeepOnTop(IntPtr hwnd)
    {
        // HWND_TOPMOST = -1; SWP_NOSIZE|NOMOVE|NOACTIVATE
        SetWindowPos(hwnd, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);
    }

    static string TextOf(IntPtr h)
    {
        StringBuilder sb = new StringBuilder(256);
        GetWindowText(h, sb, 256);
        return sb.ToString();
    }

    public static string ForegroundTitle(IntPtr self)
    {
        IntPtr h = GetForegroundWindow();
        if (h == IntPtr.Zero || h == self) return "";
        return TextOf(h);
    }

    // Liet ke cua so thuong dang hien (de meo nhay len mep tren). Tra ve vi tri khung nhin thay duoc.
    public static List<WinInfo> GetWindows(IntPtr self)
    {
        List<WinInfo> list = new List<WinInfo>();
        EnumWindows(delegate (IntPtr h, IntPtr lp)
        {
            if (h == self || !IsWindowVisible(h) || IsIconic(h)) return true;
            if (GetWindow(h, 4) != IntPtr.Zero) return true;                       // GW_OWNER: bo cua so con/dialog
            if ((GetWindowLong(h, -20) & 0x80) != 0) return true;                  // WS_EX_TOOLWINDOW
            int cloaked = 0;
            if (DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true; // UWP an
            string title = TextOf(h);
            if (title.Length == 0) return true;
            StringBuilder cn = new StringBuilder(64);
            GetClassName(h, cn, 64);
            string cls = cn.ToString();
            if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd" || cls == "Shell_SecondaryTrayWnd") return true;
            RECT r;
            // DWMWA_EXTENDED_FRAME_BOUNDS = 9 (khong tinh vien bong do), loi thi dung GetWindowRect
            if (DwmGetWindowAttribute(h, 9, out r, Marshal.SizeOf(typeof(RECT))) != 0) GetWindowRect(h, out r);
            WinInfo w = new WinInfo();
            w.Id = h.ToInt64(); w.Left = r.Left; w.Top = r.Top;
            w.Width = r.Right - r.Left; w.Height = r.Bottom - r.Top; w.Title = title;
            if (w.Width >= 200 && w.Height >= 100) list.Add(w);
            return true;
        }, IntPtr.Zero);
        return list;
    }
}

// ---------------------------------------------------------------- mau long
public class Patch
{
    public Color C; public float X, Y, R;
    public Patch(Color c, float x, float y, float r) { C = c; X = x; Y = y; R = r; }
}

public class Pal
{
    public string Name;
    public bool Black;
    public Color Fur, Shade, Belly, Line, Inner, Leg, Tail, Eye, Stripe, Iris;   // Color.Empty = khong co
    public Patch[] Body, Head;
}

// ---------------------------------------------------------------- ve meo (port tu ban cairo cua Linux)
public static class Art
{
    public const int WinW = 320, WinH = 240, FeetPad = 6;
    static readonly float PI = (float)Math.PI;
    const float HeadK = 1.2f;                // dau to hon than -> dang chibi
    public static float CatScale = 0.5f;     // kich thuoc meo so voi thiet ke goc (dat boi SetCatSize trong PowerShell)
    public static Pal[] Pals;
    static Font bubbleFont = new Font("Segoe UI", 14.5f, FontStyle.Regular, GraphicsUnit.Pixel);
    static Bitmap measureBmp = new Bitmap(1, 1);
    static Graphics measureG = Graphics.FromImage(measureBmp);

    static Color Hx(string s) { return ColorTranslator.FromHtml(s); }

    static Art()
    {
        Color orange = Hx("#f0953a"), blk = Hx("#34302f");
        Pal cam = new Pal(); cam.Name = "Cam";
        cam.Fur = Hx("#f6a850"); cam.Shade = Hx("#dc8630"); cam.Belly = Hx("#ffe6c4"); cam.Line = Hx("#6e3b18");
        cam.Inner = Hx("#ff9fb2"); cam.Leg = cam.Fur; cam.Tail = cam.Fur; cam.Stripe = cam.Shade; cam.Eye = Hx("#8fc43c");
        Pal den = new Pal(); den.Name = "Den"; den.Black = true;
        den.Fur = Hx("#3a3a44"); den.Shade = Hx("#2a2a32"); den.Belly = Hx("#50505c"); den.Line = Hx("#15151a");
        den.Inner = Hx("#d98aa0"); den.Leg = den.Fur; den.Tail = den.Fur; den.Stripe = Color.Empty;
        den.Eye = Hx("#ffc928");
        Pal xam = new Pal(); xam.Name = "Xam";
        xam.Fur = Hx("#a3acb6"); xam.Shade = Hx("#818a95"); xam.Belly = Hx("#dde3e8"); xam.Line = Hx("#40474f");
        xam.Inner = Hx("#f2a6b6"); xam.Leg = xam.Fur; xam.Tail = xam.Fur; xam.Stripe = xam.Shade; xam.Eye = Hx("#5fb4e0");
        Pal tam = new Pal(); tam.Name = "Tam the";
        tam.Fur = Hx("#fbf6ee"); tam.Shade = Hx("#e5dccf"); tam.Belly = Hx("#fffaf3"); tam.Line = Hx("#5c3d24");
        tam.Inner = Hx("#ffa5b5"); tam.Leg = tam.Fur; tam.Tail = orange; tam.Stripe = Color.Empty; tam.Eye = Hx("#d9a020");
        tam.Body = new Patch[] { new Patch(orange, .25f, .30f, .30f), new Patch(blk, .80f, .25f, .26f), new Patch(orange, .60f, .95f, .22f) };
        tam.Head = new Patch[] { new Patch(blk, .08f, .12f, .34f), new Patch(orange, .95f, .20f, .30f) };
        Pal vang = new Pal(); vang.Name = "Vang";
        vang.Fur = Hx("#f8d65c"); vang.Shade = Hx("#e2b73a"); vang.Belly = Hx("#fff4c9"); vang.Line = Hx("#6b4a12");
        vang.Inner = Hx("#ffa5b5"); vang.Leg = vang.Fur; vang.Tail = vang.Fur; vang.Stripe = vang.Shade; vang.Eye = Hx("#6cb04a");
        Pals = new Pal[] { cam, den, xam, tam, vang };
    }

    // ---- tien ich ve
    static PointF P(float x, float y) { return new PointF(x, y); }
    static GraphicsPath Ell(float x, float y, float rx, float ry)
    {
        GraphicsPath p = new GraphicsPath();
        p.AddEllipse(x - rx, y - ry, rx * 2, ry * 2);
        return p;
    }
    static GraphicsPath Poly(params PointF[] pts)
    {
        GraphicsPath p = new GraphicsPath();
        p.AddPolygon(pts);
        return p;
    }
    static Color A(Color c, double a) { return Color.FromArgb((int)(a * 255), c.R, c.G, c.B); }
    static void Fill(Graphics g, Color c, GraphicsPath p)
    {
        using (SolidBrush b = new SolidBrush(c)) g.FillPath(b, p);
    }
    static Pen MakePen(Color c, float w)
    {
        Pen pen = new Pen(c, w);
        pen.LineJoin = LineJoin.Round; pen.StartCap = LineCap.Round; pen.EndCap = LineCap.Round;
        return pen;
    }
    static void Stroke(Graphics g, Color c, float w, GraphicsPath p)
    {
        using (Pen pen = MakePen(c, w)) g.DrawPath(pen, p);
    }
    static void Line(Graphics g, Color c, float w, float x1, float y1, float x2, float y2)
    {
        using (Pen pen = MakePen(c, w)) g.DrawLine(pen, x1, y1, x2, y2);
    }
    static void Arc(Graphics g, Color c, float w, float cx, float cy, float r, double a1, double a2)
    {
        using (Pen pen = MakePen(c, w))
            g.DrawArc(pen, cx - r, cy - r, r * 2, r * 2, (float)(a1 * 180 / Math.PI), (float)((a2 - a1) * 180 / Math.PI));
    }
    static Color PawColor(Pal pal) { return pal.Black ? pal.Fur : pal.Belly; }

    // To long (mang mau cho tam the + do bong gradient) roi vien
    static void Shape(Graphics g, Pal pal, GraphicsPath p, Patch[] patches, Color fill, float lw)
    {
        Fill(g, fill.IsEmpty ? pal.Fur : fill, p);
        if (fill.IsEmpty)
        {
            RectangleF b = p.GetBounds();
            GraphicsState st = g.Save();
            g.SetClip(p, CombineMode.Intersect);
            if (patches != null)
                foreach (Patch pt in patches)
                    using (GraphicsPath e = Ell(b.X + pt.X * b.Width, b.Y + pt.Y * b.Height, pt.R * b.Width, pt.R * b.Height))
                        Fill(g, pt.C, e);
            // bong: sang o tren, toi dan xuong duoi -> co khoi
            if (b.Height > 1 && b.Width > 1)
                using (LinearGradientBrush gb = new LinearGradientBrush(b, Color.White, Color.Black, LinearGradientMode.Vertical))
                {
                    ColorBlend cb = new ColorBlend(3);
                    cb.Colors = new Color[] { A(Color.White, 0.20), A(Color.White, 0.0), A(pal.Shade, 0.55) };
                    cb.Positions = new float[] { 0f, 0.45f, 1f };
                    gb.InterpolationColors = cb;
                    g.FillRectangle(gb, b);
                }
            g.Restore(st);
        }
        Stroke(g, pal.Line, lw, p);
    }
    static void Shape(Graphics g, Pal pal, GraphicsPath p, Patch[] patches)
    {
        Shape(g, pal, p, patches, Color.Empty, 2.4f);
    }

    // Duoi / chan: net day bo tron co vien
    static void Tube(Graphics g, Pal pal, GraphicsPath p, float w, Color fill)
    {
        Stroke(g, pal.Line, w + 4.6f, p);
        Stroke(g, fill, w, p);
    }
    static GraphicsPath Seg(float x1, float y1, float x2, float y2)
    {
        GraphicsPath p = new GraphicsPath();
        p.AddLine(x1, y1, x2, y2);
        return p;
    }
    static GraphicsPath Bez(float x1, float y1, float c1x, float c1y, float c2x, float c2y, float x2, float y2)
    {
        GraphicsPath p = new GraphicsPath();
        p.AddBezier(x1, y1, c1x, c1y, c2x, c2y, x2, y2);
        return p;
    }
    static GraphicsPath Heart(float x, float y, float s)
    {
        GraphicsPath p = new GraphicsPath();
        p.AddBezier(x, y + s, x - 1.3f * s, y - 0.1f * s, x - 0.6f * s, y - 0.95f * s, x, y - 0.35f * s);
        p.AddBezier(x, y - 0.35f * s, x + 0.6f * s, y - 0.95f * s, x + 1.3f * s, y - 0.1f * s, x, y + s);
        p.CloseFigure();
        return p;
    }

    // ---- mat
    static Color Mul(Color c, double f)
    {
        return Color.FromArgb(c.A, (int)Math.Min(255, c.R * f), (int)Math.Min(255, c.G * f), (int)Math.Min(255, c.B * f));
    }
    static Color Lift(Color c, int d)
    {
        return Color.FromArgb(c.A, Math.Min(255, c.R + d), Math.Min(255, c.G + d), Math.Min(255, c.B + d));
    }

    static void Eye(Graphics g, Pal pal, float ex, float ey, int side, string kind, float lx, float ly)
    {
        if (kind == "closed") { Arc(g, pal.Line, 2.2f, ex, ey - 2, 4.6f, 0.2 * Math.PI, 0.8 * Math.PI); return; }
        if (kind == "happy") { Arc(g, pal.Line, 2.4f, ex, ey + 3, 4.8f, Math.PI * 1.1, Math.PI * 1.9); return; }
        if (kind == "yawn")
        {
            using (Pen pen = MakePen(pal.Line, 2.2f))
                g.DrawLines(pen, new PointF[] { P(ex + side * 3.5f, ey - 3.5f), P(ex - side * 3f, ey), P(ex + side * 3.5f, ey + 3.5f) });
            return;
        }
        bool big = kind == "shock";
        float rx = big ? 7.6f : 7.0f, ry = big ? 8.8f : 8.0f;
        float cx = ex + lx * 1.6f, cy = ey + ly * 1.3f;
        // trong trang mo + mong mat mau + con ngươi khe doc
        using (GraphicsPath w = Ell(ex, ey, rx + 1.2f, ry + 1.2f)) Fill(g, Color.FromArgb(247, 245, 230), w);
        using (GraphicsPath ir = Ell(cx, cy, rx, ry))
        using (LinearGradientBrush ib = new LinearGradientBrush(new RectangleF(cx - rx, cy - ry, rx * 2, ry * 2),
            Lift(pal.Eye, 64), Mul(pal.Eye, 0.72), LinearGradientMode.Vertical))
            g.FillPath(ib, ir);
        using (GraphicsPath pu = Ell(cx, cy + 0.6f, big ? 3.0f : 4.6f, ry - 1.6f)) Fill(g, Color.FromArgb(18, 15, 20), pu);   // nguoi tron bu -> mat uot, hien
        using (GraphicsPath ol = Ell(ex, ey, rx + 1.2f, ry + 1.2f)) Stroke(g, pal.Line, 1.2f, ol);
        using (GraphicsPath h1 = Ell(cx - 2.4f, cy - 3.2f, 2.9f, 2.9f)) Fill(g, Color.FromArgb(255, 255, 255, 255), h1);   // diem sang lon
        using (GraphicsPath h2 = Ell(cx + 2.6f, cy + 3.0f, 1.5f, 1.5f)) Fill(g, Color.FromArgb(255, 255, 255, 255), h2);   // diem sang nho
    }

    static void Face(Graphics g, Pal pal, float cx, float cy, string mood, float lx, float ly, float spread, float openness, bool tongue)
    {
        Face(g, pal, cx, cy, mood, lx, ly, spread, openness, tongue, false);
    }

    // profile = mat nhin ngang: chi ve ma + rau o phia gan, ma xa bi dau che
    static void Face(Graphics g, Pal pal, float cx, float cy, string mood, float lx, float ly, float spread, float openness, bool tongue, bool profile)
    {
        string kind = "normal";
        if (mood == "blink" || mood == "sleep" || mood == "lick") kind = "closed";
        else if (mood == "happy" || mood == "yawn" || mood == "shock" || mood == "grumpy") kind = mood;
        if (mood == "happy" || mood == "lick" || mood == "normal" || mood == "blink")   // ma hong
            for (int s = -1; s <= 1; s += 2)
            {
                if (profile && s < 0) continue;
                using (GraphicsPath e = Ell(cx + s * (spread + (profile ? -3.5f : 6f)), cy + 8, profile ? 5.6f : 6.2f, 3.6f))
                    Fill(g, Color.FromArgb(128, 255, 107, 140), e);
            }
        for (int s = -1; s <= 1; s += 2) Eye(g, pal, cx + s * spread, cy, s, kind, lx, ly);
        // mom: hai mui rau sang mau
        float[] dxs = { 2.5f, 5.5f, 3.5f }, dys = { 11f, 12.5f, 14.2f };
        for (int s = -1; s <= 1; s += 2)
        {
            using (GraphicsPath m = Ell(cx + s * 4.8f, cy + 12, 6.2f, 4.6f)) Fill(g, A(pal.Belly, 0.95), m);
            using (SolidBrush db = new SolidBrush(A(pal.Line, 0.35)))
                for (int i = 0; i < 3; i++) g.FillEllipse(db, cx + s * dxs[i] * 1.2f - 0.6f, cy + dys[i] - 0.6f, 1.2f, 1.2f);
        }
        // rau
        using (Pen wp = new Pen(A(pal.Line, 0.4), 0.9f))
            for (int s = profile ? 1 : -1; s <= 1; s += 2)
                for (int k = -1; k <= 1; k += 2)
                    g.DrawLine(wp, cx + s * (spread + 7), cy + 10 + k * 2f, cx + s * (spread + (profile ? 14f : 19f)), cy + 8 + k * 5f);
        // mui
        using (GraphicsPath n = Poly(P(cx - 3.4f, cy + 7), P(cx + 3.4f, cy + 7), P(cx, cy + 10.6f)))
        {
            Fill(g, pal.Inner, n);
            Stroke(g, pal.Line, 1.1f, n);
        }
        // mieng
        if (mood == "yawn" && openness > 0.05f)
        {
            using (GraphicsPath m = Ell(cx, cy + 15, 6.5f, 2 + 8.5f * openness)) Fill(g, Color.FromArgb(122, 33, 48), m);
            using (GraphicsPath t = Ell(cx, cy + 15 + 5.5f * openness, 4.2f, 2.6f * openness + 0.1f)) Fill(g, Color.FromArgb(255, 143, 163), t);
        }
        else if (mood == "shock")
        {
            using (GraphicsPath m = Ell(cx, cy + 14.5f, 2.6f, 3.2f)) Fill(g, Color.FromArgb(122, 33, 48), m);
        }
        else if (mood == "grumpy")
        {
            Line(g, pal.Line, 1.7f, cx - 5, cy + 15.5f, cx + 4, cy + 15.5f);
        }
        else
        {
            Line(g, pal.Line, 1.7f, cx, cy + 10.6f, cx, cy + 12.4f);
            Arc(g, pal.Line, 1.7f, cx - 2.8f, cy + 12.2f, 2.8f, 0.08 * Math.PI, 0.92 * Math.PI);   // mieng chu w be xiu
            Arc(g, pal.Line, 1.7f, cx + 2.8f, cy + 12.2f, 2.8f, 0.08 * Math.PI, 0.92 * Math.PI);
            if (tongue)
                using (GraphicsPath t = Ell(cx + 2, cy + 17, 2.6f, 3.2f)) Fill(g, Color.FromArgb(255, 143, 163), t);
        }
    }

    // Tuft long hai ben ma (ve truoc dau de dau che phan goc)
    static void CheekTufts(Graphics g, Pal pal, float hx, float hy, float rx, float ry)
    {
        for (int s = -1; s <= 1; s += 2)
            using (GraphicsPath p = Poly(P(hx + s * (rx - 6), hy + ry * .15f), P(hx + s * (rx + 2.5f), hy + ry * .38f),
                P(hx + s * (rx - 1), hy + ry * .52f), P(hx + s * (rx + 3), hy + ry * .70f),
                P(hx + s * (rx - 5), hy + ry * .78f), P(hx + s * (rx - 12), hy + ry * .5f)))
                Shape(g, pal, p, null, pal.Fur, 2.0f);
    }

    static void Ears(Graphics g, Pal pal, float hx, float hy, float sx, float tilt)
    {
        for (int s = -1; s <= 1; s += 2)
        {
            using (GraphicsPath o = new GraphicsPath())
            {
                o.AddBezier(P(hx + s * 27 * sx, hy - 2), P(hx + s * 31 * sx, hy - 14), P(hx + s * 30 * sx, hy - 28 + tilt * s),
                    P(hx + s * 23 * sx, hy - 29 + tilt * s));
                o.AddBezier(P(hx + s * 23 * sx, hy - 29 + tilt * s), P(hx + s * 16 * sx, hy - 30 + tilt * s), P(hx + s * 9 * sx, hy - 22),
                    P(hx + s * 4 * sx, hy - 16));
                o.CloseFigure();
                Shape(g, pal, o, null, pal.Fur, 2.4f);
            }
            using (GraphicsPath i = new GraphicsPath())
            {
                i.AddBezier(P(hx + s * 23 * sx, hy - 8), P(hx + s * 26 * sx, hy - 15), P(hx + s * 25 * sx, hy - 23 + tilt * s),
                    P(hx + s * 21 * sx, hy - 24 + tilt * s));
                i.AddBezier(P(hx + s * 21 * sx, hy - 24 + tilt * s), P(hx + s * 17 * sx, hy - 25 + tilt * s), P(hx + s * 12 * sx, hy - 20),
                    P(hx + s * 9 * sx, hy - 15));
                i.CloseFigure();
                Fill(g, pal.Inner, i);
            }
        }
    }

    static void ForeheadStripes(Graphics g, Pal pal, float hx, float hy)
    {
        if (pal.Stripe.IsEmpty) return;
        foreach (int dx in new int[] { -6, 0, 6 })
            Line(g, pal.Stripe, 2.4f, hx + dx, hy - 21, hx + dx * 0.8f, hy - 13 - (dx == 0 ? 3 : 0));
    }

    static void Paw(Graphics g, Pal pal, float x, float y, float rx, float ry)
    {
        using (GraphicsPath e = Ell(x, y, rx, ry))
        {
            Fill(g, PawColor(pal), e);
            Stroke(g, pal.Line, 1.8f, e);
        }
    }

    // Phong to cum dau quanh cam (cx, cy+chin): dau no len tren/ngang, cam giu nguyen. Goi Restore sau khi ve xong.
    static GraphicsState HeadBegin(Graphics g, float cx, float cy, float chin)
    {
        GraphicsState st = g.Save();
        g.TranslateTransform(cx, cy + chin);
        g.ScaleTransform(HeadK, HeadK);
        g.TranslateTransform(-cx, -(cy + chin));
        return st;
    }

    // ---- cac tu the
    static void DrawSide(Graphics g, Pal pal, double t, string pose, float lx, float ly)
    {
        bool walking = pose == "walk", startle = pose == "startle";
        double ph = t * 9.0;
        float bob = walking ? (float)(Math.Abs(Math.Sin(ph)) * 3.4) : 0f;                 // nhun nhay tung tang
        float step2 = walking ? (float)Math.Sin(ph * 2) : 0f;
        float sway = (float)(Math.Sin(t * (walking ? 6.0 : 3.2)) * (walking ? 13 : 9));   // duoi ngoe nguay
        float by = startle ? -44f : -35f - bob;
        float hy = startle ? -62f : -54f - bob;

        using (GraphicsPath tp = startle
            ? Bez(-36, by, -52, by - 14, -44, by - 40, -40, by - 54)
            : Bez(-36, by + 2, -58, by + 2, -62, by - 32 + sway * .4f, -46 + sway * .3f, by - 44 + sway))
            Tube(g, pal, tp, startle ? 13f : 8.5f, pal.Tail);

        float[] hxs = { -22, -11, 8, 19 };
        double[] offs = { 0, Math.PI, Math.PI, 0 };
        bool[] fars = { false, true, true, false };
        for (int i = 0; i < 4; i++) if (fars[i]) SideLeg(g, pal, ph, pose, by, hxs[i], offs[i], true);

        using (GraphicsPath body = Ell(-6, by, startle ? 30f : 31f + step2 * 1.2f, startle ? 27f : 21f - step2 * 1.2f)) Shape(g, pal, body, pal.Body);
        if (!pal.Stripe.IsEmpty)                                  // soc lung
            foreach (int dx in new int[] { -22, -10, 2 })
                Line(g, pal.Stripe, 3f, dx, by - 20, dx + 2, by - 11);
        if (startle)                                              // long dung
            using (Pen pen = MakePen(pal.Line, 1.8f))
                for (int dx = -28; dx < 14; dx += 9)
                    g.DrawLines(pen, new PointF[] { P(dx, by - 25), P(dx + 3, by - 33), P(dx + 6, by - 25) });

        for (int i = 0; i < 4; i++) if (!fars[i]) SideLeg(g, pal, ph, pose, by, hxs[i], offs[i], false);

        float hx = 30;
        if (walking) hy += (float)(Math.Sin(ph * 2 + 1.2) * 1.4);          // dau gat gu nhe nguoc nhip than
        GraphicsState hst = HeadBegin(g, hx, hy, 17);
        if (walking)
        {
            g.TranslateTransform(hx - 8, hy + 17);
            g.RotateTransform((float)(Math.Sin(ph + 0.6) * 0.075 * 180.0 / Math.PI));   // nghieng dau theo buoc chan
            g.TranslateTransform(-(hx - 8), -(hy + 17));
        }
        Ears(g, pal, hx, hy, 0.9f, walking ? (float)(Math.Sin(ph * 2 + 2.0) * 2.5) : 0f);   // tai phap phong
        using (GraphicsPath head = Ell(hx, hy, 25, 20.5f)) Shape(g, pal, head, pal.Head);
        ForeheadStripes(g, pal, hx + 2, hy);
        string mood = startle ? "shock" : "normal";
        if (walking)                                              // luc di: chop mat, thinh thoang cuoi hip mat ^ ^
            mood = (t % 7.0) < 1.3 ? "happy" : ((t % 3.7) < 0.13 ? "blink" : "normal");
        Face(g, pal, hx + 8, hy - 2.5f, mood, lx, ly, 8.5f, 0, false, true);
        g.Restore(hst);
    }

    static void SideLeg(Graphics g, Pal pal, double ph, string pose, float by, float hx, double off, bool far)
    {
        float px, py;
        if (pose == "walk") { px = hx + (float)(Math.Sin(ph + off) * 10); py = -4 - (float)Math.Max(0.0, Math.Cos(ph + off)) * 7; }
        else if (pose == "startle") { px = hx + (off < 2 ? 3 : -3); py = -4; }
        else if (pose == "jump") { if (hx > 0) { px = hx + 15; py = -16; } else { px = hx - 15; py = -12; } }
        else { px = hx; py = -4; }
        Color fill = (far && pal.Body == null) ? pal.Shade : pal.Leg;      // tam the (co Body) chan trang
        using (GraphicsPath l = Seg(hx, by + 10, px, py)) Tube(g, pal, l, 11f, fill);
        Paw(g, pal, px + 1.5f, py, 7.2f, 5.4f);
    }

    static void DrawSit(Graphics g, Pal pal, double t, string pose, float lx, float ly, double prog)
    {
        bool wag = pose == "wag";
        float sw = (float)(Math.Sin(t * (wag ? 9 : 2.0)) * (wag ? 15 : 4));
        float bob = (float)(Math.Sin(t * 2.2) * 0.8);
        float hy = -65 + bob;

        using (GraphicsPath tp = Bez(20, -7, 54, -2, 66, -26, 52 + sw * .5f, -48 - Math.Abs(sw) * .3f + sw * .2f))
            Tube(g, pal, tp, 9f, pal.Tail);
        for (int s = -1; s <= 1; s += 2)
            using (GraphicsPath h = Ell(s * 21, -15, 15, 14)) Shape(g, pal, h, pal.Body);
        using (GraphicsPath body = Ell(0, -32 + bob * .5f, 25, 28)) Shape(g, pal, body, pal.Body);
        using (GraphicsPath belly = Ell(0, -26, 13.5f, 19)) Fill(g, pal.Belly, belly);
        for (int s = -1; s <= 1; s += 2)
        {
            if ((pose == "lick" || pose == "scratch") && s == 1) continue;
            using (GraphicsPath l = Seg(s * 9, -30, s * 9, -8)) Tube(g, pal, l, 9.5f, pal.Leg);
            Paw(g, pal, s * 9, -6.5f, 8, 6);
        }
        GraphicsState hst = HeadBegin(g, 0, hy, 21);
        Ears(g, pal, 0, hy, 1.05f, pose == "yawn" ? 2 : 0);
        CheekTufts(g, pal, 0, hy, 28, 23);
        using (GraphicsPath head = Ell(0, hy, 28, 23)) Shape(g, pal, head, pal.Head);
        ForeheadStripes(g, pal, 0, hy);
        bool blink = (t % 4.3) < 0.14;
        string mood = "normal";
        if (pose == "sit" || pose == "wag") mood = blink ? "blink" : "normal";
        else if (pose == "lick" || pose == "yawn" || pose == "happy") mood = pose;
        else if (pose == "scratch") mood = "grumpy";
        float op = pose == "yawn" ? (float)Math.Sin(Math.Min(1.0, prog) * Math.PI) : 0f;
        Face(g, pal, 0, hy + 1, mood, lx, ly, 11.5f, op, pose == "lick");
        g.Restore(hst);
        if (pose == "lick")                                       // chan gio len mieng
        {
            float py = hy + 16 + (float)(Math.Sin(t * 7) * 3);
            using (GraphicsPath l = Seg(15, -30, 9, py + 2)) Tube(g, pal, l, 9.5f, pal.Leg);
            Paw(g, pal, 8, py, 7.5f, 7);
        }
        if (pose == "scratch")                                    // gio chan len cao lien tuc
        {
            float k = (float)Math.Abs(Math.Sin(Math.PI * prog * 2));
            float px = 14 + 30 * k, py2 = -58 + 12 * k;
            using (GraphicsPath l = Seg(15, -30, px - 2, py2 + 2)) Tube(g, pal, l, 9.5f, pal.Leg);
            Paw(g, pal, px, py2, 8, 7.5f);
        }
    }

    static void DrawSleep(Graphics g, Pal pal, double t, bool starve)
    {
        float br = (float)(Math.Sin(t * (starve ? 5.5 : 1.6)) * (starve ? 2.0 : 1.3));
        using (GraphicsPath body = Ell(0, -20, 45, 20 + br)) Shape(g, pal, body, pal.Body);
        if (!pal.Stripe.IsEmpty)
            foreach (int dx in new int[] { -22, -10, 2, 14 })
                Line(g, pal.Stripe, 3f, dx, -38 - br, dx + 2, -30 - br);
        using (GraphicsPath tp = Bez(-42, -14, -30, 4, 28, 4, 48, -12)) Tube(g, pal, tp, 9f, pal.Tail);
        GraphicsState st = g.Save();
        g.TranslateTransform(24, -25 + br * .3f);
        g.RotateTransform(0.15f * 180f / PI);
        g.ScaleTransform(1.15f, 1.15f);
        Ears(g, pal, 0, 0, 0.95f, 0);
        using (GraphicsPath head = Ell(0, 0, 22, 18)) Shape(g, pal, head, pal.Head);
        ForeheadStripes(g, pal, 0, 0);
        if (starve) Face(g, pal, 0, 1, "yawn", 0, 0, 9.5f, (float)(0.55 + 0.45 * Math.Sin(t * 5.5)), false);   // mieng ha theo nhip keu
        else Face(g, pal, 0, 1, "sleep", 0, 0, 9.5f, 0, false);
        g.Restore(st);
    }

    static void DrawFish(Graphics g, float x, float y, float s, float bite)
    {
        float k = s * (1f - 0.85f * bite);
        if (k <= 0.02f) return;
        GraphicsState st = g.Save();
        g.TranslateTransform(x, y - 7 * k);
        g.ScaleTransform(k, k);
        Color ink = Color.FromArgb(31, 51, 77);
        using (GraphicsPath tail = new GraphicsPath())
        {
            tail.AddPolygon(new PointF[] { new PointF(11, 0), new PointF(23, -8), new PointF(21, 0), new PointF(23, 8) });
            Fill(g, Color.FromArgb(83, 151, 212), tail);
            Stroke(g, ink, 1.6f, tail);
        }
        using (GraphicsPath body = Ell(0, 0, 15, 8)) { Fill(g, Color.FromArgb(92, 168, 235), body); Stroke(g, ink, 1.6f, body); }
        using (GraphicsPath belly = Ell(-1, 3, 11, 3.6f)) Fill(g, Color.FromArgb(140, 255, 255, 255), belly);
        using (GraphicsPath eye = Ell(-9, -2, 2.4f, 2.4f)) Fill(g, Color.White, eye);
        using (GraphicsPath pup = Ell(-9.4f, -2, 1.1f, 1.1f)) Fill(g, Color.FromArgb(13, 13, 20), pup);
        g.Restore(st);
    }

    static void DrawMouse(Graphics g, float x, float y, float s, int dir, double t, bool running)
    {
        float bob = running ? (float)(Math.Abs(Math.Sin(t * 20)) * 1.4 * s) : 0f;
        GraphicsState st = g.Save();
        g.TranslateTransform(x, y - 6 * s - bob);
        g.ScaleTransform(dir * s, s);
        Color ink = Color.FromArgb(64, 64, 77);
        float w1 = (float)(Math.Sin(t * 14) * 3), w2 = (float)(Math.Sin(t * 14) * 4);
        using (GraphicsPath tp = Bez(-11, 1, -20, 4 + w1, -24, -6, -31, -3 + w2)) Stroke(g, Color.FromArgb(217, 153, 166), 1.8f, tp);
        using (GraphicsPath body = Ell(0, 0, 12, 6.6f)) { Fill(g, Color.FromArgb(168, 171, 184), body); Stroke(g, ink, 1.3f, body); }
        using (GraphicsPath head = Ell(8, 1, 6.2f, 5)) { Fill(g, Color.FromArgb(179, 181, 194), head); Stroke(g, ink, 1.3f, head); }
        using (GraphicsPath ear = Ell(5.5f, -5, 3.4f, 3.4f)) { Fill(g, Color.FromArgb(242, 179, 191), ear); Stroke(g, ink, 1.3f, ear); }
        using (GraphicsPath nose = Ell(13.2f, 1.6f, 1.5f, 1.2f)) Fill(g, Color.FromArgb(242, 128, 153), nose);
        using (GraphicsPath eye = Ell(9.5f, -0.8f, 1.2f, 1.2f)) Fill(g, Color.FromArgb(13, 13, 20), eye);
        g.Restore(st);
    }

    // bong bong suy nghi co con ca (meo dang doi); (cx, cy) = tam bong bong lon, toa do logic cua so
    static void DrawThought(Graphics g, float cx, float cy, double t)
    {
        cy += (float)(Math.Sin(t * 3.0) * 1.5);
        Color fill = Color.FromArgb(247, 255, 251, 247), edge = Color.FromArgb(237, 140, 158);
        float[][] dots = { new float[] { -20, 24, 2.4f }, new float[] { -14, 17, 3.6f } };
        foreach (float[] d in dots)
            using (GraphicsPath c = Ell(cx + d[0], cy + d[1], d[2], d[2])) { Fill(g, fill, c); Stroke(g, edge, 1.3f, c); }
        using (GraphicsPath b = Ell(cx, cy, 24, 17)) { Fill(g, fill, b); Stroke(g, edge, 2.0f, b); }
        DrawFish(g, cx - 1, cy + 11, 0.62f, 0f);
    }

    static void DrawHang(Graphics g, Pal pal, double t, string pose, float lx, float ly)
    {
        bool fall = pose == "fall";
        float sw = (float)(Math.Sin(t * 5) * (fall ? 3 : 6));
        GraphicsState st = g.Save();
        g.TranslateTransform(0, -82);
        g.RotateTransform(sw * 0.012f * 180f / PI);
        g.TranslateTransform(0, 82);
        using (GraphicsPath tp = fall ? Bez(0, -30, 16, -44, 22, -60, 14, -74) : Bez(0, -26, 14 + sw, -14, 22 - sw, -8, 14 + sw, -1))
            Tube(g, pal, tp, 8f, pal.Tail);
        for (int s = -1; s <= 1; s += 2)
        {
            float tx = fall ? s * 26 : s * 11 + sw * .5f;
            float ty = fall ? -52 + s * 4 : -6;
            using (GraphicsPath l = Seg(s * 11, -30, tx, ty)) Tube(g, pal, l, 9f, pal.Leg);
            Paw(g, pal, tx, ty, 6, 5);
        }
        using (GraphicsPath body = Ell(0, -42, 20, 29)) Shape(g, pal, body, pal.Body);
        using (GraphicsPath belly = Ell(0, -38, 11, 18)) Fill(g, pal.Belly, belly);
        float hy = -76;
        GraphicsState hst = HeadBegin(g, 0, hy, 21);
        Ears(g, pal, 0, hy, 1.0f, 0);
        CheekTufts(g, pal, 0, hy, 27, 22);
        using (GraphicsPath head = Ell(0, hy, 27, 22)) Shape(g, pal, head, pal.Head);
        ForeheadStripes(g, pal, 0, hy);
        Face(g, pal, 0, hy + 1, fall ? "shock" : "normal", lx, ly, 11.5f, 0, false);
        g.Restore(hst);
        g.Restore(st);
    }

    static void Overlays(Graphics g, string pose, double t)
    {
        if (pose == "sleep")
        {
            for (int i = 0; i < 3; i++)
            {
                double u = (t * 0.5 + i / 3.0) % 1.0;
                float size = (float)(10 + 7 * u);
                using (Font f = new Font("Arial", size, FontStyle.Bold, GraphicsUnit.Pixel))
                using (SolidBrush b = new SolidBrush(Color.FromArgb((int)(255 * (1.0 - u)), 90, 102, 153)))
                    g.DrawString("Z", f, b, (float)(34 + u * 22), (float)(-52 - u * 34) - size);
            }
        }
        else if (pose == "startle")
        {
            using (Font f = new Font("Arial", 26f, FontStyle.Bold, GraphicsUnit.Pixel))
            using (SolidBrush b = new SolidBrush(Color.FromArgb(217, 38, 38)))
                g.DrawString("!", f, b, 36f, -92f - 26f);
        }
        else if (pose == "happy")
        {
            for (int i = 0; i < 3; i++)
            {
                double u = (t * 0.6 + i / 3.0) % 1.0;
                using (GraphicsPath h = Heart((float)(-26 + i * 26 + Math.Sin(t * 3 + i) * 4), (float)(-96 - u * 34), (float)(5 + 2 * (1 - u))))
                    Fill(g, Color.FromArgb((int)(255 * (1.0 - u * u)), 255, 89, 128), h);
            }
        }
    }

    // Dem tron det cho meo nam (ve duoi meo)
    static void DrawCushion(Graphics g)
    {
        Color ink = Hx("#4a6f9e");
        using (GraphicsPath c = Ell(0, -8, 62, 9.5f)) { Fill(g, Hx("#8fb8e8"), c); Stroke(g, ink, 2f, c); }
        using (GraphicsPath hl = Ell(-10, -12, 38, 3.8f)) Fill(g, Color.FromArgb(97, 255, 255, 255), hl);
        foreach (int dx in new int[] { -56, 56 })
            using (GraphicsPath b = Ell(dx, -8, 3.2f, 3.2f)) Fill(g, Hx("#e8707f"), b);
    }

    // Dam bui hai meo danh nhau: khoi xoay vong + sao vang + dau gian do. cx = tam (theo huong meo nhin)
    static void DrawFightCloud(Graphics g, double t, float cx)
    {
        for (int i = 0; i < 5; i++)
        {
            double a = t * 9 + i * 1.9;
            float x = cx + (float)Math.Cos(a) * 15, y = -34 + (float)Math.Sin(a * 1.3) * 11;
            float r = 11 + 3 * (float)Math.Sin(t * 12 + i);
            using (GraphicsPath c = Ell(x, y, r, r * 0.85f))
            {
                Fill(g, Color.FromArgb(237, 247, 247, 250), c);
                Stroke(g, Color.FromArgb(173, 179, 199), 1.6f, c);
            }
        }
        for (int i = 0; i < 3; i++)                                   // sao lap lanh
        {
            double a = t * 7 + i * 2.1;
            float x = cx + (float)Math.Cos(a) * 28, y = -42 + (float)Math.Sin(a) * 20;
            Color gold = Color.FromArgb(255, 199, 31);
            Line(g, gold, 2.4f, x - 5, y, x + 5, y);
            Line(g, gold, 2.4f, x, y - 5, x, y + 5);
            Line(g, gold, 2.4f, x - 3.5f, y - 3.5f, x + 3.5f, y + 3.5f);
            Line(g, gold, 2.4f, x - 3.5f, y + 3.5f, x + 3.5f, y - 3.5f);
        }
        float ax = cx + 2, ay = -66 + (float)Math.Sin(t * 14) * 2;      // dau gian
        Color red = Color.FromArgb(224, 38, 38);
        Line(g, red, 2.4f, ax - 2, ay - 2, ax - 7, ay - 7);
        Line(g, red, 2.4f, ax + 2, ay - 2, ax + 7, ay - 7);
        Line(g, red, 2.4f, ax - 2, ay + 2, ax - 7, ay + 7);
        Line(g, red, 2.4f, ax + 2, ay + 2, ax + 7, ay + 7);
    }

    // ---- nha meo (goc toa do thiet ke HouseW x HouseH, mat dat o y = HouseH)
    public const float HouseW = 220f, HouseH = 170f;
    static GraphicsPath DoorPath(float bottomInset)
    {
        float W = HouseW, H = HouseH;
        GraphicsPath p = new GraphicsPath();
        p.AddLine(W / 2 - 32, H - bottomInset, W / 2 - 32, 128);
        p.AddArc(W / 2 - 32, 96, 64, 64, 180, 180);
        p.AddLine(W / 2 + 32, 128, W / 2 + 32, H - bottomInset);
        p.CloseFigure();
        return p;
    }
    static void DrawHouse(Graphics g)
    {
        float W = HouseW, H = HouseH;
        Color ink = Hx("#7a4a22");
        using (GraphicsPath sh = Ell(W / 2, H - 3, 104, 6)) Fill(g, Color.FromArgb(41, 0, 0, 0), sh);
        using (GraphicsPath wall = new GraphicsPath())
        {
            wall.AddRectangle(new RectangleF(24, 80, W - 48, H - 84));
            Fill(g, Hx("#f7e3c0"), wall); Stroke(g, ink, 3f, wall);
        }
        foreach (float y in new float[] { 104, 128, 152 }) Line(g, Hx("#e8cfa3"), 1.6f, 26, y, W - 26, y);
        using (GraphicsPath roof = new GraphicsPath())
        {
            roof.AddPolygon(new PointF[] { P(8, 88), P(W / 2, 12), P(W - 8, 88) });
            Fill(g, Hx("#d9604c"), roof); Stroke(g, Hx("#7a2f24"), 3.5f, roof);
        }
        foreach (float k in new float[] { 0.3f, 0.6f })
        {
            float y = 88 - 76 * k, dx = (W / 2 - 8) * k;
            Line(g, Hx("#bb4a39"), 2f, 8 + dx, y, W - 8 - dx, y);
        }
        using (GraphicsPath win = Ell(W / 2, 56, 11, 11)) { Fill(g, Hx("#fff3c4"), win); Stroke(g, ink, 2.5f, win); }
        using (GraphicsPath door = DoorPath(4)) { Fill(g, Hx("#4a2f1c"), door); Stroke(g, ink, 3f, door); }
        using (GraphicsPath glow = Ell(W / 2, H - 14, 24, 7)) Fill(g, Hx("#7a5230"), glow);
    }
    // Meo dang o trong nha: ngoi trong khung cua (cat theo cua vom)
    static void DrawResidents(Graphics g, int[] coats, double t)
    {
        if (coats == null || coats.Length == 0) return;
        GraphicsState st = g.Save();
        using (GraphicsPath door = DoorPath(6)) g.SetClip(door, CombineMode.Intersect);
        int n = coats.Length;
        for (int i = 0; i < n; i++)
        {
            GraphicsState s2 = g.Save();
            g.TranslateTransform(HouseW / 2 + (i - (n - 1) / 2f) * 20, HouseH - 6);
            g.ScaleTransform(0.62f, 0.62f);
            DrawCat(g, "sit", t + i * 1.3, coats[i], 1, 0f, 0f, 0.0, false);
            g.Restore(s2);
        }
        g.Restore(st);
    }
    // Ve ca cua so nha (toa do logic nhan scale cho DPI, roi nhan CatScale cho kich thuoc)
    public static void PaintHouse(Graphics g, float scale, int[] residents, double t)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        g.ResetTransform();
        g.Clear(Color.Transparent);
        g.ScaleTransform(scale * CatScale, scale * CatScale);
        DrawHouse(g);
        DrawResidents(g, residents, t);
    }

    public static void DrawCat(Graphics g, string pose, double t, int coat, int facing, float lx, float ly, double prog)
    {
        DrawCat(g, pose, t, coat, facing, lx, ly, prog, false);
    }

    // Goc toa do (0,0) = giua hai chan, y am la huong len.
    public static void DrawCat(Graphics g, string pose, double t, int coat, int facing, float lx, float ly, double prog, bool cushion)
    {
        Pal pal = Pals[coat];
        if (pose != "carry" && pose != "fall" && pose != "jump")
            using (GraphicsPath sh = Ell(0, -1, (pose == "sleep" || pose == "starve") ? 48 : 40, 5)) Fill(g, Color.FromArgb(41, 0, 0, 0), sh);
        bool onCushion = cushion && pose == "sleep";
        if (onCushion) DrawCushion(g);
        GraphicsState st = g.Save();
        if (onCushion) g.TranslateTransform(0, -8);                // meo nam len dem
        g.ScaleTransform(facing, 1);
        float flx = lx * facing;
        if (pose == "walk" || pose == "startle" || pose == "jump") DrawSide(g, pal, t, pose, flx, ly);
        else if (pose == "sleep" || pose == "starve") DrawSleep(g, pal, t, pose == "starve");
        else if (pose == "carry" || pose == "fall") DrawHang(g, pal, t, pose, flx, ly);
        else DrawSit(g, pal, t, pose, flx, ly, prog);
        g.Restore(st);
        if (pose == "scratch") DrawFightCloud(g, t, facing * (35 + 5 / CatScale));
        Overlays(g, pose, t);
    }

    // ---- bong bong chat
    public static SizeF Measure(string text)
    {
        measureG.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        return measureG.MeasureString(text, bubbleFont, 230);
    }

    public static void DrawBubble(Graphics g, string text, float x, float y, float w, float h, float tailX)
    {
        float r = 16;
        using (GraphicsPath p = new GraphicsPath())
        {
            p.AddArc(x + w - 2 * r, y, 2 * r, 2 * r, 270, 90);
            p.AddArc(x + w - 2 * r, y + h - 2 * r, 2 * r, 2 * r, 0, 90);
            p.AddLine(tailX + 8, y + h, tailX, y + h + 9);
            p.AddLine(tailX, y + h + 9, tailX - 6, y + h);
            p.AddArc(x, y + h - 2 * r, 2 * r, 2 * r, 90, 90);
            p.AddArc(x, y, 2 * r, 2 * r, 180, 90);
            p.CloseFigure();
            Fill(g, Color.FromArgb(247, 255, 251, 247), p);
            Stroke(g, Color.FromArgb(237, 140, 158), 2.0f, p);
        }
        using (SolidBrush b = new SolidBrush(Color.FromArgb(38, 33, 38)))
            g.DrawString(text, bubbleFont, b, new RectangleF(x + 11, y + 8, 232, h), StringFormat.GenericDefault);
    }

    // Ve ca khung cua so (toa do logic WinW x WinH, nhan voi scale cho man hinh DPI cao).
    public static void Paint(Graphics g, float scale, string pose, double t, int coat, int facing,
        float lx, float ly, double prog, double hop, string bubble, float bx, float by, float bw, float bh,
        bool cushion, float fishX, float fishY, float fishBite, float mouseX, float mouseY, int mouseDir, bool mouseRun,
        bool thought, float thX, float thY)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        g.ResetTransform();
        g.Clear(Color.Transparent);
        g.ScaleTransform(scale, scale);
        float fs = 0.75f + 0.55f * (float)Math.Pow(CatScale, 0.6);          // co ca / chuot theo co meo
        if (fishBite >= 0f) DrawFish(g, fishX, fishY, fs, fishBite);
        if (mouseDir != 0) DrawMouse(g, mouseX, mouseY, fs * 0.95f, mouseDir, t, mouseRun);
        GraphicsState st = g.Save();
        g.TranslateTransform(WinW / 2f, WinH - FeetPad - (float)hop);
        g.ScaleTransform(CatScale, CatScale);
        DrawCat(g, pose, t, coat, facing, lx, ly, prog, cushion);
        g.Restore(st);
        if (thought) DrawThought(g, thX, thY, t);
        if (!String.IsNullOrEmpty(bubble) && bw > 1f)              // chi ve khi that su co chu (tranh bong bong rong o goc 0,0)
        {
            float tail = Math.Min(Math.Max(WinW / 2f, bx + 16), bx + bw - 16);
            DrawBubble(g, bubble, bx, by, bw, bh, tail);
        }
    }

    // --png: luoi tu the x mau long
    public static void RenderSheet(string path)
    {
        string[] poses = { "walk", "sit", "lick", "yawn", "wag", "sleep", "starve", "startle", "carry", "fall", "jump", "happy", "scratch" };
        int cw = 150, ch = 140, W = cw * poses.Length, H = ch * Pals.Length + 110;
        using (Bitmap bmp = new Bitmap(W, H, PixelFormat.Format32bppArgb))
        using (Graphics g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            g.Clear(Color.FromArgb(219, 230, 242));
            for (int row = 0; row < Pals.Length; row++)
                for (int i = 0; i < poses.Length; i++)
                {
                    GraphicsState st = g.Save();
                    g.TranslateTransform(i * cw + cw / 2f, row * ch + ch - 18);
                    DrawCat(g, poses[i], i * 0.9 + 0.37, row, 1, 0.3f, 0.1f, 0.5);
                    g.Restore(st);
                    if (row == 0)
                        using (Font f = new Font("Arial", 12f, FontStyle.Regular, GraphicsUnit.Pixel))
                            g.DrawString(poses[i], f, Brushes.DarkSlateGray, i * cw + 8, 2);
                }
            DrawBubble(g, "Lai code a. Tao doi. May thi ke.", 20, H - 100, 270, 48, 80);
            GraphicsState hs = g.Save();                               // dem + nha meo
            g.TranslateTransform(W - 560, H - 20); DrawCat(g, "sleep", 1.0, 4, 1, 0f, 0f, 0.0, true);
            g.Restore(hs);
            hs = g.Save();
            g.TranslateTransform(W - 340, H - 20 - HouseH * 0.8f); g.ScaleTransform(0.8f, 0.8f);
            DrawHouse(g); DrawResidents(g, new int[] { 1, 4 }, 0.5);
            g.Restore(hs);
            DrawFish(g, 330, H - 60, 1.2f, 0f); DrawMouse(g, 400, H - 60, 1.2f, 1, 0.3, true); DrawThought(g, 500, H - 70, 0.0);
            bmp.Save(path, ImageFormat.Png);
        }
    }
}
'@
Add-Type -TypeDefinition $csharp -ReferencedAssemblies System.Windows.Forms, System.Drawing

# ---------------------------------------------------------------- tham so dong lenh (kieu --demo / --png out.png)
$demo = $false; $pngOut = $null
for ($i = 0; $i -lt $args.Count; $i++) {
    switch -Regex ($args[$i]) {
        '^--?demo$' { $demo = $true }
        '^--?png$'  { if ($i + 1 -lt $args.Count) { $pngOut = $args[$i + 1]; $i++ } }
    }
}
if ($pngOut) {
    [Art]::RenderSheet([System.IO.Path]::GetFullPath($pngOut))
    Write-Host "da ghi $pngOut"
    return
}

[Native]::DpiAware()
$g0 = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$SC = [double]($g0.DpiX / 96.0)
$g0.Dispose()

# ---------------------------------------------------------------- hang so (toa do logic; nhan $SC ra pixel)
$WIN_W = 320; $WIN_H = 240; $FEET_PAD = 6
# kich thuoc meo: nho / vua / lon (menu chuot phai -> "Kich thuoc", luu trong config). He so so voi thiet ke goc.
$SizeKeys = @('small', 'medium', 'large'); $SizeNames = @('Nhỏ', 'Vừa', 'Lớn'); $SizeScales = @(0.5, 1.0, 1.4)
$sizeKey = 'small'
function SetCatSize([string]$key) {
    $i = [Array]::IndexOf($SizeKeys, $key); if ($i -lt 0) { $i = 0 }
    $script:sizeKey = $SizeKeys[$i]
    $script:CAT_SCALE = [float]$SizeScales[$i]
    [Art]::CatScale = $script:CAT_SCALE
    # hitbox meo (vuot ve / keo tha) + day bong bong (duoi bong bong chi xuong dau meo) phu thuoc kich thuoc
    $script:CAT_HALF_W = [int](56 * $script:CAT_SCALE)
    $script:CAT_TOP = $WIN_H - [int](118 * $script:CAT_SCALE)
    $script:BUB_BOTTOM = $WIN_H - [int](124 * $script:CAT_SCALE)
}
SetCatSize 'small'
$MARGIN = 60
# ---- doi / cho an / bat chuot (chi o client, khong goi server). Gia tri giong linux/cat_linux.py
$HUNGRY_AT = 0.35                      # duoi muc nay meo bat dau keu doi an
$HUNGRY_AFTER = 60 * 60                # no 100% -> bat dau doi sau ngan nay giay
$BEG_FIRST = 60; $BEG_EVERY = @(100, 160)
$FULL_SECS = $HUNGRY_AFTER / (1.0 - $HUNGRY_AT)    # no 100% -> doi meo (0%)
$EAT_SECS = 3.2; $FISH_DROP_SECS = 1.5
$FALL_GRAVITY = 600.0; $FALL_MAX_V = 320.0         # tha meo ra: roi nhe nhang (cu: 1900)
$MOUSE_SPEED = 125.0; $HUNT_SPEED = 175.0; $MOUSE_RANGE = 135.0; $MOUSE_FOOD = 0.5
$MEOWS = @('Meo!', 'Meooo~', 'Meo meo!', 'Mrrr...')
$K = if ($demo) { 4.0 } else { 1.0 }           # he so tang toc cho --demo
$rng = New-Object System.Random
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$errLog = Join-Path $env:TEMP 'cat-error.log'

$Weekdays = @('Chủ nhật', 'thứ Hai', 'thứ Ba', 'thứ Tư', 'thứ Năm', 'thứ Sáu', 'thứ Bảy')   # theo [DayOfWeek]
$CoatNames = @('Cam', 'Đen', 'Xám', 'Tam thể', 'Vàng')

# ---------------------------------------------------------------- trang thai
# $S: toan bo trang thai trong mot hashtable (tranh rac rui pham vi bien trong handler)
function NewState([int]$coat, [bool]$primary) {
    @{
        x = 400.0; y = 400.0; vy = 0.0; dir = 1; speed = 55.0
        state = 'sit'; t = 0.0; dur = 2.0; sit = 'sit'
        surf = $null; perchUntil = 0.0; surfs = @(); lastSurfPoll = 0.0; noLand = 0L
        jump = $null; hop = 0.0
        pokes = New-Object System.Collections.Generic.List[double]
        pets = New-Object System.Collections.Generic.List[double]
        ptr = $null; lastPtr = $null; lastMove = 0.0; idleSleep = 60.0 / $K; sleepLock = 0.0
        bText = $null; bUntil = 0.0; bRect = $null
        recent = New-Object System.Collections.Generic.List[string]
        aiLine = $null; aiTask = $null; nextAi = 0.0; greeted = $false
        food = $null; mouse = $null; feedPhase = 'go'; huntPhase = 'chase'; fedAt = 0.0; mice = 0; begUntil = 0.0; nextBeg = 0.0
        primary = $primary; cushion = $false; brawl = $null; brawlX = 0.0; slapTarget = $null; pendingSlap = $false
        muted = $false; coat = $coat; clock = 0.0; press = $null
        last = 0.0; interval = 40; hitOn = $null; lastTop = 0.0; lastPos = $null
    }
}
# Nhieu meo: moi con = 1 cua so + 1 hashtable trang thai. Cac ham ben duoi dung bien "meo hien tai"
# ($S, $form, $bmp, $gfx, $CurCat): truoc khi chay ham cho mot con meo (tick, handler chuot/menu) phai goi SetCur.
$Cats = New-Object System.Collections.ArrayList
$CurCat = $null
$House = $null; $HouseWPx = 0; $HouseHPx = 0
$lastMenu = $null
$tickWant = 40
$S = NewState 0 $true                           # meo goc (co chat AI); cac meo them sau khong co
# ---- cau hinh server thoai: nguoi dung nhap o hop thoai lan dau (luu %APPDATA%\desktop-cat\config.json);
#      bien moi truong CAT_SERVER_URL / CAT_SERVER_TOKEN (neu dat) se ghi de va bo qua hop thoai.
$cfgDir = Join-Path $env:APPDATA 'desktop-cat'
$cfgPath = Join-Path $cfgDir 'config.json'
$cfg = $null
if (Test-Path $cfgPath) { try { $cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
$serverUrl = $env:CAT_SERVER_URL
$serverToken = $env:CAT_SERVER_TOKEN
$needSetup = -not $env:CAT_SERVER_URL
if ($cfg -and $cfg.size) { SetCatSize ([string]$cfg.size) }
if ($needSetup -and $cfg -and $cfg.url -and $cfg.token) { $serverUrl = [string]$cfg.url; $serverToken = [string]$cfg.token; $needSetup = $false }
# Ma dinh danh may nay (sinh lan dau, luu trong config) gui kem de server gioi han rieng tung may:
# nhieu may cung mang LAN ra Internet bang cung mot IP.
function SaveCfgKey([string]$k, $v) {
    $h = @{}
    if (Test-Path $cfgPath) {
        try { $o = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = $p.Value } } catch { }
    }
    $h[$k] = $v
    $null = New-Item -ItemType Directory -Force -Path $cfgDir
    $h | ConvertTo-Json | Set-Content -Path $cfgPath -Encoding UTF8
}
$clientId = if ($cfg -and $cfg.id) { [string]$cfg.id } else { [guid]::NewGuid().ToString('N') }
if (-not ($cfg -and $cfg.id)) { try { SaveCfgKey 'id' $clientId } catch { } }
$http = New-Object System.Net.Http.HttpClient
$http.Timeout = [TimeSpan]::FromSeconds(15)

# 'localhost:8787' -> 'http://localhost:8787/line' (nguoi dung khong can nho http:// va /line)
function NormalizeUrl([string]$u) {
    $u = $u.Trim()
    if (-not $u) { return $u }
    if ($u -notmatch '://') { $u = "http://$u" }
    if (($u -split '://', 2)[1].IndexOf('/') -lt 0) { $u += '/line' }
    $u
}
if ($serverUrl) { $serverUrl = NormalizeUrl $serverUrl }

function Now { $sw.Elapsed.TotalSeconds }
function EpochNow { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0 }
function Rnd([double]$a, [double]$b) { ($a + $rng.NextDouble() * ($b - $a)) / $K }   # khoang thoi gian, co tang toc
function RndRaw([double]$a, [double]$b) { $a + $rng.NextDouble() * ($b - $a) }
function Pick($arr) { $arr[$rng.Next(0, @($arr).Count)] }
function WPick($names, $weights) {
    $total = 0.0; foreach ($w in $weights) { $total += $w }
    $r = $rng.NextDouble() * $total
    for ($i = 0; $i -lt $names.Count; $i++) { $r -= $weights[$i]; if ($r -le 0) { return $names[$i] } }
    return $names[$names.Count - 1]
}
function Area([double]$x, [double]$y) {
    [System.Windows.Forms.Screen]::FromPoint((New-Object System.Drawing.Point ([int]$x), ([int]($y - 20)))).WorkingArea
}
# do no luu bang thoi diem an cuoi (epoch, config 'fed') + so chuot da bat ('mice')
$S.fedAt = EpochNow
if ($cfg -and $cfg.fed -and [double]$cfg.fed -le $S.fedAt) { $S.fedAt = [double]$cfg.fed } else { try { SaveCfgKey 'fed' $S.fedAt } catch { } }
if ($cfg -and $cfg.mice) { $S.mice = [int]$cfg.mice }
$S.nextBeg = $sw.Elapsed.TotalSeconds + $BEG_FIRST / $K
function FloorY { $a = Area $S.x $S.y; [double]($a.Y + $a.Height) }

# ---------------------------------------------------------------- cua so
$WP = [int]($WIN_W * $SC); $HP = [int]($WIN_H * $SC)

function WinOrigin { @([int]($S.x - $WP / 2), [int]($S.y - ($WIN_H - $FEET_PAD) * $SC)) }

# ---------------------------------------------------------------- thoai
function LayoutBubble {
    # tinh cho dat bong bong (toa do logic), kep trong man hinh, roi nho vung hit moi
    $sz = [Art]::Measure($S.bText)
    $bw = $sz.Width + 22; $bh = $sz.Height + 16
    $wa = Area $S.x $S.y
    $winX = ($S.x - $WP / 2) / $SC                                   # toa do logic cua mep trai cua so
    $waX = $wa.X / $SC; $waW = $wa.Width / $SC
    $bx = $WIN_W / 2 - $bw / 2
    $bx = [Math]::Max($bx, $waX - $winX + 4)
    $bx = [Math]::Min($bx, $waX + $waW - $winX - $bw - 4)
    $bx = [Math]::Max(0, [Math]::Min($bx, $WIN_W - $bw))
    $S.bRect = @($bx, ($BUB_BOTTOM - $bh), $bw, $bh)
}

function Say([string]$text, [double]$secs = 0) {
    if ($S.muted) { return }
    $S.recent.Add($text); if ($S.recent.Count -gt 10) { $S.recent.RemoveAt(0) }
    if ($secs -le 0) { $secs = [Math]::Min(8.0, [Math]::Max(3.0, 2.2 + $text.Length * 0.07)) / [Math]::Sqrt($K) }
    $S.bText = $text; $S.bUntil = (Now) + $secs
    LayoutBubble
}
function HideBubble { $S.bText = $null; $S.bRect = $null }

# ---------------------------------------------------------------- server thoai
# ~15 phut mot lan gui (gio + tieu de cua so dang focus) len server (dia chi + token nhap o hop thoai), nhan ve 1 cau.
# Server giu API key (server/cat_server.py). Bo qua hop thoai = meo cam. Loi mang -> im lang.
function NewAiRequest([string]$url, [string]$token, [string]$title, [string]$event = 'periodic') {
    if ($title.Length -gt 200) { $title = $title.Substring(0, 200) }
    $d = Get-Date
    $body = @{ weekday = $Weekdays[[int]$d.DayOfWeek]; time = $d.ToString('HH:mm'); window_title = $title; event = $event; client_id = $clientId } | ConvertTo-Json -Compress
    $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Post), $url
    if ($token) { $req.Headers.Add('Authorization', "Bearer $token") }
    $req.Content = New-Object System.Net.Http.StringContent $body, ([System.Text.Encoding]::UTF8), 'application/json'
    $req
}
function StartAi {
    $ev = if ($S.greeted) { 'periodic' } else { 'greeting' }      # lan goi dau sau khi mo = loi chao
    $S.greeted = $true
    $S.aiTask = $http.SendAsync((NewAiRequest $serverUrl $serverToken ([Native]::ForegroundTitle($form.Handle)) $ev))
}
function ParseLine($resp) {
    $json = $resp.Content.ReadAsStringAsync().Result | ConvertFrom-Json
    $text = ([string]$json.line).Trim().Trim([char[]]@([char]34, [char]39, [char]0x201C, [char]0x201D)) -replace '\s+', ' '
    if ($text.Length -gt 0 -and $text.Length -le 120 -and ($text -split ' ').Count -le 16) { return $text }
    $null
}
# Kiem tra ket noi dong bo (chi dung trong hop thoai). -> @{ ok; line; msg }
function TestServer([string]$url, [string]$token) {
    try {
        $resp = $http.SendAsync((NewAiRequest $url $token 'kết nối thử' 'greeting')).Result
        if ($resp.IsSuccessStatusCode) { return @{ ok = $true; line = (ParseLine $resp); msg = '' } }
        $code = [int]$resp.StatusCode
        $msg = switch ($code) {
            401 { 'Sai token.' }
            429 { 'Server báo gọi quá dày, thử lại sau 1 phút.' }
            { $_ -eq 500 -or $_ -eq 502 } { 'Server chạy nhưng không gọi được model (kiểm tra API key ở phía server).' }
            default { "Server trả lỗi $code." }
        }
        return @{ ok = $false; line = $null; msg = $msg }
    } catch {
        return @{ ok = $false; line = $null; msg = 'Không kết nối được server (đã chạy server chưa? địa chỉ đúng chưa?).' }
    }
}
# Hop thoai nhap dia chi + token. -> @{ url; token; line } hoac $null neu bo qua
function SettingsDialog([string]$url, [string]$token) {
    $r = @{ out = $null }
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'Mèo khinh đời - kết nối server'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterScreen'; $dlg.TopMost = $true
    $dlg.ClientSize = New-Object System.Drawing.Size 400, 235
    function Add-Ctl($ctl, $x, $y, $w, $h, $text) {
        $ctl.Location = New-Object System.Drawing.Point $x, $y
        $ctl.Size = New-Object System.Drawing.Size $w, $h
        if ($null -ne $text) { $ctl.Text = $text }
        $dlg.Controls.Add($ctl); $ctl
    }
    $null = Add-Ctl (New-Object System.Windows.Forms.Label) 12 10 376 36 'Nhập thông tin server thoại để mèo biết nói. Bỏ qua thì mèo sẽ im lặng.'
    $null = Add-Ctl (New-Object System.Windows.Forms.Label) 12 52 376 18 'Địa chỉ server:'
    $tbUrl = Add-Ctl (New-Object System.Windows.Forms.TextBox) 12 70 376 24 $(if ($url) { $url } else { 'http://127.0.0.1:8787/line' })
    $null = Add-Ctl (New-Object System.Windows.Forms.Label) 12 102 376 18 'Token:'
    $tbTok = Add-Ctl (New-Object System.Windows.Forms.TextBox) 12 120 376 24 $token
    $tbTok.UseSystemPasswordChar = $true
    $chk = Add-Ctl (New-Object System.Windows.Forms.CheckBox) 12 150 200 22 'Hiện token'
    $st = Add-Ctl (New-Object System.Windows.Forms.Label) 12 176 376 22 ''
    $btnSkip = Add-Ctl (New-Object System.Windows.Forms.Button) 12 202 90 26 'Bỏ qua'
    $btnNoTest = Add-Ctl (New-Object System.Windows.Forms.Button) 150 202 140 26 'Lưu không kiểm tra'
    $btnSave = Add-Ctl (New-Object System.Windows.Forms.Button) 298 202 90 26 'Lưu'
    $dlg.AcceptButton = $btnSave
    $chk.Add_CheckedChanged({ $tbTok.UseSystemPasswordChar = -not $chk.Checked }.GetNewClosure())
    $btnSkip.Add_Click({ $dlg.Close() }.GetNewClosure())
    $btnNoTest.Add_Click({
        $u = NormalizeUrl $tbUrl.Text; $t = $tbTok.Text.Trim()
        if (-not $u -or -not $t) { $st.ForeColor = [System.Drawing.Color]::Firebrick; $st.Text = 'Cần nhập cả địa chỉ và token.'; return }
        $r.out = @{ url = $u; token = $t; line = $null }; $dlg.Close()
    }.GetNewClosure())
    $btnSave.Add_Click({
        $u = NormalizeUrl $tbUrl.Text; $t = $tbTok.Text.Trim()
        if (-not $u -or -not $t) { $st.ForeColor = [System.Drawing.Color]::Firebrick; $st.Text = 'Cần nhập cả địa chỉ và token.'; return }
        $st.ForeColor = [System.Drawing.Color]::Gray; $st.Text = 'Đang kiểm tra kết nối...'; $dlg.Refresh()
        $res = TestServer $u $t
        if ($res.ok) { $r.out = @{ url = $u; token = $t; line = $res.line }; $dlg.Close() }
        else { $st.ForeColor = [System.Drawing.Color]::Firebrick; $st.Text = 'Thất bại: ' + $res.msg }
    }.GetNewClosure())
    $null = $dlg.ShowDialog()
    $dlg.Dispose()
    $r.out
}
# Mo hop thoai (lan dau chay, hoac tu menu). Thanh cong thi meo noi luon cau server vua tra.
function OpenSettings {
    $me = $CurCat
    $res = SettingsDialog $serverUrl $serverToken
    if ($null -ne $me) { SetCur $me }                      # trong luc hop thoai mo, timer co the da doi meo hien tai
    if (-not $res) { return }
    $script:serverUrl = $res.url; $script:serverToken = $res.token
    $null = New-Item -ItemType Directory -Force -Path $cfgDir
    SaveCfgKey 'url' $res.url; SaveCfgKey 'token' $res.token; SaveCfgKey 'size' $sizeKey     # SaveCfgKey giu nguyen id / fed / mice
    $S.nextAi = (Now) + (Rnd 840 960)
    if ($res.line) { $S.greeted = $true; $S.aiLine = $res.line }
}
function PollAi {
    $task = $S.aiTask
    if ($null -eq $task -or -not $task.IsCompleted) { return }
    $S.aiTask = $null
    try {
        if ($task.IsFaulted -or $task.IsCanceled) { return }
        $resp = $task.Result
        if (-not $resp.IsSuccessStatusCode) { return }
        $text = ParseLine $resp
        if ($text) { $S.aiLine = $text }
    } catch { }
}

# Khong con thoai ngau nhien: meo chi noi khi bi tuong tac hoac khi server gui cau ve.
function MaybeSpeak([double]$now) {
    if ($S.bText -and $now -gt $S.bUntil) { HideBubble }
    if ($S.primary -and $serverUrl -and $null -eq $S.aiTask -and $now -ge $S.nextAi) {
        $S.nextAi = $now + (Rnd 840 960)                           # ~15 phut
        try { StartAi } catch { $S.aiTask = $null }
    }
    PollAi
    if ($S.aiLine -and -not $S.muted -and -not $S.bText -and @('sleep', 'carry', 'fall', 'jump', 'startle', 'inhome') -notcontains $S.state) {
        $line = $S.aiLine; $S.aiLine = $null
        Say $line (9.0 / [Math]::Sqrt($K))
    }
}

# ---------------------------------------------------------------- may trang thai
# walk/sit/chase : tren mat dat hoac mep cua so ($S.surf)
# sleep          : chuot im lau; thuc khi chuot dong day (ve cham 2 fps)
# startle        : bi choc -> nhay giat minh roi chay di
# carry          : dang bi keo; tha ra -> fall (roi, dap xuong mat dat / mep cua so)
# jump           : nhay parabol len mep tren cua so
function Enter([string]$st, $dur = $null) {
    $S.state = $st; $S.t = 0.0; $S.dur = $dur
    if ($st -ne 'startle') { $S.hop = 0.0 }
    if ($st -ne 'fall') { $S.pendingSlap = $false }
}
function Bounds {
    $wa = Area $S.x $S.y
    $lo = $wa.X + $MARGIN * $SC; $hi = $wa.X + $wa.Width - $MARGIN * $SC
    if ($S.surf) {
        $lo = [Math]::Max($lo, $S.surf.Left + 30 * $SC)
        $hi = [Math]::Min($hi, $S.surf.Left + $S.surf.Width - 30 * $SC)
        if ($hi -lt $lo) { $hi = $lo }
    }
    , @($lo, $hi)
}
function EnterWalk($dur = $null, $speed = $null) {
    $b = Bounds
    $S.dir = if ($rng.NextDouble() -lt 0.5 -or $S.x -lt $b[0] + 20) { 1 } else { -1 }
    if ($S.x -gt $b[1] - 20) { $S.dir = -1 }
    $S.speed = if ($speed) { $speed * $SC } else { (RndRaw 40 70) * $SC }
    Enter 'walk' $(if ($dur) { $dur } else { Rnd 4 10 })
}
function EnterSit($kind = $null, $dur = $null) {
    if (-not $kind) { $kind = WPick @('sit', 'lick', 'yawn', 'wag') @(3, 3, 2, 2) }
    $S.sit = $kind
    $base = switch ($kind) { 'sit' { 3, 7 } 'lick' { 3, 6 } 'yawn' { 2.4, 2.8 } default { 2.5, 5 } }
    Enter 'sit' $(if ($dur) { $dur } else { Rnd $base[0] $base[1] })
}
function RefreshSurfaces([double]$now) {
    $S.lastSurfPoll = $now
    try { $S.surfs = @([Native]::GetWindows($form.Handle)) } catch { $S.surfs = @() }
}
function PerchCandidates {
    $wa = Area $S.x $S.y
    $floor = $wa.Y + $wa.Height
    @($S.surfs | Where-Object {
        $_.Width -ge 200 * $SC -and $_.Top -ge $wa.Y + 130 * $SC -and $_.Top -le $floor - 70 * $SC -and
        ($floor - $_.Top) -le 650 * $SC -and ($_.Left + $_.Width) -ge $wa.X + 150 * $SC -and
        $_.Left -le $wa.X + $wa.Width - 150 * $SC })
}
function StartJump($w) {
    $wa = Area $S.x $S.y
    $lo = [Math]::Max($w.Left + 40 * $SC, $wa.X + $MARGIN * $SC)
    $hi = [Math]::Min($w.Left + $w.Width - 40 * $SC, $wa.X + $wa.Width - $MARGIN * $SC)
    if ($hi -le $lo) { EnterSit; return }
    $tx = RndRaw $lo $hi; $ty = [double]$w.Top
    $dist = [Math]::Sqrt([Math]::Pow($tx - $S.x, 2) + [Math]::Pow($ty - $S.y, 2))
    $S.jump = @{ x0 = $S.x; y0 = $S.y; x1 = $tx; y1 = $ty; T = 0.45 + $dist / (1500.0 * $SC); w = $w }
    $S.dir = if ($tx -gt $S.x) { 1 } else { -1 }
    Enter 'jump'
}
function Fullness { [Math]::Max(0.0, [Math]::Min(1.0, 1.0 - ((EpochNow) - $S.fedAt) / ($FULL_SECS / $K))) }
function Beg([double]$now) {
    $S.nextBeg = $now + (Rnd $BEG_EVERY[0] $BEG_EVERY[1])
    $S.begUntil = $now + 10.0 / [Math]::Sqrt($K)
    Say (Pick $MEOWS) (2.4 / [Math]::Sqrt($K))
}
function BumpFullness([double]$delta) {
    $new = [Math]::Min(1.0, (Fullness) + $delta)
    $S.fedAt = (EpochNow) - (1.0 - $new) * ($FULL_SECS / $K)
    $S.begUntil = 0.0; $S.nextBeg = (Now) + $BEG_FIRST / $K
}
function StartFeed {
    $S.feedPhase = 'go'
    $S.dir = if ($S.food.x -ge $S.x) { 1 } else { -1 }
    Enter 'feed'
}
function FinishEating {
    $S.food = $null
    $S.fedAt = EpochNow
    $S.begUntil = 0.0; $S.nextBeg = (Now) + $BEG_FIRST / $K
    if ($S.primary) { try { SaveCfgKey 'fed' $S.fedAt } catch { } }
    Enter 'happy' (3.0 / [Math]::Sqrt($K))
}
function StartHunt {
    $S.huntPhase = 'chase'
    $S.dir = if ($S.mouse.x -ge $S.x) { 1 } else { -1 }
    Enter 'hunt'
}
# tha con ca xuong san gan meo; meo tu chay toi an
function MenuFeed {
    if ($S.state -eq 'carry') { return }
    $b = Bounds; $lo = $b[0]; $hi = $b[1]
    $fx = $S.x
    for ($n = 0; $n -lt 12; $n++) {
        $sgn = if ($rng.NextDouble() -lt 0.5) { -1 } else { 1 }
        $fx = $S.x + $sgn * (RndRaw 90 140) * $SC
        if ($fx -ge $lo -and $fx -le $hi) { break }
    }
    $fx = [Math]::Max($lo, [Math]::Min($hi, $fx))
    $S.food = @{ x = [double]$fx; born = (Now); bite = 0.0 }
    $S.lastMove = Now
    if (@('walk', 'sit', 'happy', 'chase', 'sleep', 'feed', 'starve') -contains $S.state) { StartFeed }   # trang thai khac: an sau khi xong
}
# tha con chuot chay tren san; meo tu ruot va vo
function MenuMouse {
    if ($null -ne $S.mouse -or $S.state -eq 'carry') { return }
    $b = Bounds; $lo = $b[0]; $hi = $b[1]
    $side = -$S.dir
    $mx = $S.x + $side * (RndRaw 100 ($MOUSE_RANGE - 10)) * $SC
    if ($mx -lt $lo -or $mx -gt $hi) {
        $side = -$side
        $mx = [Math]::Max($lo, [Math]::Min($hi, $S.x + $side * (RndRaw 100 ($MOUSE_RANGE - 10)) * $SC))
    }
    $S.mouse = @{ x = [double]$mx; dir = [int]$side; born = (Now); pause = 0.0; pauseT = 0.0 }
    $S.lastMove = Now
    if (@('walk', 'sit', 'happy', 'chase', 'sleep', 'starve') -contains $S.state -and $null -eq $S.food) { StartHunt }
}
function HuntStep([double]$dt, [double]$now, [double]$lo, [double]$hi) {
    $m = $S.mouse
    if ($null -eq $m -and $S.huntPhase -ne 'eat') { EnterSit; return }   # (pha eat: chuot da bi bat nen khong con nua)
    if ($S.huntPhase -eq 'chase') {
        $mdx = $m.x - $S.x
        if (($now - $m.born) -gt 0.3) {                                  # chuot da cham dat
            $m.pauseT -= $dt
            if ($m.pause -gt 0) { $m.pause -= $dt }                      # chuot khung lai mot nhip
            else {
                $m.dir = if ($mdx -ge 0) { 1 } else { -1 }                # chay tron khoi meo
                $nx = $m.x + $m.dir * $MOUSE_SPEED * $SC * $dt
                $limLo = [Math]::Max($lo, $S.x - $MOUSE_RANGE * $SC); $limHi = [Math]::Min($hi, $S.x + $MOUSE_RANGE * $SC)
                $m.x = [Math]::Max($limLo, [Math]::Min($limHi, $nx))
                if ($m.pauseT -le 0) {
                    $m.pauseT = RndRaw 0.8 2.0
                    if ($rng.NextDouble() -lt 0.55) { $m.pause = RndRaw 0.2 0.4 }
                }
            }
            $S.dir = if ($mdx -ge 0) { 1 } else { -1 }
            $S.x = [Math]::Max($lo, [Math]::Min($hi, $S.x + $S.dir * $HUNT_SPEED * $SC * $dt))
        }
        if ([Math]::Abs($m.x - $S.x) -lt 26 * $SC) { $S.huntPhase = 'pounce'; $S.t = 0.0 }
        elseif ($S.t -gt 14) { $S.mouse = $null; EnterSit }               # chuot chui vao hang mat
    } elseif ($S.huntPhase -eq 'pounce') {
        $S.hop = [Math]::Max(0.0, [Math]::Sin([Math]::PI * [Math]::Min($S.t / 0.4, 1.0))) * 22
        if ($S.t -gt 0.4) {
            $S.mouse = $null; $S.huntPhase = 'eat'; $S.t = 0.0; $S.hop = 0.0
            Say 'Chít!' (1.2 / [Math]::Sqrt($K))
        }
    } else {
        if ($S.t -gt 2.4) {
            $S.mice = [int]$S.mice + 1
            BumpFullness $MOUSE_FOOD
            if ($S.primary) { try { SaveCfgKey 'mice' $S.mice; SaveCfgKey 'fed' $S.fedAt } catch { } }
            Enter 'happy' (2.5 / [Math]::Sqrt($K))
        }
    }
}
function PickNext([double]$now) {
    if ($null -ne $S.food) { StartFeed; return }                     # con ca tren san -> di an
    if ($null -ne $S.mouse) { StartHunt; return }                    # co chuot -> ruot
    if ((Fullness) -le 0.0) { Enter 'starve'; $S.nextBeg = $now; return }   # doi meo ma chua co gi an -> nam xuong keu
    $names = @('walk', 'sit'); $wts = @(40, 32)
    $grounded = ($null -eq $S.surf)
    if ($S.ptr -and [Math]::Abs($S.ptr.X - $S.x) -gt 160 * $SC) { $names += 'chase'; $wts += 12 }
    if ($grounded -and ($now - $S.lastSurfPoll) -gt 3) { RefreshSurfaces $now }
    $cand = @(PerchCandidates)
    if ($grounded -and $cand.Count -gt 0) { $names += 'perch'; $wts += 9 }
    switch (WPick $names $wts) {
        'walk'  { EnterWalk }
        'sit'   { EnterSit }
        'chase' { Enter 'chase' (Rnd 4 8); $S.speed = 150 * $SC }
        'perch' { StartJump (Pick $cand) }
    }
}
function Land {
    $S.vy = 0.0; $S.noLand = 0L
    $b = Bounds
    $S.x = [Math]::Max($b[0], [Math]::Min($b[1], $S.x))
    $pend = $S.pendingSlap
    EnterSit 'sit' (Rnd 1.5 3)
    if ($pend -and $null -eq $S.surf) { StartSlap }            # dang dinh di danh meo khac: xuong dat roi di (neu dap len cua so thi bo)
}
function DropOff {
    $S.noLand = $S.surf.Id; $S.surf = $null; $S.vy = 0.0
    Enter 'fall'
}
function FollowSurface([double]$now) {
    if (($now - $S.lastSurfPoll) -lt 0.5) { return }
    RefreshSurfaces $now
    $cur = $S.surfs | Where-Object { $_.Id -eq $S.surf.Id } | Select-Object -First 1
    if ($null -eq $cur -or $S.x -lt $cur.Left -or $S.x -gt $cur.Left + $cur.Width) { DropOff; return }
    $S.surf = $cur
    $S.y = [double]$cur.Top
    if ($now -gt $S.perchUntil) { DropOff }
}
function FallStep([double]$dt) {
    $old = $S.y
    $S.vy = [Math]::Min($FALL_MAX_V * $SC, $S.vy + $FALL_GRAVITY * $SC * $dt)      # roi cham, co van toc toi da
    $S.y += $S.vy * $dt
    $floor = FloorY
    foreach ($w in $S.surfs) {                                   # dap xuong mep cua so neu roi ngang qua
        if ($w.Id -ne $S.noLand -and $w.Width -gt 120 * $SC -and $old -le $w.Top + 1 -and $w.Top + 1 -le $S.y -and
            $S.x -ge $w.Left + 10 -and $S.x -le $w.Left + $w.Width - 10 -and $w.Top -lt $floor - 40 * $SC) {
            $S.surf = $w; $S.y = [double]$w.Top; $S.perchUntil = (Now) + (Rnd 8 20); Land; return
        }
    }
    if ($S.y -ge $floor) { $S.y = $floor; $S.surf = $null; Land }
}
function JumpStep {
    $j = $S.jump
    $u = [Math]::Min(1.0, $S.t / $j.T)
    $S.x = $j.x0 + ($j.x1 - $j.x0) * $u
    $S.y = $j.y0 + ($j.y1 - $j.y0) * $u - [Math]::Sin([Math]::PI * $u) * 70 * $SC
    if ($u -ge 1.0) {
        $S.surf = $j.w; $S.perchUntil = (Now) + (Rnd 8 20); $S.y = [double]$j.y1
        EnterSit 'sit' (Rnd 2 4)
    }
}
function Wake { EnterSit 'yawn' }

function Update([double]$dt, [double]$now) {
    $S.t += $dt
    $st = $S.state
    if ($st -eq 'carry' -or $st -eq 'inhome') { return }     # inhome: dang o trong nha (cua so an)
    if ($st -eq 'sleep') {                                       # chuot dong day -> thuc
        if ($now -gt $S.sleepLock -and ($now - $S.lastMove) -lt 0.6) { Wake }
        return
    }
    if (($st -eq 'walk' -or $st -eq 'sit') -and ($now - $S.lastMove) -gt $S.idleSleep -and $null -eq $S.surf) {
        Enter 'sleep'; return
    }
    if ($null -eq $S.food -and $null -eq $S.mouse -and @('walk', 'sit', 'happy', 'chase') -contains $st) {
        $f = Fullness
        if ($now -ge $S.nextBeg -and $f -lt $HUNGRY_AT) { Beg $now }
        if ($f -le 0.0) { Enter 'starve'; $S.nextBeg = $now; return }   # no ve 0: nam xuong keu doi
    }
    $b = Bounds; $lo = $b[0]; $hi = $b[1]
    switch ($st) {
        'brawl' { BrawlStep $dt $lo $hi }
        'home' {                                                 # dang di ve nha (nha o goc man hinh)
            if ($null -eq $House -or $S.surf) { EnterSit }
            else {
                $goal = [Math]::Max($lo, [Math]::Min($hi, $House.x))
                $dx = $goal - $S.x
                if ([Math]::Abs($dx) -gt 8 * $SC -and $S.t -lt 60) {
                    $S.dir = if ($dx -gt 0) { 1 } else { -1 }
                    $S.x = [Math]::Max($lo, [Math]::Min($hi, $S.x + $S.dir * 120 * $SC * $dt))
                } else { EnterHome }
            }
        }
        'starve' {
            if ((Fullness) -gt 0.0) { EnterSit }
            elseif ($now -ge $S.nextBeg) { $S.nextBeg = $now + (Rnd 3 5); Say (Pick $MEOWS) (2.2 / [Math]::Sqrt($K)) }
        }
        'feed' {
            if ($null -eq $S.food) { EnterSit }
            elseif ($S.feedPhase -eq 'go') {
                $dx = $S.food.x - $S.x
                if (($now - $S.food.born) -lt $FISH_DROP_SECS) { }          # ca con dang roi
                elseif ([Math]::Abs($dx) -gt (30 + 30 * $CAT_SCALE) * $SC -and $S.t -lt 12) {
                    $S.dir = if ($dx -gt 0) { 1 } else { -1 }
                    $S.x = [Math]::Max($lo, [Math]::Min($hi, $S.x + $S.dir * 110 * $SC * $dt))
                } else {
                    $S.feedPhase = 'eat'; $S.t = 0.0
                    $S.dir = if ($dx -gt 0) { 1 } else { -1 }
                }
            } else {
                $S.food.bite = [Math]::Min(1.0, $S.t / $EAT_SECS)
                if ($S.t -gt $EAT_SECS) { FinishEating }
            }
        }
        'hunt' { HuntStep $dt $now $lo $hi }
        'walk' {
            $S.x += $S.dir * $S.speed * $dt
            if ($S.x -lt $lo -or $S.x -gt $hi) { $S.x = [Math]::Max($lo, [Math]::Min($hi, $S.x)); $S.dir = -$S.dir }
            if ($S.t -gt $S.dur) { PickNext $now }
        }
        { $_ -eq 'sit' -or $_ -eq 'happy' } { if ($S.t -gt $S.dur) { PickNext $now } }
        'chase' {
            $dx = $S.ptr.X - $S.x
            if ([Math]::Abs($dx) -gt 28 * $SC) {
                $S.dir = if ($dx -gt 0) { 1 } else { -1 }
                $S.x = [Math]::Max($lo, [Math]::Min($hi, $S.x + $S.dir * $S.speed * $dt))
            }
            if ([Math]::Abs($dx) -le 28 * $SC -or $S.t -gt $S.dur) {  # duoi kip hoac het hung -> bo di
                EnterWalk (Rnd 3 6) 60
                $S.dir = if ($dx -gt 0) { -1 } else { 1 }
            }
        }
        'startle' {
            $S.hop = [Math]::Max(0.0, [Math]::Sin([Math]::PI * [Math]::Min($S.t / 0.45, 1.0))) * 24
            if ($S.t -gt 0.9) {
                EnterWalk (Rnd 1.5 3) 150
                $S.dir = if ($S.ptr.X -gt $S.x) { -1 } else { 1 }
            }
        }
        'fall' { FallStep $dt }
        'jump' { JumpStep }
    }
    if ($S.surf -and @('walk', 'sit', 'chase', 'happy', 'feed', 'hunt', 'starve') -contains $S.state) { FollowSurface $now }
}

# ---------------------------------------------------------------- ve + click-through
function PoseName {
    switch ($S.state) {
        'chase' { 'walk' } 'walk' { 'walk' } 'sit' { $S.sit } 'happy' { 'happy' }
        'home' { 'walk' }
        'brawl' { if ($null -eq $S.brawl -or $S.brawl.phase -eq 'go') { 'walk' } else { 'scratch' } }
        'feed' { if ($S.feedPhase -eq 'go') { 'walk' } else { 'lick' } }
        'hunt' { if ($S.huntPhase -eq 'chase') { 'walk' } elseif ($S.huntPhase -eq 'pounce') { 'jump' } else { 'lick' } }
        default { $S.state }
    }
}

function HitRects {
    # vung nhan chuot (toa do man hinh, pixel): hitbox meo + bong bong
    $o = WinOrigin
    $r = @(, @(($o[0] + ($WIN_W / 2 - $CAT_HALF_W) * $SC), ($o[1] + $CAT_TOP * $SC), (2 * $CAT_HALF_W * $SC), (($WIN_H - $CAT_TOP) * $SC)))
    if ($S.bRect) {
        $b = $S.bRect
        $r += , @(($o[0] + $b[0] * $SC), ($o[1] + $b[1] * $SC), ($b[2] * $SC), (($b[3] + 10) * $SC))
    }
    , $r                                                   # dau phay: giu nguyen mang long nhau
}
function InRects($rects, $p) {
    foreach ($r in @($rects)) {
        if ($p.X -ge $r[0] -and $p.X -lt $r[0] + $r[2] -and $p.Y -ge $r[1] -and $p.Y -lt $r[1] + $r[3]) { return $true }
    }
    $false
}

# Click-through: ngoai hitbox thi bat WS_EX_TRANSPARENT (chuot xuyen xuong cua so duoi),
# trong hitbox (hoac dang keo tha) thi tat de nhan chuot. Chay bang timer rieng 50ms
# de van nhay du khi meo dang ngu (timer chinh cham lai).
function UpdateClickThrough {
    $p = [System.Windows.Forms.Cursor]::Position
    $inside = ($null -ne $S.press) -or (InRects (HitRects) $p)
    $want = -not $inside
    if ($S.hitOn -ne $want) { $S.hitOn = $want; [Native]::SetClickThrough($form.Handle, $want) }
}

function Render {
    $pose = PoseName
    $px = 0.0; $py = 0.0
    if ($S.ptr) {
        $px = [Math]::Max(-1, [Math]::Min(1, ($S.ptr.X - $S.x) / (300.0 * $SC)))
        $py = [Math]::Max(-1, [Math]::Min(1, ($S.ptr.Y - ($S.y - 60 * $CAT_SCALE * $SC)) / (300.0 * $SC)))
    }
    $prog = 0.0
    if ($pose -eq 'scratch') {                                   # cao lien tuc; hai meo lech pha
        $lead = ($null -ne $S.brawl -and [object]::ReferenceEquals($S.brawl.a, $CurCat))
        $prog = ($S.clock * 3.0 + $(if ($lead) { 0.0 } else { 0.5 })) % 1.0
    }
    if ($pose -eq 'yawn') { $prog = [Math]::Min(1.0, $S.t / [Math]::Max([double]$S.dur, 0.01)) }
    $bt = $null; $bx = 0; $by = 0; $bw = 0; $bh = 0
    if ($S.bText -and $S.bRect) { $bt = $S.bText; $bx = $S.bRect[0]; $by = $S.bRect[1]; $bw = $S.bRect[2]; $bh = $S.bRect[3] }
    $fishX = 0.0; $fishY = 0.0; $fishBite = -1.0
    if ($null -ne $S.food) {                                       # ca roi deu, cham, lac lu nhu la
        $u = [Math]::Min(1.0, ((Now) - $S.food.born) / $FISH_DROP_SECS)
        $fishY = $WIN_H - $FEET_PAD - (1 - $u) * 120
        $fishX = ($S.food.x - $S.x) / $SC + $WIN_W / 2 + [Math]::Sin($u * 9) * 7 * (1 - $u)
        $fishBite = $S.food.bite
    }
    $mx = 0.0; $my = 0.0; $mdir = 0; $mrun = $false
    if ($null -ne $S.mouse) {
        $m = $S.mouse
        $u = [Math]::Min(1.0, ((Now) - $m.born) / 0.3)
        $mx = ($m.x - $S.x) / $SC + $WIN_W / 2
        $my = $WIN_H - $FEET_PAD - [Math]::Pow(1 - $u, 2) * 70
        $mdir = [int]$m.dir; $mrun = ($m.pause -le 0)
    }
    $th = $false; $thx = 0.0; $thy = 0.0
    $lying = ($S.state -eq 'starve')
    if ($null -eq $bt -and ($lying -or ((Now) -lt $S.begUntil -and @('sit', 'walk', 'happy', 'chase') -contains $S.state))) {
        $th = $true
        $off = if ($lying) { 62.0 } else { 112.0 }
        $thx = $WIN_W / 2 + 38 * $CAT_SCALE + 24
        $thy = $WIN_H - $FEET_PAD - $S.hop - $off * $CAT_SCALE - 14
    }
    [Art]::Paint($gfx, [single]$SC, $pose, $S.clock, $S.coat, $S.dir, [single]$px, [single]$py, $prog, $S.hop, $bt,
        [single]$bx, [single]$by, [single]$bw, [single]$bh, [bool]$S.cushion,
        [single]$fishX, [single]$fishY, [single]$fishBite, [single]$mx, [single]$my, [int]$mdir, [bool]$mrun,
        [bool]$th, [single]$thx, [single]$thy)
    $o = WinOrigin
    [Native]::Present($form.Handle, $bmp, $o[0], $o[1])
}

# ---------------------------------------------------------------- chuot / menu
function SetCur($c) {
    $script:CurCat = $c; $script:S = $c.S; $script:form = $c.form; $script:bmp = $c.bmp; $script:gfx = $c.gfx
}

function PollPointer([double]$now) {
    $p = [System.Windows.Forms.Cursor]::Position
    if ($null -eq $S.lastPtr -or [Math]::Abs($p.X - $S.lastPtr.X) + [Math]::Abs($p.Y - $S.lastPtr.Y) -gt 3) { $S.lastMove = $now; $S.lastPtr = $p }
    $S.ptr = $p
}

function Poke {
    $now = Now
    $S.pokes.Add($now); if ($S.pokes.Count -gt 4) { $S.pokes.RemoveAt(0) }
    $S.lastMove = $now
    Enter 'startle' 0.9
}

# ---------------------------------------------------------------- nhieu meo: mau, danh nhau, nha
function Slappable($c) {
    ($null -eq $c.S.surf) -and (@('carry', 'fall', 'jump', 'inhome') -notcontains $c.S.state)
}
function CoatTaken([int]$coat) {                                # mau nay da co meo KHAC (khong phai meo hien tai) dung chua
    foreach ($c in $Cats) {
        if (-not [object]::ReferenceEquals($c, $CurCat) -and $c.S.coat -eq $coat) { return $true }
    }
    return $false
}
function SetCoat([int]$idx) {
    if (CoatTaken $idx) { return }                              # cac meo khong duoc trung mau
    $S.coat = $idx
}

# Danh nhau: ai bi danh cung lao vao cao nhau. $other = meo bi danh (hashtable meo)
function MenuSlap($tgt) {
    if ([object]::ReferenceEquals($tgt, $CurCat) -or $tgt.dead -or -not (Slappable $tgt) -or @('carry', 'jump') -contains $S.state) { return }
    $S.slapTarget = $tgt
    if ($S.surf -or $S.state -eq 'fall') {
        $S.pendingSlap = $true                                  # dang tren cua so / dang roi: xuong dat roi di
        if ($S.surf) { DropOff }
        return
    }
    StartSlap
}
function StartSlap {
    $tgt = $S.slapTarget
    if ($null -eq $tgt -or $tgt.dead -or -not (Slappable $tgt)) { return }
    StartBrawl $tgt
}
function StartBrawl($other) {
    $me = $CurCat
    $gap = (70 * $CAT_SCALE + 10) * $SC
    $mid = ($me.S.x + $other.S.x) / 2
    $shared = @{ phase = 'go'; t = 0.0; a = $me; b = $other }
    if ($me.S.x -le $other.S.x) { $me.S.brawlX = $mid - $gap / 2; $other.S.brawlX = $mid + $gap / 2 }
    else { $other.S.brawlX = $mid - $gap / 2; $me.S.brawlX = $mid + $gap / 2 }
    foreach ($c in @($me, $other)) {
        SetCur $c
        $S.brawl = $shared; $S.lastMove = Now
        Enter 'brawl'
    }
    SetCur $me
    Say 'Grừ!' (1.8 / [Math]::Sqrt($K))
    SetCur $other
    Say 'Meo meo!' (1.8 / [Math]::Sqrt($K))
    SetCur $me
}
function BrawlStep([double]$dt, [double]$lo, [double]$hi) {
    $me = $CurCat
    $b = $S.brawl
    $lead = $false; $mate = $null
    if ($null -ne $b) {
        if ([object]::ReferenceEquals($b.a, $me)) { $lead = $true; $mate = $b.b } else { $mate = $b.a }
    }
    if ($null -eq $b -or $mate.dead -or $mate.S.state -ne 'brawl' -or -not [object]::ReferenceEquals($mate.S.brawl, $b)) {
        $S.brawl = $null; EnterSit; return                     # ban dong hanh bi keo / choc / an: dung
    }
    if ($lead) { $b.t += $dt }                                  # chi meo khoi xuong tinh gio
    if ($b.phase -eq 'go') {
        $dx = $S.brawlX - $S.x
        if ([Math]::Abs($dx) -gt 6 * $SC) {
            $S.dir = if ($dx -gt 0) { 1 } else { -1 }
            $S.x = [Math]::Max($lo, [Math]::Min($hi, $S.x + $S.dir * 170 * $SC * $dt))
        }
        if ($lead) {
            if ([Math]::Abs($me.S.brawlX - $me.S.x) -le 6 * $SC -and [Math]::Abs($mate.S.brawlX - $mate.S.x) -le 6 * $SC) {
                $b.phase = 'fight'; $b.t = 0.0
            } elseif ($b.t -gt 12) {                            # khong toi duoc nhau (ket mep man hinh): bo
                foreach ($c in @($me, $mate)) { SetCur $c; $S.brawl = $null; EnterSit }
                SetCur $me
            }
        }
    } else {
        $S.dir = if ($mate.S.x -gt $S.x) { 1 } else { -1 }
        $S.x = $S.brawlX + [Math]::Sin($S.t * 38) * 2.5 * $SC     # rung lac khi danh
        $ph = if ($lead) { 0.0 } else { 1.6 }
        $S.hop = [Math]::Abs([Math]::Sin($S.t * 13 + $ph)) * 5
        if ($lead -and $b.t -gt 3.4 / [Math]::Sqrt($K)) {
            foreach ($c in @($me, $mate)) {                     # danh xong: ai ve cho nay liem long
                SetCur $c; $S.brawl = $null; $S.x = $S.brawlX; EnterSit 'lick' (Rnd 3 5)
            }
            SetCur $me
        }
    }
}

# ---- nha meo: cua so rieng o goc duoi-phai man hinh; meo "Ve nha" thi vao trong (cua so meo an)
function HouseMetrics {
    $script:HouseWPx = [int]([Art]::HouseW * $CAT_SCALE * $SC) + [int](4 * $SC)
    $script:HouseHPx = [int]([Art]::HouseH * $CAT_SCALE * $SC) + [int](4 * $SC)
}
function HouseLayout {
    $p0 = $Cats[0].S
    $a = Area $p0.x $p0.y
    $House.ox = [int]($a.X + $a.Width - $HouseWPx - 6 * $SC)
    $House.oy = [int]($a.Y + $a.Height - $HouseHPx + 4 * $SC)
    $House.x = [double]($House.ox + $HouseWPx / 2)
}
function AddHouse {
    if ($null -ne $House -or $Cats.Count -eq 0) { return }
    HouseMetrics
    $f = New-Object CatForm
    $f.FormBorderStyle = 'None'
    $f.ShowInTaskbar = $false
    $f.StartPosition = 'Manual'
    $f.TopMost = $true
    $f.Size = New-Object System.Drawing.Size $HouseWPx, $HouseHPx
    $f.Location = New-Object System.Drawing.Point -32000, -32000
    $hb = New-Object System.Drawing.Bitmap $HouseWPx, $HouseHPx, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $hg = [System.Drawing.Graphics]::FromImage($hb)
    $null = $f.Handle
    $script:House = @{ form = $f; bmp = $hb; gfx = $hg; x = 0.0; ox = 0; oy = 0; lastDraw = 0.0; lastTop = 0.0; dirty = $true
        residents = New-Object System.Collections.ArrayList }
    $f.Add_MouseDown($onHouseDown)
    HouseLayout
    $f.Show()
}
function HouseResize {
    HouseMetrics
    $House.gfx.Dispose(); $House.bmp.Dispose()
    $House.bmp = New-Object System.Drawing.Bitmap $HouseWPx, $HouseHPx, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $House.gfx = [System.Drawing.Graphics]::FromImage($House.bmp)
    $House.form.Size = New-Object System.Drawing.Size $HouseWPx, $HouseHPx
    HouseLayout
    $House.dirty = $true
}
function TickHouse([double]$now) {
    if ($House.dirty -or ($House.residents.Count -gt 0 -and ($now - $House.lastDraw) -gt 0.14)) {
        $House.dirty = $false; $House.lastDraw = $now
        $coats = [int[]]@($House.residents | ForEach-Object { [int]$_.S.coat })
        [Art]::PaintHouse($House.gfx, [single]$SC, $coats, [double]$now)
        [Native]::Present($House.form.Handle, $House.bmp, $House.ox, $House.oy)
    }
    if (($now - $House.lastTop) -gt 5) { $House.lastTop = $now; [Native]::KeepOnTop($House.form.Handle) }
}
function HideHouse {
    if ($null -eq $House) { return }
    foreach ($c in @($House.residents)) { LeaveHome $c }       # tha meo ra truoc
    $h = $House
    $script:House = $null
    $h.form.Close(); $h.gfx.Dispose(); $h.bmp.Dispose()
}
function GoHome {
    if ($null -eq $House -or -not (Slappable $CurCat)) { return }
    $S.lastMove = Now
    $S.dir = if ($House.x -ge $S.x) { 1 } else { -1 }
    Enter 'home'
}
function EnterHome {                                            # vao nha: an cua so meo; nha ve meo ngoi trong cua
    Enter 'inhome'
    HideBubble
    $form.Hide()
    if ($null -ne $House -and -not $House.residents.Contains($CurCat)) {
        $null = $House.residents.Add($CurCat)
        $House.dirty = $true
    }
}
function LeaveHome($c) {                                        # di choi: hien lai ben canh nha
    SetCur $c
    if ($S.state -ne 'inhome') { return }
    if ($null -ne $House) { $House.residents.Remove($c); $House.dirty = $true }
    $wa = Area $S.x $S.y
    $x = if ($null -ne $House) { $House.x - $HouseWPx / 2 - 40 * $CAT_SCALE * $SC } else { $S.x }
    $S.x = [Math]::Max($wa.X + $MARGIN * $SC, [Math]::Min($wa.X + $wa.Width - $MARGIN * $SC, $x))
    $S.y = FloorY
    $S.hitOn = $null
    $form.Show()
    $S.lastMove = Now
    Enter 'happy' (2.0 / [Math]::Sqrt($K))
}

function AddCat {
    $base = $CurCat
    $free = @()
    for ($i = 0; $i -lt $CoatNames.Count; $i++) {
        $used = $false
        foreach ($c in $Cats) { if ($c.S.coat -eq $i) { $used = $true } }
        if (-not $used) { $free += $i }
    }
    if ($free.Count -eq 0) { return }                           # het mau: khong them
    $st = NewState ([int]$free[0]) $false
    $wa = Area $base.S.x $base.S.y
    $sgn = if ($rng.NextDouble() -lt 0.5) { -1 } else { 1 }
    $x = $base.S.x + $sgn * (RndRaw 110 180) * $SC
    $st.x = [Math]::Max($wa.X + $MARGIN * $SC, [Math]::Min($wa.X + $wa.Width - $MARGIN * $SC, $x))
    $st.y = [double]($wa.Y + $wa.Height)
    $now = Now
    $st.last = $now; $st.lastMove = $now; $st.fedAt = EpochNow; $st.nextBeg = $now + $BEG_FIRST / $K
    $cat = NewCat $st
    $null = $Cats.Add($cat)
    SetCur $cat
    Enter 'sit' 1.5
    $cat.form.Show()
    SetCur $base
}
function HideCat($c) {                                          # an meo phu (meo goc khong an duoc)
    if ($c.S.primary -or $c.dead) { return }
    $c.dead = $true
    $Cats.Remove($c)
    $c.form.Close(); $c.gfx.Dispose(); $c.bmp.Dispose()
    if ([object]::ReferenceEquals($CurCat, $c)) { SetCur $Cats[0] }
}

# ---------------------------------------------------------------- cua so meo + su kien chuot
# Handler la scriptblock cap script (khong tao trong ham) de chay duoc sau nay; meo duoc xac dinh qua $sender.Tag.
$onDown = {
    param($sender, $e)
    SetCur $sender.Tag
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
        ShowCatMenu
    } elseif ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        # bam vao bong bong -> tat bong bong
        if ($S.bRect -and $e.Y / $SC -lt $CAT_TOP) { HideBubble; return }
        $c = [System.Windows.Forms.Cursor]::Position
        $S.press = @{ rx = $c.X; ry = $c.Y; cx = $S.x; cy = $S.y; moved = $false }
    }
}
$onMove = {
    param($sender, $e)
    SetCur $sender.Tag
    $c = [System.Windows.Forms.Cursor]::Position
    if ($S.press) {
        $p = $S.press
        if (-not $p.moved -and ([Math]::Abs($c.X - $p.rx) + [Math]::Abs($c.Y - $p.ry)) -gt 8) {
            $p.moved = $true; $S.surf = $null; $S.noLand = 0L
            Enter 'carry'
        }
        if ($p.moved) {
            $S.x = $p.cx + $c.X - $p.rx; $S.y = $p.cy + $c.Y - $p.ry
            $S.dir = if ($c.X -ge $p.rx) { 1 } else { -1 }
        }
        return
    }
    # vuot ve: re chuot lien tuc qua meo
    $now = Now
    $S.pets.Add($now); if ($S.pets.Count -gt 25) { $S.pets.RemoveAt(0) }
    if ($S.pets.Count -ge 25 -and ($now - $S.pets[0]) -lt 2.5 -and @('sit', 'walk', 'sleep') -contains $S.state) {
        $S.pets.Clear()
        Enter 'happy' (3.5 / [Math]::Sqrt($K))
    }
}
$onUp = {
    param($sender, $e)
    SetCur $sender.Tag
    $p = $S.press; $S.press = $null
    if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Left -or $null -eq $p) { return }
    if ($p.moved) {                                              # tha ra -> roi
        RefreshSurfaces (Now); $S.vy = 0.0; Enter 'fall'
    } else { Poke }
}
function NewCat($state) {
    $f = New-Object CatForm
    $f.FormBorderStyle = 'None'
    $f.ShowInTaskbar = $false
    $f.StartPosition = 'Manual'
    $f.TopMost = $true
    $f.Size = New-Object System.Drawing.Size $WP, $HP
    $f.Location = New-Object System.Drawing.Point -32000, -32000      # tranh nhay hinh truoc lan Present dau
    $b = New-Object System.Drawing.Bitmap $WP, $HP, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($b)
    $null = $f.Handle                                                 # tao handle som
    $cat = @{ S = $state; form = $f; bmp = $b; gfx = $g; dead = $false }
    $f.Tag = $cat
    $f.Add_MouseDown($onDown); $f.Add_MouseMove($onMove); $f.Add_MouseUp($onUp)
    $cat
}

# Doi kich thuoc (dung chung cho moi meo va nha): ghi vao config, dat lai bong bong / nha
function SaveSize { SaveCfgKey 'size' $sizeKey }
function ApplySize([string]$key) {
    SetCatSize $key
    try { SaveSize } catch { }
    $prev = $CurCat
    foreach ($c in @($Cats)) { if (-not $c.dead) { SetCur $c; if ($S.bText) { LayoutBubble } } }
    if ($null -ne $prev) { SetCur $prev }
    if ($null -ne $House) { HouseResize }
}

# ---------------------------------------------------------------- menu (dung lai moi lan mo: theo mau, nha, meo khac...)
function AddItem($parent, [string]$text, $handler, $cat, $arg = $null, [bool]$enabled = $true) {
    $it = New-Object System.Windows.Forms.ToolStripMenuItem $text
    $it.Tag = @{ cat = $cat; arg = $arg }
    $it.Enabled = $enabled
    if ($null -ne $handler) { $it.Add_Click($handler) }
    if ($parent -is [System.Windows.Forms.ToolStripMenuItem]) { $null = $parent.DropDownItems.Add($it) }
    else { $null = $parent.Items.Add($it) }
    $it
}
$onFeed = { param($s2, $e2) SetCur $s2.Tag.cat; MenuFeed }
$onMouse = { param($s2, $e2) SetCur $s2.Tag.cat; MenuMouse }
$onFight = { param($s2, $e2) SetCur $s2.Tag.cat; MenuSlap $s2.Tag.arg }
$onGoHome = { param($s2, $e2) SetCur $s2.Tag.cat; GoHome }
$onSleep = {
    param($s2, $e2)
    SetCur $s2.Tag.cat
    if ($S.surf) { return }
    Enter 'sleep'; $S.sleepLock = (Now) + 15.0 / $K          # bo qua chuot mot luc
}
$onCushion = { param($s2, $e2) SetCur $s2.Tag.cat; $S.cushion = -not $S.cushion }
$onMute = {
    param($s2, $e2)
    SetCur $s2.Tag.cat
    $S.muted = -not $S.muted
    if ($S.muted) { HideBubble }
}
$onSettings = { param($s2, $e2) SetCur $s2.Tag.cat; OpenSettings }
$onCoat = { param($s2, $e2) SetCur $s2.Tag.cat; SetCoat ([int]$s2.Tag.arg) }
$onSize = { param($s2, $e2) ApplySize ([string]$s2.Tag.arg) }
$onAddCat = { param($s2, $e2) SetCur $s2.Tag.cat; AddCat }
$onAddHouse = { param($s2, $e2) AddHouse }
$onQuit = { param($s2, $e2) $Cats[0].form.Close() }
$onHideCat = { param($s2, $e2) HideCat $s2.Tag.cat }
$onLeave = { param($s2, $e2) LeaveHome $s2.Tag.arg }
$onLeaveAll = { param($s2, $e2) foreach ($c in @($House.residents)) { LeaveHome $c } }
$onHideHouse = { param($s2, $e2) HideHouse }

function ShowCatMenu {
    $cat = $CurCat
    if ($null -ne $script:lastMenu) { try { $script:lastMenu.Dispose() } catch { } }
    $m = New-Object System.Windows.Forms.ContextMenuStrip
    $script:lastMenu = $m
    $null = AddItem $m ('Độ no: {0}% · Đã bắt {1} chuột' -f [int][Math]::Round((Fullness) * 100), $S.mice) $null $cat $null $false
    $null = AddItem $m 'Cho ăn' $onFeed $cat
    $null = AddItem $m 'Thả chuột' $onMouse $cat
    foreach ($o in @($Cats)) {                                  # moi meo khac dang co: mot muc "Danh meo ..."
        if (-not [object]::ReferenceEquals($o, $cat)) {
            $null = AddItem $m ('Đánh mèo ' + $CoatNames[$o.S.coat].ToLower()) $onFight $cat $o (Slappable $o)
        }
    }
    if ($null -ne $House) { $null = AddItem $m 'Về nhà' $onGoHome $cat $null (Slappable $cat) }
    $null = AddItem $m 'Cho ngủ' $onSleep $cat
    $null = AddItem $m $(if ($S.cushion) { 'Bỏ đệm' } else { 'Thêm đệm' }) $onCushion $cat
    $null = AddItem $m $(if ($S.muted) { 'Nói đi' } else { 'Im đi' }) $onMute $cat
    if ($S.primary) { $null = AddItem $m 'Cài đặt server...' $onSettings $cat }    # chi meo goc co chat AI
    $miColor = New-Object System.Windows.Forms.ToolStripMenuItem 'Đổi màu lông'
    for ($ci = 0; $ci -lt $CoatNames.Count; $ci++) {
        $label = $CoatNames[$ci]
        if ($ci -eq $S.coat) { $label = $label + ' ✓' }
        $null = AddItem $miColor $label $onCoat $cat $ci (-not (CoatTaken $ci))
    }
    $null = $m.Items.Add($miColor)
    $miSize = New-Object System.Windows.Forms.ToolStripMenuItem 'Kích thước'
    for ($zi = 0; $zi -lt 3; $zi++) {
        $zit = AddItem $miSize ($SizeNames[$zi]) $onSize $cat ($SizeKeys[$zi])
        $zit.Checked = ($SizeKeys[$zi] -eq $sizeKey)
    }
    $null = $m.Items.Add($miSize)
    $null = $m.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $free = $CoatNames.Count - $Cats.Count
    $null = AddItem $m $(if ($free -gt 0) { 'Thêm mèo' } else { 'Thêm mèo (đã hết màu)' }) $onAddCat $cat $null ($free -gt 0)
    if ($null -eq $House) { $null = AddItem $m 'Thêm nhà cho mèo' $onAddHouse $cat }
    $null = $m.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    if ($S.primary) { $null = AddItem $m 'Thoát' $onQuit $cat }
    else { $null = AddItem $m 'Ẩn mèo này' $onHideCat $cat }
    $m.Show([System.Windows.Forms.Cursor]::Position)
}

$onHouseDown = {
    param($sender, $e)
    if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Right -or $null -eq $House) { return }
    if ($null -ne $script:lastMenu) { try { $script:lastMenu.Dispose() } catch { } }
    $m = New-Object System.Windows.Forms.ContextMenuStrip
    $script:lastMenu = $m
    foreach ($c in @($House.residents)) {
        $null = AddItem $m ('Cho mèo ' + $CoatNames[$c.S.coat].ToLower() + ' đi chơi') $onLeave $null $c
    }
    if ($House.residents.Count -gt 1) { $null = AddItem $m 'Cho tất cả đi chơi' $onLeaveAll $null }
    if ($House.residents.Count -gt 0) { $null = $m.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) }
    $null = AddItem $m 'Ẩn nhà' $onHideHouse $null
    $m.Show([System.Windows.Forms.Cursor]::Position)
}

# ---------------------------------------------------------------- vong lap
# Chay cho tung meo (sau SetCur). Ghi chu ky tick mong muon vao $tickWant (khong tra gia tri: ham PowerShell
# se nuot moi dong xuat ra thanh gia tri tra ve).
function TickCat($c, [double]$now) {
    SetCur $c
    $dt = [Math]::Min($now - $S.last, 0.1); $S.last = $now
    if ($S.state -eq 'sleep') { $S.clock = $now % 1000 } else { $S.clock += $dt }
    PollPointer $now
    Update $dt $now
    MaybeSpeak $now
    $script:tickWant = 40
    if ($c.dead) { return }
    if ($S.state -eq 'inhome') { $script:tickWant = 500; return }   # o trong nha: cua so an, khong ve
    if ($S.bText) { LayoutBubble }
    Render
    if (($now - $S.lastTop) -gt 5) { $S.lastTop = $now; [Native]::KeepOnTop($form.Handle) }
    # ngu: tam dung animation (2 fps); ngoi: 15 fps; di chuyen: 25 fps
    $script:tickWant = if ($S.state -eq 'sleep') { 500 } elseif ($S.state -eq 'sit' -or $S.state -eq 'happy') { 66 } else { 40 }
}
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 40
$timer.Add_Tick({
    $now = Now
    $want = 500
    foreach ($c in @($Cats)) {
        if ($c.dead) { continue }
        try {
            TickCat $c $now
            if ($tickWant -lt $want) { $want = $tickWant }
        } catch {
            Add-Content -Path $errLog -Value ("{0} {1}" -f (Get-Date), $_.Exception.ToString())
        }
    }
    if ($null -ne $House) {
        try {
            TickHouse $now
            if ($House.residents.Count -gt 0 -and $want -gt 66) { $want = 66 }
        } catch {
            Add-Content -Path $errLog -Value ("{0} {1}" -f (Get-Date), $_.Exception.ToString())
        }
    }
    if ($want -ne $timer.Interval) { $timer.Interval = $want }
})
$hitTimer = New-Object System.Windows.Forms.Timer
$hitTimer.Interval = 50
$hitTimer.Add_Tick({
    foreach ($c in @($Cats)) {
        if ($c.dead -or $c.S.state -eq 'inhome') { continue }
        try { SetCur $c; UpdateClickThrough } catch { }
    }
})

# ---------------------------------------------------------------- khoi dong: tao meo goc
$primaryCat = NewCat $S
$null = $Cats.Add($primaryCat)
SetCur $primaryCat
$primaryCat.form.Add_Shown({
    param($sender, $e)
    SetCur $sender.Tag
    $now = Now
    $S.last = $now; $S.lastMove = $now
    $S.nextAi = $now + 3.0                                        # goi server ngay khi mo (sau 3 giay), roi ~15 phut/lan
    $wa = Area 400 400
    $S.x = $wa.X + $wa.Width * 0.4; $S.y = [double]($wa.Y + $wa.Height)
    Enter 'sit' 1.5
    $timer.Start(); $hitTimer.Start()
    if ($needSetup) { OpenSettings }                              # chua co token: hoi ngay khi mo
})
$primaryCat.form.Add_FormClosed({ $timer.Stop(); $hitTimer.Stop() })

[System.Windows.Forms.Application]::Run($primaryCat.form)
