# Window Magic: windows pour out of the taskbar when they open and back into it when minimised, like the Mac genie effect, shrink away when closed, and have Mac-style coloured buttons. The taskbar floats like a Dock.
param([switch]$Test)

# ---- Change this to taste ----
$Duration = 380   # milliseconds
$Dock = $true     # $false for the normal taskbar
# ------------------------------

$code = @'
using System; using System.Collections.Concurrent; using System.Collections.Generic; using System.Diagnostics; using System.Drawing; using System.Drawing.Drawing2D; using System.Drawing.Imaging; using System.Runtime.InteropServices; using System.Text; using System.Threading; using System.Threading.Tasks; using System.Windows.Automation; using System.Windows.Forms;

[StructLayout(LayoutKind.Sequential)] public struct Box { public int L, T, R, B; }
public struct Row { public double L, R, Y; }

// A see-through, click-through sheet over the whole screen.
public class Sheet : Form {
    [DllImport("user32.dll")] static extern bool SetLayeredWindowAttributes(IntPtr h, int key, byte alpha, int flags);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, int flags);
    [DllImport("dwmapi.dll")] static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref Box margins);
    public Sheet() : this(true) { }
    public Sheet(bool clear) {
        FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; BackColor = Color.Black;
        Rectangle s = Screen.PrimaryScreen.Bounds;
        Bounds = new Rectangle(s.X, s.Y, s.Width, s.Height - 1);   // one row short, so it never counts as a full-screen app
        SetLayeredWindowAttributes(Handle, 0, 255, 2);
        Box all = new Box { L = -1, T = -1, R = -1, B = -1 };
        if (clear) DwmExtendFrameIntoClientArea(Handle, ref all);
    }
    protected override CreateParams CreateParams {
        get { CreateParams p = base.CreateParams; p.ClassStyle |= 0x20; p.ExStyle |= 0x80000 | 0x20 | 0x80 | 0x8000000 | 8; return p; }
    }
    [DllImport("user32.dll")] static extern bool SetWindowDisplayAffinity(IntPtr h, int how);
    public void Unfilmed() { SetWindowDisplayAffinity(Handle, 0x11); }   // left out of screen pictures
    public void Fade(byte alpha) { SetLayeredWindowAttributes(Handle, 0, alpha, 2); }
    public void Up() { Up(new IntPtr(-1)); }
    public void Up(IntPtr below) { SetWindowPos(Handle, below, 0, 0, 0, 0, 0x1 | 0x2 | 0x10 | 0x40); }
    public void Down() { SetWindowPos(Handle, IntPtr.Zero, 0, 0, 0, 0, 0x1 | 0x2 | 0x4 | 0x10 | 0x80); }
}

// Draws one picture, bent and scaled by the graphics chip.
public class Painter : Sheet {
    [StructLayout(LayoutKind.Sequential, Pack = 1)] struct Format {
        public short Size, Version; public int Flags; public byte Type, Color, R, Rs, G, Gs, B, Bs, Alpha, As, Acc, Ar, Ag, Ab, Aa, Depth, Stencil, Aux, Layer, Reserved; public int M1, M2, M3;
    }
    [StructLayout(LayoutKind.Sequential)] struct Blur { public int Flags, On; public IntPtr Region; public int Max; }
    delegate bool SwapInterval(int n);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("gdi32.dll")] static extern int ChoosePixelFormat(IntPtr dc, ref Format f);
    [DllImport("gdi32.dll")] static extern bool SetPixelFormat(IntPtr dc, int i, ref Format f);
    [DllImport("gdi32.dll")] static extern bool SwapBuffers(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateRectRgn(int a, int b, int c, int d);
    [DllImport("dwmapi.dll")] static extern int DwmEnableBlurBehindWindow(IntPtr h, ref Blur b);
    [DllImport("opengl32.dll")] static extern IntPtr wglCreateContext(IntPtr dc);
    [DllImport("opengl32.dll")] static extern bool wglMakeCurrent(IntPtr dc, IntPtr rc);
    [DllImport("opengl32.dll")] static extern IntPtr wglGetProcAddress(string name);
    [DllImport("opengl32.dll")] static extern void glOrtho(double l, double r, double b, double t, double n, double f);
    [DllImport("opengl32.dll")] static extern void glEnable(int what);
    [DllImport("opengl32.dll")] static extern void glBlendFunc(int a, int b);
    [DllImport("opengl32.dll")] static extern void glClearColor(float r, float g, float b, float a);
    [DllImport("opengl32.dll")] static extern void glClear(int what);
    [DllImport("opengl32.dll")] static extern void glTexParameteri(int target, int name, int v);
    [DllImport("opengl32.dll")] static extern void glPixelStorei(int name, int v);
    [DllImport("opengl32.dll")] static extern void glTexImage2D(int target, int level, int inside, int w, int h, int border, int format, int type, IntPtr data);
    [DllImport("opengl32.dll")] static extern void glTexSubImage2D(int target, int level, int x, int y, int w, int h, int format, int type, IntPtr data);
    [DllImport("opengl32.dll")] static extern void glBegin(int mode);
    [DllImport("opengl32.dll")] static extern void glEnd();
    [DllImport("opengl32.dll")] static extern void glColor4f(float r, float g, float b, float a);
    [DllImport("opengl32.dll")] static extern void glTexCoord2d(double x, double y);
    [DllImport("opengl32.dll")] static extern void glVertex2d(double x, double y);

    readonly IntPtr dc; int wide, high; double[] cuts, inset; Row[] rows;

    public Painter() {
        dc = GetDC(Handle);
        Format f = new Format { Size = 40, Version = 1, Flags = 0x4 | 0x20 | 0x1 | 0x8000, Color = 32, Alpha = 8 };
        if (!SetPixelFormat(dc, ChoosePixelFormat(dc, ref f), ref f) || !wglMakeCurrent(dc, wglCreateContext(dc))) throw new Exception("No graphics support");
        Blur b = new Blur { Flags = 3, On = 1, Region = CreateRectRgn(0, 0, -1, -1) };
        DwmEnableBlurBehindWindow(Handle, ref b);
        IntPtr swap = wglGetProcAddress("wglSwapIntervalEXT");
        if (swap != IntPtr.Zero) ((SwapInterval)Marshal.GetDelegateForFunctionPointer(swap, typeof(SwapInterval)))(1);
        glOrtho(0, Width, Height, 0, -1, 1);
        glEnable(0xDE1); glEnable(0xBE2); glBlendFunc(1, 0x303);
        glTexParameteri(0xDE1, 0x2801, 0x2703); glTexParameteri(0xDE1, 0x2800, 0x2601);   // smooth when small and when large
        glTexParameteri(0xDE1, 0x2802, 0x812F); glTexParameteri(0xDE1, 0x2803, 0x812F);
        glTexParameteri(0xDE1, 0x84FE, 8); glTexParameteri(0xDE1, 0x8191, 1);
        Clear();
    }
    public void Picture(IntPtr pixels, int stride, int w, int h, int corner, bool fresh) {
        glPixelStorei(0xCF2, stride);
        if (fresh) glTexImage2D(0xDE1, 0, 0x8051, w, h, 0, 0x80E1, 0x1401, pixels); else glTexSubImage2D(0xDE1, 0, 0, 0, w, h, 0x80E1, 0x1401, pixels);
        if (!fresh) return;
        wide = w; high = h;
        // Many thin rows, with one per pixel at the rounded corners.
        List<double> y = new List<double>(), x = new List<double>();
        for (int i = 0; i < corner; i++) { y.Add(i); x.Add(corner - Math.Sqrt(corner * corner - (corner - i) * (corner - i))); }
        for (int i = 0; i <= 160; i++) { y.Add(corner + (h - 2.0 * corner) * i / 160); x.Add(0); }
        for (int i = corner - 1; i >= 0; i--) { y.Add(h - i); x.Add(corner - Math.Sqrt(corner * corner - (corner - i) * (corner - i))); }
        cuts = y.ToArray(); inset = x.ToArray(); rows = new Row[cuts.Length];
    }
    public void Clear() { glClearColor(0, 0, 0, 0); glClear(0x4000); SwapBuffers(dc); }
    public void Bent(Box w, int icon, int bottom, double t) {
        glClear(0x4000);
        for (int i = 0; i < rows.Length; i++) {
            rows[i] = WindowMagic.Bend(w, icon, bottom, t, cuts[i] / high);
            double cut = inset[i] * (rows[i].R - rows[i].L) / wide;
            rows[i].L += cut; rows[i].R -= cut;
        }
        Draw(1);
    }
    // A closing window: a little smaller towards its middle, and fading.
    public void Shrunk(Box w, double t) {
        glClear(0x4000); double size = 1 - 0.1 * t, x = (w.L + w.R) / 2.0, y = (w.T + w.B) / 2.0;
        for (int i = 0; i < rows.Length; i++) {
            double half = (w.R - w.L) * (0.5 - inset[i] / wide) * size;
            rows[i] = new Row { L = x - half, R = x + half, Y = y + (w.B - w.T) * (cuts[i] / high - 0.5) * size };
        }
        Draw((float)(1 - t));
    }
    void Draw(float light) {
        // The middle, then a soft pixel down each side so the edges are not jagged.
        for (int part = 0; part < 3; part++) {
            glBegin(8);
            for (int i = 0; i < rows.Length; i++) {
                double v = cuts[i] / high, u = inset[i] / wide; Row r = rows[i];
                if (part == 0) { Point(r.L + 0.5, r.Y, u, v, light); Point(r.R - 0.5, r.Y, 1 - u, v, light); }
                else if (part == 1) { Point(r.L - 0.7, r.Y, u, v, 0); Point(r.L + 0.5, r.Y, u, v, light); }
                else { Point(r.R - 0.5, r.Y, 1 - u, v, light); Point(r.R + 0.7, r.Y, 1 - u, v, 0); }
            }
            glEnd();
        }
        SwapBuffers(dc);
    }
    static void Point(double x, double y, double u, double v, float a) { glColor4f(a, a, a, a); glTexCoord2d(u, v); glVertex2d(x, y); }
}

// Where a window has its minimise, maximise and close buttons, as distances from its right edge. 0 means it has none.
public class Strip { public long Key; public bool Plain, Locked; public int Tries, High; public int[] L = new int[3], R = new int[3]; public int Far { get { return Math.Max(L[0], Math.Max(L[1], L[2])); } } }

