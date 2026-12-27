# App Grid: a Mac-style dock over the taskbar, and a full-screen grid of all apps over the blurred wallpaper. Opens from the Start button, the Windows key or a four-finger pinch. Ctrl+Esc still opens the Windows Start menu.
param([switch]$Test)

# ---- Change this to taste ----
$First = 'Google Chrome', 'WhatsApp', 'Spotify', 'YouTube Music', 'Visual Studio Code', 'ChatGPT', 'File Explorer', 'Microsoft Edge', 'Word', 'Excel', 'PowerPoint', 'Outlook', 'OneNote', 'Notepad', 'Settings', 'Photos', 'Camera', 'Calculator', 'Clock', 'Snipping Tool', 'Paint', 'Microsoft Store', 'Solitaire & Casual Games', 'Terminal', 'Command Prompt'   # these come first, the rest by name
$Columns = 7; $Rows = 5
$Dock = $true     # the Mac-style dock and corners over the taskbar; $false = the normal taskbar
# ------------------------------

$code = @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.IO; using System.Linq; using System.Runtime.InteropServices; using System.Threading;
using System.Windows; using System.Windows.Automation; using System.Windows.Controls; using System.Windows.Controls.Primitives; using System.Windows.Input; using System.Windows.Interop; using System.Windows.Media; using System.Windows.Media.Animation; using System.Windows.Media.Effects; using System.Windows.Media.Imaging; using System.Windows.Shapes; using System.Windows.Threading;

public class App1 { public string Name, Id; public byte[] Bits; public BitmapSource Icon; }

// Finds the installed apps, the same list the Start menu uses.
public static class Apps {
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IItem {
        [PreserveSig] int BindToHandler(IntPtr ctx, ref Guid what, ref Guid id, [MarshalAs(UnmanagedType.IUnknown)] out object o); void GetParent(out IItem i);
        void GetDisplayName(uint kind, [MarshalAs(UnmanagedType.LPWStr)] out string name);
    }
    [ComImport, Guid("70629033-E363-4A28-A567-0DB78006E6D7"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IEnum { [PreserveSig] int Next(uint n, out IItem item, out uint got); }
    [ComImport, Guid("BCC18B79-BA16-442F-80C4-8A59C30C463B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IPicture { [PreserveSig] int GetImage(System.Drawing.Size size, int flags, out IntPtr bitmap); }
    // Not documented by Microsoft, but the only way to ask which taskbar button a window or a shortcut belongs to.
    [ComImport, Guid("DE25675A-72DE-44B4-9373-05170450C140"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IOwner {
        [PreserveSig] int OfShortcut(IItem item, [MarshalAs(UnmanagedType.LPWStr)] out string id); void OfShortcutObject();
        [PreserveSig] int OfWindow(IntPtr h, [MarshalAs(UnmanagedType.LPWStr)] out string id, out int a, out int b, out int c);
    }
    delegate bool Each(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(Each call, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeoutW(IntPtr h, int what, IntPtr w, IntPtr l, int flags, int time, out IntPtr result);
    [DllImport("user32.dll")] static extern IntPtr GetClassLongPtrW(IntPtr h, int i);
    [StructLayout(LayoutKind.Sequential)] struct Info { public int Size, Width, Height; public short Planes, Bits; public int Compression, ImageSize, X, Y, Used, Important; }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)] static extern void SHCreateItemFromParsingName(string path, IntPtr ctx, ref Guid id, out IItem item);
    [DllImport("gdi32.dll")] static extern int GetDIBits(IntPtr dc, IntPtr bitmap, int start, int lines, byte[] bits, ref Info info, int usage);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);

    // Manuals, web links and uninstallers are in the Start menu too, but they are not apps.
    public static bool IsApp(string name, string id) {
        if (name.StartsWith("Uninstall", StringComparison.OrdinalIgnoreCase) || id.StartsWith("http", StringComparison.OrdinalIgnoreCase)) return false;
        string end = ""; int dot = id.LastIndexOf('.'); if (dot >= 0) end = id.Substring(dot).ToLowerInvariant();
        if (new string[] { ".url", ".htm", ".html", ".chm", ".txt", ".pdf" }.Contains(end)) return false;
        return !(id.Length > 2 && id[1] == ':' && Directory.Exists(id));
    }
    static int Group(App1 a, string[] first) {
        int i = Array.IndexOf(first, a.Name); if (i >= 0) return i;
        bool tool = a.Id.StartsWith("{1AC14E77") || a.Id.StartsWith("{D65231B0") || a.Id.StartsWith("{F38BF404") || a.Id.StartsWith("{7C5A40EF") || a.Id.StartsWith("Microsoft.AutoGenerated");
        return first.Length + (tool ? 1 : 0);   // Windows' own tools go last
    }
    public static List<App1> Sort(IEnumerable<App1> all, string[] first) { return all.OrderBy(a => Group(a, first)).ThenBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToList(); }
    // Every typed word must be in the name or in its first letters, so "vs code" finds Visual Studio Code. Names that start with it come first.
    public static List<App1> Find(List<App1> all, string text) {
        string[] words = text.ToLowerInvariant().Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries); string whole = string.Join(" ", words);
        return all.Where(a => { string n = a.Name.ToLowerInvariant(), letters = new string(n.Split(' ').Where(p => p != "").Select(p => p[0]).ToArray()); return words.All(w => n.Contains(w) || letters.Contains(w)); })
            .OrderBy(a => a.Name.StartsWith(whole, StringComparison.OrdinalIgnoreCase) ? 0 : (" " + a.Name).IndexOf(" " + whole, StringComparison.OrdinalIgnoreCase) >= 0 ? 1 : 2).ToList();
    }
    // Reading the icons fills memory with parts of Windows that never leave, so a second copy of this program does it, saves the result and ends.
    public static string Folder = AppDomain.CurrentDomain.BaseDirectory; static string Saved { get { return System.IO.Path.Combine(Folder, "AppGrid.icons"); } } public static string Extra { get { return System.IO.Path.Combine(Folder, "AppGrid.extra"); } }
    public static void Update() {
        string exe = System.IO.Path.Combine(Folder, "AppGrid.exe"); if (!File.Exists(exe)) { Save(); return; }
        using (Process p = Process.Start(new ProcessStartInfo(exe, "save") { UseShellExecute = false })) { try { p.PriorityClass = ProcessPriorityClass.BelowNormal; } catch (Exception) { } if (!p.WaitForExit(60000)) p.Kill(); }
    }
    public static void Save() {
        int n; using (System.Drawing.Graphics g = System.Drawing.Graphics.FromHwnd(IntPtr.Zero)) n = (int)Math.Round(64 * g.DpiX / 96);
        List<App1> all = new List<App1>(); IItem folder, item; uint got; object o;
        Guid idItem = typeof(IItem).GUID, items = new Guid("94F60519-2850-4924-AA5A-D15E84868039"), idEnum = typeof(IEnum).GUID;
        SHCreateItemFromParsingName("shell:AppsFolder", IntPtr.Zero, ref idItem, out folder);
        Marshal.ThrowExceptionForHR(folder.BindToHandler(IntPtr.Zero, ref items, ref idEnum, out o));
        IEnum list = (IEnum)o;
        while (list.Next(1, out item, out got) == 0 && got == 1) {
            try { string name, id; item.GetDisplayName(0, out name); item.GetDisplayName(0x80018001, out id); if (IsApp(name, id)) all.Add(new App1 { Name = name, Id = id, Bits = Icon((IPicture)item, n) }); }
            catch (Exception) { } finally { Marshal.ReleaseComObject(item); }   // one broken shortcut must not hide the rest
        }
        if (all.Count == 0) return;
        if (File.Exists(Extra)) {   // on the taskbar but not in the Start menu; these have no name, so the grid leaves them out
            List<App1> old = null; try { old = Load(); } catch (Exception) { }
            foreach (string id in File.ReadAllLines(Extra).Distinct()) {
                byte[] bits = null; try { bits = Outside(id, n); } catch (Exception) { }
                App1 was = bits != null || old == null ? null : old.FirstOrDefault(a => a.Id == id && a.Icon != null && a.Icon.PixelWidth == n);   // closed now: keep its last picture
                if (was != null) { bits = new byte[n * n * 4]; was.Icon.CopyPixels(bits, n * 4, 0); }
                if (bits != null) all.Add(new App1 { Name = "", Id = id, Bits = bits });
            }
        }
        string fresh = Saved + ".new";
        using (BinaryWriter w = new BinaryWriter(File.Create(fresh))) { w.Write(n); w.Write(all.Count); foreach (App1 a in all) { w.Write(a.Name); w.Write(a.Id); w.Write(a.Bits != null); if (a.Bits != null) w.Write(a.Bits); } }
        File.Copy(fresh, Saved, true); File.Delete(fresh);
    }
    // Looks where the taskbar does: the program itself, then a shortcut on the desktop or taskbar, then an open window.
    public static byte[] Outside(string id, int n) {
        Guid idItem = typeof(IItem).GUID; IItem item;
        if (File.Exists(id)) { SHCreateItemFromParsingName(id, IntPtr.Zero, ref idItem, out item); return Icon((IPicture)item, n); }
        IOwner owner = (IOwner)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("660B90C8-73A9-4B58-8CAE-355B7F55341B")));
        string pins = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar");
        foreach (string folder in new string[] { Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory), pins }) {
            if (!Directory.Exists(folder)) continue;
            foreach (string link in Directory.GetFiles(folder, "*.lnk")) {
                try { string its; SHCreateItemFromParsingName(link, IntPtr.Zero, ref idItem, out item); if (owner.OfShortcut(item, out its) == 0 && id.Equals(its, StringComparison.OrdinalIgnoreCase)) return Icon((IPicture)item, n); } catch (Exception) { }
            }
        }
        IntPtr own = IntPtr.Zero, shared = IntPtr.Zero;
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            string its; int a, b, c; if (!IsWindowVisible(h) || owner.OfWindow(h, out its, out a, out b, out c) != 0 || !id.Equals(its, StringComparison.OrdinalIgnoreCase)) return true;
            SendMessageTimeoutW(h, 0x7F, new IntPtr(1), IntPtr.Zero, 2, 300, out own); if (shared == IntPtr.Zero) shared = GetClassLongPtrW(h, -14);   // WM_GETICON, or the icon all its windows share
            return own == IntPtr.Zero;
        }, IntPtr.Zero);
        IntPtr best = own != IntPtr.Zero ? own : shared; if (best == IntPtr.Zero) return null;
        using (System.Drawing.Bitmap from = System.Drawing.Icon.FromHandle(best).ToBitmap(), to = new System.Drawing.Bitmap(n, n, System.Drawing.Imaging.PixelFormat.Format32bppPArgb)) {
            using (System.Drawing.Graphics g = System.Drawing.Graphics.FromImage(to)) { g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic; g.PixelOffsetMode = System.Drawing.Drawing2D.PixelOffsetMode.HighQuality; g.DrawImage(from, 0, 0, n, n); }
            System.Drawing.Imaging.BitmapData d = to.LockBits(new System.Drawing.Rectangle(0, 0, n, n), System.Drawing.Imaging.ImageLockMode.ReadOnly, to.PixelFormat);
            byte[] bits = new byte[n * n * 4]; Marshal.Copy(d.Scan0, bits, 0, bits.Length); to.UnlockBits(d); return bits;
        }
    }
    static byte[] last;
    // The saved apps, or null when nothing changed since the last time.
    public static List<App1> Load() {
        if (!File.Exists(Saved)) return null;
        byte[] raw = File.ReadAllBytes(Saved), sum; using (System.Security.Cryptography.SHA1 h = System.Security.Cryptography.SHA1.Create()) sum = h.ComputeHash(raw);
        if (last != null && last.SequenceEqual(sum)) return null;
        List<App1> all = new List<App1>();
        using (BinaryReader r = new BinaryReader(new MemoryStream(raw))) {
            int n = r.ReadInt32(); double dpi = 96 * n / 64.0;
            for (int left = r.ReadInt32(); left > 0; left--) {
                App1 a = new App1 { Name = r.ReadString(), Id = r.ReadString() };
                if (r.ReadBoolean()) { BitmapSource s = BitmapSource.Create(n, n, dpi, dpi, PixelFormats.Pbgra32, null, r.ReadBytes(n * n * 4), n * 4); s.Freeze(); a.Icon = s; }
                all.Add(a);
            }
        }
        last = sum; return all;
    }
    static byte[] Icon(IPicture p, int n) {
        IntPtr b; if (p.GetImage(new System.Drawing.Size(n, n), 4, out b) != 0) return null;
        IntPtr dc = GetDC(IntPtr.Zero);
        try { Info i = new Info { Size = 40, Width = n, Height = -n, Planes = 1, Bits = 32 }; byte[] bits = new byte[n * n * 4]; return GetDIBits(dc, b, 0, n, bits, ref i, 0) == 0 ? null : bits; }
        finally { ReleaseDC(IntPtr.Zero, dc); DeleteObject(b); }
    }
}