// Draws coloured dots over those buttons. The dots let every click through, so the real buttons below do the work.
public class Lights {
    class Dots : NativeWindow { public Point Place = new Point(int.MinValue, 0); public Size Size; public string Look = ""; public int[] Back; public bool On; public int Left; public long Key; }
    [StructLayout(LayoutKind.Sequential)] struct Blend { public byte Op, Flags, Alpha, Format; }
    delegate void WinEvent(IntPtr hook, int ev, IntPtr h, int obj, int child, int thread, int time);
    delegate bool EachWindow(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EachWindow f, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(int min, int max, IntPtr m, WinEvent f, int pid, int tid, int flags);
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SendMessageTimeoutW(IntPtr h, int m, IntPtr w, IntPtr l, int flags, int ms, out IntPtr result);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Box r);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeoutW(IntPtr h, int m, IntPtr w, int[] l, int flags, int ms, out IntPtr result);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, int what);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, int what);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern int GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, int flags);
    [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr h, IntPtr screen, IntPtr at, ref Size size, IntPtr from, ref Point start, int key, ref Blend b, int flags);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    [DllImport("gdi32.dll")] static extern bool StretchBlt(IntPtr to, int x, int y, int w, int h, IntPtr from, int fx, int fy, int fw, int fh, int op);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int what, out Box v, int size);

    readonly ConcurrentDictionary<IntPtr, Strip> strips = new ConcurrentDictionary<IntPtr, Strip>();
    readonly Dictionary<IntPtr, Dots> all = new Dictionary<IntPtr, Dots>();   // only used on the thread of the dots
    readonly ManualResetEvent set = new ManualResetEvent(false);
    Control home; WinEvent onEvent; System.Windows.Forms.Timer tick; int quick; IntPtr screen, paper, over; double zoom;

    // On its own thread, because the other one is busy during an animation.
    public Lights() {
        Thread t = new Thread(delegate() {
            home = new Control(); home.CreateControl(); IntPtr made = home.Handle; zoom = GetDpiForWindow(made) / 96.0;
            screen = GetDC(IntPtr.Zero); paper = CreateCompatibleDC(IntPtr.Zero); onEvent = Happened;
            // front window changed; closed, shown, hidden, order changed; moved; hidden or shown by the shell
            foreach (int[] ev in new int[][] { new int[] { 3, 3 }, new int[] { 0x16, 0x16 }, new int[] { 0x8001, 0x8004 }, new int[] { 0x800B, 0x800B }, new int[] { 0x8017, 0x8018 } }) SetWinEventHook(ev[0], ev[1], IntPtr.Zero, onEvent, 0, 0, 2);
            tick = new System.Windows.Forms.Timer { Interval = 50 }; tick.Tick += delegate { Tick(); }; tick.Start(); follow.Tick += delegate { Follow(); }; follow.Start(); press.Tick += delegate { Press(); };
            Thread g = new Thread(Guard) { IsBackground = true, Priority = ThreadPriority.AboveNormal }; g.SetApartmentState(ApartmentState.STA); g.Start();
            Application.Run();
        }) { IsBackground = true, Priority = ThreadPriority.AboveNormal };
        t.SetApartmentState(ApartmentState.STA); t.Start(); set.WaitOne();
    }
    // For the animations. 0 look again, 1 above everything, 2 away, 3 above its window and all other apps, but below what always stays on top. After 1, Top is what to stay below; after 3, Low is.
    public volatile object Top, Low, Of; volatile bool asked;
    public void Do(IntPtr h, int what) {
        if (what == 1 && Top != null && h.Equals(Of)) return;
        if (!home.IsHandleCreated) return;   // quitting
        asked = true;   // Tick stops early for this
        home.BeginInvoke((Action)delegate {
            asked = false; Dots d; all.TryGetValue(h, out d);
            if (what == 0 || what == 2) Top = Low = null;
            if (what == 0) { if (IsIconic(h)) Away(d); else Sync(h, true, false); Soon(); }   // at once, at the place known already: an app that just woke up answers late, and its own buttons would show meanwhile
            else if (what == 2) Away(d);
            else Raise(h, what == 3);
        }).AsyncWaitHandle.WaitOne(150);
    }
    void Raise(IntPtr h, bool early = false) {
        Dots d; Strip s; Top = Low = null; if (!all.TryGetValue(h, out d) || !strips.TryGetValue(h, out s) || !early && !IsIconic(h) || d.Look == "" || !d.On && s.Far == 0) return;
        IntPtr after = new IntPtr(-1);
        if (early) for (IntPtr w = GetWindow(h, 0); w != IntPtr.Zero && (GetWindowLong(w, -20) & 8) != 0; w = GetWindow(w, 2)) if (w != d.Handle) after = w;
        // Always on top first, or the next window that Windows brings forward would go over it.
        SetWindowPos(d.Handle, new IntPtr(-1), 0, 0, 0, 0, 0x53); if (early) SetWindowPos(d.Handle, after, 0, 0, 0, 0, 0x13); d.On = true; d.Left = early ? 0 : Environment.TickCount | 1; Of = h; if (early) Low = d.Handle; else Top = d.Handle;
    }
    void Soon() { quick = 5; tick.Interval = 60; }   // title bars change colour a moment later
    public volatile bool Rest;   // during an animation, which needs every frame
    void Tick() {
        if (Rest) return; floor = Screen.PrimaryScreen.WorkingArea.Bottom;
        if (quick > 0 && --quick == 0) tick.Interval = 1000; else if (tick.Interval == 50) tick.Interval = 1000;
        foreach (IntPtr h in new List<IntPtr>(all.Keys)) if (IsIconic(h) || !WindowMagic.Seen(h)) { if (IsIconic(h)) Leave(all[h]); else Away(all[h]); if (GetWindowLong(h, -16) == 0) Forget(h); }
        EnumWindows(delegate(IntPtr h, IntPtr l) { if (WindowMagic.Seen(h) && WindowMagic.Fits(h)) Sync(h, true); return !asked; }, IntPtr.Zero);
    }
    // Windows reports nothing about programs that run as administrator, such as Task Manager, so the one in front is looked at instead.
    readonly System.Windows.Forms.Timer follow = new System.Windows.Forms.Timer { Interval = 100 }; IntPtr front;
    void Follow() {
        if (Rest) return;
        IntPtr h = GetForegroundWindow(); Dots d; Strip s;
        if (h != front) {
            if (strips.TryGetValue(front, out s) && s.Locked && all.TryGetValue(front, out d)) { if (IsIconic(front) || !WindowMagic.Seen(front)) Away(d); else Sync(front, false); }
            front = h; if (WindowMagic.Seen(h) && WindowMagic.Fits(h) && Locked(h)) { Sync(h, true); Soon(); }
        }
        bool locked = strips.TryGetValue(h, out s) && s.Locked; int wait = locked ? 15 : 100; if (follow.Interval != wait) follow.Interval = wait;
        if (locked) { Hover(); Sync(h, false); }
    }
    static bool Locked(IntPtr h) { return Hit(h, 0, 0) < 0 && Marshal.GetLastWin32Error() == 5; }
    void Forget(IntPtr h) { Dots d; Strip s; if (all.TryGetValue(h, out d)) { d.DestroyHandle(); all.Remove(h); } strips.TryRemove(h, out s); }
    // The dots of a window that was just minimised stay a moment, for the animation to take over.
    static void Leave(Dots d) { if (d == null || !d.On) return; if (d.Left == 0) d.Left = Environment.TickCount | 1; else if (unchecked(Environment.TickCount - d.Left) > 400) Away(d); }
    static void Away(Dots d) { if (d != null && d.On) { d.On = false; d.Left = 0; SetWindowPos(d.Handle, IntPtr.Zero, 0, 0, 0, 0, 0x97); } }
    void Happened(IntPtr hook, int ev, IntPtr h, int obj, int child, int thread, int time) {
        if (ev == 0x800B && obj == -9) { Hover(); return; }
        if (ev == 3 || ev == 0x8004 && obj == 0 || ev == 0x8004 && obj == -4) { foreach (IntPtr w in new List<IntPtr>(all.Keys)) if (all[w].On) Sync(w, false); if (ev == 3) Soon(); return; }
        if (obj != 0 || child != 0 || h == IntPtr.Zero) return;
        if (ev == 0x16) { if (WindowMagic.Fits(h) && !WindowMagic.Faint(h)) Raise(h); return; }
        if (ev == 0x8001) { Forget(h); return; }
        if (all.ContainsKey(h)) { if (!IsIconic(h)) Sync(h, false); }
        else if (ev != 0x800B && GetAncestor(h, 2) == h) Soon();
    }
    // While the mouse is on the dots: a pressed one is darker, and the animation is told about the close dot.
    public Func<IntPtr, IAsyncResult> Yellow; public Action<IntPtr, bool> Red; readonly System.Windows.Forms.Timer press = new System.Windows.Forms.Timer { Interval = 15 }; int pressed = -1, turns; bool down;
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    void Press() {
        Hover();   // the window can also move away from a mouse that stays
        Strip s; if (over == IntPtr.Zero || !all.ContainsKey(over) || !strips.TryGetValue(over, out s)) { press.Stop(); pressed = -1; return; }
        bool was = down; down = GetAsyncKeyState(SystemInformation.MouseButtonsSwapped ? 2 : 1) < 0; int left = Frame(over).R - Cursor.Position.X, part = -1;
        for (int i = 0; i < 3; i++) if (left <= s.L[i] && left > s.R[i]) part = i;
        if (part == 2 && Red != null) { if (down && !was) Red(over, true); else if (!down && turns++ % 80 == 0) Red(over, false); } else turns = 0;
        int now = !down ? -1 : !was ? part : pressed; if (now != pressed) { pressed = now; Sync(over, false); if (now == 0 && Yellow != null) Yellow(over); }
    }
    // A click on the taskbar, which may minimise a window, is held back until a copy of the window is in place, or the window would be gone for a moment first.
    // Only while the mouse is on the taskbar, so nothing else is slowed down. Not for the dots: File Explorer ignores a click when the copy is there first.
    delegate IntPtr Mouse(int code, IntPtr what, IntPtr info);
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookExW(int kind, Mouse to, IntPtr module, int thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hook);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr what, IntPtr info);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandleW(string name);
    Control guard; Mouse onMouse; IntPtr mouse; volatile bool near; volatile int floor = int.MaxValue;
    void Guard() { guard = new Control(); guard.CreateControl(); IntPtr made = guard.Handle; onMouse = Clicked; set.Set(); Application.Run(); }
    void Watch(bool now) {
        if (now == near) return; near = now;
        guard.BeginInvoke((Action)delegate {
            if (near && mouse == IntPtr.Zero) mouse = SetWindowsHookExW(14, onMouse, GetModuleHandleW(null), 0);
            else if (!near && mouse != IntPtr.Zero) { UnhookWindowsHookEx(mouse); mouse = IntPtr.Zero; }
        });
    }
    IntPtr Clicked(int code, IntPtr what, IntPtr info) {
        if (code >= 0 && (int)what == 0x201 && Yellow != null) {
            if (Cursor.Position.Y >= floor) Yellow(GetForegroundWindow()).AsyncWaitHandle.WaitOne(60);
        }
        return CallNextHookEx(IntPtr.Zero, code, what, info);
    }
    void Hover() {
        Point p = Cursor.Position; IntPtr now = IntPtr.Zero; Watch(p.Y >= floor);
        foreach (KeyValuePair<IntPtr, Dots> a in all) if (a.Value.On && new Rectangle(a.Value.Place, a.Value.Size).Contains(p) && GetAncestor(WindowFromPoint(p), 2) == a.Key) now = a.Key;
        if (now == over) return;
        IntPtr was = over; over = now; foreach (IntPtr h in new IntPtr[] { was, now }) if (all.ContainsKey(h)) Sync(h, false);
        pressed = -1; turns = 0; down = true; press.Enabled = now != IntPtr.Zero;
    }

    static Box Frame(IntPtr h) {
        Box f; DwmGetWindowAttribute(h, 9, out f, 16);
        if (IsZoomed(h)) { Rectangle w = Screen.FromHandle(h).WorkingArea; f.R = Math.Min(f.R, w.Right); f.T = Math.Max(f.T, w.Top); }
        return f;
    }
    static int Hit(IntPtr h, int x, int y) { IntPtr r; return SendMessageTimeoutW(h, 0x84, IntPtr.Zero, new IntPtr((y << 16) | (x & 0xFFFF)), 2, 60, out r) == IntPtr.Zero ? -1 : (int)r; }
    // Windows knows the place of ordinary buttons. Apps that draw their own are asked what is at each spot along their top edge.
    // Until a new window can tell, its buttons are taken to be where that app had them before.
    readonly ConcurrentDictionary<string, Strip> known = new ConcurrentDictionary<string, Strip>();
    [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr h, out int id);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    // A full-screen window has no buttons, though Windows still names places for them. A maximised one sticks out of the screen, and a normal one of that size has an invisible edge.
    static bool Full(IntPtr h) { Box w, f; Rectangle s = Screen.FromHandle(h).Bounds; return GetWindowRect(h, out w) && DwmGetWindowAttribute(h, 9, out f, 16) == 0 && Rectangle.FromLTRB(w.L, w.T, w.R, w.B) == s && Rectangle.FromLTRB(f.L, f.T, f.R, f.B) == s; }
    Strip Find(IntPtr h, bool sure) {
        if (Full(h)) return new Strip();
        Strip s = Measure(h, sure), k; if (s.Far == 0 && s.Tries > 8) return s;
        int id; GetWindowThreadProcessId(h, out id); StringBuilder kind = new StringBuilder(99); GetClassNameW(h, kind, 99); string name = id + " " + s.Key + " " + kind;
        if (s.Far > 0) known[name] = s; else if (known.TryGetValue(name, out k)) return k;
        return s;
    }
    static bool Named(IntPtr h, string name) { int id; GetWindowThreadProcessId(h, out id); try { using (Process p = Process.GetProcessById(id)) return p.ProcessName == name; } catch (ArgumentException) { return false; } }   // just ended
    Strip Measure(IntPtr h, bool sure) {
        Box f = Frame(h); Strip s; long key = ((long)GetWindowLong(h, -16) << 32) | (long)GetDpiForWindow(h) << 1 | (IsZoomed(h) ? 1L : 0);
        int y = f.T + (int)(12 * zoom);
        if (strips.TryGetValue(h, out s) && s.Key == key && (s.Far > 0 ? !sure || !s.Plain && Hit(h, f.R - (s.L[2] + s.R[2]) / 2, y) == 20 : s.Tries > 30 || !sure)) return s;
        Strip old = s; bool same = old != null && old.Key == key; s = new Strip { Key = key, Tries = same && old.Far == 0 ? old.Tries + 1 : 0 };   // only counts failures in a row
        int[] codes = { 8, 9, 20 }, bar = new int[35]; int gap = 0; bar[0] = 140; IntPtr done;
        if (SendMessageTimeoutW(h, 0x33F, IntPtr.Zero, bar, 2, 60, out done) == IntPtr.Zero && same) { if (old.Far > 0) return old; s.Tries = old.Tries; }   // no answer means busy, not that the buttons are gone
        for (int i = 0; i < 3; i++) {
            int part = i == 2 ? 5 : i + 2, at = 11 + 4 * part; if ((bar[5 + part] & 0x18000) != 0 || bar[at + 2] - bar[at] < 8) continue;   // not there
            s.L[i] = f.R - bar[at]; s.R[i] = Math.Max(0, f.R - bar[at + 2]); s.High = bar[at + 3] - f.T;
        }
        bool plain = s.L[2] > 0 && s.High > 8; if (!plain) s = new Strip { Key = key, Tries = s.Tries };
        for (int d = 2; !plain && d < 280 * zoom && gap < 10 * zoom; d += 2) {
            int code = Hit(h, f.R - d, y), i = Array.IndexOf(codes, code);
            if (code < 0) break;
            if (i < 0) { if (s.L[2] > 0 || d > 40 * zoom) gap += 2; continue; }
            gap = 0; if (s.R[i] == 0) s.R[i] = d - 2; s.L[i] = d;
        }
        // shortcut: a program running as administrator is taken to have buttons of the usual width, measure the picture if one of them ever differs
        Box c, o; if (!plain && s.L[2] == 0 && Locked(h) && DwmGetWindowAttribute(h, 5, out c, 16) == 0 && c.R > c.L && GetWindowRect(h, out o)) {
            int one = (int)Math.Round(46 * GetDpiForWindow(h) / 96.0);
            for (int i = c.R - c.L > 2 * one ? 0 : 2; i < 3; i++) { s.R[i] = (2 - i) * one; s.L[i] = s.R[i] + one; }
            s.High = o.T + c.B - f.T; s.Locked = plain = true;
        }
        // shortcut: Docker Desktop never says where its buttons are, so they are written down here, measure again if an update moves them
        if (!plain && s.L[2] == 0 && (GetWindowLong(h, -16) & 0x30000) == 0x30000 && Named(h, "Docker Desktop")) {
            double one = GetDpiForWindow(h) / 96.0; int[] at = { 146, 100, 54, 8 };
            for (int i = 0; i < 3; i++) { s.L[i] = (int)Math.Round(at[i] * one); s.R[i] = (int)Math.Round(at[i + 1] * one); }
            s.High = (int)Math.Round(64 * one); plain = true;
        }
        // An app that is still loading answers with half a button, or with only some of them.
        bool half = s.L[0] == 0 && (GetWindowLong(h, -16) & 0x20000) != 0 && s.Tries < 8;
        for (int i = 0; i < 3; i++) if (s.L[i] > 0 && s.L[i] - s.R[i] < 20 * zoom) half = true;
        if (plain) { y = f.T; s.Plain = true; } else if (s.L[2] == 0 || half) s.L = new int[3];
        else while (s.High < 70 * zoom && Hit(h, f.R - (s.L[2] + s.R[2]) / 2, y + s.High) == 20) s.High += 2;
        s.High += y - f.T;
        if (IsIconic(h)) return old ?? s;   // minimised while measuring
        if (WindowMagic.Log && (old == null || old.Key != key || old.Far != s.Far)) Console.WriteLine("buttons of {0:x}: {1}-{2} {3}-{4} {5}-{6} high {7}", (long)h, s.L[0], s.R[0], s.L[1], s.R[1], s.L[2], s.R[2], s.High);
        strips[h] = s; return s;
    }

    void Sync(IntPtr h, bool look, bool ask = true) {
        Dots d; all.TryGetValue(h, out d);
        if (IsIconic(h)) { Leave(d); return; }
        if (!WindowMagic.Seen(h) || WindowMagic.Faint(h) || !WindowMagic.Fits(h)) { Away(d); return; }
        Strip s = Find(h, look && ask); if (IsIconic(h)) { Leave(d); return; } if (s.Far == 0) { Away(d); return; }
        if (d == null) { d = new Dots(); d.CreateHandle(new CreateParams { Style = unchecked((int)0x80000000), ExStyle = 0x80000 | 0x20 | 0x80 | 0x8000000 }); all[h] = d; }
        if (d.Key != s.Key) { d.Key = s.Key; Soon(); }   // maximised or back to normal: the first colours can be from halfway
        Box f = Frame(h); Point at = new Point(f.R - s.Far, f.T);
        if (d.Back == null || d.Back.Length != s.High || look) {
            if (GetAncestor(WindowFromPoint(new Point(at.X - 4, at.Y + s.High / 2)), 2) == h) d.Back = Column(screen, at.X, at.Y, s.High, 1);
            else if (d.Back == null || d.Back.Length != s.High) {
                if (GetForegroundWindow() != h) { Away(d); return; }   // behind another window
                d.Back = Column(screen, at.X, at.Y, s.High, 1);
            }
        }
        bool active = GetForegroundWindow() == h; int style = GetWindowLong(h, -16);
        int sum = 17; foreach (int c in d.Back) sum = unchecked(sum * 31 + c);
        string looks = sum + " " + s.Key + " " + s.Far + " " + active + (over == h ? pressed : -2);
        if (looks != d.Look) {
            using (Bitmap b = Draw(s, d.Back, active, over == h, IsZoomed(h), style, over == h ? pressed : -1)) {
                IntPtr picture = b.GetHbitmap(Color.FromArgb(0)), old = SelectObject(paper, picture);
                Size size = b.Size; Point zero = Point.Empty; Blend blend = new Blend { Alpha = 255, Format = 1 };
                UpdateLayeredWindow(d.Handle, screen, IntPtr.Zero, ref size, paper, ref zero, 0, ref blend, 2);
                SelectObject(paper, old); DeleteObject(picture); d.Size = size; d.Look = looks;
            }
        }
        if ((Top ?? Low) != null && h.Equals(Of)) return;
        // Just above its own window, and below whatever covers that.
        IntPtr above = GetWindow(h, 3); bool top = (GetWindowLong(h, -20) & 8) != 0;
        // Task Manager has a hidden helper window above it, and Windows refuses to put anything next to that one. Other apps can have them too.
        while (above != IntPtr.Zero && above != d.Handle && !WindowMagic.Seen(above)) above = GetWindow(above, 3);
        if (d.On && above == d.Handle && d.Place == at) return;
        int keep = above == d.Handle ? 4 : 0;
        if (above == IntPtr.Zero || !top && (GetWindowLong(above, -20) & 8) != 0) above = top ? new IntPtr(-1) : IntPtr.Zero;
        if (!top && (GetWindowLong(d.Handle, -20) & 8) != 0) SetWindowPos(d.Handle, new IntPtr(-2), 0, 0, 0, 0, 0x13);
        // Not HWND_TOP: Windows says yes to a background program, but leaves it behind the window in use.
        if (above == IntPtr.Zero) { SetWindowPos(d.Handle, new IntPtr(-1), at.X, at.Y, 0, 0, 0x1 | 0x10 | 0x40); SetWindowPos(d.Handle, new IntPtr(-2), 0, 0, 0, 0, 0x13); }
        else if (!SetWindowPos(d.Handle, above, at.X, at.Y, 0, 0, 0x1 | 0x10 | 0x40 | keep)) { d.On = true; Away(d); return; }
        d.Place = at; d.On = true; d.Left = 0;
    }
    // Also into the picture of a window that is about to open, so its buttons do not change at the end.
    public void Stamp(IntPtr h, IntPtr dc, Box outer, double scale, bool closing = false) {
        Strip s = Find(h, true); if (s.Far == 0) return;
        Box f = Frame(h); double x = (f.R - s.Far - outer.L) * scale, y = (f.T - outer.T) * scale;
        using (Bitmap b = Draw(s, Column(dc, (int)x, (int)y, s.High, scale), true, closing, IsZoomed(h), GetWindowLong(h, -16), closing ? 2 : -1))
        using (Graphics g = Graphics.FromHdc(dc)) g.DrawImage(b, (float)x, (float)y, (float)(b.Width * scale), (float)(b.Height * scale));
    }
    // The colours of the title bar from top to bottom, taken from the plainest line just left of the buttons.
    static int[] Column(IntPtr from, int x, int y, int high, double scale) {
        const int n = 12; int[] p = new int[n * high], best = new int[high]; long least = long.MaxValue;
        using (Bitmap b = new Bitmap(n, high, PixelFormat.Format32bppRgb)) {
            using (Graphics g = Graphics.FromImage(b)) { IntPtr to = g.GetHdc(); StretchBlt(to, 0, 0, n, high, from, x - (int)((n + 1) * scale), y, (int)(n * scale), (int)(high * scale), 0xCC0020); g.ReleaseHdc(to); }
            BitmapData data = b.LockBits(new Rectangle(0, 0, n, high), ImageLockMode.ReadOnly, b.PixelFormat); Marshal.Copy(data.Scan0, p, 0, p.Length); b.UnlockBits(data);
        }
        for (int i = n - 1; i >= 0; i--) {
            long rough = 0; for (int j = 1; j < high; j++) for (int k = 0; k < 24; k += 8) rough += Math.Abs((p[j * n + i] >> k & 255) - (p[(j - 1) * n + i] >> k & 255));
            if (rough < least) { least = rough; for (int j = 0; j < high; j++) best[j] = p[j * n + i] | unchecked((int)0xFF000000); }
        }
        return best;
    }
    Bitmap Draw(Strip s, int[] back, bool active, bool hover, bool filled, int style, int pressed) {
        int edge = filled ? 0 : 1, wide = s.Far - edge, high = s.High; Bitmap b = new Bitmap(wide, high, PixelFormat.Format32bppArgb);
        Color[] colors = { Color.FromArgb(254, 188, 46), Color.FromArgb(40, 200, 64), Color.FromArgb(255, 95, 87) };
        using (Graphics g = Graphics.FromImage(b)) {
            for (int y = 0; y < high; y++) using (Brush c = new SolidBrush(Color.FromArgb(back[y]))) g.FillRectangle(c, 0, y, wide, 1);
            g.SmoothingMode = SmoothingMode.AntiAlias; g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            bool dark = Color.FromArgb(back[high / 2]).GetBrightness() < 0.5; float r = (float)(6 * zoom), a = (float)(2.7 * zoom);
            for (int i = 0; i < 3; i++) {
                if (s.L[i] == 0) continue;
                bool dead = i == 0 && (style & 0x20000) == 0 || i == 1 && (style & 0x10000) == 0, lit = (active || hover) && !dead;
                float x = s.Far - (s.L[i] + (i == 2 && s.R[i] < 12 ? 0 : s.R[i])) / 2f, y = high / 2f;
                using (Brush c = new SolidBrush(lit ? i == pressed ? Color.FromArgb(colors[i].R * 3 / 4, colors[i].G * 3 / 4, colors[i].B * 3 / 4) : colors[i] : dark ? Color.FromArgb(70, 255, 255, 255) : Color.FromArgb(50, 0, 0, 0))) g.FillEllipse(c, x - r, y - r, 2 * r, 2 * r);
                if (!hover || dead) continue;
                using (Pen p = new Pen(Color.FromArgb(150, 0, 0, 0), (float)(1.3 * zoom))) using (Brush c = new SolidBrush(p.Color)) {
                    if (i == 0) g.DrawLine(p, x - a - 0.6f, y, x + a + 0.6f, y);
                    else if (i == 2) { g.DrawLine(p, x - a, y - a, x + a, y + a); g.DrawLine(p, x - a, y + a, x + a, y - a); }
                    else { g.FillPolygon(c, new PointF[] { new PointF(x - a, y - a), new PointF(x + a * 0.6f, y - a), new PointF(x - a, y + a * 0.6f) }); g.FillPolygon(c, new PointF[] { new PointF(x + a, y + a), new PointF(x - a * 0.6f, y + a), new PointF(x + a, y - a * 0.6f) }); }
                }
            }
        }
        // Leave the rounded corner of the window free.
        double round = 8 * zoom - 1;
        if (!filled) for (int y = 0; y < round; y++) for (int x = 0; x < round; x++) {
            double left = Math.Max(0, Math.Min(1, round + 0.5 - Math.Sqrt((x + 0.5) * (x + 0.5) + (y + 0.5) * (y + 0.5)))); int px = wide - (int)Math.Ceiling(round) + x, py = (int)Math.Ceiling(round) - 1 - y;
            if (left < 1 && px >= 0 && py < high) b.SetPixel(px, py, Color.FromArgb((int)(255 * left), b.GetPixel(px, py)));
        }
        return b;
    }
}