// Watches for the Windows key pressed alone and for clicks on the Start button. Has its own thread, so keys and mouse never wait for the grid.
public class Keys1 {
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
    delegate IntPtr Hook(int code, IntPtr what, IntPtr info);
    [StructLayout(LayoutKind.Sequential)] public struct Box { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookExW(int kind, Hook to, IntPtr module, int thread);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr what, IntPtr info);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandleW(string name);
    [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string kind, string name);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Box r);
    [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int state);
    public const int Mine = 0x41475244;
    readonly Hook onKey, onMouse; readonly Action toggle; public volatile bool Open, Ready; public volatile Dock1 Dock;
    bool held, combo, pressed; int last, looked; volatile int busy; Box start; AutomationElement button; readonly object gate = new object();
    public Keys1(Action toggle) {
        this.toggle = toggle; onKey = Key; onMouse = Mouse;
        Thread t = new Thread(delegate() { IntPtr m = GetModuleHandleW(null); SetWindowsHookExW(13, onKey, m, 0); SetWindowsHookExW(14, onMouse, m, 0); Dispatcher.Run(); });
        t.IsBackground = true; t.Priority = ThreadPriority.Highest; t.SetApartmentState(ApartmentState.STA); t.Start();
    }
    bool Free() { int state; if (Open) return true; if (!Ready) return false; SHQueryUserNotificationState(out state); return state < 2 || state > 4; }   // games, films and presentations keep the normal key
    IntPtr Key(int code, IntPtr what, IntPtr info) {
        if (code == 0 && Marshal.ReadIntPtr(info, 16).ToInt64() != Mine) {
            int key = Marshal.ReadInt32(info), m = what.ToInt32(); bool down = m == 0x100 || m == 0x104;
            if (key == 0x5B || key == 0x5C) {
                if (down) { int now = Environment.TickCount; if (!held || unchecked(now - last) > 1000) combo = GetAsyncKeyState(0x10) < 0 || GetAsyncKeyState(0x11) < 0 || GetAsyncKeyState(0x12) < 0; held = true; last = now; }
                else {
                    held = false;
                    if (!combo && Free()) {   // another key before the Windows key comes up keeps the Start menu closed
                        UIntPtr mine = new UIntPtr((uint)Mine); keybd_event(0xE8, 0, 0, mine); keybd_event(0xE8, 0, 2, mine); keybd_event((byte)key, 0, 3, mine);
                        toggle(); return new IntPtr(1);
                    }
                }
            } else if (down) combo = true;
        }
        return CallNextHookEx(IntPtr.Zero, code, what, info);
    }
    IntPtr Mouse(int code, IntPtr what, IntPtr info) {
        if (code == 0) {
            int m = what.ToInt32(), x = Marshal.ReadInt32(info), y = Marshal.ReadInt32(info, 4); Dock1 d = Dock; if (d != null && (m == 0x200 || m == 0x201 || m == 0x202)) d.Mouse(m, x, y);
            if (m == 0x200) { if (y >= bottom) Look(); }
            else if (m == 0x201 || m == 0x202) {
                if (held) combo = true;
                if (m == 0x202 && pressed) { pressed = false; toggle(); return new IntPtr(1); }
                bool on; lock (gate) on = x >= start.L && x < start.R && y >= start.T && y <= start.B + 9;
                if (m == 0x201 && on && Free()) { pressed = true; return new IntPtr(1); }
            }
        }
        return CallNextHookEx(IntPtr.Zero, code, what, info);
    }
    readonly int bottom = System.Windows.Forms.Screen.PrimaryScreen.Bounds.Bottom - 90;
    // The Start button moves when apps open and close, so its place is read again whenever the mouse comes near the taskbar.
    public void Look() {
        int now = Environment.TickCount; if (busy != 0 || looked != 0 && unchecked(now - looked) < 300) return;
        busy = 1; looked = now | 1;
        ThreadPool.QueueUserWorkItem(delegate {
            Box b = new Box();
            try {
                if (button == null) button = AutomationElement.FromHandle(Inside(FindWindowW("Shell_TrayWnd", null), "Windows.UI.Input.InputSite.WindowClass")).FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.AutomationIdProperty, "StartButton"));
                Rect r = button.Current.BoundingRectangle;
                if (!r.IsEmpty) b = new Box { L = (int)r.Left, T = (int)r.Top, R = (int)r.Right, B = (int)r.Bottom };
            } catch (Exception) { button = null; }   // Explorer is restarting: the normal Start button works meanwhile
            lock (gate) start = b; busy = 0;
        });
    }
}

// The dock: a picture drawn exactly over the taskbar's app buttons, with larger icons. Clicks go through it to the real taskbar, so everything there keeps working.
public class Spot { public BitmapSource Pic; public string Id, Name, Badge = ""; public bool Running, App; public double L, R; }
public class Dock1 : Window {
    [StructLayout(LayoutKind.Sequential)] struct P { public int X, Y; }
    delegate void Told(IntPtr hook, uint what, IntPtr h, int item, int child, uint thread, uint time);
    [DllImport("user32.dll")] static extern IntPtr GetDesktopWindow();
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint from, uint to, IntPtr module, Told call, uint process, uint thread, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string kind, string name);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Keys1.Box r);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(P p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, int kind);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, int kind);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, int flags);

    [DllImport("user32.dll")] static extern bool SetLayeredWindowAttributes(IntPtr h, int color, byte see, int flags);
    [DllImport("user32.dll")] static extern bool GetLayeredWindowAttributes(IntPtr h, out int color, out byte see, out int flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int RegisterWindowMessageW(string name);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr to, int flags);

    delegate bool Each(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(Each call, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern int GetWindowTextLengthW(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, System.Text.StringBuilder name, int length);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int what, out int value, int size);
    static string Class(IntPtr h) { System.Text.StringBuilder s = new System.Text.StringBuilder(99); GetClassNameW(h, s, 99); return s.ToString(); }
    // Home unless a window reaches down to the taskbar: small windows leave the wallpaper in view. Nearly the same rule as OnDesktop(false) in MusicDot.ps1. Windows that Window Magic still hides do not count.
    public static bool OnDesktop() {
        string front = Class(GetForegroundWindow()); if (front == "Progman" || front == "WorkerW") return true; bool none = true; Keys1.Box bar; GetWindowRect(FindWindowW("Shell_TrayWnd", null), out bar);
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            int cloaked; if (!IsWindowVisible(h) || IsIconic(h) || GetWindowTextLengthW(h) == 0 || (GetWindowLong(h, -20) & 0x080000A0) != 0) return true;
            if (DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
            int key, flags; byte seen; if (GetLayeredWindowAttributes(h, out key, out seen, out flags) && (flags & 2) != 0 && seen <= 1) return true;
            Keys1.Box b; if (GetWindowRect(h, out b) && (b.B < bar.T || b.R <= bar.L || b.L >= bar.R)) return true;
            string c = Class(h); none = c == "Progman" || c == "WorkerW" || c == "Shell_TrayWnd" || c == "Windows.UI.Core.CoreWindow"; return none;
        }, IntPtr.Zero);
        return none;
    }
    // Dark over the wallpaper, so the white text shows on any picture: silver to black on the home screen, a darker gradient while windows are open. The colours match the island in MusicDot.ps1.
    static readonly Brush home = new LinearGradientBrush(new GradientStopCollection { new GradientStop(Color.FromRgb(106, 108, 114), 0), new GradientStop(Color.FromRgb(46, 47, 51), 0.5), new GradientStop(Color.FromRgb(11, 11, 13), 1) }, 90), work = new LinearGradientBrush(Color.FromArgb(240, 62, 62, 67), Color.FromArgb(240, 5, 5, 6), 90);
    readonly Rectangle shade = new Rectangle { Height = 48, Fill = home }, tint = new Rectangle { Height = 48, Fill = work, Opacity = 0 };
    // Fills the gaps around the dock while windows are open, or a strip of wallpaper shows under the app.
    readonly Rectangle strip = new Rectangle { Height = 48, Fill = new LinearGradientBrush(Color.FromRgb(38, 38, 40), Color.FromRgb(8, 8, 10), 90), Opacity = 0 };
    // How dark the bar is, 0 to 1. Window Magic sends every step of its animation; without one the bar fades by itself, after a moment in case a step is on its way.
    static readonly int inkMessage = RegisterWindowMessageW("AppGridDockInk"); readonly Stopwatch led = new Stopwatch(), turned = new Stopwatch(); DispatcherTimer late; double ink; int want = -1, hold;
    void Ink(double v, int ms) {
        if (v == ink) return; ink = v;
        foreach (Rectangle r in new Rectangle[] { strip, tint }) if (ms == 0) { r.BeginAnimation(OpacityProperty, null); r.Opacity = v; } else r.BeginAnimation(OpacityProperty, new DoubleAnimation(v, TimeSpan.FromMilliseconds(ms)));
    }
    IntPtr Led(IntPtr h, int m, IntPtr w, IntPtr l, ref bool done) {
        if (m != inkMessage) return IntPtr.Zero;
        int v = w.ToInt32(); done = true; led.Restart(); hold = v == 0 || v == 100 ? 100 : 1000;   // 200: an animation is about to start
        if (v >= 0 && v <= 100) Ink(OnDesktop() ? v / 100.0 : 1, 0);   // stays dark while another window reaches the taskbar
        return IntPtr.Zero;
    }

    class Icon1 { public Spot At; public Grid Whole = new Grid { Width = 64, Height = 64 }; public Image Picture = new Image(); public Ellipse Dot = new Ellipse { Width = 4, Height = 4, Fill = Brushes.White, Opacity = 0 }; public MatrixTransform Place = new MatrixTransform(); public Border Badge; public TextBlock Count; public double L, R; public bool Known; }
    const double Rest = 36, Low = 8;   // size of an icon, room under it
    readonly Func<string, BitmapSource> find; readonly Action<string> missing; readonly Action tick;
    readonly Canvas all = new Canvas(); readonly Image glass = new Image { Stretch = Stretch.Fill }; readonly RectangleGeometry cut = new RectangleGeometry(new Rect(), 15, 15); readonly Rectangle edge = new Rectangle { RadiusX = 15, RadiusY = 15, StrokeThickness = 1 };
    readonly List<Icon1> icons = new List<Icon1>(); readonly Told told; readonly Stopwatch clock = Stopwatch.StartNew();
    IntPtr handle, bar; AutomationElement frame; double k = 1, before; bool running, shown; int reading, soon; int left, right; volatile int top = int.MaxValue, hot = -1; volatile double[][] places = new double[0][];
    readonly Canvas sides = new Canvas(); readonly RectangleGeometry[] cuts = { new RectangleGeometry(new Rect(), 13, 13), new RectangleGeometry(new Rect(), 13, 13) };
    readonly Rectangle glow = new Rectangle { RadiusX = 8, RadiusY = 8, Height = 42, Fill = Brushes.White, Opacity = 0 };
    volatile Spot[] spots = new Spot[0]; string drawn = "", names = ""; int copies, blank;   // the two corners of the taskbar
    // Dragging an icon: the mouse's thread writes from and mouse, everything else belongs to the window's thread.
    int from = -1; volatile int mouse; Icon1 loose; bool held; double grip; long quiet;
    bool Busy { get { return held || clock.ElapsedMilliseconds < quiet; } }
    public Dock1(Func<string, BitmapSource> find, Action<string> missing, Action tick) {
        this.find = find; this.missing = missing; this.tick = tick;
        Title = "App Grid Dock"; WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent; ShowInTaskbar = false; ShowActivated = false; Topmost = true; ResizeMode = ResizeMode.NoResize; IsHitTestVisible = false; Focusable = false;
        Left = 0; Width = SystemParameters.PrimaryScreenWidth; Top = -500; Height = 48; Content = all; all.Opacity = 0;
        Canvas behind = new Canvas { Width = Width, Height = Height, Background = new SolidColorBrush(Color.FromRgb(24, 26, 34)), Clip = new GeometryGroup { FillRule = FillRule.Nonzero, Children = { cut, cuts[0], cuts[1] } } }; glass.Width = Width; glass.Height = SystemParameters.PrimaryScreenHeight; Canvas.SetTop(glass, Height - glass.Height); behind.Children.Add(glass); shade.Width = tint.Width = Width; behind.Children.Add(shade); behind.Children.Add(tint); strip.Width = Width; all.Children.Add(strip); all.Children.Add(behind);
        edge.Fill = Brushes.Transparent; edge.Stroke = new LinearGradientBrush(Color.FromArgb(170, 255, 255, 255), Color.FromArgb(36, 255, 255, 255), 45); all.Children.Add(edge); all.Children.Add(sides); Canvas.SetTop(glow, 3); all.Children.Add(glow);
        SourceInitialized += delegate { handle = new WindowInteropHelper(this).Handle; HwndSource.FromHwnd(handle).AddHook(Led); SetWindowLong(handle, -20, GetWindowLong(handle, -20) | 0x80 | 0x20 | 0x8000000); k = PresentationSource.FromVisual(this).CompositionTarget.TransformToDevice.M11; };
        told = delegate(IntPtr hook, uint what, IntPtr h, int item, int child, uint thread, uint time) {
            if (what == 0x800B) { if (item == 0 && child == 0 && h == GetForegroundWindow()) Check(); return; }   // maximised or made smaller
            if (what == 0x8004) { if (h == GetDesktopWindow()) Check(); return; }   // the order of the windows changed: back over the taskbar at once
            if (item != 0 || child != 0) return; if (what < 0x18) Check(); else if (GetAncestor(h, 2) != h) return;
            soon = 2;   // windows opened or closed: the buttons are read twice, as they take a moment to move
        };
    }
    public void Begin(ImageSource paper) {
        AppDomain.CurrentDomain.ProcessExit += delegate { Clear(FindWindowW("Shell_TrayWnd", null), false); };
        Show(); glass.Source = paper; SetWinEventHook(3, 3, IntPtr.Zero, told, 0, 0, 2); SetWinEventHook(0x16, 0x17, IntPtr.Zero, told, 0, 0, 2); SetWinEventHook(0x800B, 0x800B, IntPtr.Zero, told, 0, 0, 2); SetWinEventHook(0x8001, 0x8004, IntPtr.Zero, told, 0, 0, 2);
        int n = 0; DispatcherTimer t = new DispatcherTimer(TimeSpan.FromMilliseconds(150), DispatcherPriority.Normal, delegate { if (!held) { Check(); Sides(); } if (soon > 0 || icons.Count == 0 || n % 20 == 0) { if (soon > 0) soon--; Read(); } if (++n % 40 == 0) tick(); }, Dispatcher); t.Start(); Read();
    }
    public void Paper(ImageSource s) { glass.Source = s; }
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(int what, int x, int y, int data, UIntPtr extra);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    public Spot Button(string id) { Icon1 i = icons.FirstOrDefault(o => id.Equals(o.At.Id, StringComparison.OrdinalIgnoreCase)); return i == null ? null : i.At; }
    public void RightClick(Spot s) { SetCursorPos((int)((s.L + s.R) / 2 * k), top + 20); mouse_event(8, 0, 0, 0, UIntPtr.Zero); mouse_event(16, 0, 0, 0, UIntPtr.Zero); }
    public void Again() { foreach (Icon1 i in icons) i.Known = false; Read(); }

    // Makes the real taskbar invisible but still clickable, as Windows lifts it over the dock while quick settings or the calendar is open.
    static void Clear(IntPtr h, bool on) {
        int s = GetWindowLong(h, -20); if (h == IntPtr.Zero || (s & 0x80000) != 0 == on) return;
        if (on) { SetWindowLong(h, -20, s | 0x80000); SetLayeredWindowAttributes(h, 0, 1, 2); } else { SetLayeredWindowAttributes(h, 0, 255, 2); SetWindowLong(h, -20, s & ~0x80000); }
    }
    // Hides the dock when a game, film or anything else covers the taskbar, and keeps it right over the taskbar otherwise.
    void Check() {
        int now = OnDesktop() ? 0 : 1; if (now != want) {
            want = now; turned.Restart();
            if (late == null) late = new DispatcherTimer(TimeSpan.FromMilliseconds(70), DispatcherPriority.Normal, delegate { late.Stop(); Check(); }, Dispatcher); late.Stop(); late.Start();
        }
        if ((!led.IsRunning || led.ElapsedMilliseconds > hold) && turned.ElapsedMilliseconds >= 60) Ink(want, 80);
        IntPtr h = FindWindowW("Shell_TrayWnd", null); Keys1.Box b; if (h != bar) { bar = h; frame = null; }
        bool see = icons.Count > 1 && h != IntPtr.Zero && IsWindowVisible(h) && GetWindowRect(h, out b) && b.B - b.T < b.R - b.L && b.T < SystemParameters.PrimaryScreenHeight * k - 20;
        Clear(h, see); if (see) { IntPtr f = GetAncestor(WindowFromPoint(new P { X = (left + right) / 2, Y = top + 30 }), 2); if (f != h && f == GetForegroundWindow()) see = false; }
        if (see) { IntPtr z = handle; int n = 0; while (z != IntPtr.Zero && z != h && n++ < 200) z = GetWindow(z, 2); if (z != h) { IntPtr over = GetWindow(h, 3); SetWindowPos(handle, over == IntPtr.Zero ? new IntPtr(-1) : over, 0, 0, 0, 0, 0x1 | 0x2 | 0x10); } }
        if (see == shown) return; shown = see; all.Opacity = see ? 1 : 0; 
    }
    // Called for every mouse move and click, on the mouse's own thread, so it only takes notes.
    public void Mouse(int what, int x, int y) {
        int at = -1; double[][] now = places; if (shown && y >= top) for (int i = 0; i < now.Length; i++) if (x >= now[i][0] && x < now[i][1]) at = i;
        mouse = x; if (what != 0x200) from = what == 0x201 && at >= 0 ? x : -1;
        else if (from >= 0 && Math.Abs(x - from) > SystemParameters.MinimumHorizontalDragDistance * k) { int f = from; from = -1; Dispatcher.BeginInvoke(DispatcherPriority.Send, new Action(delegate { Grab(f); })); }
        if (at == hot && (at < 0 || what == 0x200)) return; hot = at;
        Dispatcher.BeginInvoke(DispatcherPriority.Send, new Action(delegate {
            if (what != 0x200) Check(); if (at < 0 || held) { glow.Opacity = 0; return; }
            glow.Width = (now[at][1] - now[at][0]) / k; Canvas.SetLeft(glow, now[at][0] / k); glow.Opacity = what == 0x201 ? 0.26 : 0.13;
        }));
    }
    void Grab(int x) {
        Icon1 i = icons.FirstOrDefault(o => o.At.App && x >= o.At.L * k && x < o.At.R * k); if (i == null || !shown || held) return;
        loose = i; held = true; grip = x / k - i.At.L; glow.Opacity = 0; Panel.SetZIndex(i.Whole, 1); Wake();
    }
    // Windows finishes its own move first, then the true order is read twice.
    void Let() { held = false; quiet = clock.ElapsedMilliseconds + 250; soon = 2; Panel.SetZIndex(loose.Whole, 0); }
    // Moves the held app past every neighbour whose middle it has crossed. Start, search and the like stay where they are.
    public static bool Slide(List<Spot> all, Spot held, double middle) {
        int n = all.IndexOf(held); bool moved = false;
        while (n > 0 && all[n - 1].App && middle < (all[n - 1].L + all[n - 1].R) / 2) { Swap(all, --n); moved = true; }
        while (n + 1 < all.Count && all[n + 1].App && middle > (all[n + 1].L + all[n + 1].R) / 2) { Swap(all, n++); moved = true; }
        return moved;
    }
    static void Swap(List<Spot> all, int n) {
        Spot a = all[n], b = all[n + 1]; double l = a.L, r = b.R, wa = a.R - a.L, wb = b.R - b.L;
        b.L = l; b.R = l + wb; a.L = r - wa; a.R = r; all[n] = b; all[n + 1] = a;
    }
    void Read() {
        if (Busy) { soon = 2; return; }
        if (Interlocked.Exchange(ref reading, 1) == 1) { soon = Math.Max(soon, 1); return; }
        ThreadPool.QueueUserWorkItem(delegate {
            List<Spot> got = null, side = new List<Spot>(); int y = 0;
            try {
                if (frame == null) frame = AutomationElement.FromHandle(Keys1.Inside(FindWindowW("Shell_TrayWnd", null), "Windows.UI.Input.InputSite.WindowClass")).FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.AutomationIdProperty, "TaskbarFrame"));
                CacheRequest c = new CacheRequest { AutomationElementMode = AutomationElementMode.None }; c.Add(AutomationElement.NameProperty); c.Add(AutomationElement.AutomationIdProperty); c.Add(AutomationElement.BoundingRectangleProperty);
                using (c.Activate()) {
                    List<Spot> l = new List<Spot>();
                    foreach (AutomationElement e in frame.FindAll(TreeScope.Descendants, new OrCondition(new PropertyCondition(AutomationElement.ClassNameProperty, "Taskbar.TaskListButtonAutomationPeer"), new PropertyCondition(AutomationElement.ClassNameProperty, "ToggleButton"), new PropertyCondition(AutomationElement.AutomationIdProperty, "BadgeText"), new PropertyCondition(AutomationElement.AutomationIdProperty, "SystemTrayIcon"), new PropertyCondition(AutomationElement.AutomationIdProperty, "NotifyItemIcon"), new PropertyCondition(AutomationElement.AutomationIdProperty, "BadgeAnchorLargeTicker")))) {
                        string id = e.Cached.AutomationId, name = e.Cached.Name; Rect r = e.Cached.BoundingRectangle; if (r.IsEmpty || r.Width < 1 || name == "Show Desktop") continue;
                        if (id == "WidgetsButton" || id == "SystemTrayIcon" || id == "NotifyItemIcon" || id == "BadgeAnchorLargeTicker") { if (!side.Any(s => s.Id == id && s.L == r.Left)) side.Add(new Spot { Id = id, Name = name, L = r.Left, R = r.Right }); continue; }
                        if (id == "BadgeText") { if (l.Count > 0) l[l.Count - 1].Badge = name; continue; }
                        y = (int)r.Top; l.Add(Make(id, name, r.Left, r.Right));
                    }
                    Copy(side); got = l;
                }
            } catch (Exception) { frame = null; }   // Explorer is restarting
            Dispatcher.BeginInvoke(new Action(delegate { reading = 0; if (Busy) { soon = 2; return; } if (side.Count > 0) blank = 0; else if (blank++ < 5) side = spots.ToList();   // Windows sometimes reports no corners for a moment
                if (got != null) { places = got.Concat(side.Where(s => s.Id != "BadgeAnchorLargeTicker")).Select(s => new double[] { s.L, s.R }).ToArray(); Take(got, y); spots = side.OrderBy(s => s.L).ToArray(); Sides(); } }));
        });
    }
    // Copies the small pictures (weather, Wi-Fi, volume, other apps) from the real taskbar underneath, so they always show the true state.
    void Copy(List<Spot> side) {
        string n = string.Join("|", side.Select(s => s.Name + s.L)); bool same = n == names && spots.Length == side.Count; if (same && copies++ % 3 != 0) { Spot[] old = spots; foreach (Spot s in side) { Spot o = old.FirstOrDefault(a => a.Id == s.Id && a.L == s.L); if (o != null) s.Pic = o.Pic; } return; }
        names = n; if (!same) copies = 0; IntPtr h = FindWindowW("Shell_TrayWnd", null); Keys1.Box b; if (!GetWindowRect(h, out b)) return; int w = b.R - b.L, t = b.B - b.T; int[] p = new int[w * t];
        using (System.Drawing.Bitmap m = new System.Drawing.Bitmap(w, t, System.Drawing.Imaging.PixelFormat.Format32bppRgb)) {
            using (System.Drawing.Graphics g = System.Drawing.Graphics.FromImage(m)) { IntPtr d = g.GetHdc(); bool ok = PrintWindow(h, d, 2); g.ReleaseHdc(d); if (!ok) return; }
            System.Drawing.Imaging.BitmapData q = m.LockBits(new System.Drawing.Rectangle(0, 0, w, t), System.Drawing.Imaging.ImageLockMode.ReadOnly, m.PixelFormat); Marshal.Copy(q.Scan0, p, 0, p.Length); m.UnlockBits(q);
        }
        foreach (Spot s in side) {
            bool whole = s.Id == "WidgetsButton"; int wide = whole ? (int)(s.R - s.L) - 16 : (int)((s.Id == "BadgeAnchorLargeTicker" ? 26 : 20) * k), high = whole ? (int)(34 * k) : wide, x = (int)Math.Round((s.L + s.R) / 2 - b.L - wide / 2.0), y = (t - high) / 2;
            if (x < 0 || y < 0 || x + wide > w) continue; int[] c = new int[wide * high]; for (int i = 0; i < c.Length; i++) c[i] = Lift(p[(y + i / wide) * w + x + i % wide], p[y * w + x], s.Id == "SystemTrayIcon" ? 1 : 3);
            BitmapSource o = BitmapSource.Create(wide, high, 96, 96, PixelFormats.Bgra32, null, c, wide * 4); o.Freeze(); s.Pic = o; int sum = 17; foreach (int v in c) sum = unchecked(sum * 31 + v); s.Badge = sum.ToString();
        }
    }
    // Takes the plain background out of a pixel. More than 1 for hard keeps coloured pictures solid.
    public static int Lift(int c, int back, double hard) {
        double a = 0; for (int s = 0; s < 24; s += 8) { double v = c >> s & 255, b = back >> s & 255; a = Math.Max(a, v > b ? (v - b) / (255 - b) : b > 0 ? (b - v) / b : 0); }
        a = Math.Min(1, a * hard); if (a < 0.02) return 0; int o = (int)Math.Round(a * 255) << 24;
        for (int s = 0; s < 24; s += 8) { double v = c >> s & 255, b = back >> s & 255; o |= (int)Math.Max(0, Math.Min(255, Math.Round((v - b * (1 - a)) / a))) << s; }
        return o;
    }
    // shortcut: like Make, these read Windows' English words
    public static int Percent(string name) { System.Text.RegularExpressions.Match m = System.Text.RegularExpressions.Regex.Match(name, @"^Power\b.*?(\d+)\s*%", System.Text.RegularExpressions.RegexOptions.Singleline); return m.Success ? Math.Min(100, int.Parse(m.Groups[1].Value)) : -1; }
    public static string[] Weather(string name) { System.Text.RegularExpressions.Match m = System.Text.RegularExpressions.Regex.Match(name, @"^Widgets\s+(-?\d+\s*\u00B0)\S*\s+(\S.*)$", System.Text.RegularExpressions.RegexOptions.Singleline); return m.Success ? new string[] { m.Groups[1].Value, m.Groups[2].Value.Trim() } : null; }
    void Put(UIElement e, double x, double y) { Canvas.SetLeft(e, x); Canvas.SetTop(e, y); sides.Children.Add(e); }
    void Say(string text, double x, double y, double size, bool bold, double see, bool middle, Brush ink) {
        TextBlock b = new TextBlock { Text = text, FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI"), FontSize = size, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, Foreground = ink ?? Brushes.White, Opacity = see };
        b.Measure(new Size(400, 100)); Put(b, middle ? x - b.DesiredSize.Width / 2 : x, y - b.DesiredSize.Height / 2);
    }
    void Show(BitmapSource s, double x) { if (s == null) return; Image i = new Image { Source = s, Width = s.PixelWidth / k, Height = s.PixelHeight / k }; RenderOptions.SetBitmapScalingMode(i, BitmapScalingMode.NearestNeighbor); Put(i, Math.Round(x * k - s.PixelWidth / 2.0) / k, Math.Round(24 * k - s.PixelHeight / 2.0) / k); }
    // Draws both corners again, only when something in them changed. Everything sits right over its real button, so clicks land where they should.
    void Sides() {
        Spot[] now = spots; DateTime d = DateTime.Now; string time = d.ToString("t"), day = d.ToString("ddd d MMM"), want = time + day + string.Join("|", now.Select(s => s.Name + s.L + "-" + s.R + s.Badge)); if (want == drawn) return; drawn = want; sides.Children.Clear();
        Spot wide = now.FirstOrDefault(s => s.Id == "WidgetsButton"); Spot[] tray = now.Where(s => s.Id.EndsWith("Icon")).ToArray(); string[] sky = wide == null ? null : Weather(wide.Name);
        cuts[0].Rect = wide == null ? new Rect() : new Rect(Math.Max(1, wide.L / k - 3), 0.8, (wide.R - wide.L) / k + 6, 46.4);
        cuts[1].Rect = tray.Length == 0 ? new Rect() : new Rect(tray[0].L / k - 8, 0.8, Width - 2 - tray[0].L / k + 8, 46.4);
        foreach (RectangleGeometry c in cuts) if (c.Rect.Width > 1) Put(new Rectangle { RadiusX = 13, RadiusY = 13, StrokeThickness = 1, Fill = edge.Fill, Stroke = edge.Stroke, Width = c.Rect.Width, Height = c.Rect.Height }, c.Rect.X, 0.8);
        if (wide != null && sky == null) Show(wide.Pic, (wide.L + wide.R) / 2 / k);
        foreach (Spot s in now) {
            double x = (s.L + s.R) / 2 / k; int full = Percent(s.Name);
            if (s.Id == "WidgetsButton") continue;
            if (s.Id == "BadgeAnchorLargeTicker") { if (sky == null) continue; Show(s.Pic, x); Say(sky[0], s.R / k + 8, 15.5, 16, true, 1, false, null); Say(sky[1], s.R / k + 8, 32.5, 11.5, false, 0.8, false, null); }
            else if (s.Name.StartsWith("Clock")) { Say(time, x, 15.5, 14, true, 1, true, null); Say(day, x, 32.5, 11.5, false, 0.85, true, null); }
            else if (s.Name.StartsWith("Tray Input")) { string l = s.Name.Substring(20).Trim(); Put(new Border { Width = 25, Height = 17, CornerRadius = new CornerRadius(4.5), Background = Brushes.White, Opacity = 0.92 }, x - 12.5, 15.5); Say(l.Substring(0, Math.Min(2, l.Length)).ToUpper(), x, 23.8, 11, true, 1, true, new SolidColorBrush(Color.FromRgb(40, 42, 50))); }
            else if (full >= 0) {
                bool power = s.Name.Contains("plugged in"); Brush ink = new SolidColorBrush(power ? Color.FromRgb(48, 209, 88) : s.Name.Contains("saver on") ? Color.FromRgb(255, 214, 10) : full <= 20 ? Color.FromRgb(255, 69, 58) : Colors.White);
                Say(full + "%", x - 14, 24, 11.5, true, 1, true, null); double l = x + 1;
                Put(new Border { Width = 24, Height = 12, CornerRadius = new CornerRadius(3.8), BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(Color.FromArgb(150, 255, 255, 255)) }, l, 18);
                Put(new Border { Width = Math.Max(2, 20 * full / 100.0), Height = 8, CornerRadius = new CornerRadius(2), Background = ink }, l + 2, 20); Put(new Border { Width = 1.6, Height = 4, CornerRadius = new CornerRadius(0, 1, 1, 0), Background = Brushes.White, Opacity = 0.6 }, l + 25, 22);
                if (power) Put(new System.Windows.Shapes.Path { Data = Geometry.Parse("M 6.2,0 L 0,7.4 L 3.7,7.4 L 2.6,13 L 9,5.4 L 5.2,5.4 Z"), Fill = Brushes.White, Stroke = new SolidColorBrush(Color.FromRgb(34, 36, 44)), StrokeThickness = 0.8 }, l + 7.5, 17.4);
            }
            else Show(s.Pic, x);
        }
    }
    // shortcut: tells open apps from the English words Windows gives a button, change it if Windows gets another language
    public static Spot Make(string id, string name, double l, double r) { return new Spot { App = id.StartsWith("Appid: "), Id = id.StartsWith("Appid: ") ? id.Substring(7) : id, Name = name, Running = name.Contains(" running window"), L = l, R = r }; }
    void Take(List<Spot> got, int y) {
        got = got.OrderBy(s => s.L).ToList(); if (got.Count < 2) { icons.Clear(); Check(); return; }
        left = (int)got[0].L; right = (int)got[got.Count - 1].R; top = y; double want = y / k; if (Math.Abs(Top - want) > 0.1) Top = want;
        List<Icon1> old = icons.ToList(); icons.Clear(); bool first = old.Count == 0;
        foreach (Spot s in got) {
            s.L /= k; s.R /= k; Icon1 i = old.FirstOrDefault(o => o.At.Id == s.Id); if (i != null) old.Remove(i); else i = New(s);
            i.At = s; icons.Add(i); i.Dot.Opacity = s.Running ? 0.85 : 0; i.Badge.Visibility = s.Badge == "" ? Visibility.Collapsed : Visibility.Visible; i.Count.Text = s.Badge;
            if (!i.Known) { BitmapSource b = find(s.Id); i.Known = true; i.Picture.Source = b ?? Tile(s); if (s.App) missing(s.Id); }
        }
        foreach (Icon1 i in old) { all.Children.Remove(i.Whole); all.Children.Remove(i.Dot); }
        if (first) Check(); Wake();
    }
    Icon1 New(Spot s) {
        Icon1 i = new Icon1 { At = s, L = s.L, R = s.R }; i.Whole.RenderTransform = i.Place; i.Picture.Clip = new RectangleGeometry(new Rect(0, 0, 64, 64), 14, 14); i.Whole.Children.Add(i.Picture); RenderOptions.SetBitmapScalingMode(i.Picture, BitmapScalingMode.HighQuality);
        i.Count = new TextBlock { Foreground = Brushes.White, FontSize = 16, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 6, 1) };
        i.Badge = new Border { Background = new SolidColorBrush(Color.FromRgb(255, 59, 48)), CornerRadius = new CornerRadius(13), MinWidth = 26, Height = 26, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, -5, -7, 0), Child = i.Count }; i.Whole.Children.Add(i.Badge);
        all.Children.Add(i.Whole); all.Children.Add(i.Dot); return i;
    }
    // The Start button gets nine coloured squares, as it opens App Grid. Anything without a picture gets its first letter.
    static ImageSource Tile(Spot s) {
        DrawingGroup g = new DrawingGroup();
        using (DrawingContext d = g.Open()) {
            d.DrawRectangle(Brushes.Transparent, null, new Rect(0, 0, 64, 64)); bool start = s.Id == "StartButton";
            d.DrawRoundedRectangle(new LinearGradientBrush(Color.FromRgb(236, 239, 244), Color.FromRgb(196, 202, 212), 90), null, new Rect(3, 3, 58, 58), 14, 14);
            if (start) { uint[] c = { 0xFF5F57, 0xFF9F0A, 0xFFD60A, 0x30D158, 0x40C8E0, 0x0A84FF, 0x5E5CE6, 0xBF5AF2, 0xFF375F }; for (int i = 0; i < 9; i++) d.DrawRoundedRectangle(new SolidColorBrush(Color.FromRgb((byte)(c[i] >> 16), (byte)(c[i] >> 8), (byte)c[i])), null, new Rect(12 + i % 3 * 14.5, 12 + i / 3 * 14.5, 11, 11), 3.2, 3.2); }
            else {
                string glyph = s.Id == "SearchButton" ? "\uE721" : s.Id == "TaskViewButton" ? "\uE7C4" : s.Id.Contains("Overflow") ? "\uE712" : null;
                FormattedText t = new FormattedText(glyph ?? s.Name.Trim().PadRight(1).Substring(0, 1).ToUpper(), System.Globalization.CultureInfo.InvariantCulture, FlowDirection.LeftToRight, new Typeface(glyph != null ? "Segoe Fluent Icons" : "Segoe UI Semibold"), glyph != null ? 28 : 34, new SolidColorBrush(Color.FromRgb(50, 54, 64)), 1.25);
                d.DrawText(t, new Point(32 - t.Width / 2, 32 - t.Height / 2));
            }
        }
        DrawingImage m = new DrawingImage(g); m.Freeze(); return m;
    }
    void Wake() { if (running) return; running = true; before = clock.Elapsed.TotalSeconds; CompositionTarget.Rendering += Draw; }
    // Icons move when an app is added to or leaves the taskbar, and while one is dragged.
    void Draw(object sender, EventArgs e) {
        double now = clock.Elapsed.TotalSeconds, dt = Math.Min(0.05, now - before), near = SystemParameters.ClientAreaAnimation ? 1 - Math.Exp(-dt / 0.07) : 1, at = 0; before = now; bool still = true;
        // Asks for the button itself, as its release can get lost. Escape ends the drag too.
        if (held && (GetAsyncKeyState(SystemParameters.SwapButtons ? 2 : 1) >= 0 || GetAsyncKeyState(0x1B) < 0)) Let();
        if (held) {
            double wide = loose.At.R - loose.At.L; at = mouse / k - grip;
            if (Slide(icons.Select(o => o.At).ToList(), loose.At, at + wide / 2)) icons.Sort((a, b) => a.At.L.CompareTo(b.At.L));
            at = Math.Max(icons.First(o => o.At.App).At.L, Math.Min(icons.Last(o => o.At.App).At.R - wide, at));
        }
        foreach (Icon1 i in icons) {
            if (held && i == loose) { i.L = at; i.R = at + i.At.R - i.At.L; still = false; }
            else { i.L += (i.At.L - i.L) * near; i.R += (i.At.R - i.R) * near; if (Math.Abs(i.At.L - i.L) + Math.Abs(i.At.R - i.R) < 0.1) { i.L = i.At.L; i.R = i.At.R; } else still = false; }
            double size = Math.Round(Rest * k) / k, x = Math.Round((i.L + i.R - size) / 2 * k) / k; i.Place.Matrix = new Matrix(size / 64, 0, 0, size / 64, x, Height - Low - size); Canvas.SetLeft(i.Dot, (i.L + i.R) / 2 - 2); Canvas.SetTop(i.Dot, Height - 6);
        }
        // The dock's right end keeps to the slot, not to a dragged last icon.
        if (icons.Count > 0) { Icon1 z = icons[icons.Count - 1]; cut.Rect = new Rect(icons[0].L - 7, 0.8, (z == loose ? z.At.R : z.R) - icons[0].L + 14, 46.4); Canvas.SetLeft(edge, cut.Rect.X); Canvas.SetTop(edge, 0.8); edge.Width = cut.Rect.Width; edge.Height = 46.4; }
        if (still) { loose = null; running = false; CompositionTarget.Rendering -= Draw; }
    }
}