// Cuts the taskbar into rounded pieces that float: the apps, the clock side and the weather.
public class Dock {
    delegate bool Each(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, Each f, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr GetDesktopWindow();
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, int kind);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, System.Text.StringBuilder s, int n);
    // Finds a window inside the taskbar from the desktop down: after quick settings was open, Windows says the taskbar has no windows in it.
    public static IntPtr Inside(IntPtr bar, string kind) {
        IntPtr got = IntPtr.Zero; System.Text.StringBuilder s = new System.Text.StringBuilder(200);
        EnumChildWindows(GetDesktopWindow(), delegate(IntPtr h, IntPtr l) { if (GetClassNameW(h, s, 200) > 0 && s.ToString() == kind && GetAncestor(h, 2) == bar) got = h; return got == IntPtr.Zero; }, IntPtr.Zero); return got;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string kind, string name);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Box r);
    [DllImport("user32.dll")] static extern int GetWindowRgnBox(IntPtr h, out Box r);
    [DllImport("user32.dll")] static extern int SetWindowRgn(IntPtr h, IntPtr region, bool draw);
    [DllImport("user32.dll")] static extern int GetDpiForWindow(IntPtr h);
    [DllImport("gdi32.dll")] static extern IntPtr CreateRoundRectRgn(int l, int t, int r, int b, int w, int h);
    [DllImport("gdi32.dll")] static extern int CombineRgn(IntPtr to, IntPtr a, IntPtr b, int how);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    public static readonly AutoResetEvent Wake = new AutoResetEvent(false);   // an app opened or closed, so its icon will move
    IntPtr bar, clock; AutomationElement frame; string shape = ""; volatile bool stop;
    readonly Thread thread;
    public Dock() { thread = new Thread(Watch) { IsBackground = true }; thread.Start(); }
    public void Stop() { stop = true; Wake.Set(); thread.Join(1000); if (bar != IntPtr.Zero) SetWindowRgn(bar, IntPtr.Zero, true); }
    void Watch() {
        CacheRequest wanted = new CacheRequest(); wanted.Add(AutomationElement.BoundingRectangleProperty); wanted.Add(AutomationElement.AutomationIdProperty);
        int quick = 500;   // the taskbar is still filling up after signing in
        while (!stop) {
            try { using (wanted.Activate()) Shape(); } catch (Exception e) { frame = null; if (WindowMagic.Log) Console.WriteLine("dock: " + e.Message); }   // Explorer is restarting
            if (Wake.WaitOne(quick > 0 ? 40 : 2000)) quick = Math.Max(quick, 30); else if (quick > 0 && shape != "") quick--;
        }
    }
    void Shape() {
        IntPtr h = FindWindowW("Shell_TrayWnd", null); Box b, now, tray; if (h == IntPtr.Zero) shape = ""; if (h == IntPtr.Zero || !GetWindowRect(h, out b)) return;
        if (h != bar || frame == null || clock == IntPtr.Zero) { bar = h; shape = ""; clock = Inside(h, "TrayNotifyWnd"); frame = AutomationElement.FromHandle(Inside(h, "Windows.UI.Input.InputSite.WindowClass")).FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.AutomationIdProperty, "TaskbarFrame")); }
        if (frame == null || b.R - b.L < b.B - b.T || !GetWindowRect(clock, out tray)) return;
        double left = double.MaxValue, right = 0; List<double[]> parts = new List<double[]>();
        foreach (AutomationElement e in frame.FindAll(TreeScope.Children, Condition.TrueCondition)) {
            System.Windows.Rect r = e.Cached.BoundingRectangle; if (r.IsEmpty || r.Width < 1 || r.Right > tray.L + 1) continue;
            if (e.Cached.AutomationId == "WidgetsButton") parts.Add(new double[] { r.Left, r.Right }); else { left = Math.Min(left, r.Left); right = Math.Max(right, r.Right); }
        }
        if (right <= left) return;
        double z = GetDpiForWindow(h) / 96.0; int gap = (int)(3 * z), pad = (int)(6 * z), high = b.B - b.T, round = (int)(22 * z);
        parts.Add(new double[] { left - pad, right + pad }); parts.Add(new double[] { tray.L - pad, b.R - 2 * gap });
        string want = high + ""; foreach (double[] p in parts) want += " " + (int)p[0] + "-" + (int)p[1];
        if (want == shape && GetWindowRgnBox(h, out now) != 0) return;
        IntPtr all = CreateRoundRectRgn(0, 0, 0, 0, 0, 0);
        foreach (double[] p in parts) {
            int l = Math.Max(gap, (int)p[0] - b.L), r = (int)p[1] - b.L;
            // The second is one row of pixels at the very bottom, so a click with the mouse against the edge of the screen still counts.
            foreach (IntPtr x in new IntPtr[] { CreateRoundRectRgn(l, gap, r + 1, high - gap + 1, round, round), CreateRoundRectRgn(l + round / 2, high - 1, r - round / 2, high + 1, 0, 0) }) { CombineRgn(all, all, x, 2); DeleteObject(x); }
        }
        SetWindowRgn(h, all, true); shape = want; if (WindowMagic.Log) Console.WriteLine("dock " + want);
    }
}