public class Grid1 : Window {
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
    [DllImport("user32.dll")] static extern bool SetLayeredWindowAttributes(IntPtr h, int key, byte alpha, int flags);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool SetProcessWorkingSetSize(IntPtr process, IntPtr least, IntPtr most);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string kind, string name);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, int flags);
    [DllImport("user32.dll")] static extern bool LockWorkStation();
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int id);
    [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);

    public static readonly DependencyProperty ShownProperty = DependencyProperty.Register("Shown", typeof(double), typeof(Grid1), new PropertyMetadata(0.0, delegate(DependencyObject d, DependencyPropertyChangedEventArgs e) { ((Grid1)d).Fade((double)e.NewValue); }));
    readonly string[] first; readonly int columns, rows; IntPtr handle; bool open; public Keys1 Keys;
    Dock1 dock; List<App1> every = new List<App1>(), all = new List<App1>(), now = new List<App1>(); int page, chosen = -1, loading, read, tries; double wheel; int turned; string paper = "";
    readonly TextBox box = new TextBox(); readonly TextBlock hint = new TextBlock(), none = new TextBlock(); readonly Canvas strip = new Canvas(); readonly StackPanel dots = new StackPanel();
    readonly ScaleTransform zoom = new ScaleTransform(1, 1); readonly TranslateTransform slide = new TranslateTransform(); readonly Image back = new Image { Stretch = Stretch.UniformToFill }; readonly Grid whole = new Grid(), middle = new Grid();
    readonly List<Border> cells = new List<Border>(); readonly double wide, cellW, cellH; const double Top1 = 112, Low = 104;
    static Brush See(byte a, byte c) { Brush b = new SolidColorBrush(Color.FromArgb(a, c, c, c)); b.Freeze(); return b; }

    public Grid1(string[] first, int columns, int rows) {
        this.first = first; this.columns = columns; this.rows = rows;
        Title = "App Grid"; WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize; ShowInTaskbar = false; ShowActivated = false; Background = new SolidColorBrush(Color.FromRgb(24, 26, 34)); FontFamily = new FontFamily("Segoe UI Variable Display, Segoe UI"); UseLayoutRounding = true;
        Left = 0; Top = 0; Width = wide = SystemParameters.PrimaryScreenWidth; Height = SystemParameters.PrimaryScreenHeight - 1;   // a little short, so it never counts as a full-screen app
        cellW = Math.Min(190, (wide - 160) / columns); cellH = (Height - Top1 - Low) / rows;
        RenderOptions.SetBitmapScalingMode(back, BitmapScalingMode.HighQuality);
        whole.Children.Add(back); whole.Children.Add(new Rectangle { Fill = See(135, 0) });

        middle.RenderTransformOrigin = new Point(0.5, 0.5); middle.RenderTransform = zoom; whole.Children.Add(middle);
        strip.RenderTransform = slide; strip.HorizontalAlignment = HorizontalAlignment.Left; strip.VerticalAlignment = VerticalAlignment.Top; strip.Margin = new Thickness(0, Top1, 0, 0); middle.Children.Add(strip);
        none.Text = "No apps found"; none.Foreground = See(170, 255); none.FontSize = 20; none.HorizontalAlignment = HorizontalAlignment.Center; none.VerticalAlignment = VerticalAlignment.Center; none.Visibility = Visibility.Collapsed; middle.Children.Add(none);
        dots.Orientation = Orientation.Horizontal; dots.HorizontalAlignment = HorizontalAlignment.Center; dots.VerticalAlignment = VerticalAlignment.Bottom; dots.Margin = new Thickness(0, 0, 0, 74); middle.Children.Add(dots);

        Border field = new Border { Width = 260, Height = 34, CornerRadius = new CornerRadius(10), Background = See(38, 255), BorderBrush = See(60, 255), BorderThickness = new Thickness(1), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 52, 0, 0) };
        Grid inside = new Grid(); field.Child = inside;
        inside.Children.Add(new TextBlock { Text = "\uE721", FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"), FontSize = 13, Foreground = See(190, 255), Margin = new Thickness(11, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center });
        hint.Text = "Search"; hint.FontSize = 14; hint.Foreground = See(150, 255); hint.Margin = new Thickness(35, 0, 0, 0); hint.VerticalAlignment = VerticalAlignment.Center; hint.IsHitTestVisible = false; inside.Children.Add(hint);
        box.Background = Brushes.Transparent; box.BorderThickness = new Thickness(0); box.Foreground = Brushes.White; box.CaretBrush = Brushes.White; box.FontSize = 14; box.Margin = new Thickness(33, 0, 8, 0); box.VerticalContentAlignment = VerticalAlignment.Center; box.FocusVisualStyle = null;
        AutomationProperties.SetName(box, "Search apps"); box.TextChanged += delegate { hint.Visibility = box.Text == "" ? Visibility.Visible : Visibility.Collapsed; Fill(); }; inside.Children.Add(box); middle.Children.Add(field);

        Border power = new Border { Width = 38, Height = 38, CornerRadius = new CornerRadius(19), Background = See(30, 255), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 50, 44, 0), ToolTip = "Power" };
        power.Child = new TextBlock { Text = "\uE7E8", FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"), FontSize = 16, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        ContextMenu menu = Menu1(); menu.PlacementTarget = power; menu.Placement = PlacementMode.Bottom;
        Add(menu, "Lock", delegate { LockWorkStation(); }); Add(menu, "Sleep", delegate { System.Windows.Forms.Application.SetSuspendState(System.Windows.Forms.PowerState.Suspend, false, false); });
        Add(menu, "Restart", delegate { Off("/r"); }); Add(menu, "Shut down", delegate { Off("/s"); }); menu.Items.Add(new Separator());
        Add(menu, "Windows Start menu", delegate { keybd_event(0x11, 0, 0, UIntPtr.Zero); keybd_event(0x1B, 0, 0, UIntPtr.Zero); keybd_event(0x1B, 0, 2, UIntPtr.Zero); keybd_event(0x11, 0, 2, UIntPtr.Zero); });
        power.MouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; menu.IsOpen = true; }; middle.Children.Add(power);

        Content = whole; whole.Background = Brushes.Transparent;
        MouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e) { DependencyObject o = e.OriginalSource as DependencyObject; if (!field.IsAncestorOf(o)) Shut(); };
        MouseWheel += delegate(object s, MouseWheelEventArgs e) { Turn(-e.Delta); };
        PreviewKeyDown += Typed; Deactivated += delegate { Shut(); };
        Closing += delegate(object s, System.ComponentModel.CancelEventArgs e) { e.Cancel = true; Shut(); };
        SourceInitialized += delegate {
            handle = new WindowInteropHelper(this).Handle; SetWindowLong(handle, -20, GetWindowLong(handle, -20) | 0x80 | 0x80000); Fade(0);
            HwndSource.FromHwnd(handle).AddHook(delegate(IntPtr h, int m, IntPtr w, IntPtr l, ref bool done) { if (m == 0x20E) { Turn((short)(w.ToInt64() >> 16)); done = true; } return IntPtr.Zero; });   // two fingers sideways
        };
    }
    static void Off(string how) { Process.Start(new ProcessStartInfo("shutdown.exe", how + " /t 0") { UseShellExecute = false, CreateNoWindow = true }); }
    static ContextMenu Menu1() {
        return (ContextMenu)System.Windows.Markup.XamlReader.Parse(@"<ContextMenu xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' Foreground='White' FontFamily='Segoe UI Variable Text, Segoe UI' FontSize='13' HasDropShadow='False'>
<ContextMenu.Template><ControlTemplate TargetType='ContextMenu'><Border Background='#F22A2A2D' BorderBrush='#46FFFFFF' BorderThickness='1' CornerRadius='10' Padding='5'><StackPanel IsItemsHost='True' KeyboardNavigation.DirectionalNavigation='Cycle'/></Border></ControlTemplate></ContextMenu.Template>
<ContextMenu.Resources><Style TargetType='MenuItem'><Setter Property='Template'><Setter.Value><ControlTemplate TargetType='MenuItem'><Border x:Name='B' Background='Transparent' CornerRadius='6' Padding='11,5,26,6'><ContentPresenter ContentSource='Header'/></Border>
<ControlTemplate.Triggers><Trigger Property='IsHighlighted' Value='True'><Setter TargetName='B' Property='Background' Value='#38FFFFFF'/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
<Style x:Key='{x:Static MenuItem.SeparatorStyleKey}' TargetType='Separator'><Setter Property='Template'><Setter.Value><ControlTemplate TargetType='Separator'><Border Height='1' Margin='11,5' Background='#30FFFFFF'/></ControlTemplate></Setter.Value></Setter></Style></ContextMenu.Resources></ContextMenu>");
    }
    void Add(ContextMenu m, string name, Action what) { MenuItem i = new MenuItem { Header = name }; i.Click += delegate { Shut(); what(); }; m.Items.Add(i); }
    void Fade(double v) { SetLayeredWindowAttributes(handle, 0, (byte)(255 * Math.Max(0, Math.Min(1, v))), 2); }

    // Shown once, fully see-through, so the first real opening is as quick as the others.
    // A little later, as the dock comes first after signing in.
    public void Warm() {
        Paper(); Take(); DispatcherTimer t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        t.Tick += delegate { t.Stop(); Show(); Refresh(); Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, new Action(delegate { if (!open) Hide(); ShowActivated = true; })); }; t.Start();
    }
    public void Toggle() { if (open) Shut(); else Pop(); }
    void Pop() {
        open = true; Keys.Open = true; Paper(); box.Text = ""; Fill(); Go(0, false);
        Show(); Under(); tries = 0; Front();
        Animate(1, 1.12, 1, 260); Refresh();
    }
    // Windows only lets the program with the newest key press come to the front, and sometimes needs a moment, so this presses a key that does nothing and tries again.
    void Front() {
        if (!open) return;
        if (GetForegroundWindow() != handle) {
            UIntPtr mine = new UIntPtr((uint)Keys1.Mine); keybd_event(0xE8, 0, 0, mine); keybd_event(0xE8, 0, 2, mine); SetForegroundWindow(handle);
            if (GetForegroundWindow() != handle && ++tries < 25) { DispatcherTimer t = new DispatcherTimer(TimeSpan.FromMilliseconds(15), DispatcherPriority.Send, delegate(object s, EventArgs e) { ((DispatcherTimer)s).Stop(); Front(); }, Dispatcher); return; }
            if (tries >= 25) { Shut(); return; }
        }
        Activate(); box.Focus(); Keyboard.Focus(box); Under();   // coming to the front can put it over the taskbar
    }
    void Under() { SetWindowPos(handle, FindWindowW("Shell_TrayWnd", null), 0, 0, 0, 0, 0x1 | 0x2 | 0x10); }   // right under the taskbar, so the taskbar stays usable
    void Shut() { if (!open) return; open = false; Keys.Open = false; Animate(0, 1, 1.08, 170); }
    void Animate(double to, double from, double size, int ms) {
        Duration d = new Duration(TimeSpan.FromMilliseconds(SystemParameters.ClientAreaAnimation ? ms : 1)); IEasingFunction ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        DoubleAnimation a = new DoubleAnimation(to, d) { EasingFunction = ease }, z = new DoubleAnimation(from, size, d) { EasingFunction = ease };
        if (to == 0) a.Completed += delegate { if (!open) { Hide(); box.Text = ""; Trim(); } };
        BeginAnimation(ShownProperty, a); zoom.BeginAnimation(ScaleTransform.ScaleXProperty, z); zoom.BeginAnimation(ScaleTransform.ScaleYProperty, z);
    }
    // Gives memory back to Windows while the grid is closed.
    void Trim() { if (open) return; GC.Collect(); SetProcessWorkingSetSize(new IntPtr(-1), new IntPtr(-1), new IntPtr(-1)); }
    void Paper() {
        try {
            string p = Environment.ExpandEnvironmentVariables(@"%APPDATA%\Microsoft\Windows\Themes\TranscodedWallpaper"); if (!File.Exists(p)) return;   // Windows' own copy, already turned the right way up
            string key = p + File.GetLastWriteTimeUtc(p).Ticks; if (key == paper) return; paper = key;
            BitmapImage b = new BitmapImage(); b.BeginInit(); b.CacheOption = BitmapCacheOption.OnLoad; b.DecodePixelWidth = 384; b.StreamSource = new MemoryStream(File.ReadAllBytes(p)); b.EndInit(); b.Freeze();
            int w = 384, h = (int)(w * Height / Width); Border big = new Border { Width = w + 60, Height = h + 60, Background = new ImageBrush(b) { Stretch = Stretch.UniformToFill }, Effect = new BlurEffect { Radius = 26 } };
            Canvas c = new Canvas { Width = w, Height = h, ClipToBounds = true }; Canvas.SetLeft(big, -30); Canvas.SetTop(big, -30); c.Children.Add(big); c.Measure(new Size(w, h)); c.Arrange(new Rect(0, 0, w, h));
            RenderTargetBitmap r = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32); r.Render(c); r.Freeze(); back.Source = r; if (dock != null) dock.Paper(r);
        } catch (Exception) { }   // the plain dark background stays
    }
    // Shows the saved apps at once, then looks in the background for apps that were installed or removed.
    bool again;   // an app without a picture turned up while the pictures were being read
    void Refresh() {
        if (all.Count == 0) Take(); int t0 = Environment.TickCount; if (loading == 1 || read != 0 && unchecked(t0 - read) < 60000) return;
        loading = 1; read = t0 | 1;
        Thread t = new Thread(delegate() { try { Apps.Update(); } catch (Exception) { } Dispatcher.BeginInvoke(new Action(delegate { loading = 0; Take(); if (again) { again = false; read = 0; Refresh(); } })); });
        t.IsBackground = true; t.SetApartmentState(ApartmentState.STA); t.Start();
    }
    void Take() {
        List<App1> got = null; try { got = Apps.Load(); } catch (Exception) { }   // a damaged file is written again
        if (got == null || got.Count == 0) return;
        int was = page; every = got; all = Apps.Sort(got.Where(a => a.Name != ""), first); Fill(); if (dock != null) dock.Again(); if (box.Text == "") Go(was, false); Keys.Ready = true; Trim();
    }
    // An app can have more than one taskbar name, such as Chrome with a second person: Chrome.UserData.Profile3.
    public static App1 Match(List<App1> all, string id) {
        return all.Where(a => id.Equals(a.Id, StringComparison.OrdinalIgnoreCase) || id.StartsWith(a.Id + ".", StringComparison.OrdinalIgnoreCase)).OrderByDescending(a => a.Id.Length).FirstOrDefault();
    }
    public void Dock() {
        dock = new Dock1(delegate(string id) { App1 a = Match(every, id); return a == null ? null : a.Icon; }, delegate(string id) {
            if (every.Any(a => a.Icon != null && a.Id.Equals(id, StringComparison.OrdinalIgnoreCase))) return;
            try { if (!File.Exists(Apps.Extra) || !File.ReadAllLines(Apps.Extra).Contains(id)) File.AppendAllText(Apps.Extra, id + "\r\n"); if (loading == 1) again = true; else { read = 0; Refresh(); } } catch (Exception) { }
        }, delegate { Paper(); });
        dock.Begin(back.Source); Keys.Dock = dock;
    }
    int Pages { get { return Math.Max(1, (now.Count + columns * rows - 1) / (columns * rows)); } }
    void Fill() {
        List<App1> want = box.Text.Trim() == "" ? all : Apps.Find(all, box.Text); chosen = -1;
        if (!want.SequenceEqual(now)) {
            now = want; strip.Children.Clear(); cells.Clear(); double side = (wide - columns * cellW) / 2;
            for (int i = 0; i < now.Count; i++) {
                Border b = Cell(now[i]); int at = i % (columns * rows);
                Canvas.SetLeft(b, i / (columns * rows) * wide + side + at % columns * cellW); Canvas.SetTop(b, at / columns * cellH); strip.Children.Add(b); cells.Add(b);
            }
            dots.Children.Clear();
            for (int i = 0; Pages > 1 && i < Pages; i++) { int n = i; Border d = new Border { Padding = new Thickness(6), Background = Brushes.Transparent, Child = new Ellipse { Width = 7, Height = 7, Fill = Brushes.White } }; d.MouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; Go(n, true); }; dots.Children.Add(d); }
            none.Visibility = now.Count == 0 && all.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        Go(0, false); if (box.Text.Trim() != "" && now.Count > 0) Choose(0);
    }
    Border Cell(App1 a) {
        StackPanel p = new StackPanel { VerticalAlignment = VerticalAlignment.Center }; Image i = new Image { Source = a.Icon, Width = 64, Height = 64 }; p.Children.Add(i);
        p.Children.Add(new TextBlock { Text = a.Name, Foreground = Brushes.White, FontSize = 13, TextAlignment = TextAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(4, 8, 4, 0) });
        Border b = new Border { Width = 140, Height = cellH - 8, Margin = new Thickness((cellW - 140) / 2, 4, 0, 0), CornerRadius = new CornerRadius(16), Background = Brushes.Transparent, Child = p, ToolTip = a.Name.Length > 18 ? a.Name : null };
        AutomationProperties.SetName(b, a.Name);
        b.MouseLeftButtonDown += delegate { i.Opacity = 0.6; }; b.MouseLeave += delegate { i.Opacity = 1; };
        b.MouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; i.Opacity = 1; Run(a); };
        b.MouseRightButtonUp += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; Options(a, b, PlacementMode.MousePoint); };
        return b;
    }
    // Right-click: everything Windows itself offers for this app.
    // shortcut: the names are matched in English, change them here if Windows gets another language.
    public static List<string> Verbs(string id) {
        List<string> l = new List<string>(); dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")), item = shell.NameSpace("shell:AppsFolder").ParseName(id);
        if (item != null) foreach (dynamic v in item.Verbs()) { string n = ((string)v.Name).Replace("&", ""); if (n != "" && n != "Open" && !n.EndsWith(" Start") && !l.Contains(n)) l.Add(n); }   // Windows refuses "Pin to Start" from other programs
        return l;
    }
    void Options(App1 a, Border b, PlacementMode at) {
        ContextMenu m = Menu1(); m.PlacementTarget = b; m.Placement = at; Add(m, "Open", delegate { Run(a); });
        List<string> l = new List<string>(); try { l = Verbs(a.Id); } catch (Exception) { }   // "Open" is always there
        foreach (string v in l) if (v != "Uninstall" && v != "Create shortcut") { string n = v; Add(m, n, delegate { Do(a, n); }); }
        Add(m, "Create desktop shortcut", delegate { try { Shortcut(a, Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory)); } catch (Exception e) { MessageBox.Show(this, "The shortcut could not be made.\n" + e.Message, "App Grid"); } });   // Windows' own asks a question first
        if (dock != null && !l.Contains("Unpin from taskbar")) { Spot s = dock.Button(a.Id); Add(m, s != null && s.Name.EndsWith(" pinned") ? "Unpin from taskbar\u2026" : "Pin to taskbar\u2026", delegate { Pin(a); }); }
        if (l.Contains("Uninstall")) {
            m.Items.Add(new Separator());
            Add(m, "Uninstall\u2026", delegate { if (a.Id.Contains("!") && MessageBox.Show(this, "Uninstall " + a.Name + " and delete its data?", "App Grid", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return; Do(a, "Uninstall"); });   // Store apps go at once, the others open Windows' own list
        }
        m.IsOpen = true;
    }
    [ComImport, Guid("000214F9-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ILink { void GetPath(); void GetIDList(); void SetIDList(IntPtr list); }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)] static extern void SHParseDisplayName(string name, IntPtr ctx, out IntPtr list, uint ask, out uint got);
    public static string Shortcut(App1 a, string folder) {
        string file = System.IO.Path.Combine(folder, string.Join("", a.Name.Split(System.IO.Path.GetInvalidFileNameChars())) + ".lnk"); if (File.Exists(file)) return file;   // never writes over one
        IntPtr list; uint got; SHParseDisplayName(Command(a), IntPtr.Zero, out list, 0, out got);
        try { object link = Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("00021401-0000-0000-C000-000000000046"))); ((ILink)link).SetIDList(list); ((System.Runtime.InteropServices.ComTypes.IPersistFile)link).Save(file, true); } finally { Marshal.FreeCoTaskMem(list); }
        return file;
    }
    // On its own thread, as Windows waits there for the administrator question.
    void Do(App1 a, string verb) {
        read = 0; AllowSetForegroundWindow(-1);
        Thread t = new Thread(delegate() {
            try {
                dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
                foreach (dynamic v in shell.NameSpace("shell:AppsFolder").ParseName(a.Id).Verbs()) if (((string)v.Name).Replace("&", "") == verb) { v.DoIt(); break; }
                for (int i = 0; i < 200; i++) { System.Windows.Forms.Application.DoEvents(); Thread.Sleep(50); }   // Windows finishes some of these a little later
            } catch (Exception e) { MessageBox.Show(verb + " did not work for " + a.Name + ".\n" + e.Message, "App Grid"); }
        });
        t.IsBackground = true; t.SetApartmentState(ApartmentState.STA); t.Start();
    }
    // Windows lets only the user pin, from the taskbar's own menu, so this opens that menu on the app's button.
    void Pin(App1 a) {
        if (dock.Button(a.Id) == null) Run(a); int n = 0; double was = -1;
        DispatcherTimer t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
        t.Tick += delegate { Spot s = dock.Button(a.Id); if (++n > 80 || open) t.Stop(); else if (s != null && s.L == was && !IsVisible) { t.Stop(); dock.RightClick(s); } was = s == null ? -1 : s.L; }; t.Start();   // waits until the button stands still
    }
    public static string Command(App1 a) { return @"shell:AppsFolder\" + a.Id; }
    void Run(App1 a) {
        AllowSetForegroundWindow(-1); Shut();   // lets the app come to the front
        try { Process.Start(new ProcessStartInfo("explorer.exe", "\"" + Command(a) + "\"") { UseShellExecute = false }); } catch (Exception e) { MessageBox.Show(a.Name + " could not be opened.\n" + e.Message, "App Grid"); }
    }
    void Choose(int i) {
        if (chosen >= 0 && chosen < cells.Count) cells[chosen].Background = Brushes.Transparent;
        chosen = i; if (i < 0) return; cells[i].Background = See(46, 255); if (i / (columns * rows) != page) Go(i / (columns * rows), true);
    }
    void Go(int to, bool move) {
        page = Math.Max(0, Math.Min(Pages - 1, to));
        for (int i = 0; i < dots.Children.Count; i++) dots.Children[i].Opacity = i == page ? 1 : 0.4;
        if (move && SystemParameters.ClientAreaAnimation) slide.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(-page * wide, TimeSpan.FromMilliseconds(420)) { EasingFunction = new QuinticEase { EasingMode = EasingMode.EaseOut } });
        else { slide.BeginAnimation(TranslateTransform.XProperty, null); slide.X = -page * wide; }
    }
    // One swipe is one page, however long the touchpad keeps rolling.
    void Turn(int by) {
        int t = Environment.TickCount; if (unchecked(t - turned) < 380) { wheel = 0; return; }
        wheel += by; if (Math.Abs(wheel) < 90) return;
        turned = t; Go(page + Math.Sign(wheel), true); wheel = 0;
    }
    void Typed(object s, KeyEventArgs e) {
        int per = columns * rows, step = 0; bool some = now.Count > 0;
        if (e.Key == Key.Escape) { if (box.Text != "") box.Text = ""; else Shut(); }
        else if (e.Key == Key.Enter) { if (chosen >= 0) Run(now[chosen]); }
        else if (e.Key == Key.Apps) { if (chosen >= 0) Options(now[chosen], cells[chosen], PlacementMode.Center); }
        else if (e.Key == Key.PageDown || e.Key == Key.PageUp) { Choose(-1); Go(page + (e.Key == Key.PageDown ? 1 : -1), true); }
        else if (e.Key == Key.Down) step = columns; else if (e.Key == Key.Up) step = -columns;
        else if (e.Key == Key.Tab) step = Keyboard.Modifiers == ModifierKeys.Shift ? -1 : 1;
        else if ((e.Key == Key.Left || e.Key == Key.Right) && (chosen >= 0 || box.Text == "")) step = e.Key == Key.Left ? -1 : 1;
        else return;
        e.Handled = true;
        if (step != 0 && some) Choose(chosen < 0 ? page * per : Math.Max(0, Math.Min(now.Count - 1, chosen + step)));
    }
}
'@
$list = ($First | ForEach-Object { '@"' + $_.Replace('"', '""') + '"' }) -join ', '
$code += @"

public static class Program {
    [STAThread] public static void Main() {
        string[] args = Environment.GetCommandLineArgs(); string me = System.Reflection.Assembly.GetExecutingAssembly().Location;
        if (args.Length > 1 && args[1] == "task" && System.IO.File.GetLastWriteTimeUtc(me) != System.IO.File.GetLastWriteTimeUtc(System.IO.Path.ChangeExtension(me, "ps1"))) return;   // start.js builds it again
        if (args.Contains("save")) { Apps.Save(); return; }
        using (Mutex one = new Mutex(false, @"Local\AppGrid")) {
            try { if (!one.WaitOne(0)) return; } catch (AbandonedMutexException) { }
            Application app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown }; Grid1 grid = new Grid1(new string[] { $list }, $Columns, $Rows);
            grid.Keys = new Keys1(delegate { grid.Dispatcher.BeginInvoke(DispatcherPriority.Send, new Action(grid.Toggle)); }); grid.Keys.Look(); grid.Warm(); if ("$Dock" == "True") grid.Dock();
            System.Windows.Forms.NotifyIcon tray = new System.Windows.Forms.NotifyIcon { Icon = System.Drawing.SystemIcons.Application, Text = "App Grid", Visible = true, ContextMenuStrip = new System.Windows.Forms.ContextMenuStrip() };
            tray.ContextMenuStrip.Items.Add("Quit App Grid", null, delegate { try { System.IO.File.WriteAllText(System.IO.Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "AppGrid.quit"), ""); } catch (Exception) { } app.Shutdown(); });
            try { app.Run(); } finally { tray.Dispose(); }
        }
    }
}
"@
# Kept as a program next to this file, which start.js runs directly until this file changes.
$exe = [IO.Path]::ChangeExtension($PSCommandPath, 'exe'); $changed = (Get-Item -LiteralPath $PSCommandPath).LastWriteTimeUtc
$parts = 'System.Core', 'Microsoft.CSharp', 'System.Windows.Forms', 'System.Drawing', 'PresentationFramework', 'PresentationCore', 'WindowsBase', 'System.Xaml', 'UIAutomationClient', 'UIAutomationTypes'
Add-Type -AssemblyName $parts
try {
    if ([IO.File]::GetLastWriteTimeUtc($exe) -ne $changed) { throw 'not built yet' }
    $null = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
} catch {
    Add-Type -ReferencedAssemblies $parts -TypeDefinition $code
    try { Add-Type -ReferencedAssemblies $parts -TypeDefinition $code -OutputAssembly $exe -OutputType WindowsApplication; [IO.File]::SetLastWriteTimeUtc($exe, $changed) } catch { }   # works without it, only slower
}