public class WindowMagic {
    [StructLayout(LayoutKind.Sequential, Pack = 1)] struct Thumb { public int Flags; public Box To, From; public byte Opacity; public int Visible, ClientOnly; }
    [StructLayout(LayoutKind.Sequential)] struct Placement { public int Size, Flags, Show; public Point Min, Max; public Box Normal; }
    [StructLayout(LayoutKind.Sequential)] struct AnimationInfo { public int Size, On; }
    [StructLayout(LayoutKind.Sequential)] struct BitmapInfo { public int Size, W, H; public short Planes, Bits; public int Compression, Image, X, Y, Used, Important, Colors; }
    delegate bool EachWindow(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EachWindow f, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] static extern int GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool SystemParametersInfoW(int what, int size, ref AnimationInfo a, int save);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool SetPropW(IntPtr h, string name, IntPtr v);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetPropW(IntPtr h, string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr RemovePropW(IntPtr h, string name);
    delegate void WinEvent(IntPtr hook, int ev, IntPtr h, int obj, int child, int thread, int time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(int min, int max, IntPtr m, WinEvent f, int pid, int tid, int flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Box r);
    [DllImport("user32.dll")] static extern bool GetWindowPlacement(IntPtr h, ref Placement p);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, int what);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
    [DllImport("user32.dll")] static extern bool SetLayeredWindowAttributes(IntPtr h, int key, byte alpha, int flags);
    [DllImport("user32.dll")] static extern bool GetLayeredWindowAttributes(IntPtr h, out int key, out byte alpha, out int flags);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, int flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern bool SystemParametersInfoW(int what, int size, out int v, int save);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateDIBSection(IntPtr dc, ref BitmapInfo b, int usage, out IntPtr bits, IntPtr section, int offset);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr to, int x, int y, int w, int h, IntPtr from, int fx, int fy, int op);
    [DllImport("gdi32.dll")] static extern bool GdiFlush();
    [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int state);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int what, out int v, int size);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int what, out Box v, int size);
    [DllImport("dwmapi.dll")] static extern int DwmRegisterThumbnail(IntPtr to, IntPtr from, out IntPtr id);
    [DllImport("dwmapi.dll")] static extern int DwmUnregisterThumbnail(IntPtr id);
    [DllImport("dwmapi.dll")] static extern int DwmQueryThumbnailSourceSize(IntPtr id, out Size s);
    [DllImport("dwmapi.dll")] static extern int DwmUpdateThumbnailProperties(IntPtr id, ref Thumb p);
    [DllImport("dwmapi.dll")] static extern int DwmFlush();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int RegisterWindowMessageW(string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string kind, string name);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, int what, IntPtr w, IntPtr l);
    // Tells the dock of App Grid how much of a window that reaches the taskbar is there, 0 to 100, so its dark bar comes and goes with the window. 200 means an animation is about to start.
    static readonly int inkMessage = RegisterWindowMessageW("AppGridDockInk"); IntPtr inked; int ink = -1;
    void Ink(bool reaches, double there) {
        int now = (int)(there * 100); if (!reaches || now == ink) return; ink = now;
        if (!IsWindow(inked)) inked = FindWindowW(null, "App Grid Dock"); if (inked != IntPtr.Zero) PostMessage(inked, inkMessage, (IntPtr)now, IntPtr.Zero);
    }

    readonly int duration;
    readonly WinEvent onEvent;   // kept so it is not collected while Windows still calls it
    readonly List<IntPtr> hooks = new List<IntPtr>();
    readonly Dictionary<IntPtr, int> icons = new Dictionary<IntPtr, int>();   // where on the taskbar each window came from
    readonly HashSet<IntPtr> waiting = new HashSet<IntPtr>();                 // store apps show their window a moment before it can be seen
    readonly Dictionary<IntPtr, int> hidden = new Dictionary<IntPtr, int>();   // opacity to go back to, plus 256 if made see-through here
    readonly Dictionary<IntPtr, Task<bool>> jobs = new Dictionary<IntPtr, Task<bool>>();   // windows whose app has not let us hide them yet
    const byte Unseen = 1;   // of 255; at 0 Windows stops updating the picture
    readonly HashSet<IntPtr> stray = new HashSet<IntPtr>();
    readonly System.Windows.Forms.Timer check = new System.Windows.Forms.Timer { Interval = 400 };
    readonly Sheet cover = new Sheet();
    readonly Painter painter = new Painter(); readonly Lights lights = new Lights();
    readonly IntPtr memory, pixels; readonly int stride, tall;
    readonly int oldAnimation;
    // Starting apps are too busy to be hidden in time. Until they are, this sheet shows the live screen, minus any window that has just appeared.
    readonly Sheet before = new Sheet(false); readonly IntPtr beforeDc, live; volatile bool playing; bool up;   // both guarded by the sheet
    readonly ConcurrentDictionary<IntPtr, int> starting = new ConcurrentDictionary<IntPtr, int>(); readonly AutoResetEvent wake = new AutoResetEvent(false);
    Thread camera; volatile bool ready, stop;
    public static bool Log;

    public static void Prepare() { SetProcessDPIAware(); }

    public WindowMagic(int duration) {
        this.duration = duration;
        Rectangle s = Screen.PrimaryScreen.Bounds;
        stride = s.Width + 64; tall = s.Height + 64;
        memory = CreateCompatibleDC(IntPtr.Zero);
        BitmapInfo b = new BitmapInfo { Size = 40, W = stride, H = -tall, Planes = 1, Bits = 32 };
        SelectObject(memory, CreateDIBSection(IntPtr.Zero, ref b, 0, out pixels, IntPtr.Zero, 0));
        live = CreateCompatibleDC(IntPtr.Zero); IntPtr unused; SelectObject(live, CreateDIBSection(IntPtr.Zero, ref b, 0, out unused, IntPtr.Zero, 0));
        beforeDc = GetDC(before.Handle); before.Fade(0); before.Unfilmed();
        new Thread(Watch) { IsBackground = true, Priority = ThreadPriority.AboveNormal }.Start();
        // Windows' own animations would play underneath. Not saved, so they are back after signing out in any case.
        AnimationInfo a = new AnimationInfo { Size = 8 }; SystemParametersInfoW(0x48, 8, ref a, 0);
        int left0 = (int)GetPropW(GetShellWindow(), "WindowMagic"); oldAnimation = left0 != 0 ? left0 - 1 : a.On;   // set if a copy was killed
        SetPropW(GetShellWindow(), "WindowMagic", new IntPtr(oldAnimation + 1));
        a.On = 0; SystemParametersInfoW(0x49, 8, ref a, 0);
        onEvent = Happened;
        foreach (int ev in new int[] { 0x16, 0x17, 0x8000, 0x8002, 0x8003, 0x800B, 0x8018 }) hooks.Add(SetWinEventHook(ev, ev, IntPtr.Zero, onEvent, 0, 0, 2));
        Thread.CurrentThread.Priority = ThreadPriority.Highest;
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            int left = (int)GetPropW(h, "WindowMagic");
            if (left != 0) hidden[h] = left;   // left behind by a copy that was killed
            if (IsIconic(h) && Suits(h) || !IsWindowVisible(h) && Fits(h)) Hide(h); else Unhide(h);
            return true;
        }, IntPtr.Zero);
        check.Tick += delegate { Check(); }; check.Start();
        let.Tick += delegate {
            if (busy) return; IntPtr front = GetForegroundWindow();
            if (front != keptOf && !IsIconic(keptOf) && Fits(front)) Drop();   // another window was chosen
            else if (!MouseIsDown() && ++waited > 16) Drop();
        };
        lights.Yellow = delegate(IntPtr h) { return cover.BeginInvoke((Action)delegate { Yellow(h); }); };
        gone.Tick += delegate { Closing(); }; lights.Red = delegate(IntPtr h, bool pressed) { cover.BeginInvoke((Action)delegate { Red(h, pressed); }); };
        // The first use of all this is slow enough for a new window to slip through, so that is done now, on a window nobody sees.
        NativeWindow first = new NativeWindow(); first.CreateHandle(new CreateParams { Style = unchecked((int)0x80000000), ExStyle = 0x80 });
        FullScreen(); Hide(first.Handle); before.Up(); starting[first.Handle] = Environment.TickCount; wake.Set(); Gone(first.Handle); Thread.Sleep(30);
        Unhide(first.Handle).Wait(500); first.DestroyHandle();
    }
    public void Stop() {
        foreach (IntPtr h in hooks) UnhookWinEvent(h);
        check.Stop(); List<Task> last = new List<Task>(); foreach (IntPtr h in new List<IntPtr>(hidden.Keys)) last.Add(Unhide(h));
        Task.WaitAll(last.ToArray(), 1500);
        AnimationInfo a = new AnimationInfo { Size = 8, On = oldAnimation };
        SystemParametersInfoW(0x49, 8, ref a, 0); RemovePropW(GetShellWindow(), "WindowMagic");
    }

    // Windows are hidden before they appear: new ones when created, minimised ones while they wait in the taskbar. Any later and the original shows for a moment.
    // Making a window see-through waits for its app, so that happens on another thread: a frozen app must not freeze this.
    bool Hide(IntPtr h) {
        int was, key, flags; byte now; bool ours = false;
        Task<bool> job; if (jobs.TryGetValue(h, out job)) { if (!job.IsCompleted || !job.Result) return true; jobs.Remove(h); }
        bool layered = (GetWindowLong(h, -20) & 0x80000) != 0, known = GetLayeredWindowAttributes(h, out key, out now, out flags) && flags == 2;
        if (layered && hidden.TryGetValue(h, out was)) { if (known && now <= Unseen) return true; ours = (was & 256) != 0 && now == 255; }   // the app changed it meanwhile
        else if (layered && known && now == Unseen) { Note(h, 511); return true; }   // hidden here before, but the note was lost
        else if (layered) { if (!known || now < Unseen) return false; ours = now == 255 && ((int)GetPropW(h, "WindowMagic") & 256) != 0; }   // draws its own see-through parts, which could not be put back
        else {
            Note(h, 511);
            jobs[h] = Task.Run(delegate { SetWindowLong(h, -20, GetWindowLong(h, -20) | 0x80000); return SetLayeredWindowAttributes(h, 0, Unseen, 2); });
            return true;
        }
        if (!SetLayeredWindowAttributes(h, 0, Unseen, 2)) return false;
        Note(h, now | (ours ? 256 : 0));
        return true;
    }
    // Also kept on the window itself, for the next copy if this one is killed. Locked because Unhide finishes on another thread.
    void Note(IntPtr h, int was) { lock (hidden) { hidden[h] = was; SetPropW(h, "WindowMagic", new IntPtr(was)); } }
    // Apps built on a web page (WhatsApp) keep a second window with the same picture right behind their own. It would show before the animation, and is never needed, so it stays hidden. Menus and tips of the page have an owner or are always on top.
    readonly HashSet<IntPtr> twins = new HashSet<IntPtr>();
    bool Twin(IntPtr h) {
        if (twins.Contains(h)) return true;
        int program; StringBuilder name = new StringBuilder(99);
        if ((GetWindowLong(h, -20) & 0x8200088) != 0x8200080 || (GetWindowLong(h, -16) & 0xC00000) != 0 || GetWindow(h, 4) != IntPtr.Zero || GetClassNameW(h, name, 99) == 0 || name.ToString() != "Chrome_WidgetWin_1") return false;
        GetWindowThreadProcessId(h, out program);
        try { using (Process p = Process.GetProcessById(program)) return p.ProcessName == "msedgewebview2" && twins.Add(h); } catch (ArgumentException) { return false; }   // just ended
    }
    // False for a window running as administrator, or an app that does not answer.
    bool Gone(IntPtr h) {
        Task<bool> job; if (!jobs.TryGetValue(h, out job)) return true;
        if (!job.Wait(500)) return false;
        jobs.Remove(h); return job.Result;
    }
    Task Unhide(IntPtr h) {
        int was; Task<bool> job; if (!hidden.TryGetValue(h, out was)) return Task.FromResult(0);
        jobs.TryGetValue(h, out job); jobs.Remove(h); lock (hidden) hidden.Remove(h);
        if (job == null || job.IsCompleted) Solid(h, was);
        return Task.Run(delegate {
            if (job != null) job.Wait();
            lock (hidden) if (hidden.ContainsKey(h)) return;   // hidden again meanwhile, so the note is still needed
            if (Solid(h, was) && (was & 256) != 0) SetWindowLong(h, -20, GetWindowLong(h, -20) & ~0x80000);
            lock (hidden) if (!hidden.ContainsKey(h)) RemovePropW(h, "WindowMagic");
        });
    }
    static bool Solid(IntPtr h, int was) {
        int key, flags; byte now; if (!GetLayeredWindowAttributes(h, out key, out now, out flags)) return false;
        if (now <= Unseen) { SetLayeredWindowAttributes(h, 0, (byte)was, 2); return true; }
        return now == 255;   // otherwise the app has made it see-through itself
    }
    // Some programs show their window 3 ms after making it, and copying the screen takes 30. But they make small helper windows
    // before that, so the first of those is when the screen is copied.
    volatile bool early; readonly Dictionary<int, int> programs = new Dictionary<int, int>();   // when each last made a window
    static bool Shows(IntPtr h) { return Seen(h) && !Faint(h); }
    void Watch() {
        IntPtr screen = GetDC(IntPtr.Zero); Stopwatch age = new Stopwatch();
        while (true) {
            wake.WaitOne();
            if (early && !playing && starting.Count == 0 && !(age.IsRunning && age.ElapsedMilliseconds < 300)) { BitBlt(live, 0, 0, before.Width, before.Height, screen, before.Left, before.Top, 0xCC0020); GdiFlush(); age.Restart(); }
            early = false;
            while (starting.Count > 0) {
                if (playing) { Thread.Sleep(5); continue; }
                if (age.IsRunning && age.ElapsedMilliseconds < 1000) lock (before) if (!playing && !up) {
                    BitBlt(beforeDc, 0, 0, before.Width, before.Height, live, 0, 0, 0xCC0020); GdiFlush(); before.Fade(255); up = true;
                }
                age.Reset();
                ICollection<IntPtr> all = starting.Keys; bool seen = false;
                foreach (IntPtr h in all) seen |= Shows(h);
                if (!seen) {
                    BitBlt(live, 0, 0, before.Width, before.Height, screen, before.Left, before.Top, 0xCC0020); GdiFlush();
                    foreach (IntPtr h in all) seen |= Shows(h);   // then it may be in the picture
                }
                lock (before) {
                    if (!playing && !seen) {
                        BitBlt(beforeDc, 0, 0, before.Width, before.Height, live, 0, 0, 0xCC0020); GdiFlush();
                        if (!up) { before.Fade(255); up = true; }
                    }
                }
                foreach (IntPtr h in all) {
                    int since; if (!starting.TryGetValue(h, out since)) continue;
                    if (!IsWindow(h) || unchecked(Environment.TickCount - since) > 5000 || Faint(h) && !Seen(h)) starting.TryRemove(h, out since);
                }
                Thread.Sleep(seen ? 1 : 6);
            }
            lock (before) if (starting.Count == 0) { before.Fade(0); up = false; }
        }
    }
    internal static bool Seen(IntPtr h) { int cloaked; return IsWindowVisible(h) && DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked == 0; }
    internal static bool Faint(IntPtr h) { int key, flags; byte now; return GetLayeredWindowAttributes(h, out key, out now, out flags) && now <= Unseen; }
    void Uncover() { lock (before) { playing = true; before.Fade(0); up = false; } }
    // Safety net: no window may stay hidden on screen because Windows did not report it.
    void Check() {
        if (busy) return;
        if (starting.Count == 0) before.Down();
        EnumWindows(delegate(IntPtr h, IntPtr l) { if (!hidden.ContainsKey(h) && (Twin(h) || Faint(h) && Fits(h) || IsIconic(h) && Suits(h) && !Still())) Hide(h); return true; }, IntPtr.Zero);
        foreach (IntPtr h in new List<IntPtr>(hidden.Keys)) {
            int cloaked = 0; if (IsWindow(h)) DwmGetWindowAttribute(h, 14, out cloaked, 4); else { lock (hidden) hidden.Remove(h); jobs.Remove(h); stray.Remove(h); drawn.Remove(h); twins.Remove(h); continue; }
            if (!IsWindowVisible(h) || IsIconic(h) || cloaked != 0 || twins.Contains(h)) { stray.Remove(h); if (!Faint(h)) Hide(h); }   // some apps undo the hiding
            else if (!stray.Add(h)) { stray.Remove(h); if (Log) Console.WriteLine("safety net used"); Unhide(h); }
        }
    }
    // 0x16 minimised, 0x17 brought back, 0x8000 created, 0x8002 shown, 0x8003 closed but maybe kept for the next time, 0x800B moved, 0x8018 a store app can now be seen
    // Windows made during an animation are hidden at once; everything else waits until it is over.
    bool busy; readonly Queue<Action> later = new Queue<Action>();
    void Happened(IntPtr hook, int ev, IntPtr h, int obj, int child, int thread, int time) {
        if (obj != 0 || child != 0) return;
        int program, last; if (ev == 0x8000 && GetWindowThreadProcessId(h, out program) != 0) {
            if (!programs.TryGetValue(program, out last) || unchecked(Environment.TickCount - last) > 2000) { early = true; wake.Set(); }
            programs[program] = Environment.TickCount;
        }
        if ((ev == 0x8002 || ev == 0x8003) && Fits(h)) Dock.Wake.Set();
        if (ev == 0x8000 || ev == 0x8003 || ev == 0x800B) { React(ev, h, time); return; }
        if (busy) { later.Enqueue(delegate { React(ev, h, time); }); return; }
        busy = true; try { React(ev, h, time); while (later.Count > 0) later.Dequeue()(); } finally { busy = false; }
    }
    // Minimising. When the yellow dot or the taskbar is pressed, a copy of the window goes exactly over it already, so there is no gap when the window goes.
    readonly System.Windows.Forms.Timer let = new System.Windows.Forms.Timer { Interval = 15 }; IntPtr kept, keptOf; int waited;
    static bool MouseIsDown() { return Control.MouseButtons != MouseButtons.None; }
    void Yellow(IntPtr h) {
        if (busy || kept != IntPtr.Zero || closing != IntPtr.Zero || Still() || !Suits(h) || IsIconic(h)) return;
        Placement p = new Placement { Size = Marshal.SizeOf(typeof(Placement)) }; GetWindowPlacement(h, ref p); Rectangle work = Screen.PrimaryScreen.WorkingArea;
        bool filled = IsZoomed(h); Box w = filled ? new Box { L = work.Left, T = work.Top, R = work.Right, B = work.Bottom } : p.Normal;
        if (!Screen.PrimaryScreen.Bounds.Contains((w.L + w.R) / 2, (w.T + w.B) / 2)) return;
        keptOf = h; waited = 0; if (!Copy(h, ref w, filled, out kept)) { Drop(); return; }
        lights.Do(h, 3); object low = lights.Low; if (low == null) { Drop(); return; }
        cover.Up((IntPtr)low); let.Start(); DwmFlush();
    }
    void Drop() { let.Stop(); if (kept == IntPtr.Zero) return; cover.Down(); DwmUnregisterThumbnail(kept); kept = IntPtr.Zero; lights.Do(keptOf, 0); }
    // The last picture of a window, in the cover at the place of the window.
    bool Copy(IntPtr h, ref Box w, bool filled, out IntPtr thumb) {
        Size size;
        if (DwmRegisterThumbnail(cover.Handle, h, out thumb) != 0) { thumb = IntPtr.Zero; return false; }
        DwmQueryThumbnailSourceSize(thumb, out size);
        if (size.Width < 1 || size.Height < 1) return false;
        if (!filled) { int side = (w.R - w.L - size.Width) / 2; w.L += side; w.R = w.L + size.Width; w.B = w.T + size.Height; }
        Thumb show = new Thumb { Flags = 1 | 4 | 8, To = new Box { L = w.L - cover.Left, T = w.T - cover.Top, R = w.R - cover.Left, B = w.B - cover.Top }, Opacity = 255, Visible = 1 };
        DwmUpdateThumbnailProperties(thumb, ref show); return true;
    }
    // Closing. While the mouse is on the close dot the window is photographed. When pressed, that picture goes exactly over the window, and shrinks once the window is gone.
    readonly System.Windows.Forms.Timer gone = new System.Windows.Forms.Timer { Interval = 15 }; readonly Stopwatch held = new Stopwatch();
    IntPtr closing; volatile IntPtr shot; Box shotAt, shut;
    void Red(IntPtr h, bool pressed) {
        if (busy || closing != IntPtr.Zero || Still() || !Suits(h) || camera != null && camera.IsAlive && !(pressed && camera.Join(150))) return;
        Box o; GetWindowRect(h, out o); double scale = Math.Min(1, (double)GetDpiForWindow(h) / GetDpiForWindow(cover.Handle));
        if (!pressed) {
            shot = IntPtr.Zero; if (o.R - o.L > stride || o.B - o.T > tall) return;
            camera = new Thread(delegate() { if (!PrintWindow(h, memory, 2)) return; lights.Stamp(h, memory, o, scale, true); GdiFlush(); shotAt = o; shot = h; }) { IsBackground = true }; camera.Start();
            return;
        }
        if (shot != h || !o.Equals(shotAt)) return;
        DwmGetWindowAttribute(h, 9, out shut, 16); bool filled = IsZoomed(h);
        if (filled) { Rectangle a = Screen.PrimaryScreen.WorkingArea; shut.L = Math.Max(shut.L, a.Left); shut.T = Math.Max(shut.T, a.Top); shut.R = Math.Min(shut.R, a.Right); shut.B = Math.Min(shut.B, a.Bottom); }
        painter.Picture(new IntPtr(pixels.ToInt64() + 4L * ((int)((shut.T - o.T) * scale) * stride + (int)((shut.L - o.L) * scale))), stride, (int)((shut.R - shut.L) * scale), (int)((shut.B - shut.T) * scale), filled ? 0 : (int)(10 * scale), true);
        shut.L -= painter.Left; shut.R -= painter.Left; shut.T -= painter.Top; shut.B -= painter.Top;
        painter.Shrunk(shut, 0); painter.Up(); painter.Shrunk(shut, 0);   // again, as what is drawn while hidden may not be kept
        closing = h; held.Restart(); gone.Start();
    }
    void Calm() { shot = IntPtr.Zero; if (closing == IntPtr.Zero) return; closing = IntPtr.Zero; gone.Stop(); painter.Clear(); painter.Down(); }
    void Closing() {
        if (Seen(closing) && !IsIconic(closing)) { if (!IsWindowEnabled(closing) || held.ElapsedMilliseconds > 700 || held.ElapsedMilliseconds > 250 && GetForegroundWindow() != closing) Calm(); return; }   // it asks something first, or stays
        if (busy || IsIconic(closing)) { Calm(); return; }
        gone.Stop(); busy = lights.Rest = true; int frames = 0; Stopwatch clock = Stopwatch.StartNew();
        try {
            painter.Up();
            for (double t = 0; t < 1; frames++) { Application.DoEvents(); t = Math.Min(1, clock.Elapsed.TotalMilliseconds / 200); painter.Shrunk(shut, t * (2 - t)); Ink(shut.B + painter.Top >= Screen.PrimaryScreen.WorkingArea.Bottom, 1 - t); }
            if (Log) Console.WriteLine("close: gone {0} ms after the press, {1:n0} frames per second", held.ElapsedMilliseconds - clock.ElapsedMilliseconds, frames * 1000 / clock.Elapsed.TotalMilliseconds);
            lights.Rest = false; Calm(); while (later.Count > 0) later.Dequeue()();
        } finally { Calm(); busy = lights.Rest = false; }
    }
    void React(int ev, IntPtr h, int time) {
        if (Twin(h)) { Hide(h); return; }
        // File Explorer reports a new window only once it can be seen, but moves it into place before that.
        if (ev == 0x8000 || ev == 0x8003 || ev == 0x800B) {
            int on; if (IsWindowVisible(h) || hidden.ContainsKey(h) || !Fits(h) || Still()) return;
            if (DwmGetWindowAttribute(h, 14, out on, 4) != 0 || FullScreen()) return;   // the first is for the invisible helper windows many apps make
            if (Hide(h) && jobs.ContainsKey(h) && ev != 0x8003) {
                if (!playing) before.Up(); starting[h] = Environment.TickCount; wake.Set();
            }
            return;
        }
        bool opening = ev != 0x16; int cloaked;
        if (DwmGetWindowAttribute(h, 14, out cloaked, 4) != 0) cloaked = 1;
        if (ev == 0x8018) { if (!waiting.Remove(h)) return; }
        else if (opening && cloaked != 0) { if (Suits(h)) waiting.Add(h); return; }
        int since; bool held = starting.TryGetValue(h, out since);
        if (!IsWindow(h)) { starting.TryRemove(h, out since); return; }
        if (Log && held) Console.WriteLine("covered {0} ms in advance", unchecked(Environment.TickCount - since));
        bool still = Still();
        try {
            if (!still && (opening && Faint(h) || unchecked(Environment.TickCount - time) <= 150) && Suits(h) && IsIconic(h) != opening && (ev != 0x17 || Faint(h) || jobs.ContainsKey(h))) Play(h, opening, ev != 0x17);   // later than that is too late, unless it is still hidden
        } catch (Exception e) { if (Log) Console.WriteLine(e); }
        if (opening) Unhide(h); else if (!still && IsIconic(h) && Suits(h)) Hide(h);
        lights.Do(h, 0);
        starting.TryRemove(h, out since);
        if (starting.Count > 0) before.Up();
        lock (before) { if (starting.Count == 0) { before.Fade(0); up = false; } playing = false; }
    }

    static bool Still() { int on; return SystemParametersInfoW(0x1042, 0, out on, 0) && on == 0; }   // animations are off in Windows settings
    // App windows only: no menus, tips, parts of the desktop, or dialogs of another window.
    [DllImport("user32.dll")] static extern IntPtr GetDesktopWindow();
    [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr h, out int id);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, int what);
    internal static bool Fits(IntPtr h) {
        int style = GetWindowLong(h, -16), ex = GetWindowLong(h, -20);
        if ((style & 0x40000000) != 0 || (style & (0x40000 | 0x20000)) == 0 && (style & 0xC00000) != 0xC00000) return false;
        if ((ex & (0x80 | 0x8000000)) != 0 || GetWindow(h, 4) != IntPtr.Zero && (ex & 0x40000) == 0) return false;   // tool, no-focus or owned windows
        if (GetAncestor(h, 1) != GetDesktopWindow()) return false;   // helper windows that can never be seen
        StringBuilder name = new StringBuilder(99); GetClassNameW(h, name, 99);
        return Array.IndexOf(new string[] { "Progman", "WorkerW", "Shell_TrayWnd", "Windows.UI.Core.CoreWindow", "XamlExplorerHostIslandWindow" }, name.ToString()) < 0;
    }
    static bool Suits(IntPtr h) {
        return IsWindowVisible(h) && Fits(h) && !FullScreen();
    }
    static bool FullScreen() { int state; SHQueryUserNotificationState(out state); return state >= 2 && state <= 4; }   // a game, film or presentation
    // Photographs a hidden window, off the main thread because a busy app can be slow to answer.
    readonly Dictionary<IntPtr, int[]> drawn = new Dictionary<IntPtr, int[]>();   // had more than one colour when minimised
    void Photograph(IntPtr h, int patience, Box outer, double scale, int[] was, Box part) {
        Stopwatch clock = Stopwatch.StartNew();
        do {
            if (!ready) {
                if (!PrintWindow(h, memory, 2)) return;
                lights.Stamp(h, memory, outer, scale); GdiFlush();
                bool blank = Blank() || was != null && Bare(was, Spots(part)); if (blank && clock.ElapsedMilliseconds < patience) { Thread.Sleep(8); continue; }
                if (Log) Console.WriteLine("picture after {0} ms, blank {1}", clock.ElapsedMilliseconds, blank); ready = true; if (!blank && patience != 80) return;
            }
            Thread.Sleep(ready ? 120 : 10);
        } while (!stop);
    }
    // A new window is often one flat colour until the app has drawn it.
    bool Blank() { int first = Pixel(40, 60); for (int y = 60; y < 200; y += 7) for (int x = 40; x < 240; x += 9) if (Pixel(x, y) != first) return false; return true; }
    // One brought back can be white where the app has not drawn yet, so it is compared with how it left.
    int[] Spots(Box b) { int[] s = new int[100]; for (int i = 0; i < 100; i++) s[i] = Pixel(b.L + (b.R - b.L) * (i % 10 * 2 + 1) / 20, b.T + (b.B - b.T) * (i / 10 * 2 + 1) / 20) & 0xFFFFFF; return s; }
    static bool Bare(int[] was, int[] now) { int n = 0; for (int i = 0; i < was.Length; i++) if (now[i] == 0xFFFFFF && was[i] != 0xFFFFFF) n++; return n > 4; }
    int Pixel(int x, int y) { return Marshal.ReadInt32(pixels, 4 * (y * stride + x)); }

    void Play(IntPtr h, bool opening, bool fresh) {
        int frames = 0, slow = 0; bool up = false, covered = false, reaches = false; IntPtr thumb = IntPtr.Zero;
        Stopwatch clock = Stopwatch.StartNew(); double begun = 0, longest = 0;
        try {
            if (opening || keptOf != h) Drop();
            Calm(); if (camera != null && camera.IsAlive && !camera.Join(100)) return;   // still waiting for an app that does not answer
            if (opening && !Hide(h)) return;
            Rectangle work = Screen.PrimaryScreen.WorkingArea, screen = Screen.PrimaryScreen.Bounds;
            Placement p = new Placement { Size = Marshal.SizeOf(typeof(Placement)) };
            GetWindowPlacement(h, ref p);
            bool filled = opening ? IsZoomed(h) : (p.Flags & 2) != 0;
            Box w, outer = new Box();
            if (opening) { GetWindowRect(h, out outer); DwmGetWindowAttribute(h, 9, out w, 16); }
            else w = filled ? new Box { L = work.Left, T = work.Top, R = work.Right, B = work.Bottom } : p.Normal;
            if (filled) { w.L = Math.Max(w.L, work.Left); w.T = Math.Max(w.T, work.Top); w.R = Math.Min(w.R, work.Right); w.B = Math.Min(w.B, work.Bottom); }
            if (w.R - w.L < 200 || w.B - w.T < 120 || outer.R - outer.L > stride || outer.B - outer.T > tall || !screen.Contains((w.L + w.R) / 2, (w.T + w.B) / 2)) return;
            reaches = w.B >= work.Bottom; Ink(reaches, 2);

            // Some apps (WPF) refuse to be hidden. A new one can still appear behind the cover; one brought back just appears.
            if (opening && !Gone(h)) { lock (before) covered = fresh && this.up; if (!covered) return; }

            // shortcut: aims at the clicked taskbar spot, or the middle when opened another way; look up the real button if that is not enough
            int icon; Point mouse = Cursor.Position;
            if (mouse.Y >= work.Bottom && screen.Contains(mouse)) icons[h] = mouse.X;
            if (!icons.TryGetValue(h, out icon)) icon = screen.Width / 2;

            IntPtr from = pixels; double scale = opening ? Math.Min(1, (double)GetDpiForWindow(h) / GetDpiForWindow(cover.Handle)) : 1;
            if (opening) {
                ready = stop = false; int[] was; int patience = !drawn.TryGetValue(h, out was) || fresh ? fresh ? 80 : 0 : 400;
                Box part = new Box { L = (int)((w.L - outer.L) * scale), T = (int)((w.T - outer.T) * scale), R = (int)((w.R - outer.L) * scale), B = (int)((w.B - outer.T) * scale) };
                camera = new Thread(delegate() { Photograph(h, patience, outer, scale, fresh ? null : was, part); }) { IsBackground = true }; camera.Start();
                while (!ready && camera.IsAlive && clock.ElapsedMilliseconds < 900) { Application.DoEvents(); Thread.Sleep(1); }
                if (!ready) return;
                from = new IntPtr(pixels.ToInt64() + 4L * ((int)((w.T - outer.T) * scale) * stride + (int)((w.L - outer.L) * scale)));
            } else {
                // The window is already gone, so put its last picture back in place and photograph that.
                IntPtr had = kept; kept = IntPtr.Zero; bool copied = Copy(h, ref w, filled, out thumb);
                if (had != IntPtr.Zero) { let.Stop(); DwmUnregisterThumbnail(had); }
                if (!copied) return;
                lights.Do(h, 1); if (Log) Console.WriteLine("dots ready after {0} ms, {1}", clock.ElapsedMilliseconds, lights.Top != null); cover.Up((IntPtr)(lights.Top ?? new IntPtr(-1))); DwmFlush(); DwmFlush();   // the coloured buttons are in the picture too
                BitBlt(memory, 0, 0, w.R - w.L, w.B - w.T, GetScreen(), w.L, w.T, 0xCC0020); GdiFlush(); if (Blank()) drawn.Remove(h); else drawn[h] = Spots(new Box { R = w.R - w.L, B = w.B - w.T });
            }
            int pw = (int)((w.R - w.L) * scale), ph = (int)((w.B - w.T) * scale);
            painter.Picture(from, stride, pw, ph, filled ? 0 : (int)(10 * scale), true);
            ready = false; painter.Up(); up = true;
            lights.Rest = true; Paint(w, icon, work.Bottom, opening ? 1 : 0);
            if (covered) lock (before) playing = true; else Uncover();
            if (!opening) { if (IsIconic(h)) Hide(h); DwmFlush(); cover.Down(); lights.Do(h, 2); }   // hidden already, in case it is brought back before this ends
            begun = clock.Elapsed.TotalMilliseconds;
            double t, last = begun;
            do {
                Application.DoEvents();   // for Happened
                if (!opening && !IsIconic(h) && !Faint(h)) break;   // brought back before it could be hidden
                if (ready) { painter.Picture(from, stride, pw, ph, 0, false); ready = false; }
                t = Math.Min(1, (clock.Elapsed.TotalMilliseconds - begun) / duration);
                Paint(w, icon, work.Bottom, opening ? 1 - t : t);
                double now = clock.Elapsed.TotalMilliseconds; frames++;
                longest = Math.Max(longest, now - last); if (now - last > 12.5) slow++; last = now;
            } while (t < 1);
            if (Log) Console.WriteLine("{0} {1}x{2}: started after {3:n0} ms, {4:n0} frames per second, slowest frame {5:n1} ms, late frames {6}", opening ? fresh ? "open" : "bring back" : "minimise", w.R - w.L, w.B - w.T, begun, frames * 1000 / (last - begun), longest, slow);
        } finally {
            stop = true;
            if (opening) { Ink(reaches, 1); Unhide(h); if (covered) Uncover(); double from = clock.Elapsed.TotalMilliseconds; lights.Do(h, 0); if (Log) Console.WriteLine("dots back after {0:n0} ms", clock.Elapsed.TotalMilliseconds - from); DwmFlush(); DwmFlush(); }
            lights.Rest = false;
            if (up) { painter.Clear(); painter.Down(); }
            cover.Down();
            if (thumb != IntPtr.Zero) DwmUnregisterThumbnail(thumb);
        }
    }
    static IntPtr screenDc; static IntPtr GetScreen() { if (screenDc == IntPtr.Zero) screenDc = GetDC(IntPtr.Zero); return screenDc; }
    void Paint(Box w, int icon, int bottom, double t) {
        Ink(w.B >= bottom, 1 - Smooth((t - 0.15) / 0.85));   // as far as the window has slid, see Bend
        w.L -= painter.Left; w.R -= painter.Left; w.T -= painter.Top; w.B -= painter.Top;
        painter.Bent(w, icon - painter.Left, bottom - painter.Top, t);
    }

    static double Smooth(double v) { v = Math.Max(0, Math.Min(1, v)); return v * v * (3 - 2 * v); }

    // Where the line at height v (0 top, 1 bottom) of the window goes at time t: 0 is the full window, 1 is gone into the taskbar.
    public static Row Bend(Box w, int icon, int bottom, double t, double v) {
        double funnel = Smooth(t / 0.5), slide = Smooth((t - 0.15) / 0.85), fall = Math.Max(1, bottom - w.T);
        double y = Math.Min(w.B + (bottom - w.B) * funnel, w.T + (w.B - w.T) * v + slide * fall), k = funnel * Smooth((y - w.T) / fall);
        return new Row { L = w.L + (icon - 20 - w.L) * k, R = w.R + (icon + 20 - w.R) * k, Y = y };
    }
}
'@
$code += @"