if ($Test) {
    $apps = [Collections.Generic.List[App1]]::new()
    foreach ($p in @('Zed', 'Zed'), @('Visual Studio Code', 'Microsoft.VisualStudioCode'), @('Command Prompt', '{1AC14E77-02E7}\cmd.exe'), @('Services', '{1AC14E77-02E7}\services.msc'), @('Codec Tool', 'Codec'), @('Barcode', 'Barcode')) { $apps.Add((New-Object App1 -Property @{ Name = $p[0]; Id = $p[1] })) }
    $sorted = [Apps]::Sort($apps, [string[]]('Zed', 'Command Prompt'))
    $slots = [Collections.Generic.List[Spot]]::new(); foreach ($s in @('StartButton', 0, 10), @('Appid: a', 10, 20), @('Appid: b', 20, 30), @('Appid: c', 30, 50)) { $slots.Add([Dock1]::Make($s[0], '', $s[1], $s[2])) }
    $a = $slots[1]; $null = [Dock1]::Slide($slots, $a, 99); $there = ($slots | ForEach-Object { "$($_.Id)$($_.L)" }) -join ','; $null = [Dock1]::Slide($slots, $a, -5); $back = ($slots | ForEach-Object { "$($_.Id)$($_.L)" }) -join ','
    $checks = [ordered]@{
        'dock: a dragged app moves the others'  = $there -eq 'StartButton0,b10,c20,a40' -and $back -eq 'StartButton0,a10,b20,c30'
        'chosen apps first, Windows tools last' = ($sorted.Name -join ',') -eq 'Zed,Command Prompt,Barcode,Codec Tool,Visual Studio Code,Services'
        'search finds by first letters'         = ([Apps]::Find($apps, 'vs code').Name -join ',') -eq 'Visual Studio Code'
        'best match comes first'                = ([Apps]::Find($apps, ' COD ').Name -join ',') -eq 'Codec Tool,Visual Studio Code,Barcode'
        'nothing found is empty'                = [Apps]::Find($apps, 'qqq').Count -eq 0
        'manuals and uninstallers are left out' = -not ([Apps]::IsApp('Uninstall X', 'x') -or [Apps]::IsApp('Docs', 'https://a') -or [Apps]::IsApp('Help', 'C:\a\b.chm') -or [Apps]::IsApp('Folder', $env:windir))
        'dock: second Chrome gets its icon'     = [Grid1]::Match([App1[]]((New-Object App1 -Property @{ Id = 'Chrome' }), (New-Object App1 -Property @{ Id = 'Chr' })), 'Chrome.UserData.Profile3').Id -eq 'Chrome'
        'corners: battery level is read'        = [Dock1]::Percent("Power Battery status: 77% available (plugged in)") -eq 77 -and [Dock1]::Percent('Volume Speakers: 38%') -eq -1
        'corners: weather is read'              = "$([Dock1]::Weather("Widgets 24$([char]176)C`nMostly clear"))" -eq "24$([char]176) Mostly clear" -and $null -eq [Dock1]::Weather('Widgets')
        'corners: background is taken out'      = [Dock1]::Lift(0x1C1C1C, 0x1C1C1C, 1) -eq 0 -and [Dock1]::Lift(0xFFFFFF, 0x1C1C1C, 1) -eq -1
        'dock: open apps are seen'              = [Dock1]::Make('Appid: X', 'X - 2 running windows pinned', 0, 1).Running -and -not [Dock1]::Make('Appid: X', 'X pinned', 0, 1).Running
        'dock: apps outside the Start menu get their icon' = [Apps]::Outside("$PSHOME\powershell.exe", 80).Length -eq 25600 -and $null -eq [Apps]::Outside('no such app', 80)
        'right-click: Windows options are read' = [Grid1]::Verbs('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\cmd.exe') -contains 'Run as administrator' -and [Grid1]::Verbs('no such app').Count -eq 0
        'normal apps stay'                      = [Apps]::IsApp('WhatsApp', '5319.WhatsApp_x!App') -and [Apps]::IsApp('Command Prompt', '{1AC14E77}\cmd.exe')
    }
    $checks.Keys | ForEach-Object { "$(if ($checks[$_]) { 'pass' } else { 'FAIL' })  $_" }
    exit @($checks.Values | Where-Object { -not $_ }).Count
}
[Apps]::Folder = $PSScriptRoot
[Program]::Main()