public static class Program {
    [STAThread] public static void Main() {
        string[] args = Environment.GetCommandLineArgs(); string me = System.Reflection.Assembly.GetExecutingAssembly().Location;
        if (args.Length > 1 && args[1] == "task" && System.IO.File.GetLastWriteTimeUtc(me) != System.IO.File.GetLastWriteTimeUtc(System.IO.Path.ChangeExtension(me, "ps1"))) return;   // start.js builds it again
        using (Mutex one = new Mutex(false, @"Local\WindowMagic")) {
            try { if (!one.WaitOne(0)) return; } catch (AbandonedMutexException) { }
            WindowMagic.Prepare();
            WindowMagic magic = new WindowMagic($Duration); Dock dock = $("$Dock".ToLower()) ? new Dock() : null;
            NotifyIcon tray = new NotifyIcon { Icon = SystemIcons.Application, Text = "Window Magic", Visible = true, ContextMenuStrip = new ContextMenuStrip() };
            tray.ContextMenuStrip.Items.Add("Quit Window Magic", null, delegate { try { System.IO.File.WriteAllText(System.IO.Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "WindowMagic.quit"), ""); } catch (Exception) { } Application.Exit(); });
            try { Application.Run(); } finally { magic.Stop(); if (dock != null) dock.Stop(); tray.Dispose(); }
        }
    }
}
"@
# PowerShell and building this code are slow while the PC is starting up, so the result is kept as a program next to this file.
# start.js runs that program directly until this file changes.
$exe = [IO.Path]::ChangeExtension($PSCommandPath, 'exe'); $changed = (Get-Item -LiteralPath $PSCommandPath).LastWriteTimeUtc
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes, WindowsBase
try {
    if ([IO.File]::GetLastWriteTimeUtc($exe) -ne $changed) { throw 'not built yet' }
    $null = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
} catch {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes, WindowsBase -TypeDefinition $code
    try { Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes, WindowsBase -TypeDefinition $code -OutputAssembly $exe -OutputType WindowsApplication; [IO.File]::SetLastWriteTimeUtc($exe, $changed) } catch { }   # works without it, only slower
}

if ($Test) {
    $w = New-Object Box -Property @{ L = 300; T = 100; R = 1100; B = 700 }
    $start = 0..50 | ForEach-Object { [WindowMagic]::Bend($w, 960, 1000, 0, $_ / 50) }
    $mid   = 0..50 | ForEach-Object { [WindowMagic]::Bend($w, 960, 1000, 0.5, $_ / 50) }
    $end   = 0..50 | ForEach-Object { [WindowMagic]::Bend($w, 960, 1000, 1, $_ / 50) }
    $checks = [ordered]@{
        'starts exactly on the window' = $start[0].Y -eq 100 -and $start[50].Y -eq 700 -and -not ($start | Where-Object { $_.L -ne 300 -or $_.R -ne 1100 })
        'never folds over itself'      = -not (1..50 | Where-Object { $mid[$_].Y -lt $mid[$_ - 1].Y })
        'narrows towards the taskbar'  = ($mid[0].R - $mid[0].L) -gt ($mid[30].R - $mid[30].L)
        'ends inside the taskbar'      = -not ($end | Where-Object { $_.Y -ne 1000 })
    }
    $checks.Keys | ForEach-Object { "$(if ($checks[$_]) { 'pass' } else { 'FAIL' })  $_" }
    exit @($checks.Values | Where-Object { -not $_ }).Count
}
[Program]::Main()
