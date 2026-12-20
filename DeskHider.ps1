<#
    DeskHider - double-click an empty spot of the Windows desktop and the icons and the taskbar
    fade out together; double-click again and they fade back in.

    The bottom Dock is loaded from %LOCALAPPDATA%\DeskHider\dock.json. Right-click it to add
    programs or folders, change its appearance, or toggle the desktop icons and taskbar. Drag
    shortcuts from Explorer onto the Dock to add them, and drag icons to reorder them.

    -SelfTest        prints what the script can see of the desktop, the audio loopback stream and
                     the wallpaper colours, and exits
    -Preview <dir>   renders the Dock, the toggle notice, the tray icon and the music spectrum
                     into PNG files and exits
    -SpectrumDemo    runs normally but drives the spectrum from a made-up signal, so it can be
                     seen moving without playing anything

    Above the Dock sits a music spectrum: it listens to whatever Windows is playing (WASAPI
    loopback, no library) and is painted in colours taken from the current wallpaper. Right-click
    the Dock to switch it off.
#>
[CmdletBinding()]
param(
    [int] $FadeMs = 320,
    [switch] $SelfTest,
    [switch] $SpectrumDemo,
    [string] $Preview = ''
)

$ErrorActionPreference = 'Stop'
$env:DESKHIDER_ROOT = $PSScriptRoot

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Web.Extensions

$source = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;
using System.IO;
using System.Web.Script.Serialization;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Diagnostics;
using System.Reflection;
using Microsoft.Win32;

namespace DeskHider
{
    public class DockItem
    {
        public string Name { get; set; }
        public string Path { get; set; }
        public string Arguments { get; set; }
        public bool IsFolder { get; set; }

        public DockItem()
        {
            Name = "";
            Path = "";
            Arguments = "";
            IsFolder = false;
        }

        public DockItem(string name, string path)
        {
            Name = name;
            Path = path;
            Arguments = "";
            IsFolder = DockStore.IsFolderPath(path);
        }
    }

    public class DockSettings
    {
        public List<DockItem> Items { get; set; }
        public int IconSize { get; set; }
        public int Spacing { get; set; }
        public int BackgroundOpacity { get; set; }
        public bool ShowReflection { get; set; }
        public bool ShowSpectrum { get; set; }
        // Runs the complete upstream Wisland panel as an independent local process.
        public bool IslandEnabled { get; set; }
        // Shows the windows that are currently open as an extra group on the right of the Dock.
        public bool ShowWindows { get; set; }
        // The Dock sits at the bottom centre until the user drags it somewhere; from then on the
        // screen-pixel top-left corner is remembered here.
        public bool CustomPosition { get; set; }
        public int DockX { get; set; }
        public int DockY { get; set; }
        // 0 = horizontal (free on the desk / bottom centre), 1 = vertical on the left screen
        // edge, 2 = vertical on the right screen edge.
        public int DockSide { get; set; }
        // 0 = automatic (the drop position decides), 1 = always horizontal, 2 = always upright
        // on the left edge, 3 = always upright on the right edge.
        public int DockOrientation { get; set; }

        public DockSettings()
        {
            Items = new List<DockItem>();
            IconSize = 46;
            Spacing = 10;
            BackgroundOpacity = 34;
            ShowReflection = true;
            ShowSpectrum = true;
            IslandEnabled = true;
            ShowWindows = true;
            CustomPosition = false;
            DockX = -1;
            DockY = -1;
            DockSide = 0;
            DockOrientation = 0;
        }
    }

    public static class DockStore
    {
        public static readonly string FolderPath = System.IO.Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DeskHider");
        public static readonly string ConfigPath = System.IO.Path.Combine(FolderPath, "dock.json");

        static readonly JavaScriptSerializer Json = new JavaScriptSerializer();

        public static DockSettings Load()
        {
            bool reset = !File.Exists(ConfigPath);
            DockSettings settings = null;
            if (!reset)
            {
                try
                {
                    settings = Json.Deserialize<DockSettings>(File.ReadAllText(ConfigPath, Encoding.UTF8));
                }
                catch
                {
                    reset = true;
                }
            }

            if (settings == null)
            {
                settings = CreateDefaults();
                reset = true;
            }

            Normalize(settings);
            if (reset) Save(settings);
            return settings;
        }

        public static void Save(DockSettings settings)
        {
            try
            {
                Directory.CreateDirectory(FolderPath);
                File.WriteAllText(ConfigPath, Json.Serialize(settings), new UTF8Encoding(false));
            }
            catch
            {
                // A read-only profile must not take the whole desk helper down.
            }
        }

        static DockSettings CreateDefaults()
        {
            DockSettings settings = new DockSettings();
            string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);

            string explorer = System.IO.Path.Combine(windows, "explorer.exe");
            if (File.Exists(explorer)) settings.Items.Add(new DockItem("文件资源管理器", explorer));

            string edge = System.IO.Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
                "Microsoft", "Edge", "Application", "msedge.exe");
            if (File.Exists(edge)) settings.Items.Add(new DockItem("Microsoft Edge", edge));

            string chrome = System.IO.Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                "Google", "Chrome", "Application", "chrome.exe");
            if (File.Exists(chrome)) settings.Items.Add(new DockItem("Google Chrome", chrome));

            string notepad = System.IO.Path.Combine(windows, "notepad.exe");
            if (File.Exists(notepad)) settings.Items.Add(new DockItem("记事本", notepad));

            return settings;
        }

        static void Normalize(DockSettings settings)
        {
            if (settings.Items == null) settings.Items = new List<DockItem>();
            settings.IconSize = Math.Max(32, Math.Min(72, settings.IconSize));
            if (settings.IconSize == 0) settings.IconSize = 46;
            settings.Spacing = Math.Max(2, Math.Min(30, settings.Spacing));
            if (settings.Spacing == 0) settings.Spacing = 10;
            settings.BackgroundOpacity = Math.Max(0, Math.Min(80, settings.BackgroundOpacity));
            settings.DockSide = Math.Max(0, Math.Min(2, settings.DockSide));
            settings.DockOrientation = Math.Max(0, Math.Min(3, settings.DockOrientation));
            if (!settings.CustomPosition)
            {
                settings.DockX = -1;
                settings.DockY = -1;
                settings.DockSide = 0;
                settings.DockOrientation = 0;
            }
            else if (settings.DockOrientation > 0)
            {
                // A pinned orientation wins over whatever side was stored by an earlier drag.
                settings.DockSide = settings.DockOrientation - 1;
            }

            for (int i = settings.Items.Count - 1; i >= 0; i--)
            {
                DockItem item = settings.Items[i];
                if (item == null || String.IsNullOrWhiteSpace(item.Path)) settings.Items.RemoveAt(i);
                else
                {
                    if (item.Name == null) item.Name = "";
                    if (item.Arguments == null) item.Arguments = "";
                    item.Path = item.Path.Trim();
                    if (!item.IsFolder) item.IsFolder = IsFolderPath(item.Path);
                }
            }

            GroupItems(settings);
        }

        public static bool IsFolderPath(string path)
        {
            if (String.IsNullOrWhiteSpace(path)) return false;
            try
            {
                if (Directory.Exists(path)) return true;
                string resolved = ResolveShortcut(path);
                return !String.IsNullOrEmpty(resolved) && Directory.Exists(resolved);
            }
            catch
            {
                return false;
            }
        }

        // Apps live on the left, folders on the right. Keeping that order in the data means the
        // divider only ever needs to be drawn at one boundary and neither group can drift apart.
        public static void GroupItems(DockSettings settings)
        {
            if (settings == null || settings.Items == null) return;

            List<DockItem> apps = new List<DockItem>();
            List<DockItem> folders = new List<DockItem>();
            foreach (DockItem item in settings.Items)
            {
                if (item == null) continue;
                if (item.IsFolder) folders.Add(item);
                else apps.Add(item);
            }
            if (folders.Count == 0 || apps.Count == 0) return;

            settings.Items.Clear();
            settings.Items.AddRange(apps);
            settings.Items.AddRange(folders);
        }

        internal static int RemoveAllPrograms(DockSettings settings)
        {
            if (settings == null || settings.Items == null) return 0;
            int removed = 0;
            for (int i = settings.Items.Count - 1; i >= 0; i--)
            {
                if (settings.Items[i].IsFolder) continue;
                settings.Items.RemoveAt(i);
                removed++;
            }
            return removed;
        }

        internal static bool RemovePath(DockSettings settings, string path)
        {
            if (settings == null || settings.Items == null || String.IsNullOrEmpty(path)) return false;
            for (int i = 0; i < settings.Items.Count; i++)
            {
                if (!String.Equals(settings.Items[i].Path, path, StringComparison.OrdinalIgnoreCase)) continue;
                settings.Items.RemoveAt(i);
                return true;
            }
            return false;
        }

        public static string DisplayName(string path)
        {
            try
            {
                if (Directory.Exists(path))
                {
                    string dir = new DirectoryInfo(path).Name;
                    return String.IsNullOrEmpty(dir) ? path : dir;
                }

                string resolved = ResolveShortcut(path);
                string candidate = String.IsNullOrEmpty(resolved) ? path : resolved;
                if (File.Exists(candidate) && String.Equals(System.IO.Path.GetExtension(candidate), ".exe", StringComparison.OrdinalIgnoreCase))
                {
                    string description = FileVersionInfo.GetVersionInfo(candidate).FileDescription;
                    if (!String.IsNullOrWhiteSpace(description) && description.Length <= 48) return description.Trim();
                }

                string name = System.IO.Path.GetFileNameWithoutExtension(path);
                return String.IsNullOrWhiteSpace(name) ? path : name;
            }
            catch
            {
                return path;
            }
        }

        public static string ResolveShortcut(string path)
        {
            if (String.IsNullOrEmpty(path) ||
                !String.Equals(System.IO.Path.GetExtension(path), ".lnk", StringComparison.OrdinalIgnoreCase))
                return "";

            try
            {
                object shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
                object shortcut = shell.GetType().InvokeMember(
                    "CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { path });
                object target = shortcut.GetType().InvokeMember(
                    "TargetPath", BindingFlags.GetProperty, null, shortcut, null);
                return Convert.ToString(target);
            }
            catch
            {
                return "";
            }
        }
    }

    public static class ShellIcons
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct SHFILEINFO
        {
            public IntPtr hIcon;
            public IntPtr iIcon;
            public uint dwAttributes;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szDisplayName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string szTypeName;
        }

        const uint SHGFI_ICON = 0x000000100;
        const uint SHGFI_LARGEICON = 0x000000000;
        const uint SHGFI_USEFILEATTRIBUTES = 0x000000010;
        const uint FILE_ATTRIBUTE_DIRECTORY = 0x00000010;
        const uint FILE_ATTRIBUTE_NORMAL = 0x00000080;

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        static extern IntPtr SHGetFileInfo(string path, uint attributes, ref SHFILEINFO info, uint size, uint flags);

        [DllImport("user32.dll")]
        static extern bool DestroyIcon(IntPtr icon);

        public static Bitmap Get(DockItem item, int size)
        {
            return Get(item.Path, size);
        }

        public static Bitmap Get(string path, int size)
        {
            string target = DockStore.ResolveShortcut(path);
            if (!String.IsNullOrEmpty(target)) path = target;

            bool exists = File.Exists(path) || Directory.Exists(path);
            uint attributes = Directory.Exists(path) ? FILE_ATTRIBUTE_DIRECTORY : FILE_ATTRIBUTE_NORMAL;
            uint flags = SHGFI_ICON | SHGFI_LARGEICON;
            if (!exists) flags |= SHGFI_USEFILEATTRIBUTES;

            SHFILEINFO info = new SHFILEINFO();
            info.szDisplayName = "";
            info.szTypeName = "";
            IntPtr result = SHGetFileInfo(path, attributes, ref info, (uint) Marshal.SizeOf(typeof(SHFILEINFO)), flags);
            if (result == IntPtr.Zero || info.hIcon == IntPtr.Zero) return null;

            try
            {
                using (Icon raw = Icon.FromHandle(info.hIcon))
                using (Bitmap source = raw.ToBitmap())
                    return Fit(source, size);
            }
            catch
            {
                return null;
            }
            finally
            {
                DestroyIcon(info.hIcon);
            }
        }

        internal static Bitmap Fit(Bitmap source, int size)
        {
            Bitmap canvas = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.Clear(Color.Transparent);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                float ratio = Math.Min((float) size / source.Width, (float) size / source.Height);
                int width = Math.Max(1, (int) Math.Round(source.Width * ratio));
                int height = Math.Max(1, (int) Math.Round(source.Height * ratio));
                g.DrawImage(source, new Rectangle((size - width) / 2, (size - height) / 2, width, height));
            }
            return canvas;
        }
    }

    // One top-level window that the taskbar would show. The Dock paints these as a live group and
    // activating one brings the existing window back instead of starting a second copy.
    public class WindowEntry
    {
        public IntPtr Handle;
        public string Title;
        public string ProcessPath;
        public string ProcessName;
        public uint ProcessId;

        public WindowEntry(IntPtr handle, string title, uint processId, string processPath, string processName)
        {
            Handle = handle;
            Title = title;
            ProcessId = processId;
            ProcessPath = processPath == null ? "" : processPath;
            ProcessName = processName == null ? "" : processName;
        }
    }

    // Windows that belong to the same program share one Dock slot, like a taskbar button group.
    public class WindowGroup
    {
        public string Key;
        public string Name;
        public string ProcessPath;
        public string ProcessName;
        public List<WindowEntry> Windows;

        public WindowGroup(string key, WindowEntry first)
        {
            Key = key;
            Windows = new List<WindowEntry>();
            Windows.Add(first);
            ProcessPath = first.ProcessPath;
            ProcessName = first.ProcessName;
            Name = String.IsNullOrEmpty(first.ProcessPath) ? "" : DockStore.DisplayName(first.ProcessPath);
            if (String.IsNullOrWhiteSpace(Name)) Name = first.ProcessName;
            if (Name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                Name = Name.Substring(0, Name.Length - 4);
        }

        // The topmost window that is not minimized becomes the picture on the stacked card.
        public WindowEntry Representative
        {
            get
            {
                foreach (WindowEntry entry in Windows)
                    if (!WindowWatcher.IsMinimized(entry)) return entry;
                return Windows[0];
            }
        }

        public static string KeyFor(WindowEntry entry)
        {
            if (!String.IsNullOrEmpty(entry.ProcessPath)) return "path:" + entry.ProcessPath.ToLowerInvariant();
            if (!String.IsNullOrEmpty(entry.ProcessName)) return "name:" + entry.ProcessName.ToLowerInvariant();
            return "pid:" + entry.ProcessId;
        }
    }

    public static class WindowWatcher
    {
        const int GWL_EXSTYLE = -20;
        const int WS_EX_TOOLWINDOW = 0x00000080;
        const int WS_EX_APPWINDOW = 0x00040000;
        const uint GW_OWNER = 4;
        const int WM_GETICON = 0x007F;
        const int WM_GETTEXT = 0x000D;
        const int WM_CLOSE = 0x0010;
        const int ICON_SMALL = 0;
        const int ICON_BIG = 1;
        const int ICON_SMALL2 = 2;
        const int GCLP_HICON = -14;
        const int GCLP_HICONSM = -34;
        const int DWMWA_CLOAKED = 14;
        const uint SMTO_BLOCK = 0x0001;
        const uint SMTO_ABORTIFHUNG = 0x0002;
        const int SW_SHOW = 5;
        const int SW_RESTORE = 9;
        const uint PW_RENDERFULLCONTENT = 0x00000002;
        const int SRCCOPY = 0x00CC0020;

        [StructLayout(LayoutKind.Sequential)]
        struct RECT { public int left; public int top; public int right; public int bottom; }

        delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

        [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
        [DllImport("user32.dll")] static extern bool IsWindow(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool IsHungAppWindow(IntPtr hwnd);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern int GetClassName(IntPtr hwnd, StringBuilder text, int maxCount);
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint command);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern IntPtr SendMessageTimeout(IntPtr hwnd, int msg, IntPtr wParam, StringBuilder lParam,
            uint flags, uint timeout, out IntPtr result);
        [DllImport("user32.dll")]
        static extern IntPtr SendMessageTimeout(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam,
            uint flags, uint timeout, out IntPtr result);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int command);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
        [DllImport("user32.dll")] static extern bool AttachThreadInput(uint attach, uint attachTo, bool attachFlag);
        [DllImport("user32.dll")] static extern void SwitchToThisWindow(IntPtr hwnd, bool altTab);
        [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] static extern IntPtr GetClassLongPtr(IntPtr hwnd, int index);
        [DllImport("user32.dll")] static extern uint GetClassLong(IntPtr hwnd, int index);
        [DllImport("dwmapi.dll")]
        static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);
        [DllImport("kernel32.dll")] static extern uint GetCurrentProcessId();
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
        [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr hwnd, IntPtr dc, uint flags);
        [DllImport("user32.dll")] static extern IntPtr GetWindowDC(IntPtr hwnd);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
        [DllImport("gdi32.dll")]
        static extern bool BitBlt(IntPtr destination, int x, int y, int width, int height,
            IntPtr source, int sourceX, int sourceY, uint raster);

        // Enumerates windows in Z order, using the same rules Explorer's taskbar uses: visible,
        // unowned (or owner hidden), not a tool window, not cloaked on another virtual desktop.
        public static List<WindowEntry> Collect()
        {
            List<WindowEntry> result = new List<WindowEntry>();
            uint ownPid = GetCurrentProcessId();
            EnumWindows(delegate(IntPtr hwnd, IntPtr lParam)
            {
                AddWindow(result, hwnd, ownPid);
                return true;
            }, IntPtr.Zero);
            return result;
        }

        static void AddWindow(List<WindowEntry> result, IntPtr hwnd, uint ownPid)
        {
            try
            {
                if (!IsWindowVisible(hwnd)) return;

                int style = GetWindowLong(hwnd, GWL_EXSTYLE);
                if ((style & WS_EX_TOOLWINDOW) != 0 && (style & WS_EX_APPWINDOW) == 0) return;

                IntPtr owner = GetWindow(hwnd, GW_OWNER);
                if (owner != IntPtr.Zero && IsWindowVisible(owner)) return;

                int cloaked = 0;
                try
                {
                    if (DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, out cloaked, 4) == 0 && cloaked != 0) return;
                }
                catch { }

                string className = ClassName(hwnd);
                if (className == "Progman" || className == "WorkerW" ||
                    className == "Shell_TrayWnd" || className == "Shell_SecondaryTrayWnd") return;

                uint pid;
                GetWindowThreadProcessId(hwnd, out pid);
                if (pid == ownPid) return;

                string title = WindowTitle(hwnd);
                if (String.IsNullOrWhiteSpace(title)) return;

                string processPath = "";
                string processName = "";
                try
                {
                    Process process = Process.GetProcessById((int) pid);
                    processName = process.ProcessName;
                    try { processPath = process.MainModule.FileName; }
                    catch { processPath = ""; }
                }
                catch { }

                result.Add(new WindowEntry(hwnd, title, pid, processPath, processName));
            }
            catch { }
        }

        static string WindowTitle(IntPtr hwnd)
        {
            StringBuilder title = new StringBuilder(512);
            try
            {
                IntPtr result;
                SendMessageTimeout(hwnd, WM_GETTEXT, (IntPtr) title.Capacity, title,
                    SMTO_BLOCK | SMTO_ABORTIFHUNG, 80, out result);
            }
            catch { }
            return title.ToString().Trim();
        }

        static string ClassName(IntPtr hwnd)
        {
            StringBuilder name = new StringBuilder(64);
            GetClassName(hwnd, name, name.Capacity);
            return name.ToString();
        }

        // Prefers the icon the window itself publishes, then the one registered by its class,
        // and finally the shell icon of the executable so a plain Win32 app never shows a letter.
        public static Bitmap GetIcon(WindowEntry entry, int size)
        {
            IntPtr icon = QueryWindowIcon(entry.Handle);
            if (icon != IntPtr.Zero)
            {
                try
                {
                    using (Icon raw = Icon.FromHandle(icon))
                    using (Bitmap source = raw.ToBitmap())
                        return ShellIcons.Fit(source, size);
                }
                catch { }
            }

            if (!String.IsNullOrEmpty(entry.ProcessPath))
            {
                try
                {
                    Bitmap fallback = ShellIcons.Get(entry.ProcessPath, size);
                    if (fallback != null) return fallback;
                }
                catch { }
            }
            return null;
        }

        // Grabs the current window contents for the Dock task preview. PrintWindow with
        // PW_RENDERFULLCONTENT captures DWM-composited windows even when the Dock is behind them;
        // a window-DC blit is the fallback for older paint paths.
        public static Bitmap CapturePreview(WindowEntry entry, int width, int height)
        {
            if (entry == null || entry.Handle == IntPtr.Zero || !IsWindow(entry.Handle)) return null;
            if (IsIconic(entry.Handle) || IsHungAppWindow(entry.Handle)) return null;

            try
            {
                RECT bounds;
                if (!GetWindowRect(entry.Handle, out bounds)) return null;
                int sourceWidth = bounds.right - bounds.left;
                int sourceHeight = bounds.bottom - bounds.top;
                if (sourceWidth <= 0 || sourceHeight <= 0 || sourceWidth > 8192 || sourceHeight > 8192)
                    return null;

                using (Bitmap raw = new Bitmap(sourceWidth, sourceHeight, PixelFormat.Format32bppArgb))
                {
                    using (Graphics g = Graphics.FromImage(raw))
                    {
                        IntPtr dc = g.GetHdc();
                        bool printed = false;
                        try { printed = PrintWindow(entry.Handle, dc, PW_RENDERFULLCONTENT); }
                        finally { g.ReleaseHdc(dc); }

                        if (!printed)
                        {
                            IntPtr windowDc = GetWindowDC(entry.Handle);
                            if (windowDc != IntPtr.Zero)
                            {
                                dc = g.GetHdc();
                                try { BitBlt(dc, 0, 0, sourceWidth, sourceHeight, windowDc, 0, 0, SRCCOPY); }
                                finally { g.ReleaseHdc(dc); }
                                ReleaseDC(entry.Handle, windowDc);
                            }
                        }
                    }
                    return FitPreview(raw, width, height);
                }
            }
            catch { return null; }
        }

        public static bool IsMinimized(WindowEntry entry)
        {
            return entry != null && entry.Handle != IntPtr.Zero && IsIconic(entry.Handle);
        }

        static Bitmap FitPreview(Bitmap source, int width, int height)
        {
            Bitmap canvas = new Bitmap(width, height, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.Clear(Color.Transparent);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;

                // Cover the card and crop edges, so a 16:9 window is still legible at icon size.
                float ratio = Math.Max((float) width / source.Width, (float) height / source.Height);
                int drawWidth = Math.Max(1, (int) Math.Round(source.Width * ratio));
                int drawHeight = Math.Max(1, (int) Math.Round(source.Height * ratio));
                g.DrawImage(source, new Rectangle((width - drawWidth) / 2, (height - drawHeight) / 2,
                    drawWidth, drawHeight));
            }
            return canvas;
        }

        static IntPtr QueryWindowIcon(IntPtr hwnd)
        {
            IntPtr result = IntPtr.Zero;
            if (SendMessageTimeout(hwnd, WM_GETICON, (IntPtr) ICON_BIG, IntPtr.Zero,
                    SMTO_ABORTIFHUNG, 80, out result) != IntPtr.Zero && result != IntPtr.Zero)
                return result;
            if (SendMessageTimeout(hwnd, WM_GETICON, (IntPtr) ICON_SMALL2, IntPtr.Zero,
                    SMTO_ABORTIFHUNG, 80, out result) != IntPtr.Zero && result != IntPtr.Zero)
                return result;
            if (SendMessageTimeout(hwnd, WM_GETICON, (IntPtr) ICON_SMALL, IntPtr.Zero,
                    SMTO_ABORTIFHUNG, 80, out result) != IntPtr.Zero && result != IntPtr.Zero)
                return result;

            IntPtr classIcon = ClassIcon(hwnd, GCLP_HICON);
            if (classIcon != IntPtr.Zero) return classIcon;
            return ClassIcon(hwnd, GCLP_HICONSM);
        }

        static IntPtr ClassIcon(IntPtr hwnd, int index)
        {
            try
            {
                if (IntPtr.Size == 8) return GetClassLongPtr(hwnd, index);
                return new IntPtr(unchecked((int) GetClassLong(hwnd, index)));
            }
            catch { return IntPtr.Zero; }
        }

        // Restores a minimized window and pulls it to the foreground, including when the current
        // foreground belongs to another process (the usual SetForegroundWindow restriction).
        public static void Activate(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return;
            try
            {
                if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
                else ShowWindow(hwnd, SW_SHOW);

                IntPtr foreground = GetForegroundWindow();
                if (foreground == hwnd) return;

                uint unused;
                uint foregroundThread = foreground == IntPtr.Zero
                    ? 0 : GetWindowThreadProcessId(foreground, out unused);
                uint currentThread = GetCurrentThreadId();
                bool attached = false;
                if (foregroundThread != 0 && foregroundThread != currentThread)
                    attached = AttachThreadInput(currentThread, foregroundThread, true);
                try { SetForegroundWindow(hwnd); }
                finally
                {
                    if (attached) AttachThreadInput(currentThread, foregroundThread, false);
                }

                if (GetForegroundWindow() != hwnd) SwitchToThisWindow(hwnd, true);

                if (GetForegroundWindow() != hwnd)
                {
                    // A background process may be blocked by the foreground lock; a synthetic
                    // Alt tap releases it without leaving any visible state behind.
                    keybd_event(0x12, 0, 0, UIntPtr.Zero);
                    keybd_event(0x12, 0, 2, UIntPtr.Zero);
                    SetForegroundWindow(hwnd);
                }
            }
            catch { }
        }

        public static void Close(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return;
            try { PostMessage(hwnd, WM_CLOSE, IntPtr.Zero, IntPtr.Zero); }
            catch { }
        }

        // Resolves a Dock entry to the executable it would start. Shortcuts are followed, but
        // folders, documents and batch files do not take part in the already-running check.
        public static string ExecutableForPath(string path)
        {
            if (String.IsNullOrWhiteSpace(path)) return "";
            string target;
            try { target = Environment.ExpandEnvironmentVariables(path).Trim(); }
            catch { return ""; }
            if (target.Length == 0) return "";
            try { target = Path.GetFullPath(target); }
            catch { return ""; }
            if (Directory.Exists(target)) return "";

            string resolved = DockStore.ResolveShortcut(target);
            if (!String.IsNullOrEmpty(resolved)) target = resolved;
            if (!File.Exists(target)) return "";
            if (!String.Equals(Path.GetExtension(target), ".exe", StringComparison.OrdinalIgnoreCase)) return "";
            return target;
        }

        public static WindowEntry FindWindowFor(List<WindowEntry> windows, string path)
        {
            string executable = ExecutableForPath(path);
            if (executable.Length == 0) return null;
            string processName = Path.GetFileNameWithoutExtension(executable);

            foreach (WindowEntry entry in windows)
            {
                if (!String.IsNullOrEmpty(entry.ProcessPath) &&
                    String.Equals(entry.ProcessPath, executable, StringComparison.OrdinalIgnoreCase))
                    return entry;
            }
            foreach (WindowEntry entry in windows)
            {
                if (!String.IsNullOrEmpty(entry.ProcessName) &&
                    String.Equals(entry.ProcessName, processName, StringComparison.OrdinalIgnoreCase))
                    return entry;
            }
            return null;
        }
    }

    // A Windows-taskbar style hover flyout: one thumbnail card per window of a grouped app.
    // It never takes focus, so the Dock and the desktop stay usable while it is open.
    public class WindowPreviewForm : Form
    {
        const int WS_EX_TOOLWINDOW = 0x00000080;
        const int WS_EX_NOACTIVATE = 0x08000000;

        readonly string groupKey;
        readonly string groupName;
        readonly List<WindowEntry> windows;
        readonly List<Bitmap> fallbackIcons = new List<Bitmap>();
        readonly int columns;
        readonly int cardWidth;
        readonly int cardHeight;
        readonly int gap;
        readonly int padding;
        readonly int titleHeight;
        readonly int footerHeight;
        readonly Font titleFont;
        readonly Font footerFont;
        int hoverIndex = -1;
        IntPtr[] thumbnailHandles;

        [StructLayout(LayoutKind.Sequential)]
        struct RECT { public int left; public int top; public int right; public int bottom; }

        [StructLayout(LayoutKind.Sequential)]
        struct DWM_THUMBNAIL_PROPERTIES
        {
            public int dwFlags;
            public RECT rcDestination;
            public RECT rcSource;
            public byte opacity;
            public bool fVisible;
            public bool fSourceClientAreaOnly;
        }

        [DllImport("dwmapi.dll")] static extern int DwmRegisterThumbnail(IntPtr destination, IntPtr source, out IntPtr thumb);
        [DllImport("dwmapi.dll")] static extern int DwmUnregisterThumbnail(IntPtr thumb);
        [DllImport("dwmapi.dll")] static extern int DwmUpdateThumbnailProperties(IntPtr thumb, ref DWM_THUMBNAIL_PROPERTIES props);
        [DllImport("user32.dll")] static extern bool IsWindow(IntPtr hwnd);

        public string GroupKey { get { return groupKey; } }

        public WindowPreviewForm(string groupKey, string groupName, List<WindowEntry> windows, int maxWidth)
        {
            this.groupKey = groupKey;
            this.groupName = groupName;
            this.windows = new List<WindowEntry>(windows);

            padding = UiStyle.S(10);
            gap = UiStyle.S(8);
            footerHeight = UiStyle.S(22);
            titleHeight = UiStyle.S(28);
            titleFont = UiStyle.Text(8.5f, FontStyle.Regular);
            footerFont = UiStyle.Text(9f, FontStyle.Regular);

            int count = Math.Max(1, this.windows.Count);
            columns = Math.Min(count, 3);       // up to three cards per row, like the taskbar flyout
            int minCard = UiStyle.S(140);
            int maxCard = UiStyle.S(190);
            int available = Math.Max(minCard, maxWidth - padding * 2 - (columns - 1) * gap);
            cardWidth = Math.Max(minCard, Math.Min(maxCard, available / columns));
            int imageHeight = Math.Max(UiStyle.S(70), cardWidth * 9 / 16);
            cardHeight = imageHeight + titleHeight + UiStyle.S(6);

            int rows = (count + columns - 1) / columns;
            Width = padding * 2 + columns * cardWidth + (columns - 1) * gap;
            Height = padding * 2 + rows * cardHeight + (rows - 1) * gap + footerHeight;

            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            BackColor = Color.FromArgb(26, 30, 40);
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer, true);

            foreach (WindowEntry entry in this.windows)
            {
                // DWM paints the actual window content after the form is shown; the icon is only
                // the fallback for a window whose thumbnail cannot be registered.
                Bitmap icon = null;
                try { icon = WindowWatcher.GetIcon(entry, 96); }
                catch { icon = null; }
                fallbackIcons.Add(icon);
            }
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
                return cp;
            }
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            DockForm.EnableGlassBlur(Handle);
            AttachThumbnails();
        }

        protected override void OnHandleDestroyed(EventArgs e)
        {
            DetachThumbnails();
            base.OnHandleDestroyed(e);
        }

        void AttachThumbnails()
        {
            DetachThumbnails();
            thumbnailHandles = new IntPtr[windows.Count];
            for (int i = 0; i < windows.Count; i++)
            {
                IntPtr thumb = IntPtr.Zero;
                if (windows[i].Handle != IntPtr.Zero && IsWindow(windows[i].Handle))
                {
                    int hr = DwmRegisterThumbnail(Handle, windows[i].Handle, out thumb);
                    if (hr != 0) thumb = IntPtr.Zero;
                }
                thumbnailHandles[i] = thumb;
            }
            UpdateThumbnails();
        }

        Rectangle ImageArea(int index)
        {
            Rectangle card = CardAt(index);
            return new Rectangle(card.X + UiStyle.S(4), card.Y + UiStyle.S(4),
                Math.Max(1, card.Width - UiStyle.S(8)),
                Math.Max(1, card.Height - titleHeight - UiStyle.S(8)));
        }

        void UpdateThumbnails()
        {
            if (thumbnailHandles == null || !IsHandleCreated) return;
            for (int i = 0; i < thumbnailHandles.Length; i++)
            {
                IntPtr thumb = thumbnailHandles[i];
                if (thumb == IntPtr.Zero) continue;
                Rectangle area = ImageArea(i);
                DWM_THUMBNAIL_PROPERTIES props = new DWM_THUMBNAIL_PROPERTIES();
                props.dwFlags = 0x01 | 0x04 | 0x08;   // destination + opacity + visible
                props.rcDestination.left = area.Left;
                props.rcDestination.top = area.Top;
                props.rcDestination.right = area.Right;
                props.rcDestination.bottom = area.Bottom;
                props.opacity = 255;
                props.fVisible = true;
                props.fSourceClientAreaOnly = false;
                DwmUpdateThumbnailProperties(thumb, ref props);
            }
        }

        void DetachThumbnails()
        {
            if (thumbnailHandles == null) return;
            foreach (IntPtr thumb in thumbnailHandles)
                if (thumb != IntPtr.Zero) DwmUnregisterThumbnail(thumb);
            thumbnailHandles = null;
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            if (Width <= 1 || Height <= 1) return;
            using (GraphicsPath path = UiStyle.Rounded(new RectangleF(0, 0, Width, Height), UiStyle.S(14)))
            {
                Region previous = Region;
                Region = new Region(path);
                if (previous != null) previous.Dispose();
            }
            UpdateThumbnails();
        }

        Rectangle CardAt(int index)
        {
            int column = index % columns;
            int row = index / columns;
            return new Rectangle(padding + column * (cardWidth + gap),
                padding + row * (cardHeight + gap), cardWidth, cardHeight);
        }

        int HitTestCard(Point point)
        {
            for (int i = 0; i < windows.Count; i++)
                if (CardAt(i).Contains(point)) return i;
            return -1;
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            int index = HitTestCard(e.Location);
            if (index == hoverIndex) return;
            hoverIndex = index;
            Cursor = index >= 0 ? Cursors.Hand : Cursors.Default;
            Invalidate();
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            if (hoverIndex == -1) return;
            hoverIndex = -1;
            Invalidate();
        }

        protected override void OnMouseClick(MouseEventArgs e)
        {
            base.OnMouseClick(e);
            if (e.Button != MouseButtons.Left) return;
            int index = HitTestCard(e.Location);
            if (index < 0 || index >= windows.Count) return;
            WindowWatcher.Activate(windows[index].Handle);
            Close();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;

            RectangleF background = new RectangleF(1, 1, Math.Max(1, Width - 2), Math.Max(1, Height - 2));
            using (GraphicsPath bg = UiStyle.Rounded(background, UiStyle.S(14)))
            {
                using (LinearGradientBrush fill = new LinearGradientBrush(
                    new Rectangle(0, 0, Math.Max(1, Width), Math.Max(1, Height)),
                    Color.FromArgb(246, 34, 40, 53), Color.FromArgb(246, 17, 21, 29), 90f))
                    g.FillPath(fill, bg);
                using (Pen border = new Pen(Color.FromArgb(70, 255, 255, 255),
                    Math.Max(1f, UiStyle.DpiScale)))
                    g.DrawPath(border, bg);
            }

            for (int i = 0; i < windows.Count; i++)
            {
                Rectangle card = CardAt(i);
                bool active = i == hoverIndex;
                using (GraphicsPath cardPath = UiStyle.Rounded(card, UiStyle.S(10)))
                {
                    using (SolidBrush cardFill = new SolidBrush(active
                        ? Color.FromArgb(255, 54, 61, 77) : Color.FromArgb(255, 27, 32, 43)))
                        g.FillPath(cardFill, cardPath);

                    Rectangle imageArea = ImageArea(i);
                    bool hasThumbnail = thumbnailHandles != null && i < thumbnailHandles.Length &&
                                        thumbnailHandles[i] != IntPtr.Zero;
                    if (!hasThumbnail)
                    {
                        // DWM did not accept this window (for example an already closed handle):
                        // keep a small app icon as the fallback instead of stretching it to a card.
                        using (GraphicsPath imageClip = UiStyle.Rounded(imageArea, UiStyle.S(7)))
                        {
                            g.SetClip(imageClip);
                            Bitmap icon = i < fallbackIcons.Count ? fallbackIcons[i] : null;
                            if (icon != null)
                            {
                                int iconSize = Math.Max(1, Math.Min(imageArea.Width, imageArea.Height) * 2 / 3);
                                g.DrawImage(icon, new Rectangle(
                                    imageArea.X + (imageArea.Width - iconSize) / 2,
                                    imageArea.Y + (imageArea.Height - iconSize) / 2, iconSize, iconSize));
                            }
                            else
                            {
                                using (SolidBrush dark = new SolidBrush(Color.FromArgb(255, 20, 24, 32)))
                                    g.FillRectangle(dark, imageArea);
                            }
                            g.ResetClip();
                        }
                    }

                    Rectangle titleBar = new Rectangle(card.X + UiStyle.S(4),
                        card.Bottom - titleHeight - UiStyle.S(4),
                        Math.Max(1, card.Width - UiStyle.S(8)), titleHeight);
                    using (GraphicsPath titlePath = UiStyle.Rounded(titleBar, UiStyle.S(7)))
                    using (SolidBrush titleFill = new SolidBrush(Color.FromArgb(225, 18, 22, 30)))
                        g.FillPath(titleFill, titlePath);
                    RectangleF textArea = new RectangleF(titleBar.X + UiStyle.S(8), titleBar.Y,
                        Math.Max(1, titleBar.Width - UiStyle.S(16)), titleBar.Height);
                    using (StringFormat textFormat = new StringFormat())
                    {
                        textFormat.Alignment = StringAlignment.Near;
                        textFormat.LineAlignment = StringAlignment.Center;
                        textFormat.Trimming = StringTrimming.EllipsisCharacter;
                        textFormat.FormatFlags = StringFormatFlags.NoWrap;
                        using (SolidBrush ink = new SolidBrush(Color.FromArgb(255, 238, 243, 250)))
                            g.DrawString(windows[i].Title, titleFont, ink, textArea, textFormat);
                    }

                    using (Pen cardBorder = new Pen(active
                        ? Color.FromArgb(190, 128, 170, 255) : Color.FromArgb(40, 255, 255, 255),
                        Math.Max(1f, UiStyle.DpiScale)))
                        g.DrawPath(cardBorder, cardPath);
                }
            }

            string footer = groupName;
            if (windows.Count > 1) footer += " · " + windows.Count + " 个窗口";
            RectangleF footerArea = new RectangleF(padding, Height - padding - footerHeight,
                Math.Max(1, Width - padding * 2), footerHeight);
            using (StringFormat footerFormat = new StringFormat())
            {
                footerFormat.Alignment = StringAlignment.Center;
                footerFormat.LineAlignment = StringAlignment.Center;
                footerFormat.Trimming = StringTrimming.EllipsisCharacter;
                footerFormat.FormatFlags = StringFormatFlags.NoWrap;
                using (SolidBrush ink = new SolidBrush(Color.FromArgb(220, 183, 193, 210)))
                    g.DrawString(footer, footerFont, ink, footerArea, footerFormat);
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                DetachThumbnails();
                foreach (Bitmap bitmap in fallbackIcons) if (bitmap != null) bitmap.Dispose();
                fallbackIcons.Clear();
                if (titleFont != null) titleFont.Dispose();
                if (footerFont != null) footerFont.Dispose();
            }
            base.Dispose(disposing);
        }
    }

    // Desktop launcher shown by the nine-dot button on the far left of the Dock.
    // Per-pixel glass sits behind the ordinary launcher window. Keeping it separate preserves the
    // native search box and IME while giving the background the same alpha pipeline as the Dock.
    public class LauncherBackdropForm : Form
    {
        const int WS_EX_LAYERED = 0x00080000;
        const int WS_EX_TOOLWINDOW = 0x00000080;
        const int WS_EX_NOACTIVATE = 0x08000000;
        const int ULW_ALPHA = 0x00000002;
        const int AC_SRC_ALPHA = 0x01;
        const uint SWP_NOMOVE = 0x0002;
        const uint SWP_NOSIZE = 0x0001;
        const uint SWP_NOACTIVATE = 0x0010;

        [StructLayout(LayoutKind.Sequential)] struct POINT { public int x; public int y; }
        [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx; public int cy; }
        [StructLayout(LayoutKind.Sequential)] struct BLENDFUNCTION
        {
            public byte BlendOp;
            public byte BlendFlags;
            public byte SourceConstantAlpha;
            public byte AlphaFormat;
        }

        [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
        [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr dst,
            ref POINT dstPos, ref SIZE size, IntPtr src, ref POINT srcPos, int colorKey,
            ref BLENDFUNCTION blend, int flags);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after,
            int x, int y, int cx, int cy, uint flags);
        [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);

        int currentOpacity = 34;

        public LauncherBackdropForm()
        {
            FormBorderStyle = FormBorderStyle.None;
            AutoScaleMode = AutoScaleMode.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            BackColor = Color.Black;
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer, true);
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
                return cp;
            }
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        internal static Bitmap RenderSurface(Size size, int opacity)
        {
            Bitmap surface = new Bitmap(Math.Max(1, size.Width), Math.Max(1, size.Height),
                PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(surface))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                int inset = UiStyle.S(2);
                Rectangle glass = new Rectangle(inset, inset,
                    Math.Max(1, size.Width - inset * 2),
                    Math.Max(1, size.Height - inset * 2 - UiStyle.S(12)));
                UiStyle.DrawGlassPlate(g, glass, opacity, UiStyle.DpiScale);
            }
            return surface;
        }

        internal void Sync(Rectangle bounds, int opacity)
        {
            if (IsDisposed) return;
            currentOpacity = opacity;
            Bounds = bounds;
            Render();
        }

        internal void PlaceBelow(IntPtr contentHandle)
        {
            if (!IsHandleCreated || contentHandle == IntPtr.Zero) return;
            SetWindowPos(Handle, contentHandle, 0, 0, 0, 0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            Render();
        }

        void Render()
        {
            if (!IsHandleCreated || IsDisposed || !Visible) return;
            using (Bitmap surface = RenderSurface(new Size(Width, Height), currentOpacity))
                PushLayered(surface);
        }

        void PushLayered(Bitmap surface)
        {
            DockForm.PremultiplyAlpha(surface);
            IntPtr screenDc = GetDC(IntPtr.Zero);
            IntPtr memoryDc = CreateCompatibleDC(screenDc);
            IntPtr hBitmap = surface.GetHbitmap(Color.FromArgb(0));
            IntPtr previous = SelectObject(memoryDc, hBitmap);
            try
            {
                POINT destination = new POINT();
                destination.x = Left;
                destination.y = Top;
                SIZE size = new SIZE();
                size.cx = surface.Width;
                size.cy = surface.Height;
                POINT source = new POINT();
                BLENDFUNCTION blend = new BLENDFUNCTION();
                blend.BlendOp = 0;
                blend.SourceConstantAlpha = 255;
                blend.AlphaFormat = AC_SRC_ALPHA;
                UpdateLayeredWindow(Handle, screenDc, ref destination, ref size, memoryDc,
                    ref source, 0, ref blend, ULW_ALPHA);
            }
            finally
            {
                SelectObject(memoryDc, previous);
                DeleteObject(hBitmap);
                DeleteDC(memoryDc);
                ReleaseDC(IntPtr.Zero, screenDc);
            }
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            // UpdateLayeredWindow supplies every visible pixel; never erase the HWND to black.
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            Render();
        }
    }

    public class LauncherForm : Form
    {
        const int Columns = 5;
        const int Rows = 3;
        const int PageSize = Columns * Rows;

        public class Entry
        {
            public string Path;
            public string Name;
            public bool IsFolder;

            public Entry(string path, string name, bool isFolder)
            {
                Path = path;
                Name = name;
                IsFolder = isFolder;
            }
        }

        readonly DockForm dock;
        readonly LauncherBackdropForm backdrop;
        readonly List<Entry> entries = new List<Entry>();
        readonly List<Entry> filtered = new List<Entry>();
        readonly Dictionary<string, Bitmap> icons = new Dictionary<string, Bitmap>(StringComparer.OrdinalIgnoreCase);
        TextBox searchBox;
        Label searchHint;
        Font nameFont;
        Font smallFont;
        int page;
        int hoveredCard = -1;
        int hoveredButton = -1;
        bool menuOpen;
        bool modalOpen = false;
        bool closing;

        internal bool HasModalDialog { get { return modalOpen; } }

        internal void CloseFromOutsideClick()
        {
            RequestClose();
        }

        void RequestClose()
        {
            if (closing || IsDisposed || !Visible) return;
            closing = true;
            try
            {
                BeginInvoke((Action) delegate { if (!IsDisposed) Close(); });
            }
            catch { if (!IsDisposed) Close(); }
        }

        int Pad { get { return UiStyle.S(18); } }
        int CardWidth { get { return UiStyle.S(112); } }
        int CardHeight { get { return UiStyle.S(102); } }
        int Gap { get { return UiStyle.S(10); } }
        int SearchHeight { get { return UiStyle.S(38); } }
        int FooterHeight { get { return UiStyle.S(40); } }
        int GridTop { get { return Pad + SearchHeight + UiStyle.S(14); } }
        int ContentWidth { get { return Columns * CardWidth + (Columns - 1) * Gap; } }
        int FooterTop { get { return GridTop + Rows * CardHeight + (Rows - 1) * Gap + UiStyle.S(8); } }

        Rectangle SearchRect
        {
            get { return new Rectangle(Pad, Pad, Width - Pad * 2 - UiStyle.S(86), SearchHeight); }
        }

        Rectangle RemoveAllRect
        {
            get { return new Rectangle(Width - Pad - UiStyle.S(76), Pad, UiStyle.S(76), SearchHeight); }
        }

        Rectangle PreviousRect
        {
            get { return new Rectangle(Width / 2 - UiStyle.S(142), FooterTop + UiStyle.S(4), UiStyle.S(60), UiStyle.S(30)); }
        }

        Rectangle NextRect
        {
            get { return new Rectangle(Width / 2 + UiStyle.S(82), FooterTop + UiStyle.S(4), UiStyle.S(60), UiStyle.S(30)); }
        }

        public LauncherForm(DockForm dock)
        {
            this.dock = dock;
            nameFont = UiStyle.Text(8.5f, FontStyle.Regular);
            smallFont = UiStyle.Text(9f, FontStyle.Regular);

            FormBorderStyle = FormBorderStyle.None;
            AutoScaleMode = AutoScaleMode.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            BackColor = Color.FromArgb(1, 2, 3);
            TransparencyKey = BackColor;
            KeyPreview = true;
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer, true);
            Width = Pad * 2 + ContentWidth;
            Height = FooterTop + FooterHeight + Pad + UiStyle.S(12);

            searchBox = new TextBox();
            searchBox.BorderStyle = BorderStyle.None;
            searchBox.BackColor = Color.FromArgb(34, 43, 58);
            searchBox.ForeColor = Color.FromArgb(235, 242, 250);
            searchBox.Font = UiStyle.Text(9.5f, FontStyle.Regular);
            searchBox.SetBounds(SearchRect.X + UiStyle.S(30),
                SearchRect.Y + (SearchHeight - UiStyle.S(22)) / 2,
                Math.Max(1, SearchRect.Width - UiStyle.S(38)), UiStyle.S(22));
            searchBox.TextChanged += delegate { Refilter(); };
            searchBox.GotFocus += delegate { UpdateSearchHint(); };
            searchBox.LostFocus += delegate { UpdateSearchHint(); };
            Controls.Add(searchBox);

            searchHint = new Label();
            searchHint.Text = "搜索应用和文件夹";
            searchHint.ForeColor = Color.FromArgb(140, 155, 175);
            searchHint.BackColor = searchBox.BackColor;
            searchHint.AutoSize = false;
            searchHint.TextAlign = ContentAlignment.MiddleLeft;
            searchHint.SetBounds(searchBox.Left, searchBox.Top, searchBox.Width, searchBox.Height);
            searchHint.Click += delegate { searchBox.Focus(); };
            Controls.Add(searchHint);
            searchHint.BringToFront();

            LoadEntries();
            backdrop = new LauncherBackdropForm();
            PlaceNearDock();
        }


        void LoadEntries()
        {
            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            AddDesktop(Environment.SpecialFolder.DesktopDirectory, seen);
            AddDesktop(Environment.SpecialFolder.CommonDesktopDirectory, seen);
            entries.Sort(delegate(Entry a, Entry b) { return String.Compare(a.Name, b.Name, true); });
            Refilter();
        }

        void AddDesktop(Environment.SpecialFolder special, HashSet<string> seen)
        {
            string directory = Environment.GetFolderPath(special);
            if (String.IsNullOrEmpty(directory) || !Directory.Exists(directory)) return;
            try
            {
                foreach (string file in Directory.EnumerateFiles(directory))
                {
                    if (!seen.Add(file)) continue;
                    FileAttributes attributes = File.GetAttributes(file);
                    if ((attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0) continue;
                    string extension = System.IO.Path.GetExtension(file);
                    bool supported = extension.Equals(".lnk", StringComparison.OrdinalIgnoreCase) ||
                        extension.Equals(".exe", StringComparison.OrdinalIgnoreCase) ||
                        extension.Equals(".url", StringComparison.OrdinalIgnoreCase) ||
                        extension.Equals(".bat", StringComparison.OrdinalIgnoreCase) ||
                        extension.Equals(".cmd", StringComparison.OrdinalIgnoreCase);
                    if (!supported) continue;
                    string name = System.IO.Path.GetFileNameWithoutExtension(file);
                    if (String.IsNullOrWhiteSpace(name)) continue;
                    entries.Add(new Entry(file, name, false));
                }

                foreach (string folder in Directory.EnumerateDirectories(directory))
                {
                    if (!seen.Add(folder)) continue;
                    FileAttributes attributes = File.GetAttributes(folder);
                    if ((attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0) continue;
                    string name = System.IO.Path.GetFileName(folder.TrimEnd(System.IO.Path.DirectorySeparatorChar));
                    if (String.IsNullOrWhiteSpace(name)) continue;
                    entries.Add(new Entry(folder, name, true));
                }
            }
            catch { }
        }

        void PlaceNearDock()
        {
            Rectangle screen = Screen.PrimaryScreen.WorkingArea;
            int visibleHeight = Math.Max(1, Height - UiStyle.S(12));
            int left = dock.Bounds.Left + dock.Bounds.Width / 2 - Width / 2;
            int top = dock.Bounds.Top - visibleHeight - UiStyle.S(12);
            if (top < screen.Top + UiStyle.S(20))
                top = screen.Top + Math.Max(0, (screen.Height - Height) / 2);
            left = Math.Max(screen.Left + UiStyle.S(12), Math.Min(left, screen.Right - Width - UiStyle.S(12)));
            top = Math.Max(screen.Top + UiStyle.S(12), Math.Min(top, screen.Bottom - Height - UiStyle.S(12)));
            Location = new Point(left, top);
        }

        internal void RefreshGlass()
        {
            SyncBackdrop();
        }

        internal Bitmap RenderBackdropToBitmap()
        {
            return LauncherBackdropForm.RenderSurface(new Size(Width, Height), dock.BackgroundOpacity);
        }

        void SyncBackdrop()
        {
            if (backdrop == null || backdrop.IsDisposed) return;
            backdrop.Sync(Bounds, dock.BackgroundOpacity);
            if (backdrop.Visible) backdrop.PlaceBelow(Handle);
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            SyncBackdrop();
        }

        protected override void OnLocationChanged(EventArgs e)
        {
            base.OnLocationChanged(e);
            SyncBackdrop();
        }

        int PageCount
        {
            get { return Math.Max(1, (filtered.Count + PageSize - 1) / PageSize); }
        }

        void ClampPage()
        {
            page = Math.Max(0, Math.Min(page, PageCount - 1));
        }

        void Refilter()
        {
            string query = searchBox == null ? "" : searchBox.Text.Trim();
            filtered.Clear();
            foreach (Entry entry in entries)
            {
                if (query.Length == 0 || entry.Name.IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0)
                    filtered.Add(entry);
            }
            page = 0;
            ClampPage();
            UpdateSearchHint();
            Invalidate();
        }

        void UpdateSearchHint()
        {
            if (searchHint == null || searchBox == null) return;
            searchHint.Visible = searchBox.Text.Length == 0 && !searchBox.Focused;
        }

        Bitmap IconFor(Entry entry)
        {
            Bitmap icon;
            if (icons.TryGetValue(entry.Path, out icon)) return icon;
            try { icon = ShellIcons.Get(entry.Path, 96); }
            catch { icon = null; }
            icons[entry.Path] = icon;
            return icon;
        }

        Rectangle CardAt(int index)
        {
            int column = index % Columns;
            int row = index / Columns;
            return new Rectangle(Pad + column * (CardWidth + Gap),
                GridTop + row * (CardHeight + Gap), CardWidth, CardHeight);
        }

        Entry EntryAt(int index)
        {
            int actual = page * PageSize + index;
            if (index < 0 || actual < 0 || actual >= filtered.Count) return null;
            return filtered[actual];
        }

        Rectangle BadgeAt(Rectangle card)
        {
            return new Rectangle(card.Right - UiStyle.S(28), card.Y + UiStyle.S(6), UiStyle.S(22), UiStyle.S(22));
        }

        int CardIndexAt(Point point)
        {
            int count = Math.Min(PageSize, filtered.Count - page * PageSize);
            for (int i = 0; i < count; i++)
                if (CardAt(i).Contains(point)) return i;
            return -1;
        }

        int ButtonAt(Point point)
        {
            if (RemoveAllRect.Contains(point) && dock.ProgramCount > 0) return 0;
            if (PreviousRect.Contains(point)) return 1;
            if (NextRect.Contains(point)) return 2;
            return -1;
        }

        void OpenEntry(Entry entry)
        {
            try
            {
                if (!entry.IsFolder)
                {
                    WindowEntry running = WindowWatcher.FindWindowFor(WindowWatcher.Collect(), entry.Path);
                    if (running != null)
                    {
                        WindowWatcher.Activate(running.Handle);
                        Close();
                        return;
                    }
                }
                Process.Start(new ProcessStartInfo(entry.Path) { UseShellExecute = true });
                Close();
            }
            catch (Exception ex)
            {
                modalOpen = true;
                try
                {
                    MessageBox.Show(this, "无法打开 " + entry.Name + "：\n" + ex.Message,
                        "DeskHider", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                }
                finally { modalOpen = false; }
            }
        }

        void ToggleEntry(Entry entry)
        {
            if (dock.DockHasPath(entry.Path)) dock.RemovePath(entry.Path);
            else dock.AddPaths(new string[] { entry.Path }, -1);
            Invalidate();
        }

        void RemoveAllProgramsFromDock()
        {
            if (dock.ProgramCount == 0) return;
            modalOpen = true;
            DialogResult answer;
            try
            {
                answer = MessageBox.Show(this,
                    "确定要从 Dock 移除全部软件吗？\n文件夹会保留，此操作不会影响软件本身。",
                    "移除 Dock 软件", MessageBoxButtons.YesNo, MessageBoxIcon.Warning,
                    MessageBoxDefaultButton.Button2);
            }
            finally { modalOpen = false; }
            if (answer != DialogResult.Yes) return;

            dock.RemoveAllPrograms();
            Invalidate();
        }

        void Reveal(Entry entry)
        {
            try
            {
                if (entry.IsFolder) Process.Start("explorer.exe", "\"" + entry.Path + "\"");
                else Process.Start("explorer.exe", "/select,\"" + entry.Path + "\"");
            }
            catch { }
        }

        void ShowEntryMenu(Entry entry)
        {
            ContextMenuStrip menu = UiStyle.Menu();
            menuOpen = true;
            menu.Items.Add(UiStyle.Item("打开", Glyph.Open, delegate { OpenEntry(entry); }));
            bool added = dock.DockHasPath(entry.Path);
            ToolStripMenuItem toggle = UiStyle.Item(added ? "从 Dock 移除" : "加入 Dock",
                added ? Glyph.Remove : Glyph.Add, delegate { ToggleEntry(entry); });
            menu.Items.Add(toggle);
            menu.Items.Add(UiStyle.Item("在资源管理器中显示", Glyph.Reveal, delegate { Reveal(entry); }));
            menu.Closed += delegate { menuOpen = false; };
            UiStyle.Show(menu, this, PointToClient(Cursor.Position));
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            SyncBackdrop();
            if (!backdrop.Visible) backdrop.Show();
            SyncBackdrop();
            backdrop.PlaceBelow(Handle);
            searchBox.Focus();
            UpdateSearchHint();
        }

        protected override void OnDeactivate(EventArgs e)
        {
            base.OnDeactivate(e);
            if (menuOpen || modalOpen) return;
            RequestClose();
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            base.OnKeyDown(e);
            if (e.KeyCode == Keys.Escape) { Close(); return; }
            if (e.Control && e.KeyCode == Keys.F)
            {
                searchBox.Focus();
                e.Handled = true;
            }
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            int card = CardIndexAt(e.Location);
            int button = ButtonAt(e.Location);
            if (card == hoveredCard && button == hoveredButton) return;
            hoveredCard = card;
            hoveredButton = button;
            Cursor = card >= 0 || button >= 0 ? Cursors.Hand : Cursors.Default;
            Invalidate();
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            if (hoveredCard == -1 && hoveredButton == -1) return;
            hoveredCard = -1;
            hoveredButton = -1;
            Cursor = Cursors.Default;
            Invalidate();
        }

        protected override void OnMouseClick(MouseEventArgs e)
        {
            base.OnMouseClick(e);
            if (e.Button == MouseButtons.Right)
            {
                int index = CardIndexAt(e.Location);
                Entry rightEntry = EntryAt(index);
                if (rightEntry != null) ShowEntryMenu(rightEntry);
                return;
            }
            if (e.Button != MouseButtons.Left) return;

            int button = ButtonAt(e.Location);
            if (button == 0) { RemoveAllProgramsFromDock(); return; }
            if (button == 1) { page--; ClampPage(); Invalidate(); return; }
            if (button == 2) { page++; ClampPage(); Invalidate(); return; }

            int card = CardIndexAt(e.Location);
            Entry entry = EntryAt(card);
            if (entry == null) return;
            if (BadgeAt(CardAt(card)).Contains(e.Location)) ToggleEntry(entry);
            else OpenEntry(entry);
        }

        void DrawPlus(Graphics g, Rectangle rect, Color color)
        {
            using (Pen pen = new Pen(color, Math.Max(1.2f, UiStyle.DpiScale * 1.2f)))
            {
                float x = rect.Left + rect.Width / 2f;
                float y = rect.Top + rect.Height / 2f;
                float arm = rect.Width * 0.25f;
                g.DrawLine(pen, x - arm, y, x + arm, y);
                g.DrawLine(pen, x, y - arm, x, y + arm);
            }
        }

        void DrawCheck(Graphics g, Rectangle rect, Color color)
        {
            using (Pen pen = new Pen(color, Math.Max(1.4f, UiStyle.DpiScale * 1.4f)))
            {
                g.DrawLines(pen, new PointF[]
                {
                    new PointF(rect.Left + rect.Width * 0.22f, rect.Top + rect.Height * 0.52f),
                    new PointF(rect.Left + rect.Width * 0.43f, rect.Top + rect.Height * 0.72f),
                    new PointF(rect.Left + rect.Width * 0.78f, rect.Top + rect.Height * 0.28f)
                });
            }
        }

        void DrawPageButton(Graphics g, Rectangle rect, string text, bool enabled)
        {
            using (GraphicsPath path = UiStyle.Rounded(rect, UiStyle.S(9)))
            {
                using (SolidBrush fill = new SolidBrush(enabled
                    ? Color.FromArgb(255, 48, 61, 80) : Color.FromArgb(120, 35, 43, 56)))
                    g.FillPath(fill, path);
                using (Pen border = new Pen(Color.FromArgb(80, 150, 180, 215), Math.Max(1f, UiStyle.DpiScale)))
                    g.DrawPath(border, path);
            }
            using (StringFormat format = new StringFormat())
            {
                format.Alignment = StringAlignment.Center;
                format.LineAlignment = StringAlignment.Center;
                format.FormatFlags = StringFormatFlags.NoWrap;
                using (SolidBrush ink = new SolidBrush(enabled
                    ? Color.FromArgb(255, 225, 235, 245) : Color.FromArgb(120, 135, 150, 170)))
                    g.DrawString(text, smallFont, ink, rect, format);
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;


            using (GraphicsPath searchPath = UiStyle.Rounded(SearchRect, UiStyle.S(12)))
            {
                using (SolidBrush fill = new SolidBrush(Color.FromArgb(255, 34, 43, 58)))
                    g.FillPath(fill, searchPath);
                using (Pen border = new Pen(Color.FromArgb(70, 125, 155, 190), Math.Max(1f, UiStyle.DpiScale)))
                    g.DrawPath(border, searchPath);
            }
            using (Pen searchPen = new Pen(Color.FromArgb(150, 180, 205), Math.Max(1.2f, UiStyle.DpiScale)))
            {
                float sx = SearchRect.Left + UiStyle.S(16);
                float sy = SearchRect.Top + SearchHeight / 2f;
                g.DrawEllipse(searchPen, sx - UiStyle.S(6), sy - UiStyle.S(6), UiStyle.S(12), UiStyle.S(12));
                g.DrawLine(searchPen, sx + UiStyle.S(4), sy + UiStyle.S(4), sx + UiStyle.S(9), sy + UiStyle.S(9));
            }

            bool canRemove = dock.ProgramCount > 0;
            using (GraphicsPath removePath = UiStyle.Rounded(RemoveAllRect, SearchHeight / 2f))
            {
                Color fillColor = !canRemove ? Color.FromArgb(100, 45, 49, 58) : hoveredButton == 0
                    ? Color.FromArgb(255, 112, 66, 78) : Color.FromArgb(230, 78, 54, 64);
                using (SolidBrush fill = new SolidBrush(fillColor)) g.FillPath(fill, removePath);
                using (Pen border = new Pen(canRemove
                    ? Color.FromArgb(110, 210, 140, 150) : Color.FromArgb(40, 150, 160, 175),
                    Math.Max(1f, UiStyle.DpiScale)))
                    g.DrawPath(border, removePath);
            }
            using (StringFormat format = new StringFormat())
            using (SolidBrush ink = new SolidBrush(canRemove
                ? Color.FromArgb(255, 245, 225, 230) : Color.FromArgb(100, 145, 155, 170)))
            {
                format.Alignment = StringAlignment.Center;
                format.LineAlignment = StringAlignment.Center;
                g.DrawString("移除软件", smallFont, ink, RemoveAllRect, format);
            }

            int visible = Math.Min(PageSize, filtered.Count - page * PageSize);
            for (int i = 0; i < visible; i++)
            {
                Entry entry = EntryAt(i);
                Rectangle card = CardAt(i);
                if (i == hoveredCard)
                {
                    using (GraphicsPath cardPath = UiStyle.Rounded(card, UiStyle.S(10)))
                    using (SolidBrush fill = new SolidBrush(Color.FromArgb(70, 90, 116, 150)))
                        g.FillPath(fill, cardPath);
                }

                Bitmap icon = IconFor(entry);
                int iconSize = UiStyle.S(44);
                if (icon != null)
                    g.DrawImage(icon, new Rectangle(card.X + (card.Width - iconSize) / 2,
                        card.Y + UiStyle.S(10), iconSize, iconSize));

                RectangleF textArea = new RectangleF(card.X + UiStyle.S(5), card.Bottom - UiStyle.S(36),
                    card.Width - UiStyle.S(10), UiStyle.S(30));
                using (StringFormat format = new StringFormat())
                {
                    format.Alignment = StringAlignment.Center;
                    format.LineAlignment = StringAlignment.Center;
                    format.Trimming = StringTrimming.EllipsisCharacter;
                    format.FormatFlags = StringFormatFlags.NoWrap;
                    using (SolidBrush ink = new SolidBrush(Color.FromArgb(255, 235, 242, 250)))
                        g.DrawString(entry.Name, nameFont, ink, textArea, format);
                }

                Rectangle badge = BadgeAt(card);
                bool added = dock.DockHasPath(entry.Path);
                using (GraphicsPath badgePath = UiStyle.Rounded(badge, badge.Width / 2f))
                {
                    using (SolidBrush fill = new SolidBrush(added
                        ? Color.FromArgb(230, 53, 107, 132) : Color.FromArgb(190, 42, 53, 70)))
                        g.FillPath(fill, badgePath);
                }
                if (added) DrawCheck(g, badge, Color.FromArgb(255, 175, 235, 240));
                else DrawPlus(g, badge, Color.FromArgb(255, 195, 215, 235));
            }

            if (visible == 0)
            {
                RectangleF empty = new RectangleF(Pad, GridTop + UiStyle.S(60), ContentWidth, UiStyle.S(80));
                using (StringFormat format = new StringFormat())
                {
                    format.Alignment = StringAlignment.Center;
                    format.LineAlignment = StringAlignment.Center;
                    using (SolidBrush ink = new SolidBrush(Color.FromArgb(160, 180, 200)))
                        g.DrawString("没有匹配的应用", smallFont, ink, empty, format);
                }
            }

            DrawPageButton(g, PreviousRect, "上一页", page > 0);
            DrawPageButton(g, NextRect, "下一页", page + 1 < PageCount);
            string pageText = (page + 1) + " / " + PageCount;
            RectangleF pageArea = new RectangleF(Width / 2f - UiStyle.S(70), FooterTop,
                UiStyle.S(140), FooterHeight);
            using (StringFormat format = new StringFormat())
            {
                format.Alignment = StringAlignment.Center;
                format.LineAlignment = StringAlignment.Center;
                using (SolidBrush ink = new SolidBrush(Color.FromArgb(200, 213, 228)))
                    g.DrawString(pageText, smallFont, ink, pageArea, format);
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                if (backdrop != null && !backdrop.IsDisposed)
                {
                    backdrop.Close();
                    backdrop.Dispose();
                }
                if (nameFont != null) nameFont.Dispose();
                if (smallFont != null) smallFont.Dispose();
                foreach (Bitmap icon in icons.Values) if (icon != null) icon.Dispose();
                icons.Clear();
            }
            base.Dispose(disposing);
        }
    }

    // Everything the program draws on screen shares this palette and these helpers, so the Dock,
    // its menus, the tray menu and the toggle notice look like one product.
    public static class UiStyle
    {
        public static readonly Color InkStrong = Color.FromArgb(255, 238, 243, 250);
        public static readonly Color Ink = Color.FromArgb(255, 212, 222, 235);
        public static readonly Color InkMuted = Color.FromArgb(255, 134, 148, 170);
        public static readonly Color Danger = Color.FromArgb(255, 242, 112, 122);
        public static readonly Color Edge = Color.FromArgb(255, 68, 80, 100);
        public static readonly Color HoverTop = Color.FromArgb(255, 60, 74, 98);
        public static readonly Color HoverBottom = Color.FromArgb(255, 46, 56, 76);
        public static readonly Color Accent = Color.FromArgb(255, 96, 170, 255);
        public static readonly Color Glyph = Color.FromArgb(255, 160, 180, 206);

        public static float DpiScale = 1f;

        public static int S(int value)
        {
            return Math.Max(1, (int) Math.Round(value * DpiScale));
        }

        public static Font Text(float size, FontStyle style)
        {
            return new Font("Microsoft YaHei UI", size, style, GraphicsUnit.Point);
        }

        // Called once, before any window exists: the process is already DPI aware by then.
        public static void Install()
        {
            using (Graphics g = Graphics.FromHwnd(IntPtr.Zero))
                DpiScale = Math.Max(1f, g.DpiX / 96f);
            ToolStripManager.Renderer = new DarkMenuRenderer();
        }

        public static GraphicsPath Rounded(RectangleF bounds, float radius)
        {
            GraphicsPath path = new GraphicsPath();
            if (bounds.Width < 2 || bounds.Height < 2)
            {
                path.AddRectangle(bounds);
                return path;
            }
            float diameter = Math.Min(radius * 2f, Math.Min(bounds.Width, bounds.Height));
            RectangleF arc = new RectangleF(bounds.Location, new SizeF(diameter, diameter));
            path.AddArc(arc, 180, 90);
            arc.X = bounds.Right - diameter;
            path.AddArc(arc, 270, 90);
            arc.Y = bounds.Bottom - diameter;
            path.AddArc(arc, 0, 90);
            arc.X = bounds.Left;
            path.AddArc(arc, 90, 90);
            path.CloseFigure();
            return path;
        }

        // The launcher keeps this lighter blue-grey material; the Dock uses DrawIslandPlate below
        // so its appearance follows Wisland instead. Both still honour the Dock opacity setting.
        internal static void DrawGlassPlate(Graphics g, Rectangle glass, int opacityPercent, float scale)
        {
            if (glass.Width <= 2 || glass.Height <= 2) return;
            Func<int, int> S = delegate(int value)
            {
                return Math.Max(1, (int) Math.Round(value * scale));
            };
            int alpha = Math.Max(0, Math.Min(204, (int) Math.Round(opacityPercent * 2.55)));
            float glassOpacity = alpha / 86.7f;   // 34 % (the default) keeps the original strengths
            int rimAlpha = Math.Min(255, (int) Math.Round(108 * glassOpacity));
            int innerRimAlpha = Math.Min(255, (int) Math.Round(30 * glassOpacity));
            int shineAlpha = Math.Min(255, (int) Math.Round(74 * glassOpacity));
            int shadeAlpha = Math.Min(255, (int) Math.Round(116 * glassOpacity));
            int shadeTailAlpha = Math.Min(255, (int) Math.Round(46 * glassOpacity));

            Rectangle shadeArea = new Rectangle(glass.Left + S(5), glass.Bottom,
                Math.Max(1, glass.Width - S(10)), S(12));
            using (GraphicsPath shadePath = Rounded(shadeArea, S(5)))
            using (LinearGradientBrush shade = new LinearGradientBrush(
                shadeArea, Color.Transparent, Color.Transparent, 90f))
            {
                ColorBlend stops = new ColorBlend();
                stops.Positions = new float[] { 0f, 0.35f, 1f };
                stops.Colors = new Color[]
                {
                    Color.FromArgb(shadeAlpha, 0, 0, 0),
                    Color.FromArgb(shadeTailAlpha, 0, 0, 0),
                    Color.FromArgb(0, 0, 0, 0)
                };
                shade.InterpolationColors = stops;
                g.FillPath(shade, shadePath);
            }

            using (GraphicsPath path = Rounded(glass, S(22)))
            {
                // Keep transparent layered panes clickable without making the plate visible.
                if (alpha == 0)
                {
                    using (SolidBrush clickable = new SolidBrush(Color.FromArgb(1, 0, 0, 0)))
                        g.FillPath(clickable, path);
                }

                using (LinearGradientBrush fill = new LinearGradientBrush(
                    glass, Color.White, Color.White, 90f))
                {
                    ColorBlend tones = new ColorBlend();
                    tones.Positions = new float[] { 0f, 0.46f, 1f };
                    tones.Colors = new Color[]
                    {
                        Color.FromArgb(alpha, 232, 241, 249),
                        Color.FromArgb(Math.Max(0, alpha - 12), 202, 218, 232),
                        Color.FromArgb(Math.Max(0, alpha - 30), 173, 193, 214)
                    };
                    fill.InterpolationColors = tones;
                    g.FillPath(fill, path);
                }

                GraphicsState state = g.Save();
                g.SetClip(path);

                RectangleF sheenArea = new RectangleF(
                    glass.Left, glass.Top, glass.Width, glass.Height * 0.62f);
                using (LinearGradientBrush sheen = new LinearGradientBrush(
                    sheenArea, Color.Transparent, Color.Transparent, 90f))
                {
                    ColorBlend gloss = new ColorBlend();
                    gloss.Positions = new float[] { 0f, 0.38f, 1f };
                    gloss.Colors = new Color[]
                    {
                        Color.FromArgb((int) Math.Round(alpha * 0.34), 255, 255, 255),
                        Color.FromArgb((int) Math.Round(alpha * 0.10), 248, 252, 255),
                        Color.FromArgb(0, 255, 255, 255)
                    };
                    sheen.InterpolationColors = gloss;
                    g.FillRectangle(sheen, sheenArea);
                }

                RectangleF lowerArea = new RectangleF(glass.Left, glass.Top + glass.Height * 0.62f,
                    glass.Width, glass.Height * 0.38f);
                using (LinearGradientBrush lower = new LinearGradientBrush(lowerArea,
                    Color.FromArgb(0, 38, 58, 78),
                    Color.FromArgb((int) Math.Round(alpha * 0.16), 38, 58, 78), 90f))
                    g.FillRectangle(lower, lowerArea);

                g.Restore(state);

                using (Pen border = new Pen(
                    Color.FromArgb(rimAlpha, 245, 250, 255), Math.Max(1f, scale)))
                    g.DrawPath(border, path);

                Rectangle inset = new Rectangle(glass.Left + S(2), glass.Top + S(2),
                    glass.Width - S(4), glass.Height - S(4));
                if (inset.Width > 2 && inset.Height > 2)
                {
                    using (GraphicsPath innerPath = Rounded(inset, Math.Max(1, S(20))))
                    using (Pen innerBorder = new Pen(
                        Color.FromArgb(innerRimAlpha, 255, 255, 255), Math.Max(1f, scale)))
                        g.DrawPath(innerBorder, innerPath);
                }
            }

            int shineInset = Math.Min(S(18), Math.Max(1, glass.Width / 4));
            RectangleF shineArea = new RectangleF(glass.Left + shineInset, glass.Top + S(1),
                Math.Max(1, glass.Width - shineInset * 2), Math.Max(1f, scale));
            using (LinearGradientBrush shine = new LinearGradientBrush(
                shineArea, Color.Transparent, Color.Transparent, 0f))
            {
                ColorBlend glint = new ColorBlend();
                glint.Positions = new float[] { 0f, 0.16f, 0.5f, 0.84f, 1f };
                glint.Colors = new Color[]
                {
                    Color.FromArgb(0, 255, 255, 255),
                    Color.FromArgb(shineAlpha / 2, 255, 255, 255),
                    Color.FromArgb(shineAlpha, 255, 255, 255),
                    Color.FromArgb(shineAlpha / 2, 255, 255, 255),
                    Color.FromArgb(0, 255, 255, 255)
                };
                shine.InterpolationColors = glint;
                g.FillRectangle(shine, shineArea);
            }
        }

        // Dock-only material matching Wisland's dark island: a charcoal tint, capsule corners,
        // a faint dark outline, a vertical white rim and three very soft shadow strokes.
        // Every visible plate layer follows the Dock opacity slider; icons and dividers do not.
        internal static void DrawIslandPlate(Graphics g, Rectangle glass, int opacityPercent, float scale)
        {
            if (glass.Width <= 2 || glass.Height <= 2) return;
            Func<int, int> S = delegate(int value)
            {
                return Math.Max(1, (int) Math.Round(value * scale));
            };
            int alpha = Math.Max(0, Math.Min(204, (int) Math.Round(opacityPercent * 2.55)));
            float glassOpacity = alpha / 86.7f;   // Keep 34 % as the reference strength.
            Func<int, int> A = delegate(int baseAlpha)
            {
                return Math.Max(0, Math.Min(255, (int) Math.Round(baseAlpha * glassOpacity)));
            };
            float radius = Math.Min(S(30), Math.Min(glass.Width, glass.Height) / 2f);

            RectangleF shadowBounds = new RectangleF(glass.Left, glass.Top + 1.5f * scale,
                glass.Width, glass.Height);
            using (GraphicsPath shadowPath = Rounded(shadowBounds, radius))
            {
                int[] widths = new int[] { 14, 8, 4 };
                int[] alphas = new int[] { 5, 9, 14 };
                for (int i = 0; i < widths.Length; i++)
                {
                    using (Pen shadow = new Pen(Color.FromArgb(A(alphas[i]), 0, 0, 0),
                        Math.Max(1f, widths[i] * scale)))
                        g.DrawPath(shadow, shadowPath);
                }
            }

            using (GraphicsPath path = Rounded(glass, radius))
            {
                // Preserve hit-testing for the transparent Dock without leaving a visible plate.
                if (alpha == 0)
                {
                    using (SolidBrush clickable = new SolidBrush(Color.FromArgb(1, 0, 0, 0)))
                        g.FillPath(clickable, path);
                }

                using (LinearGradientBrush fill = new LinearGradientBrush(
                    glass, Color.White, Color.White, 90f))
                {
                    ColorBlend tones = new ColorBlend();
                    tones.Positions = new float[] { 0f, 0.48f, 1f };
                    tones.Colors = new Color[]
                    {
                        Color.FromArgb(alpha, 32, 32, 39),
                        Color.FromArgb(alpha, 28, 28, 34),
                        Color.FromArgb(alpha, 23, 23, 29)
                    };
                    fill.InterpolationColors = tones;
                    g.FillPath(fill, path);
                }

                using (LinearGradientBrush sheen = new LinearGradientBrush(
                    glass, Color.Transparent, Color.Transparent, 90f))
                {
                    ColorBlend gloss = new ColorBlend();
                    gloss.Positions = new float[] { 0f, 0.5f, 1f };
                    gloss.Colors = new Color[]
                    {
                        Color.FromArgb(A(14), 255, 255, 255),
                        Color.FromArgb(0, 255, 255, 255),
                        Color.FromArgb(A(10), 255, 255, 255)
                    };
                    sheen.InterpolationColors = gloss;
                    g.FillPath(sheen, path);
                }

                using (Pen outline = new Pen(Color.FromArgb(A(70), 0, 0, 0),
                    Math.Max(1f, 1.6f * scale)))
                    g.DrawPath(outline, path);

                using (LinearGradientBrush rim = new LinearGradientBrush(glass,
                    Color.FromArgb(A(60), 255, 255, 255),
                    Color.FromArgb(A(14), 255, 255, 255), 90f))
                using (Pen rimPen = new Pen(rim, Math.Max(1f, scale)))
                    g.DrawPath(rimPen, path);
            }
        }

        // An almond-shaped eye: two mirrored cubic curves that meet at the corners.
        public static GraphicsPath Eye(RectangleF bounds)
        {
            GraphicsPath path = new GraphicsPath();
            float middle = bounds.Top + bounds.Height / 2f;
            PointF left = new PointF(bounds.Left, middle);
            PointF right = new PointF(bounds.Right, middle);
            float lift = bounds.Height * 0.25f;
            path.AddBezier(left,
                new PointF(bounds.Left + bounds.Width * 0.3f, bounds.Top - lift),
                new PointF(bounds.Right - bounds.Width * 0.3f, bounds.Top - lift), right);
            path.AddBezier(right,
                new PointF(bounds.Right - bounds.Width * 0.3f, bounds.Bottom + lift),
                new PointF(bounds.Left + bounds.Width * 0.3f, bounds.Bottom + lift), left);
            path.CloseFigure();
            return path;
        }

        public static ContextMenuStrip Menu()
        {
            ContextMenuStrip menu = new ContextMenuStrip();
            menu.ImageScalingSize = new Size(S(16), S(16));
            menu.Font = Text(9.5f, FontStyle.Regular);
            return menu;
        }

        public static ToolStripMenuItem Item(string text, Glyph? glyph, EventHandler onClick)
        {
            ToolStripMenuItem item = new ToolStripMenuItem(text);
            if (glyph.HasValue)
            {
                item.Image = MenuIcons.Get(glyph.Value);
                item.ImageScaling = ToolStripItemImageScaling.None;
            }
            if (onClick != null) item.Click += onClick;
            return item;
        }

        public static ToolStripMenuItem Heading(string text)
        {
            ToolStripMenuItem item = new ToolStripMenuItem(text);
            item.Enabled = false;
            item.Font = Text(8.5f, FontStyle.Bold);
            return item;
        }

        // Opens a menu with a short fade so it does not pop in, which a dark panel on a light
        // wallpaper would otherwise do very loudly.
        public static void Show(ContextMenuStrip menu, Control owner, Point location)
        {
            menu.Opacity = 0;
            menu.Closed += delegate { if (Core.openMenu == menu) Core.openMenu = null; };
            menu.Disposed += delegate { if (Core.openMenu == menu) Core.openMenu = null; };
            menu.Show(owner, location);
            Core.openMenu = menu;
            Timer fade = new Timer();
            fade.Interval = 15;
            fade.Tick += delegate
            {
                if (menu.IsDisposed || !menu.Visible) { fade.Stop(); fade.Dispose(); return; }
                menu.Opacity = Math.Min(1.0, menu.Opacity + 0.25);
                if (menu.Opacity >= 1.0) { fade.Stop(); fade.Dispose(); }
            };
            fade.Start();
        }
    }

    public enum Glyph
    {
        Add, Folder, Size, Spacing, Opacity, Reflection, Refresh, Eye, EyeOff, Exit,
        Open, Reveal, Left, Right, Settings, Remove, Dot, Wave, Move, Reset, Orientation, Window
    }

    // Line icons, drawn in code so the program stays a single file. Designed on a 16 unit grid.
    public static class MenuIcons
    {
        static readonly Dictionary<Glyph, Bitmap> cache = new Dictionary<Glyph, Bitmap>();

        public static Bitmap Get(Glyph kind)
        {
            Bitmap bitmap;
            if (cache.TryGetValue(kind, out bitmap)) return bitmap;
            bitmap = Draw(kind, UiStyle.S(16));
            cache[kind] = bitmap;
            return bitmap;
        }

        public static Bitmap Draw(Glyph kind, int size)
        {
            Bitmap bitmap = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            float u = size / 16f;
            Color hollow = Color.FromArgb(255, 24, 30, 40);
            Func<float, float, PointF> p = delegate(float x, float y) { return new PointF(x * u, y * u); };
            using (Graphics g = Graphics.FromImage(bitmap))
            using (Pen pen = new Pen(UiStyle.Glyph, Math.Max(1.3f, 1.5f * u)))
            using (SolidBrush brush = new SolidBrush(UiStyle.Glyph))
            using (SolidBrush faint = new SolidBrush(Color.FromArgb(90, UiStyle.Glyph)))
            using (SolidBrush cut = new SolidBrush(hollow))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                pen.StartCap = LineCap.Round;
                pen.EndCap = LineCap.Round;
                pen.LineJoin = LineJoin.Round;
                switch (kind)
                {
                    case Glyph.Add:
                    {
                        using (GraphicsPath window = UiStyle.Rounded(new RectangleF(2.5f * u, 3.5f * u, 11f * u, 9f * u), 1.5f * u))
                            g.DrawPath(pen, window);
                        g.DrawLine(pen, 2.5f * u, 6.5f * u, 13.5f * u, 6.5f * u);
                        RectangleF badge = new RectangleF(9f * u, 9f * u, 5.5f * u, 5.5f * u);
                        g.FillEllipse(cut, RectangleF.Inflate(badge, u, u));
                        g.FillEllipse(brush, badge);
                        using (Pen plus = new Pen(hollow, 1.2f * u))
                        {
                            plus.StartCap = LineCap.Round;
                            plus.EndCap = LineCap.Round;
                            g.DrawLine(plus, 11.75f * u, 10.5f * u, 11.75f * u, 13f * u);
                            g.DrawLine(plus, 10.5f * u, 11.75f * u, 13f * u, 11.75f * u);
                        }
                        break;
                    }
                    case Glyph.Folder:
                    {
                        g.DrawLines(pen, new PointF[] { p(2, 4.5f), p(6.2f, 4.5f), p(7.8f, 6.5f), p(14, 6.5f) });
                        using (GraphicsPath body = UiStyle.Rounded(new RectangleF(2f * u, 6.5f * u, 12f * u, 7f * u), 1.2f * u))
                            g.DrawPath(pen, body);
                        break;
                    }
                    case Glyph.Size:
                    {
                        g.DrawLines(pen, new PointF[] { p(2.5f, 6), p(2.5f, 2.5f), p(6, 2.5f) });
                        g.DrawLines(pen, new PointF[] { p(10, 2.5f), p(13.5f, 2.5f), p(13.5f, 6) });
                        g.DrawLines(pen, new PointF[] { p(13.5f, 10), p(13.5f, 13.5f), p(10, 13.5f) });
                        g.DrawLines(pen, new PointF[] { p(6, 13.5f), p(2.5f, 13.5f), p(2.5f, 10) });
                        g.FillEllipse(brush, 6.5f * u, 6.5f * u, 3f * u, 3f * u);
                        break;
                    }
                    case Glyph.Spacing:
                    {
                        g.DrawLine(pen, 6.5f * u, 4.5f * u, 6.5f * u, 11.5f * u);
                        g.DrawLine(pen, 9.5f * u, 4.5f * u, 9.5f * u, 11.5f * u);
                        g.DrawLine(pen, 4.5f * u, 8f * u, 1f * u, 8f * u);
                        g.DrawLines(pen, new PointF[] { p(2.5f, 6.5f), p(1, 8), p(2.5f, 9.5f) });
                        g.DrawLine(pen, 11.5f * u, 8f * u, 15f * u, 8f * u);
                        g.DrawLines(pen, new PointF[] { p(13.5f, 6.5f), p(15, 8), p(13.5f, 9.5f) });
                        break;
                    }
                    case Glyph.Opacity:
                    {
                        RectangleF circle = new RectangleF(2.5f * u, 2.5f * u, 11f * u, 11f * u);
                        g.SetClip(new RectangleF(0, 8f * u, size, size));
                        g.FillEllipse(faint, circle);
                        g.ResetClip();
                        g.DrawEllipse(pen, circle);
                        break;
                    }
                    case Glyph.Reflection:
                    {
                        g.FillPolygon(brush, new PointF[] { p(8, 2.5f), p(12.5f, 8.5f), p(3.5f, 8.5f) });
                        g.FillPolygon(faint, new PointF[] { p(3.5f, 10.5f), p(12.5f, 10.5f), p(8, 14.5f) });
                        g.DrawLine(pen, 2f * u, 9.5f * u, 14f * u, 9.5f * u);
                        break;
                    }
                    case Glyph.Refresh:
                    {
                        g.DrawArc(pen, 2.5f * u, 2.5f * u, 11f * u, 11f * u, -60f, 300f);
                        g.FillPolygon(brush, new PointF[] { p(12.5f, 4.2f), p(9.9f, 4.6f), p(11.5f, 1.8f) });
                        break;
                    }
                    case Glyph.Eye:
                    {
                        using (GraphicsPath eye = UiStyle.Eye(new RectangleF(1.5f * u, 4f * u, 13f * u, 8f * u)))
                            g.DrawPath(pen, eye);
                        g.FillEllipse(brush, 6.2f * u, 5.8f * u, 3.6f * u, 3.6f * u);
                        break;
                    }
                    case Glyph.EyeOff:
                    {
                        g.DrawArc(pen, 2.5f * u, 3f * u, 11f * u, 8f * u, 20f, 140f);
                        g.DrawLine(pen, 3f * u, 13f * u, 13f * u, 2.5f * u);
                        break;
                    }
                    case Glyph.Exit:
                    {
                        g.DrawArc(pen, 3.5f * u, 3.5f * u, 9f * u, 9f * u, -55f, 290f);
                        g.DrawLine(pen, 8f * u, 1.5f * u, 8f * u, 7.5f * u);
                        break;
                    }
                    case Glyph.Open:
                    {
                        using (GraphicsPath box = UiStyle.Rounded(new RectangleF(2.5f * u, 5.5f * u, 11f * u, 8f * u), 1.5f * u))
                            g.DrawPath(pen, box);
                        g.DrawLines(pen, new PointF[] { p(7.5f, 8.5f), p(13.5f, 2.5f) });
                        g.DrawLines(pen, new PointF[] { p(9.5f, 2.5f), p(13.5f, 2.5f), p(13.5f, 6.5f) });
                        break;
                    }
                    case Glyph.Reveal:
                    {
                        g.DrawEllipse(pen, 2.5f * u, 2.5f * u, 8f * u, 8f * u);
                        g.DrawLine(pen, 9.5f * u, 9.5f * u, 13.5f * u, 13.5f * u);
                        break;
                    }
                    case Glyph.Left:
                    {
                        g.DrawLine(pen, 13.5f * u, 8f * u, 2.5f * u, 8f * u);
                        g.DrawLines(pen, new PointF[] { p(6.5f, 4), p(2.5f, 8), p(6.5f, 12) });
                        break;
                    }
                    case Glyph.Right:
                    {
                        g.DrawLine(pen, 2.5f * u, 8f * u, 13.5f * u, 8f * u);
                        g.DrawLines(pen, new PointF[] { p(9.5f, 4), p(13.5f, 8), p(9.5f, 12) });
                        break;
                    }
                    case Glyph.Settings:
                    {
                        g.DrawLine(pen, 2.5f * u, 4.5f * u, 13.5f * u, 4.5f * u);
                        g.FillEllipse(cut, 8f * u, 2.5f * u, 4f * u, 4f * u);
                        g.FillEllipse(brush, 8.5f * u, 3f * u, 3f * u, 3f * u);
                        g.DrawLine(pen, 2.5f * u, 8f * u, 13.5f * u, 8f * u);
                        g.FillEllipse(cut, 3.5f * u, 6f * u, 4f * u, 4f * u);
                        g.FillEllipse(brush, 4f * u, 6.5f * u, 3f * u, 3f * u);
                        g.DrawLine(pen, 2.5f * u, 11.5f * u, 13.5f * u, 11.5f * u);
                        g.FillEllipse(cut, 6.5f * u, 9.5f * u, 4f * u, 4f * u);
                        g.FillEllipse(brush, 7f * u, 10f * u, 3f * u, 3f * u);
                        break;
                    }
                    case Glyph.Remove:
                    {
                        g.DrawEllipse(pen, 3f * u, 3f * u, 10f * u, 10f * u);
                        g.DrawLine(pen, 6f * u, 8f * u, 10f * u, 8f * u);
                        break;
                    }
                    case Glyph.Wave:
                    {
                        float[] bars = new float[] { 5f, 9f, 13f, 8f, 4f };
                        for (int i = 0; i < bars.Length; i++)
                            g.FillRectangle(brush, (2.2f + i * 2.6f) * u, (8f - bars[i] / 2f) * u, 1.5f * u, bars[i] * u);
                        break;
                    }
                    case Glyph.Move:
                    {
                        g.DrawLine(pen, 8f * u, 1.5f * u, 8f * u, 14.5f * u);
                        g.DrawLine(pen, 1.5f * u, 8f * u, 14.5f * u, 8f * u);
                        g.DrawLines(pen, new PointF[] { p(6, 3.5f), p(8, 1.5f), p(10, 3.5f) });
                        g.DrawLines(pen, new PointF[] { p(6, 12.5f), p(8, 14.5f), p(10, 12.5f) });
                        g.DrawLines(pen, new PointF[] { p(3.5f, 6), p(1.5f, 8), p(3.5f, 10) });
                        g.DrawLines(pen, new PointF[] { p(12.5f, 6), p(14.5f, 8), p(12.5f, 10) });
                        break;
                    }
                    case Glyph.Reset:
                    {
                        g.DrawLine(pen, 2.5f * u, 13f * u, 13.5f * u, 13f * u);
                        g.DrawLine(pen, 8f * u, 2.5f * u, 8f * u, 10f * u);
                        g.DrawLines(pen, new PointF[] { p(5, 7), p(8, 10), p(11, 7) });
                        break;
                    }
                    case Glyph.Orientation:
                    {
                        using (GraphicsPath box = UiStyle.Rounded(new RectangleF(4.5f * u, 4.5f * u, 7f * u, 7f * u), 1f * u))
                            g.DrawPath(pen, box);
                        g.DrawLine(pen, 8f * u, 1.5f * u, 8f * u, 4f * u);
                        g.DrawLine(pen, 8f * u, 12f * u, 8f * u, 14.5f * u);
                        g.DrawLine(pen, 1.5f * u, 8f * u, 4f * u, 8f * u);
                        g.DrawLine(pen, 12f * u, 8f * u, 14.5f * u, 8f * u);
                        break;
                    }
                    case Glyph.Window:
                    {
                        using (GraphicsPath box =
                            UiStyle.Rounded(new RectangleF(2.5f * u, 2.5f * u, 11f * u, 11f * u), 1.5f * u))
                            g.DrawPath(pen, box);
                        g.DrawLine(pen, 2.5f * u, 5.5f * u, 13.5f * u, 5.5f * u);
                        g.FillEllipse(brush, 4f * u, 3.5f * u, 1.2f * u, 1.2f * u);
                        break;
                    }
                    default:
                    {
                        using (SolidBrush dot = new SolidBrush(UiStyle.Accent))
                            g.FillEllipse(dot, 5f * u, 5f * u, 6f * u, 6f * u);
                        break;
                    }
                }
            }
            return bitmap;
        }
    }

    // A dark slider row hosted inside the Dock menu: icon + title + live value on the first line,
    // a draggable track underneath. Hand-painted so it matches the rest of the menu.
    public class SliderRow : Control
    {
        static readonly Color Panel = Color.FromArgb(255, 22, 27, 36);
        static readonly Color Track = Color.FromArgb(255, 40, 50, 66);
        static readonly Color TrackHot = Color.FromArgb(255, 48, 60, 80);
        static readonly Color Thumb = Color.FromArgb(255, 240, 245, 252);

        readonly Font titleFont;
        readonly Font valueFont;
        bool dragging;
        bool hovered;
        int value;

        public Glyph IconKind { get; set; }
        public string Title { get; set; }
        public int MinValue { get; set; }
        public int MaxValue { get; set; }
        public string ValueSuffix { get; set; }
        public string ZeroText { get; set; }

        public event EventHandler ValueChanged;
        public event EventHandler ValueCommitted;

        public int Value
        {
            get { return value; }
            set
            {
                int next = Math.Max(MinValue, Math.Min(MaxValue, value));
                if (this.value == next) return;
                this.value = next;
                Invalidate();
                if (ValueChanged != null) ValueChanged(this, EventArgs.Empty);
            }
        }

        public SliderRow()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw |
                     ControlStyles.SupportsTransparentBackColor, true);
            BackColor = Panel;
            titleFont = UiStyle.Text(9.5f, FontStyle.Regular);
            valueFont = UiStyle.Text(9f, FontStyle.Bold);
            Cursor = Cursors.Hand;
            Height = UiStyle.S(54);
            ValueSuffix = "";
            ZeroText = "";
        }

        int ThumbRadius { get { return UiStyle.S(6); } }
        int TrackLeft { get { return UiStyle.S(38); } }
        int TrackRight { get { return Width - UiStyle.S(14); } }

        void SetFromPoint(int x)
        {
            int left = TrackLeft + ThumbRadius;
            int right = TrackRight - ThumbRadius;
            if (right <= left) return;
            float fraction = Math.Max(0f, Math.Min(1f, (x - left) / (float) (right - left)));
            Value = MinValue + (int) Math.Round(fraction * (MaxValue - MinValue));
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (e.Button != MouseButtons.Left) return;
            dragging = true;
            hovered = true;
            Capture = true;
            SetFromPoint(e.X);
            Invalidate();
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            if (dragging) SetFromPoint(e.X);
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            if (e.Button == MouseButtons.Left && dragging)
            {
                dragging = false;
                Capture = false;
                if (ValueCommitted != null) ValueCommitted(this, EventArgs.Empty);
            }
        }

        protected override void OnMouseCaptureChanged(EventArgs e)
        {
            base.OnMouseCaptureChanged(e);
            if (dragging && !Capture)
            {
                dragging = false;
                if (ValueCommitted != null) ValueCommitted(this, EventArgs.Empty);
            }
        }

        protected override void OnMouseEnter(EventArgs e)
        {
            base.OnMouseEnter(e);
            hovered = true;
            Invalidate();
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            hovered = false;
            Invalidate();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(BackColor);

            int iconSize = UiStyle.S(16);
            g.DrawImage(MenuIcons.Get(IconKind), UiStyle.S(14), (UiStyle.S(30) - iconSize) / 2, iconSize, iconSize);

            using (StringFormat format = new StringFormat())
            {
                format.LineAlignment = StringAlignment.Center;
                format.FormatFlags = StringFormatFlags.NoWrap;
                using (SolidBrush ink = new SolidBrush(hovered ? UiStyle.InkStrong : UiStyle.Ink))
                    g.DrawString(Title, titleFont, ink,
                        new RectangleF(UiStyle.S(38), 0, Width - UiStyle.S(120), UiStyle.S(30)), format);

                format.Alignment = StringAlignment.Far;
                bool transparent = Value == 0 && ZeroText.Length > 0;
                string text = transparent ? ZeroText : Value + ValueSuffix;
                using (SolidBrush accent = new SolidBrush(transparent ? UiStyle.InkMuted : UiStyle.Accent))
                    g.DrawString(text, valueFont, accent,
                        new RectangleF(Width - UiStyle.S(96), 0, UiStyle.S(84), UiStyle.S(30)), format);
            }

            int centerY = UiStyle.S(37);
            int thickness = UiStyle.S(4);
            int left = TrackLeft;
            int right = TrackRight;
            if (right <= left) return;
            Rectangle groove = new Rectangle(left, centerY - thickness / 2, right - left, thickness);
            using (GraphicsPath path = UiStyle.Rounded(groove, thickness / 2f))
            using (SolidBrush back = new SolidBrush(hovered || dragging ? TrackHot : Track))
                g.FillPath(back, path);

            float fraction = MaxValue > MinValue ? (Value - MinValue) / (float) (MaxValue - MinValue) : 0f;
            int radius = ThumbRadius;
            int thumbX = left + radius + (int) Math.Round((right - left - radius * 2) * fraction);
            int filledWidth = Math.Max(0, thumbX - left);
            if (filledWidth > 1)
            {
                Rectangle filled = new Rectangle(left, groove.Top, filledWidth, groove.Height);
                using (GraphicsPath path = UiStyle.Rounded(filled, thickness / 2f))
                using (SolidBrush accent = new SolidBrush(UiStyle.Accent))
                    g.FillPath(accent, path);
            }

            using (SolidBrush shadow = new SolidBrush(Color.FromArgb(70, 0, 0, 0)))
                g.FillEllipse(shadow, thumbX - radius + 1, centerY - radius + 2, radius * 2, radius * 2);
            using (SolidBrush thumb = new SolidBrush(Thumb))
                g.FillEllipse(thumb, thumbX - radius, centerY - radius, radius * 2, radius * 2);
            using (Pen ring = new Pen(UiStyle.Accent, Math.Max(1f, UiStyle.DpiScale)))
                g.DrawEllipse(ring, thumbX - radius, centerY - radius, radius * 2, radius * 2);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                titleFont.Dispose();
                valueFont.Dispose();
            }
            base.Dispose(disposing);
        }
    }

    public class DockForm : Form
    {
        const int WS_EX_LAYERED = 0x00080000;
        const int WS_EX_TOOLWINDOW = 0x00000080;
        const int WS_EX_TRANSPARENT = 0x00000020;
        const int WS_EX_NOACTIVATE = 0x08000000;
        const int GWL_EXSTYLE = -20;
        const int ULW_ALPHA = 0x00000002;
        const int AC_SRC_ALPHA = 0x01;
        const int HWND_TOPMOST = -1;
        const int HWND_NOTOPMOST = -2;
        const uint SWP_NOMOVE = 0x0002;
        const uint SWP_NOSIZE = 0x0001;
        const uint SWP_NOACTIVATE = 0x0010;

        [StructLayout(LayoutKind.Sequential)] struct POINT { public int x; public int y; }
        [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx; public int cy; }
        [StructLayout(LayoutKind.Sequential)] struct BLENDFUNCTION
        {
            public byte BlendOp;
            public byte BlendFlags;
            public byte SourceConstantAlpha;
            public byte AlphaFormat;
        }

        [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
        [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr dst, ref POINT dstPos,
            ref SIZE size, IntPtr src, ref POINT srcPos, int colorKey, ref BLENDFUNCTION blend, int flags);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll", CharSet = CharSet.Auto)] static extern int GetClassName(IntPtr hwnd, StringBuilder className, int maxCount);
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr hwnd, int index, int value);
        [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);

        readonly DockSettings settings;
        readonly List<Bitmap> iconCache = new List<Bitmap>();
        readonly List<Bitmap> reflectionCache = new List<Bitmap>();
        readonly Dictionary<string, Bitmap> iconByPath = new Dictionary<string, Bitmap>(StringComparer.OrdinalIgnoreCase);
        readonly Dictionary<string, Bitmap> reflectionByPath = new Dictionary<string, Bitmap>(StringComparer.OrdinalIgnoreCase);
        readonly List<WindowEntry> windows = new List<WindowEntry>();
        readonly List<WindowGroup> windowGroups = new List<WindowGroup>();
        readonly Dictionary<IntPtr, Bitmap> windowPreviews = new Dictionary<IntPtr, Bitmap>();
        readonly Dictionary<string, Bitmap> windowAppIcons = new Dictionary<string, Bitmap>(StringComparer.OrdinalIgnoreCase);
        readonly Dictionary<IntPtr, int> previewRefreshedAt = new Dictionary<IntPtr, int>();
        WindowPreviewForm windowPreviewForm;
        LauncherForm launcherForm;
        Bitmap launcherIcon;
        int hoveredGroupIndex = -1;
        int hoverGroupSince;
        int previewOutsideSince;

        Timer animator;
        Timer pointerTimer;
        Font labelFont;
        float[] scales = new float[0];
        int hovered = -1;
        int pressed = -1;
        int slotWidth;                 // horizontal layout: width of one icon slot
        int slotHeight;                // vertical layout: height of one icon slot
        int labelHeight;
        int iconBaseY;                 // horizontal layout: top of the first icon row
        int iconBaseX;                 // vertical layout: left edge shared by all icons
        int contentStart;              // vertical layout: top of the first icon slot
        int contentPad;                // padding between the plate rim and the icon slots
        int separatorGap;
        int folderStart = -1;
        readonly List<int> dividerSlots = new List<int>();
        int windowCount;               // open-window slots currently shown after the fixed items
        readonly bool watchWindows;    // false in -Preview: snapshots never contain live windows
        int lastWindowScan;
        int lastPreviewRefresh;
        int previewRefreshCursor;
        int windowLeft;                // stable top-left of the plate; UpdateLayeredWindow must not feed back
        int windowTop;
        bool dragging;
        bool taskbarVisible = true;
        bool desktopActive = true;     // foreground belongs to the desk, so the Dock may be used
        IntPtr lastForeground = IntPtr.Zero;
        Point pressPoint;
        bool moving;                   // the whole Dock is being dragged to a new position
        bool movePending;              // left button went down on a grab handle
        bool moveMode;                 // "移动 Dock" was picked: any spot drags the Dock
        Point moveStart;               // screen-space anchor for the current drag
        Rectangle moveStartBounds;
        float dpiScale = 1f;
        float reveal;                  // 0 → 1 while the Dock slides up into place at start-up

        [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vKey);

        [StructLayout(LayoutKind.Sequential)]
        struct DWM_BLURBEHIND
        {
            public int dwFlags;
            public bool fEnable;
            public IntPtr hRgnBlur;
            public bool fTransitionOnMaximized;
        }

        [DllImport("dwmapi.dll")] static extern int DwmEnableBlurBehindWindow(IntPtr hwnd, ref DWM_BLURBEHIND settings);

        // Best-effort system blur for the ordinary thumbnail-preview window. Per-pixel layered
        // panes deliberately use their own translucent drawing instead.
        internal static void EnableGlassBlur(IntPtr hwnd)
        {
            try
            {
                DWM_BLURBEHIND blur = new DWM_BLURBEHIND();
                blur.dwFlags = 0x1;             // DWM_BB_ENABLE
                blur.fEnable = true;
                blur.hRgnBlur = IntPtr.Zero;    // whole window
                blur.fTransitionOnMaximized = false;
                DwmEnableBlurBehindWindow(hwnd, ref blur);
            }
            catch { }
        }

        public DockForm() : this(true)
        {
        }

        internal DockForm(bool watchWindows)
        {
            this.watchWindows = watchWindows;
            settings = DockStore.Load();

            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;

            AllowDrop = true;
            BackColor = Color.Black;
            Text = "DeskHider Dock";
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer, true);

            labelFont = new Font("Microsoft YaHei UI", 9f, FontStyle.Regular, GraphicsUnit.Point);
            animator = new Timer();
            animator.Interval = 16;
            animator.Tick += delegate { Animate(); };

            // The initial Show is deliberately non-activating. Polling the cursor keeps hover
            // feedback reliable while another application still owns the foreground, and the
            // foreground check keeps the Dock inert whenever an app is in front of the desk.
            pointerTimer = new Timer();
            pointerTimer.Interval = 50;
            pointerTimer.Tick += delegate
            {
                UpdateDesktopLayer();
                PollHover();
                RefreshWindowsIfDue();
                UpdateWindowPreview();
            };
            if (watchWindows) pointerTimer.Start();

            RebuildCache();
            if (watchWindows) RefreshWindows();
            ApplyGeometry();
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
                return cp;
            }
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            using (Graphics g = Graphics.FromHwnd(Handle)) dpiScale = Math.Max(1f, g.DpiX / 96f);
            // DWM blur applies to the whole rectangular HWND, not the rounded glass drawn below.
            // On a per-pixel layered window it exposes a dark rectangular fringe, so the Dock uses
            // its own translucent glass shading instead. Window previews still use DWM.
            ApplyGeometry();
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            // The Dock lives on the desktop layer and stays behind every normal app window, even
            // when the desk itself has focus.
            Core.PlaceAtDesktopLayer(Handle);
            Render();
            animator.Start();          // rises from below and fades in instead of blinking on
        }

        public void SetTaskbarVisible(bool visible)
        {
            if (taskbarVisible == visible) return;
            taskbarVisible = visible;
            ApplyGeometry();
            Render();
        }

        public void ShowMainMenuAtCursor()
        {
            ShowMainMenu();
        }

        internal int ItemCount
        {
            get { return settings.Items.Count; }
        }

        internal bool SpectrumEnabled
        {
            get { return settings.ShowSpectrum; }
        }

        internal bool IslandEnabled
        {
            get { return settings.IslandEnabled; }
        }

        internal int DockSide
        {
            get { return settings.DockSide; }
        }

        int S(int value)
        {
            return Math.Max(1, (int) Math.Round(value * dpiScale));
        }

        void RefreshWindowsIfDue()
        {
            if (!watchWindows || !desktopActive || dragging || moving || moveMode) return;
            // Enumeration and PrintWindow may wait on another process. Keep that work off the
            // pointer's path; cached Dock cards and the live DWM flyout remain usable meanwhile.
            if (Visible && ClientRectangle.Contains(PointToClient(Cursor.Position))) return;
            int now = Environment.TickCount;
            if (unchecked(now - lastWindowScan) < 900) return;
            lastWindowScan = now;
            RefreshWindows();
            RefreshNextWindowPreview();
        }

        // Keeps the window group stable: existing windows keep their slots, new windows appear at
        // the far right and closed windows disappear without reshuffling the rest.
        void RefreshWindows()
        {
            if (!settings.ShowWindows)
            {
                if (windowCount == 0) return;
                windows.Clear();
                windowGroups.Clear();
                windowCount = 0;
                ApplyGeometry();
                Render();
                return;
            }

            List<WindowEntry> collected = WindowWatcher.Collect();
            Dictionary<IntPtr, int> zOrder = new Dictionary<IntPtr, int>();
            for (int i = 0; i < collected.Count; i++) zOrder[collected[i].Handle] = i;
            List<WindowEntry> fresh = new List<WindowEntry>(collected);
            List<WindowEntry> merged = new List<WindowEntry>();
            bool changed = false;

            foreach (WindowEntry old in windows)
            {
                WindowEntry match = null;
                foreach (WindowEntry candidate in fresh)
                {
                    if (candidate.Handle == old.Handle) { match = candidate; break; }
                }
                if (match == null)
                {
                    changed = true;
                    continue;
                }

                fresh.Remove(match);
                if (!String.Equals(old.Title, match.Title, StringComparison.Ordinal))
                {
                    old.Title = match.Title;
                    changed = true;
                    Bitmap stalePreview;
                    if (windowPreviews.TryGetValue(old.Handle, out stalePreview))
                    {
                        stalePreview.Dispose();
                        windowPreviews.Remove(old.Handle);
                        previewRefreshedAt.Remove(old.Handle);
                    }
                }
                if (!String.Equals(old.ProcessPath, match.ProcessPath, StringComparison.OrdinalIgnoreCase))
                {
                    old.ProcessPath = match.ProcessPath;
                    changed = true;
                }
                if (!String.Equals(old.ProcessName, match.ProcessName, StringComparison.OrdinalIgnoreCase))
                {
                    old.ProcessName = match.ProcessName;
                    changed = true;
                }
                merged.Add(old);
            }

            foreach (WindowEntry entry in fresh)
            {
                merged.Add(entry);
                changed = true;
            }
            if (!changed) return;

            List<IntPtr> stale = new List<IntPtr>();
            foreach (IntPtr handle in windowPreviews.Keys)
            {
                bool alive = false;
                foreach (WindowEntry entry in merged)
                {
                    if (entry.Handle == handle) { alive = true; break; }
                }
                if (!alive) stale.Add(handle);
            }
            foreach (IntPtr handle in stale)
            {
                Bitmap bitmap = windowPreviews[handle];
                if (bitmap != null) bitmap.Dispose();
                windowPreviews.Remove(handle);
                previewRefreshedAt.Remove(handle);
            }


            windows.Clear();
            windows.AddRange(merged);
            int previousGroupCount = windowGroups.Count;
            RebuildWindowGroups(merged, zOrder);
            int total = 1 + settings.Items.Count + windowGroups.Count;
            if (hovered >= total) hovered = -1;
            if (pressed >= total) pressed = -1;

            if (previousGroupCount != windowGroups.Count) ApplyGeometry();
            else Render();
        }

        // Groups windows by their executable (or process name when the path is not readable), so
        // several windows of one program occupy a single Dock slot like a taskbar button group.
        void RebuildWindowGroups(List<WindowEntry> entries, Dictionary<IntPtr, int> zOrder)
        {
            List<WindowGroup> groups = new List<WindowGroup>();
            Dictionary<string, WindowGroup> byKey =
                new Dictionary<string, WindowGroup>(StringComparer.OrdinalIgnoreCase);

            foreach (WindowEntry entry in entries)
            {
                string key = WindowGroup.KeyFor(entry);
                WindowGroup group;
                if (byKey.TryGetValue(key, out group))
                {
                    group.Windows.Add(entry);
                }
                else
                {
                    group = new WindowGroup(key, entry);
                    string friendly = FriendlyGroupName(entry);
                    if (!String.IsNullOrWhiteSpace(friendly)) group.Name = friendly;
                    byKey[key] = group;
                    groups.Add(group);
                }
            }

            foreach (WindowGroup group in groups)
            {
                group.Windows.Sort(delegate(WindowEntry a, WindowEntry b)
                {
                    int rankA, rankB;
                    if (!zOrder.TryGetValue(a.Handle, out rankA)) rankA = int.MaxValue;
                    if (!zOrder.TryGetValue(b.Handle, out rankB)) rankB = int.MaxValue;
                    return rankA.CompareTo(rankB);
                });
            }

            windowGroups.Clear();
            windowGroups.AddRange(groups);
        }

        // Uses the Dock entry's own display name when the running process matches one, so the
        // preview footer says "微信" instead of an English executable name.
        string FriendlyGroupName(WindowEntry entry)
        {
            foreach (DockItem item in settings.Items)
            {
                if (item == null || item.IsFolder) continue;
                string target = WindowWatcher.ExecutableForPath(item.Path);
                if (target.Length == 0) continue;
                if (!String.IsNullOrEmpty(entry.ProcessPath) &&
                    String.Equals(target, entry.ProcessPath, StringComparison.OrdinalIgnoreCase))
                    return item.Name;
                string processName = Path.GetFileNameWithoutExtension(target);
                if (!String.IsNullOrEmpty(processName) &&
                    String.Equals(processName, entry.ProcessName, StringComparison.OrdinalIgnoreCase))
                    return item.Name;
            }
            return "";
        }

        // The leftmost Dock slot is a launcher button, not a persisted application item.
        Bitmap LauncherIcon()
        {
            if (launcherIcon != null) return launcherIcon;
            launcherIcon = new Bitmap(96, 96, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(launcherIcon))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (SolidBrush brush = new SolidBrush(Color.FromArgb(245, 60, 80, 105)))
                {
                    for (int row = 0; row < 3; row++)
                    {
                        for (int column = 0; column < 3; column++)
                        {
                            RectangleF dot = new RectangleF(23 + column * 25, 23 + row * 25, 12, 12);
                            using (GraphicsPath path = UiStyle.Rounded(dot, 3f)) g.FillPath(brush, path);
                        }
                    }
                }
            }
            return launcherIcon;
        }

        Bitmap PreviewForWindow(WindowEntry entry)
        {
            Bitmap preview;
            if (windowPreviews.TryGetValue(entry.Handle, out preview)) return preview;
            try { preview = BuildWindowPreview(entry, 96); }
            catch { preview = Placeholder(String.IsNullOrEmpty(entry.Title) ? entry.ProcessName : entry.Title); }
            windowPreviews[entry.Handle] = preview;
            previewRefreshedAt[entry.Handle] = Environment.TickCount;
            return preview;
        }

        Bitmap AppIconForWindow(WindowEntry entry)
        {
            string key = !String.IsNullOrEmpty(entry.ProcessPath) ? entry.ProcessPath : entry.ProcessName;
            if (String.IsNullOrEmpty(key)) return null;
            Bitmap icon;
            if (windowAppIcons.TryGetValue(key, out icon)) return icon;
            try { icon = WindowWatcher.GetIcon(entry, 96); }
            catch { icon = null; }
            if (icon != null) windowAppIcons[key] = icon;
            return icon;
        }

        // A taskbar-style preview card: the window itself as the main picture, with the
        // application's own icon in the lower-left corner to say which program it belongs to.
        Bitmap BuildWindowPreview(WindowEntry entry, int size)
        {
            Bitmap canvas = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;

                int margin = Math.Max(1, size / 48);
                Rectangle card = new Rectangle(margin, margin, size - margin * 2, size - margin * 2);
                using (GraphicsPath cardPath = RoundedRect(card, Math.Max(3, size / 9)))
                {
                    using (LinearGradientBrush background = new LinearGradientBrush(card,
                        Color.FromArgb(255, 44, 52, 68), Color.FromArgb(255, 17, 21, 29), 90f))
                        g.FillPath(background, cardPath);

                    Bitmap shot = null;
                    try { shot = WindowWatcher.CapturePreview(entry, card.Width, card.Height); }
                    catch { shot = null; }
                    if (shot != null)
                    {
                        using (shot)
                        {
                            g.SetClip(cardPath);
                            g.DrawImage(shot, card);
                            g.ResetClip();
                        }
                    }
                    else
                    {
                        Bitmap fallback = AppIconForWindow(entry);
                        if (fallback != null)
                        {
                            int iconSize = Math.Max(1, card.Width / 2);
                            g.DrawImage(fallback, new Rectangle(card.X + (card.Width - iconSize) / 2,
                                card.Y + (card.Height - iconSize) / 2, iconSize, iconSize));
                        }
                    }

                    Rectangle sheenArea = new Rectangle(card.Left, card.Top, card.Width,
                        Math.Max(1, card.Height / 3));
                    using (LinearGradientBrush sheen = new LinearGradientBrush(sheenArea,
                        Color.FromArgb(40, 255, 255, 255), Color.FromArgb(0, 255, 255, 255), 90f))
                    {
                        g.SetClip(cardPath);
                        g.FillRectangle(sheen, sheenArea);
                        g.ResetClip();
                    }
                    using (Pen rim = new Pen(Color.FromArgb(120, 255, 255, 255), Math.Max(1f, dpiScale)))
                        g.DrawPath(rim, cardPath);
                }

                Bitmap appIcon = AppIconForWindow(entry);
                if (appIcon != null)
                {
                    int badgeSize = Math.Max(14, (int) Math.Round(size * 0.36f));
                    Rectangle badge = new Rectangle(0, size - badgeSize, badgeSize, badgeSize);
                    using (GraphicsPath badgePath = RoundedRect(badge, Math.Max(3, badgeSize / 4)))
                    {
                        using (SolidBrush badgeBack = new SolidBrush(Color.FromArgb(235, 18, 22, 30)))
                            g.FillPath(badgeBack, badgePath);
                        g.SetClip(badgePath);
                        g.DrawImage(appIcon, new Rectangle(badge.X + 2, badge.Y + 2,
                            Math.Max(1, badge.Width - 4), Math.Max(1, badge.Height - 4)));
                        g.ResetClip();
                        using (Pen badgeRim = new Pen(Color.FromArgb(150, 255, 255, 255),
                            Math.Max(1f, dpiScale)))
                            g.DrawPath(badgeRim, badgePath);
                    }
                }
            }
            return canvas;
        }

        void RefreshWindowPreview(int index)
        {
            if (index < 0 || index >= windowGroups.Count) return;
            WindowEntry entry = windowGroups[index].Representative;
            if (WindowWatcher.IsMinimized(entry) && windowPreviews.ContainsKey(entry.Handle))
                return;   // keep the last good picture when the window goes to the taskbar
            Bitmap fresh;
            try { fresh = BuildWindowPreview(entry, 96); }
            catch { return; }
            Bitmap old;
            if (windowPreviews.TryGetValue(entry.Handle, out old)) old.Dispose();
            windowPreviews[entry.Handle] = fresh;
            previewRefreshedAt[entry.Handle] = Environment.TickCount;
        }


        void RefreshNextWindowPreview()
        {
            if (!settings.ShowWindows || windowGroups.Count == 0) return;
            int now = Environment.TickCount;
            if (unchecked(now - lastPreviewRefresh) < 1600) return;
            lastPreviewRefresh = now;

            int index = previewRefreshCursor % windowGroups.Count;
            previewRefreshCursor++;
            WindowEntry entry = windowGroups[index].Representative;
            if (WindowWatcher.IsMinimized(entry)) return;   // keep the last good picture
            RefreshWindowPreview(index);
            Render();
        }

        string SlotName(int index)
        {
            if (index == 0) return "全部桌面应用";
            if (index <= settings.Items.Count)
            {
                string name = settings.Items[index - 1].Name;
                if (String.IsNullOrWhiteSpace(name)) name = DockStore.DisplayName(settings.Items[index - 1].Path);
                return name;
            }
            int windowIndex = index - settings.Items.Count - 1;
            if (windowIndex >= 0 && windowIndex < windowGroups.Count)
            {
                WindowGroup group = windowGroups[windowIndex];
                string name = String.IsNullOrWhiteSpace(group.Name) ? group.ProcessName : group.Name;
                if (group.Windows.Count > 1) name += " · " + group.Windows.Count + " 个窗口";
                return name;
            }
            return "";
        }

        void RebuildCache()
        {
            foreach (Bitmap bitmap in iconCache) bitmap.Dispose();
            foreach (Bitmap bitmap in reflectionCache) bitmap.Dispose();
            iconCache.Clear();
            reflectionCache.Clear();
            iconByPath.Clear();
            reflectionByPath.Clear();

            foreach (DockItem item in settings.Items)
            {
                Bitmap icon = null;
                try { icon = ShellIcons.Get(item, 96); }
                catch { }
                if (icon == null) icon = Placeholder(item.Name);
                iconCache.Add(icon);
                iconByPath[item.Path] = icon;

                if (settings.ShowReflection)
                {
                    Bitmap reflection = MakeReflection(icon);
                    reflectionCache.Add(reflection);
                    reflectionByPath[item.Path] = reflection;
                }
            }
        }

        void RebuildReflections()
        {
            foreach (Bitmap bitmap in reflectionCache) bitmap.Dispose();
            reflectionCache.Clear();
            reflectionByPath.Clear();
            if (!settings.ShowReflection) return;

            foreach (DockItem item in settings.Items)
            {
                Bitmap icon;
                if (!iconByPath.TryGetValue(item.Path, out icon)) continue;
                Bitmap reflection = MakeReflection(icon);
                reflectionCache.Add(reflection);
                reflectionByPath[item.Path] = reflection;
            }
        }

        Bitmap Placeholder(string name)
        {
            Bitmap bitmap = new Bitmap(96, 96, PixelFormat.Format32bppArgb);
            Color[] palette = new Color[]
            {
                Color.FromArgb(38, 166, 154), Color.FromArgb(94, 114, 235),
                Color.FromArgb(235, 126, 67), Color.FromArgb(214, 87, 132),
                Color.FromArgb(63, 139, 216), Color.FromArgb(122, 106, 216)
            };
            int hash = 0;
            foreach (char c in name) hash = unchecked(hash * 31 + c);
            Color accent = palette[Math.Abs(hash) % palette.Length];

            using (Graphics g = Graphics.FromImage(bitmap))
            using (GraphicsPath path = RoundedRect(new Rectangle(8, 8, 80, 80), 19))
            using (LinearGradientBrush brush = new LinearGradientBrush(
                new Rectangle(8, 8, 80, 80), accent, ControlPaint.Dark(accent, 0.24f), 90f))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.FillPath(brush, path);
                using (Font font = new Font("Microsoft YaHei UI", 34f, FontStyle.Bold, GraphicsUnit.Pixel))
                using (StringFormat format = new StringFormat())
                {
                    format.Alignment = StringAlignment.Center;
                    format.LineAlignment = StringAlignment.Center;
                    string initial = String.IsNullOrEmpty(name) ? "?" : name.Substring(0, 1).ToUpperInvariant();
                    g.DrawString(initial, font, Brushes.White, new RectangleF(8, 8, 80, 80), format);
                }
            }
            return bitmap;
        }

        Bitmap MakeReflection(Bitmap source)
        {
            int height = Math.Max(1, source.Height / 3);
            Bitmap reflection = new Bitmap(source.Width, height, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(reflection))
            using (Bitmap flipped = new Bitmap(source))
            {
                g.Clear(Color.Transparent);
                flipped.RotateFlip(RotateFlipType.RotateNoneFlipY);
                g.DrawImage(flipped, new Rectangle(0, 0, source.Width, height),
                    new Rectangle(0, 0, source.Width, height), GraphicsUnit.Pixel);
            }

            for (int y = 0; y < height; y++)
            {
                float fade = 0.34f * (1f - (float) y / height);
                for (int x = 0; x < reflection.Width; x++)
                {
                    Color color = reflection.GetPixel(x, y);
                    reflection.SetPixel(x, y, Color.FromArgb((int) Math.Round(color.A * fade), color.R, color.G, color.B));
                }
            }
            return reflection;
        }

        // Works out where the fixed items end, where the folder group begins and how many open
        // windows are appended. A divider only exists between two groups that are both present.
        // Slot 0 is the launcher button; configured items start at slot 1, followed by window groups.
        // Dividers are likewise expressed in slot coordinates.
        void UpdateGroupLayout()
        {
            int firstFolder = -1;
            bool hasApp = false;
            for (int i = 0; i < settings.Items.Count; i++)
            {
                if (settings.Items[i].IsFolder)
                {
                    if (firstFolder < 0) firstFolder = i;
                }
                else hasApp = true;
            }

            folderStart = (hasApp && firstFolder > 0) ? firstFolder + 1 : -1;
            windowCount = settings.ShowWindows ? windowGroups.Count : 0;
            dividerSlots.Clear();
            if (settings.Items.Count > 0 || windowCount > 0) dividerSlots.Add(1);
            if (folderStart > 1) dividerSlots.Add(folderStart);
            if (windowCount > 0 && settings.Items.Count > 0)
                dividerSlots.Add(settings.Items.Count + 1);
            separatorGap = dividerSlots.Count > 0 ? S(18) : 0;
        }

        bool IsVertical
        {
            get { return settings.DockSide == 1 || settings.DockSide == 2; }
        }

        int SlotCount
        {
            get { return 1 + settings.Items.Count + windowCount; }
        }

        int DividerCount
        {
            get { return dividerSlots.Count; }
        }

        int GapBefore(int index)
        {
            int count = 0;
            foreach (int divider in dividerSlots)
                if (index >= divider) count++;
            return count * separatorGap;
        }

        int ItemLeft(int startX, int index)
        {
            return startX + index * slotWidth + GapBefore(index);
        }

        int ItemTop(int startY, int index)
        {
            return startY + index * slotHeight + GapBefore(index);
        }

        // Measures the plate for the current orientation and fills in the shared layout fields.
        void LayoutDock(out int width, out int height)
        {
            UpdateGroupLayout();
            int icon = S(settings.IconSize);
            int wantedSlot = S(settings.IconSize + settings.Spacing);
            int count = SlotCount;
            int totalGap = DividerCount * separatorGap;
            Rectangle screen = Screen.PrimaryScreen.Bounds;
            labelHeight = S(30);

            if (IsVertical)
            {
                contentPad = S(14);
                int available = screen.Height - S(24) - labelHeight - contentPad * 2 - totalGap;
                slotHeight = count > 0
                    ? Math.Min(wantedSlot, Math.Max(S(26), available / count))
                    : wantedSlot;
                slotWidth = 0;
                width = Math.Max(S(96), icon + contentPad * 2);
                height = labelHeight + contentPad * 2 + count * slotHeight + totalGap + ShadowHeight();
                iconBaseX = (width - icon) / 2;
                iconBaseY = 0;
                contentStart = labelHeight + contentPad;
            }
            else
            {
                contentPad = S(18);
                int desiredWidth = Math.Max(S(250), count * wantedSlot + contentPad * 2 + totalGap);
                width = Math.Min(desiredWidth, screen.Width - S(24));
                slotWidth = count > 0
                    ? Math.Min(wantedSlot, Math.Max(S(26), (width - contentPad * 2 - totalGap) / count))
                    : wantedSlot;
                slotHeight = 0;
                int hoverRoom = S((int) Math.Ceiling(settings.IconSize * 0.14)) + S(6);
                iconBaseY = labelHeight + hoverRoom;
                int reflectionHeight = settings.ShowReflection ? icon / 3 : 0;
                height = iconBaseY + icon + reflectionHeight + S(12) + ShadowHeight();
                iconBaseX = 0;
                contentStart = 0;
            }
        }

        void ApplyBounds(int left, int top, int width, int height, Rectangle screen)
        {
            // A saved position can fall outside the screen after a resolution change: keep the
            // whole plate reachable instead of letting it drift off somewhere the user can't grab.
            left = Math.Max(screen.Left, Math.Min(left, screen.Right - width));
            top = Math.Max(screen.Top, Math.Min(top, screen.Bottom - height));
            windowLeft = left;
            windowTop = top;
            settings.DockX = left;
            settings.DockY = top;
            Bounds = new Rectangle(left, top, width, height);

            if (scales.Length != SlotCount)
            {
                float[] next = new float[SlotCount];
                for (int i = 0; i < next.Length; i++)
                    next[i] = i < scales.Length ? scales[i] : 1f;
                scales = next;
            }
        }

        void ApplyGeometry()
        {
            if (IsDisposed) return;
            HideWindowPreview();

            int width, height;
            LayoutDock(out width, out height);
            Rectangle screen = Screen.PrimaryScreen.Bounds;
            int left, top;

            if (settings.DockSide == 1)
            {
                left = screen.Left + S(6);
                top = settings.CustomPosition ? settings.DockY : screen.Top + (screen.Height - height) / 2;
            }
            else if (settings.DockSide == 2)
            {
                left = screen.Right - width - S(6);
                top = settings.CustomPosition ? settings.DockY : screen.Top + (screen.Height - height) / 2;
            }
            else if (settings.CustomPosition)
            {
                // The saved corner is a screen pixel position captured straight from the drag, so
                // it is applied as-is instead of going through another DPI scaling step.
                left = settings.DockX;
                top = settings.DockY;
            }
            else
            {
                int margin = taskbarVisible
                    ? Math.Max(S(50), screen.Bottom - Screen.PrimaryScreen.WorkingArea.Bottom + S(8))
                    : S(14);
                left = screen.Left + (screen.Width - width) / 2;
                top = screen.Bottom - margin - height;
            }

            ApplyBounds(left, top, width, height, screen);
            Core.DockMoved();            // the spectrum follows the Dock
        }

        // Re-lays the plate around a point while the user drags it across an orientation boundary.
        void ApplyGeometryAround(Point anchor)
        {
            if (IsDisposed) return;

            int width, height;
            LayoutDock(out width, out height);
            Rectangle screen = Screen.PrimaryScreen.Bounds;
            int left, top;
            if (settings.DockSide == 1)
            {
                left = screen.Left + S(6);
                top = anchor.Y - height / 2;
            }
            else if (settings.DockSide == 2)
            {
                left = screen.Right - width - S(6);
                top = anchor.Y - height / 2;
            }
            else
            {
                left = anchor.X - width / 2;
                top = anchor.Y - height / 2;
            }

            ApplyBounds(left, top, width, height, screen);
            Core.DockMoved();
        }

        // The left and right thirds of the screen turn the Dock upright; the middle third keeps
        // it flat. This means a normal sideways drag is enough, no need to reach the screen rim.
        int SideForPoint(Point point)
        {
            Rectangle screen = Screen.PrimaryScreen.Bounds;
            int zone = Math.Max(S(120), screen.Width / 3);
            if (point.X <= screen.Left + zone) return 1;
            if (point.X >= screen.Right - zone) return 2;
            return 0;
        }

        int HitTest(Point point)
        {
            int count = SlotCount;
            if (count == 0 || point.Y < labelHeight) return -1;
            int iconSize = S(settings.IconSize);

            if (IsVertical)
            {
                // Only the icon column counts as an item; the side rims and gaps stay grab handles.
                if (point.X < iconBaseX - S(2) || point.X >= iconBaseX + iconSize + S(2)) return -1;
                for (int i = 0; i < count; i++)
                {
                    int top = ItemTop(contentStart, i);
                    if (point.Y >= top && point.Y < top + slotHeight) return i;
                }
                return -1;
            }

            // Keep the top label strip and the bottom rim free so they can drag the whole Dock.
            int reflection = settings.ShowReflection ? iconSize / 3 : 0;
            if (point.Y < iconBaseY - S(2) ||
                point.Y > iconBaseY + iconSize + reflection + S(2)) return -1;
            int startX = (Width - (slotWidth * count + DividerCount * separatorGap)) / 2;
            for (int i = 0; i < count; i++)
            {
                int left = ItemLeft(startX, i);
                if (point.X >= left && point.X < left + slotWidth) return i;
            }
            return -1;
        }

        void SetHover(int index)
        {
            if (hovered == index) return;
            hovered = index;
            if (index > settings.Items.Count && index < SlotCount)
            {
                int groupIndex = index - settings.Items.Count - 1;
                if (groupIndex != hoveredGroupIndex)
                {
                    hoveredGroupIndex = groupIndex;
                    hoverGroupSince = Environment.TickCount;
                }
                // Do not synchronously capture PrintWindow here: hovering must never wait on
                // another process. RefreshWindowsIfDue refreshes cached cards after pointer exit.
            }
            else
            {
                hoveredGroupIndex = -1;
            }
            Cursor = moving || moveMode ? Cursors.SizeAll : (index >= 0 ? Cursors.Hand : Cursors.Default);
            if (!animator.Enabled) animator.Start();
        }

        void HideWindowPreview()
        {
            previewOutsideSince = 0;
            if (windowPreviewForm == null) return;
            WindowPreviewForm old = windowPreviewForm;
            windowPreviewForm = null;
            try
            {
                if (!old.IsDisposed) old.Hide();
                old.Dispose();
            }
            catch { }
        }

        bool PointerButtonDown()
        {
            return (GetAsyncKeyState(0x01) & 0x8000) != 0 ||
                   (GetAsyncKeyState(0x02) & 0x8000) != 0;
        }

        // Hovering a task group opens a flyout of window fallbackIcons. The flyout follows the
        // pointer into its own bounds and closes as soon as the pointer leaves both the Dock and
        // the flyout, or the user clicks anywhere outside it.
        void UpdateWindowPreview()
        {
            if (!watchWindows || IsDisposed) return;
            if (pressed >= 0 || dragging || moving || moveMode)
            {
                HideWindowPreview();
                return;
            }
            if (windowPreviewForm != null && windowPreviewForm.IsDisposed)
                windowPreviewForm = null;
            if (!desktopActive || windowGroups.Count == 0)
            {
                HideWindowPreview();
                return;
            }

            Point cursor = Cursor.Position;
            bool inPopup = windowPreviewForm != null && windowPreviewForm.Visible &&
                           windowPreviewForm.Bounds.Contains(cursor);
            bool inDock = Bounds.Contains(cursor);
            if (!inPopup && !inDock)
            {
                if (windowPreviewForm != null)
                {
                    if (previewOutsideSince == 0) previewOutsideSince = Environment.TickCount;
                    if (PointerButtonDown() ||
                        unchecked(Environment.TickCount - previewOutsideSince) > 500)
                        HideWindowPreview();
                }
                return;
            }
            previewOutsideSince = 0;

            if (inPopup) return;
            // The transparent label strip is part of the bridge between the Dock icon and the
            // flyout. Do not collapse the preview while the pointer crosses that strip.
            if (hovered < 0 && windowPreviewForm != null) return;
            if (hoveredGroupIndex < 0 || hoveredGroupIndex >= windowGroups.Count)
            {
                HideWindowPreview();
                return;
            }

            WindowGroup group = windowGroups[hoveredGroupIndex];
            if (windowPreviewForm != null && windowPreviewForm.GroupKey == group.Key) return;
            if (unchecked(Environment.TickCount - hoverGroupSince) < 320) return;
            ShowWindowPreview(group);
        }

        void ShowWindowPreview(WindowGroup group)
        {
            HideWindowPreview();
            Rectangle screen = Screen.PrimaryScreen.WorkingArea;
            string title = String.IsNullOrWhiteSpace(group.Name) ? group.ProcessName : group.Name;
            WindowPreviewForm popup = new WindowPreviewForm(group.Key, title, group.Windows,
                screen.Width - S(120));

            int index = 1 + settings.Items.Count + hoveredGroupIndex;
            int count = SlotCount;
            int totalGap = DividerCount * separatorGap;
            int left, top;
            if (IsVertical)
            {
                int slotTop = ItemTop(contentStart, index);
                int centerY = Bounds.Top + slotTop + slotHeight / 2;
                left = settings.DockSide == 1
                    ? Bounds.Right + S(2) : Bounds.Left - popup.Width - S(2);
                top = centerY - popup.Height / 2;
            }
            else
            {
                int startX = (Width - (slotWidth * count + totalGap)) / 2;
                int centerX = Bounds.Left + ItemLeft(startX, index) + slotWidth / 2;
                left = centerX - popup.Width / 2;
                // Anchor to the glass plate, not to the invisible top label strip: the flyout
                // bottom sits only 2 px above the plate so the pointer can cross into it naturally.
                top = Bounds.Top + labelHeight - popup.Height - S(2);
                if (top < screen.Top + S(8)) top = Bounds.Bottom + S(4);
            }

            left = Math.Max(screen.Left + S(8), Math.Min(left, screen.Right - popup.Width - S(8)));
            top = Math.Max(screen.Top + S(8), Math.Min(top, screen.Bottom - popup.Height - S(8)));
            popup.Location = new Point(left, top);
            popup.Show(this);
            windowPreviewForm = popup;
            previewOutsideSince = 0;
        }

        // The desk is the only foreground the Dock may react to. Any application in front turns
        // it into wallpaper: visually covered by that window and click-through everywhere else.
        bool IsDesktopForeground(IntPtr foreground)
        {
            if (foreground == IntPtr.Zero || foreground == Handle) return true;

            StringBuilder name = new StringBuilder(64);
            if (GetClassName(foreground, name, name.Capacity) == 0) return true;
            string cls = name.ToString();
            return cls == "Progman" || cls == "WorkerW" ||
                   cls == "Shell_TrayWnd" || cls == "Shell_SecondaryTrayWnd";
        }

        void UpdateDesktopLayer()
        {
            if (!IsHandleCreated || IsDisposed) return;

            IntPtr foreground = GetForegroundWindow();
            bool desktop = IsDesktopForeground(foreground);
            if (desktop == desktopActive && foreground == lastForeground) return;
            bool returningToDesk = desktop && !desktopActive;
            desktopActive = desktop;
            lastForeground = foreground;
            if (returningToDesk) lastWindowScan = 0;   // refresh the task list immediately

            // An application owns the foreground: even the part of the Dock that peeks out from
            // under a small window must not react until the user is back on the desk.
            int style = GetWindowLong(Handle, GWL_EXSTYLE);
            int wanted = desktop ? (style & ~WS_EX_TRANSPARENT) : (style | WS_EX_TRANSPARENT);
            if (style != wanted) SetWindowLong(Handle, GWL_EXSTYLE, wanted);

            // Always sit above the wallpaper but below every normal app window. Clicking the desk
            // must not promote the Dock over windows that are still open behind it.
            Core.PlaceAtDesktopLayer(Handle);
            if (!desktop)
            {
                HideWindowPreview();
                SetHover(-1);
            }
        }

        void PollHover()
        {
            if (!Visible || dragging || moving || moveMode || IsDisposed) return;
            if (!desktopActive)
            {
                SetHover(-1);
                return;
            }
            Point point = PointToClient(Cursor.Position);
            SetHover(ClientRectangle.Contains(point) ? HitTest(point) : -1);
        }

        void Animate()
        {
            bool animating = false;
            if (reveal < 1f)
            {
                reveal += (1f - reveal) * 0.22f;
                if (reveal > 0.995f) reveal = 1f; else animating = true;
            }
            for (int i = 0; i < scales.Length; i++)
            {
                float target = 1f;
                if (hovered >= 0 && !dragging && !this.moving)
                {
                    if (i == hovered) target = i == pressed ? 1.12f : 1.28f;
                    else if (Math.Abs(i - hovered) == 1) target = 1.08f;
                }
                float difference = target - scales[i];
                if (Math.Abs(difference) < 0.004f) scales[i] = target;
                else
                {
                    scales[i] += difference * 0.30f;
                    animating = true;
                }
            }
            Render();
            if (!animating) animator.Stop();
        }

        void Render()
        {
            if (!IsHandleCreated || IsDisposed) return;
            using (Bitmap surface = RenderSurface()) PushLayered(surface);
        }

        Bitmap RenderSurface()
        {
            Bitmap surface = new Bitmap(Math.Max(1, Width), Math.Max(1, Height), PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(surface))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
                DrawDock(g, surface.Size);
            }
            return surface;
        }

        // Draws the Dock as it would look with one icon under the pointer, without showing a window.
        internal Bitmap RenderToBitmap(int hoverIndex, float hoverScale)
        {
            int before = hovered;
            hovered = hoverIndex;
            if (hoverIndex >= 0 && hoverIndex < scales.Length) scales[hoverIndex] = hoverScale;
            try { return RenderSurface(); }
            finally
            {
                hovered = before;
                if (hoverIndex >= 0 && hoverIndex < scales.Length) scales[hoverIndex] = 1f;
            }
        }

        int ShadowHeight()
        {
            return S(12);            // room under the plate for the soft drop shadow
        }

        // One 29 %-opacity divider centered in the gap that precedes the given slot index.
        void DrawGroupDivider(Graphics g, int index, int startX, int iconSize)
        {
            int dividerAlpha = (int) Math.Round(255 * 0.29);   // 29 % fixed
            int gapCenter = separatorGap / 2;
            if (dividerAlpha <= 0) return;

            if (IsVertical)
            {
                int lineY = contentStart + index * slotHeight + GapBefore(index) - gapCenter;
                int lineLeft = iconBaseX - S(4);
                int lineRight = iconBaseX + iconSize + S(4);
                if (lineRight <= lineLeft) return;
                using (Pen glow = new Pen(Color.FromArgb(dividerAlpha / 4, 255, 255, 255),
                    Math.Max(3f, dpiScale * 3f)))
                    g.DrawLine(glow, lineLeft, lineY, lineRight, lineY);
                using (Pen line = new Pen(Color.FromArgb(dividerAlpha, 255, 255, 255),
                    Math.Max(1f, dpiScale)))
                    g.DrawLine(line, lineLeft, lineY, lineRight, lineY);
            }
            else
            {
                int lineX = startX + index * slotWidth + GapBefore(index) - gapCenter;
                int lineTop = iconBaseY + S(5);
                int lineBottom = iconBaseY + iconSize - S(5);
                if (lineBottom <= lineTop) return;
                using (Pen glow = new Pen(Color.FromArgb(dividerAlpha / 4, 255, 255, 255),
                    Math.Max(3f, dpiScale * 3f)))
                    g.DrawLine(glow, lineX, lineTop, lineX, lineBottom);
                using (Pen line = new Pen(Color.FromArgb(dividerAlpha, 255, 255, 255),
                    Math.Max(1f, dpiScale)))
                    g.DrawLine(line, lineX, lineTop, lineX, lineBottom);
            }
        }

        // Two offset card edges behind the front preview make a multi-window group read as
        // a stack, the way several taskbar windows fold into one button.
        void DrawStackedGroupBack(Graphics g, int x, int y, int width, int height)
        {
            int offset = Math.Max(1, S(4));
            for (int layer = 2; layer >= 1; layer--)
            {
                Rectangle rect = new Rectangle(x + offset * layer, y - offset * layer, width, height);
                int alpha = layer == 2 ? 85 : 140;
                using (GraphicsPath path = RoundedRect(rect, Math.Max(3, S(10))))
                {
                    using (SolidBrush fill = new SolidBrush(Color.FromArgb(alpha, 34, 40, 54)))
                        g.FillPath(fill, path);
                    using (Pen rim = new Pen(Color.FromArgb(layer == 2 ? 55 : 95, 255, 255, 255),
                        Math.Max(1f, dpiScale)))
                        g.DrawPath(rim, path);
                }
            }
        }

        void DrawGroupCountBadge(Graphics g, int x, int y, int width, int height, int count)
        {
            string text = count > 9 ? "9+" : count.ToString();
            int badge = Math.Max(S(15), width / 4);
            Rectangle rect = new Rectangle(x + width - badge + S(2), y - S(3), badge, badge);
            using (GraphicsPath path = RoundedRect(rect, badge / 2))
            {
                using (SolidBrush fill = new SolidBrush(Color.FromArgb(240, 235, 240, 250)))
                    g.FillPath(fill, path);
                using (Pen rim = new Pen(Color.FromArgb(200, 255, 255, 255), Math.Max(1f, dpiScale)))
                    g.DrawPath(rim, path);
            }
            using (Font font = new Font("Microsoft YaHei UI", Math.Max(6f, badge * 0.56f),
                FontStyle.Bold, GraphicsUnit.Pixel))
            using (StringFormat format = new StringFormat())
            {
                format.Alignment = StringAlignment.Center;
                format.LineAlignment = StringAlignment.Center;
                using (SolidBrush ink = new SolidBrush(Color.FromArgb(255, 26, 32, 44)))
                    g.DrawString(text, font, ink, rect, format);
            }
        }

        void DrawDock(Graphics g, Size surface)
        {
            // The label strip sits above the glass plate and is normally transparent, yet it is
            // the Dock's grab handle. Layered windows hit-test per pixel, so an alpha=1 fill keeps
            // that strip clickable without being visible.
            using (SolidBrush handle = new SolidBrush(Color.FromArgb(1, 0, 0, 0)))
                g.FillRectangle(handle, 0, 0, Width, labelHeight);

            int top = labelHeight;
            Rectangle glass = new Rectangle(S(8), top, Width - S(16), Height - top - S(2) - ShadowHeight());
            if (glass.Width <= 2 || glass.Height <= 2) return;
            UiStyle.DrawIslandPlate(g, glass, settings.BackgroundOpacity, dpiScale);

            if (settings.Items.Count == 0 && windowCount == 0)
            {
                using (Font font = new Font("Microsoft YaHei UI", 9f, FontStyle.Regular, GraphicsUnit.Point))
                using (StringFormat format = new StringFormat())
                {
                    format.Alignment = StringAlignment.Center;
                    format.LineAlignment = StringAlignment.Center;
                    g.DrawString("右键添加软件，或把快捷方式拖到这里", font,
                        new SolidBrush(Color.FromArgb(205, 235, 240, 250)), glass, format);
                }
                return;
            }

            int count = SlotCount;
            int totalGap = DividerCount * separatorGap;
            int startX = IsVertical ? 0 : (Width - (slotWidth * count + totalGap)) / 2;
            int iconSize = S(settings.IconSize);

            // Thin glass dividers keep the launcher, apps, folders and the open-window group apart.
            // Their opacity is fixed at 29 %, independent of the background opacity.
            foreach (int divider in dividerSlots) DrawGroupDivider(g, divider, startX, iconSize);

            for (int i = 0; i < count; i++)
            {
                DockItem item = i > 0 && i <= settings.Items.Count ? settings.Items[i - 1] : null;
                WindowGroup group = null;
                Bitmap icon;
                if (i == 0)
                {
                    icon = LauncherIcon();
                }
                else if (item != null)
                {
                    if (!iconByPath.TryGetValue(item.Path, out icon) || icon == null) continue;
                }
                else
                {
                    group = windowGroups[i - settings.Items.Count - 1];
                    if (group == null || group.Windows.Count == 0) continue;
                    icon = PreviewForWindow(group.Representative);
                    if (icon == null) continue;
                }

                float scale = i < scales.Length ? scales[i] : 1f;
                int drawWidth = Math.Max(1, (int) Math.Round(iconSize * scale));
                int drawHeight = Math.Max(1, (int) Math.Round(iconSize * scale));
                int centerX, x, y;
                if (IsVertical)
                {
                    centerX = Width / 2;
                    y = ItemTop(contentStart, i) + (slotHeight - drawHeight) / 2;
                    x = centerX - drawWidth / 2;
                }
                else
                {
                    centerX = ItemLeft(startX, i) + slotWidth / 2;
                    x = centerX - drawWidth / 2;
                    // Magnified icons also rise a little, the way a macOS Dock lifts under the pointer.
                    int lift = (int) Math.Round(S(7) * (scale - 1f) / 0.28f);
                    y = iconBaseY + (iconSize - drawHeight) / 2 - lift;
                }

                if (i == hovered && !dragging)
                {
                    Rectangle glow = new Rectangle(centerX - drawWidth / 2 - S(5), y - S(5),
                        drawWidth + S(10), drawHeight + S(10));
                    using (GraphicsPath glowPath = RoundedRect(glow, S(13)))
                    using (LinearGradientBrush glowBrush = new LinearGradientBrush(glow,
                        Color.FromArgb(26, 255, 255, 255), Color.FromArgb(6, 255, 255, 255), 90f))
                        g.FillPath(glowBrush, glowPath);
                }

                if (group != null && group.Windows.Count > 1)
                    DrawStackedGroupBack(g, x, y, drawWidth, drawHeight);

                Bitmap reflection = null;
                bool drawReflection = item != null && !IsVertical && settings.ShowReflection &&
                    reflectionByPath.TryGetValue(item.Path, out reflection);
                if (drawReflection)
                {
                    int reflectionHeight = Math.Max(1, drawHeight / 3);
                    int reflectionY = y + drawHeight + S(2);
                    if (reflectionY + reflectionHeight <= Height)
                        g.DrawImage(reflection, new Rectangle(x, reflectionY, drawWidth, reflectionHeight));
                }
                else
                {
                    // No reflection to anchor it, so give the icon a soft contact shadow instead.
                    RectangleF contact = new RectangleF(centerX - drawWidth * 0.36f, y + drawHeight - S(3),
                        drawWidth * 0.72f, S(7));
                    using (GraphicsPath oval = new GraphicsPath())
                    {
                        oval.AddEllipse(contact);
                        using (PathGradientBrush soft = new PathGradientBrush(oval))
                        {
                            soft.CenterColor = Color.FromArgb(76, 0, 0, 0);
                            soft.SurroundColors = new Color[] { Color.FromArgb(0, 0, 0, 0) };
                            g.FillPath(soft, oval);
                        }
                    }
                }

                g.DrawImage(icon, new Rectangle(x, y, drawWidth, drawHeight));
                if (group != null && group.Windows.Count > 1)
                    DrawGroupCountBadge(g, x, y, drawWidth, drawHeight, group.Windows.Count);
            }

            if (hovered >= 0 && hovered < count)
            {
                string name = SlotName(hovered);
                using (Font font = new Font("Microsoft YaHei UI", 9f, FontStyle.Regular, GraphicsUnit.Point))
                using (StringFormat format = new StringFormat())
                using (StringFormat measure = new StringFormat())
                {
                    format.Alignment = StringAlignment.Center;
                    format.LineAlignment = StringAlignment.Center;
                    format.Trimming = StringTrimming.EllipsisCharacter;
                    format.FormatFlags = StringFormatFlags.NoWrap;
                    measure.FormatFlags = StringFormatFlags.NoWrap;
                    float width = Math.Min(Width - S(16), Math.Max(S(88), g.MeasureString(name, font, 1000, measure).Width + S(22)));
                    // The label travels with the icon under the pointer instead of sitting in the middle.
                    float anchor = IsVertical ? Width / 2f : ItemLeft(startX, hovered) + slotWidth / 2f;
                    float pillX = Math.Max(S(8), Math.Min(Width - S(8) - width, anchor - width / 2f));
                    RectangleF pill = new RectangleF(pillX, S(2), width, labelHeight - S(6));
                    using (GraphicsPath path = UiStyle.Rounded(pill, S(10)))
                    using (LinearGradientBrush fill = new LinearGradientBrush(pill,
                        Color.FromArgb(224, 26, 32, 44), Color.FromArgb(224, 12, 15, 22), 90f))
                    using (Pen border = new Pen(Color.FromArgb(60, 255, 255, 255), Math.Max(1f, dpiScale)))
                    {
                        g.FillPath(fill, path);
                        g.DrawPath(border, path);
                        g.DrawString(name, font, new SolidBrush(Color.FromArgb(255, 244, 247, 252)), pill, format);
                    }
                }
            }

            // While the Dock is being repositioned the label strip shows what to do; it doubles as
            // the grab handle, so the hint appears exactly where the user is holding the plate.
            if (moveMode || moving)
            {
                string tip = moving ? "松开鼠标放置 Dock" : "拖动 Dock 到任意位置";
                using (Font font = new Font("Microsoft YaHei UI", 9f, FontStyle.Regular, GraphicsUnit.Point))
                using (StringFormat format = new StringFormat())
                using (StringFormat measure = new StringFormat())
                {
                    format.Alignment = StringAlignment.Center;
                    format.LineAlignment = StringAlignment.Center;
                    format.FormatFlags = StringFormatFlags.NoWrap;
                    measure.FormatFlags = StringFormatFlags.NoWrap;
                    float width = Math.Min(Width - S(16), Math.Max(S(120), g.MeasureString(tip, font, 1000, measure).Width + S(22)));
                    RectangleF pill = new RectangleF((Width - width) / 2f, S(2), width, labelHeight - S(6));
                    using (GraphicsPath path = UiStyle.Rounded(pill, S(10)))
                    using (LinearGradientBrush fill = new LinearGradientBrush(pill,
                        Color.FromArgb(232, 28, 34, 46), Color.FromArgb(232, 14, 18, 26), 90f))
                    using (Pen border = new Pen(Color.FromArgb(88, 128, 168, 255), Math.Max(1f, dpiScale)))
                    {
                        g.FillPath(fill, path);
                        g.DrawPath(border, path);
                        g.DrawString(tip, font, new SolidBrush(Color.FromArgb(255, 244, 247, 252)), pill, format);
                    }
                }
            }
        }

        void PushLayered(Bitmap surface)
        {
            PremultiplyAlpha(surface);
            IntPtr screenDc = GetDC(IntPtr.Zero);
            IntPtr memoryDc = CreateCompatibleDC(screenDc);
            IntPtr hBitmap = surface.GetHbitmap(Color.FromArgb(0));
            IntPtr previous = SelectObject(memoryDc, hBitmap);
            try
            {
                POINT destination = new POINT();
                // Always measure the slide-in from the stable base position: using the window's
                // live Left/Top would feed the previous frame's offset back into the next one and
                // leave the plate permanently a few pixels below where it belongs.
                destination.x = windowLeft;
                destination.y = windowTop + (int) Math.Round((1f - reveal) * S(18));
                SIZE size = new SIZE();
                size.cx = surface.Width;
                size.cy = surface.Height;
                POINT source = new POINT();
                BLENDFUNCTION blend = new BLENDFUNCTION();
                blend.BlendOp = 0;
                blend.SourceConstantAlpha = (byte) Math.Round(255 * reveal);
                blend.AlphaFormat = AC_SRC_ALPHA;
                UpdateLayeredWindow(Handle, screenDc, ref destination, ref size, memoryDc,
                    ref source, 0, ref blend, ULW_ALPHA);
            }
            finally
            {
                SelectObject(memoryDc, previous);
                DeleteObject(hBitmap);
                DeleteDC(memoryDc);
                ReleaseDC(IntPtr.Zero, screenDc);
            }
        }

        // UpdateLayeredWindow expects premultiplied colours, while GDI+ draws straight alpha.
        // Converting here keeps the translucent glass bright instead of producing dark fringes.
        internal static void PremultiplyAlpha(Bitmap surface)
        {
            BitmapData data = surface.LockBits(new Rectangle(0, 0, surface.Width, surface.Height),
                ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try
            {
                int[] pixels = new int[Math.Abs(data.Stride) * surface.Height / 4];
                Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);
                for (int i = 0; i < pixels.Length; i++)
                {
                    int p = pixels[i];
                    int a = (p >> 24) & 255;
                    if (a == 255) continue;
                    if (a == 0) { pixels[i] = 0; continue; }
                    int r = ((p >> 16) & 255) * a / 255;
                    int g = ((p >> 8) & 255) * a / 255;
                    int b = (p & 255) * a / 255;
                    pixels[i] = (a << 24) | (r << 16) | (g << 8) | b;
                }
                Marshal.Copy(pixels, 0, data.Scan0, pixels.Length);
            }
            finally { surface.UnlockBits(data); }
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            // The layered bitmap supplies every visible pixel; never erase the HWND to black.
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            if (!IsHandleCreated) return;
            Render();
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (!desktopActive) return;
            if (e.Button == MouseButtons.Left)
            {
                HideWindowPreview();
                pressed = HitTest(e.Location);
                pressPoint = e.Location;
                dragging = false;

                // Any empty spot on the plate is a handle for the whole Dock; in move mode even
                // the icons drag the window so a full Dock can still be repositioned.
                movePending = moveMode || pressed < 0;
                if (movePending)
                {
                    pressed = -1;
                    moveStart = Cursor.Position;
                    moveStartBounds = Bounds;
                }
                SetHover(pressed);
                if (!movePending) animator.Start();  // the pressed icon eases down to 1.12 while held
            }
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            if (!desktopActive) return;

            if (moveMode && !moving) Cursor = Cursors.SizeAll;

            if (movePending && (e.Button & MouseButtons.Left) == MouseButtons.Left)
            {
                Point cursor = Cursor.Position;
                if (!moving &&
                    (Math.Abs(cursor.X - moveStart.X) > SystemInformation.DragSize.Width / 2 ||
                     Math.Abs(cursor.Y - moveStart.Y) > SystemInformation.DragSize.Height / 2))
                {
                    moving = true;
                    SetHover(-1);
                    Cursor = Cursors.SizeAll;
                    Render();
                }

                if (moving)
                {
                    // Crossing into the left or right fifth of the screen flips the plate upright
                    // (and back again when it returns to the middle) while the drag is still going.
                    int side = settings.DockOrientation == 0 ? SideForPoint(cursor) : settings.DockSide;
                    if (side != settings.DockSide)
                    {
                        settings.DockSide = side;
                        ApplyGeometryAround(cursor);
                        moveStart = cursor;
                        moveStartBounds = Bounds;
                        Render();
                        return;
                    }

                    Rectangle screen = Screen.PrimaryScreen.Bounds;
                    int left, top;
                    if (settings.DockSide == 1)
                    {
                        left = screen.Left + S(6);
                        top = moveStartBounds.Top + (cursor.Y - moveStart.Y);
                    }
                    else if (settings.DockSide == 2)
                    {
                        left = screen.Right - Width - S(6);
                        top = moveStartBounds.Top + (cursor.Y - moveStart.Y);
                    }
                    else
                    {
                        left = moveStartBounds.X + (cursor.X - moveStart.X);
                        top = moveStartBounds.Y + (cursor.Y - moveStart.Y);
                    }
                    left = Math.Max(screen.Left, Math.Min(left, screen.Right - Width));
                    top = Math.Max(screen.Top, Math.Min(top, screen.Bottom - Height));
                    windowLeft = left;
                    windowTop = top;
                    Bounds = new Rectangle(left, top, Width, Height);
                    Core.DockMoved();    // the spectrum follows the Dock while it travels
                    Render();
                    return;
                }
            }

            if (pressed >= 0 && (e.Button & MouseButtons.Left) == MouseButtons.Left)
            {
                // Slot 0 is the launcher; only configured application/folder slots can be reordered.
                if (pressed > 0 && pressed <= settings.Items.Count && !dragging &&
                    (Math.Abs(e.X - pressPoint.X) > SystemInformation.DragSize.Width / 2 ||
                     Math.Abs(e.Y - pressPoint.Y) > SystemInformation.DragSize.Height / 2))
                {
                    dragging = true;
                    Cursor = Cursors.SizeAll;
                    animator.Start();
                }

                if (dragging)
                {
                    int target = HitTest(e.Location);
                    if (target > 0 && target <= settings.Items.Count &&
                        target != pressed && pressed > 0 && pressed <= settings.Items.Count)
                    {
                        int from = pressed - 1;
                        int to = target - 1;
                        DockItem draggedItem = settings.Items[from];
                        // The divider is a real group boundary: dragging stays inside its group.
                        if (draggedItem.IsFolder == settings.Items[to].IsFolder)
                        {
                            settings.Items.RemoveAt(from);
                            settings.Items.Insert(to, draggedItem);
                            pressed = target;
                            hovered = target;
                            Render();
                        }
                    }
                    return;
                }
            }

            SetHover(HitTest(e.Location));
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            if (!desktopActive) return;

            if (e.Button == MouseButtons.Right)
            {
                if (moveMode)
                {
                    // Right-click cancels move mode without opening another menu.
                    moveMode = false;
                    Cursor = Cursors.Default;
                    Render();
                    return;
                }
                int hit = HitTest(e.Location);
                if (hit == 0) ShowMainMenu();
                else if (hit > 0 && hit <= settings.Items.Count) ShowItemMenu(hit - 1);
                else if (hit > settings.Items.Count && hit - settings.Items.Count - 1 < windowGroups.Count)
                    ShowWindowGroupMenu(windowGroups[hit - settings.Items.Count - 1]);
                else ShowMainMenu();
                return;
            }

            if (e.Button != MouseButtons.Left) return;

            if (moving)
            {
                moving = false;
                movePending = false;
                moveMode = false;

                // The release point decides the final orientation even if the last move event was
                // a fraction of a pixel short of the boundary.
                int side = settings.DockOrientation == 0 ? SideForPoint(Cursor.Position) : settings.DockSide;
                if (side != settings.DockSide)
                {
                    settings.DockSide = side;
                    ApplyGeometryAround(Cursor.Position);
                }
                SaveDockPosition();

                pressed = -1;
                dragging = false;
                Cursor = Cursors.Default;
                SetHover(-1);
                Render();
                return;
            }

            if (moveMode)
            {
                // A plain click in move mode only leaves move mode; it never launches an icon.
                moveMode = false;
                movePending = false;
                pressed = -1;
                dragging = false;
                Cursor = Cursors.Default;
                SetHover(-1);
                Render();
                return;
            }

            movePending = false;
            bool wasDragging = dragging;
            int index = pressed;
            pressed = -1;
            dragging = false;
            Cursor = Cursors.Default;
            animator.Start();       // released: spring back to the hover size

            if (wasDragging)
            {
                DockStore.Save(settings);
                SetHover(-1);
                return;
            }

            if (index >= 0 && index < SlotCount && HitTest(e.Location) == index)
            {
                if (index == 0) ToggleLauncher();
                else if (index <= settings.Items.Count) Launch(settings.Items[index - 1]);
                else ActivateWindow(index - settings.Items.Count - 1);
            }
            SetHover(HitTest(e.Location));
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            if (!dragging) SetHover(-1);
        }

        protected override void OnDragEnter(DragEventArgs e)
        {
            base.OnDragEnter(e);
            if (!desktopActive)
            {
                e.Effect = DragDropEffects.None;
                return;
            }
            e.Effect = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        }

        protected override void OnDragDrop(DragEventArgs e)
        {
            base.OnDragDrop(e);
            if (!desktopActive) return;
            if (!e.Data.GetDataPresent(DataFormats.FileDrop)) return;
            string[] paths = (string[]) e.Data.GetData(DataFormats.FileDrop);
            if (paths != null && paths.Length > 0) AddPaths(paths, -1);
        }

        void Launch(DockItem item)
        {
            try
            {
                string path = Environment.ExpandEnvironmentVariables(item.Path);
                if (!File.Exists(path) && !Directory.Exists(path))
                {
                    MessageBox.Show("找不到该项目：\n" + path + "\n\n可右键移除它，再重新添加。",
                        "DeskHider Dock", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }

                // An app that is already running is brought forward instead of started again:
                // clicking the WeChat icon must show the chat window the user already has.
                if (!item.IsFolder)
                {
                    string extension = System.IO.Path.GetExtension(path);
                    bool matchable = String.Equals(extension, ".exe", StringComparison.OrdinalIgnoreCase) ||
                                     String.Equals(extension, ".lnk", StringComparison.OrdinalIgnoreCase);
                    if (matchable)
                    {
                        WindowEntry running = WindowWatcher.FindWindowFor(WindowWatcher.Collect(), path);
                        if (running != null)
                        {
                            WindowWatcher.Activate(running.Handle);
                            return;
                        }
                    }
                }

                ProcessStartInfo start = new ProcessStartInfo(path);
                start.UseShellExecute = true;
                if (!String.IsNullOrWhiteSpace(item.Arguments)) start.Arguments = item.Arguments;
                if (File.Exists(path))
                {
                    string directory = System.IO.Path.GetDirectoryName(path);
                    if (!String.IsNullOrEmpty(directory)) start.WorkingDirectory = directory;
                }
                Process.Start(start);
            }
            catch (Exception ex)
            {
                MessageBox.Show("无法启动 " + item.Name + "：\n" + ex.Message,
                    "DeskHider Dock", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        void ActivateWindow(int index)
        {
            if (index < 0 || index >= windowGroups.Count) return;
            HideWindowPreview();
            WindowWatcher.Activate(windowGroups[index].Representative.Handle);
        }

        void ToggleLauncher()
        {
            if (launcherForm != null && !launcherForm.IsDisposed)
            {
                launcherForm.Close();
                launcherForm = null;
                return;
            }

            HideWindowPreview();
            launcherForm = new LauncherForm(this);
            launcherForm.FormClosed += delegate { launcherForm = null; };
            launcherForm.Show();
        }

        void Reveal(DockItem item)
        {
            try
            {
                if (Directory.Exists(item.Path)) Process.Start("explorer.exe", "\"" + item.Path + "\"");
                else if (File.Exists(item.Path)) Process.Start("explorer.exe", "/select,\"" + item.Path + "\"");
            }
            catch { }
        }

        void AddPrograms(int insertAt)
        {
            using (OpenFileDialog dialog = new OpenFileDialog())
            {
                dialog.Title = "选择要加入 Dock 的软件或快捷方式";
                dialog.Multiselect = true;
                dialog.CheckFileExists = true;
                dialog.Filter = "程序或快捷方式|*.exe;*.lnk;*.bat;*.cmd;*.msi;*.appref-ms|所有文件|*.*";
                if (dialog.ShowDialog(this) != DialogResult.OK) return;
                AddPaths(dialog.FileNames, insertAt);
            }
        }

        void AddFolder(int insertAt)
        {
            using (FolderBrowserDialog dialog = new FolderBrowserDialog())
            {
                dialog.Description = "选择要加入 Dock 的文件夹";
                dialog.ShowNewFolderButton = false;
                if (dialog.ShowDialog(this) != DialogResult.OK) return;
                AddPaths(new string[] { dialog.SelectedPath }, insertAt);
            }
        }

        internal int BackgroundOpacity
        {
            get { return settings.BackgroundOpacity; }
        }

        internal LauncherForm ActiveLauncher
        {
            get
            {
                if (launcherForm == null || launcherForm.IsDisposed || !launcherForm.Visible) return null;
                return launcherForm;
            }
        }

        internal int ProgramCount
        {
            get
            {
                int count = 0;
                foreach (DockItem item in settings.Items) if (!item.IsFolder) count++;
                return count;
            }
        }

        internal bool DockHasPath(string path)
        {
            if (String.IsNullOrEmpty(path)) return true;
            foreach (DockItem item in settings.Items)
                if (String.Equals(item.Path, path, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        internal void AddPaths(string[] paths, int insertAt)
        {
            int index = insertAt < 0 || insertAt > settings.Items.Count ? settings.Items.Count : insertAt;
            int added = 0;
            foreach (string raw in paths)
            {
                if (String.IsNullOrWhiteSpace(raw)) continue;
                string path = System.IO.Path.GetFullPath(raw);
                bool duplicate = false;
                foreach (DockItem existing in settings.Items)
                {
                    if (String.Equals(existing.Path, path, StringComparison.OrdinalIgnoreCase))
                    {
                        duplicate = true;
                        break;
                    }
                }
                if (duplicate) continue;

                DockItem item = new DockItem(DockStore.DisplayName(path), path);
                settings.Items.Insert(index, item);
                index++;
                added++;
            }

            if (added == 0) return;
            DockStore.GroupItems(settings);
            RebuildCache();
            ApplyGeometry();
            DockStore.Save(settings);
            hovered = -1;
            Render();
        }

        internal int RemoveAllPrograms()
        {
            int removed = DockStore.RemoveAllPrograms(settings);
            if (removed == 0) return 0;

            RebuildCache();
            ApplyGeometry();
            DockStore.Save(settings);
            hovered = -1;
            Render();
            return removed;
        }

        internal bool RemovePath(string path)
        {
            if (!DockStore.RemovePath(settings, path)) return false;
            RebuildCache();
            ApplyGeometry();
            DockStore.Save(settings);
            hovered = -1;
            Render();
            return true;
        }

        void RemoveItem(int index)
        {
            if (index < 0 || index >= settings.Items.Count) return;
            settings.Items.RemoveAt(index);
            RebuildCache();
            ApplyGeometry();
            DockStore.Save(settings);
            hovered = -1;
            Render();
        }

        void MoveItem(int index, int offset)
        {
            int target = index + offset;
            if (index < 0 || index >= settings.Items.Count || target < 0 || target >= settings.Items.Count) return;
            if (settings.Items[index].IsFolder != settings.Items[target].IsFolder) return;
            DockItem item = settings.Items[index];
            settings.Items.RemoveAt(index);
            settings.Items.Insert(target, item);
            DockStore.Save(settings);
            hovered = target;
            Render();
        }

        void SaveDockPosition()
        {
            settings.CustomPosition = true;
            settings.DockX = Left;
            settings.DockY = Top;
            DockStore.Save(settings);
        }

        void BeginMove()
        {
            moveMode = true;
            movePending = false;
            pressed = -1;
            dragging = false;
            SetHover(-1);
            Cursor = Cursors.SizeAll;
            Render();
        }

        void SetDockOrientation(int orientation)
        {
            orientation = Math.Max(0, Math.Min(3, orientation));
            Rectangle old = Bounds;
            Point anchor = new Point(old.Left + old.Width / 2, old.Top + old.Height / 2);
            if (orientation == 1)
            {
                // Turning upright -> flat: centre the longer plate horizontally but keep the
                // vertical spot the user picked.
                Rectangle screen = Screen.PrimaryScreen.Bounds;
                anchor.X = screen.Left + screen.Width / 2;
            }

            settings.DockOrientation = orientation;
            settings.DockSide = orientation == 0 ? SideForPoint(anchor) : orientation - 1;
            settings.CustomPosition = true;
            ApplyGeometryAround(anchor);
            DockStore.Save(settings);
            Render();
        }

        ToolStripMenuItem OrientationItem(string text, int value)
        {
            Glyph glyph = settings.DockOrientation == value ? Glyph.Dot : Glyph.Orientation;
            return UiStyle.Item(text, glyph, delegate { SetDockOrientation(value); });
        }

        void ResetDockPosition()
        {
            settings.CustomPosition = false;
            settings.DockX = -1;
            settings.DockY = -1;
            settings.DockSide = 0;
            settings.DockOrientation = 0;
            moveMode = false;
            movePending = false;
            ApplyGeometry();
            DockStore.Save(settings);
            Render();
        }

        void PreviewIconSize(int size)
        {
            size = Math.Max(32, Math.Min(72, size));
            if (settings.IconSize == size) return;
            settings.IconSize = size;
            ApplyGeometry();
            Render();
        }

        void PreviewSpacing(int spacing)
        {
            spacing = Math.Max(2, Math.Min(30, spacing));
            if (settings.Spacing == spacing) return;
            settings.Spacing = spacing;
            ApplyGeometry();
            Render();
        }

        void PreviewOpacity(int opacity)
        {
            opacity = Math.Max(0, Math.Min(80, opacity));
            if (settings.BackgroundOpacity == opacity) return;
            settings.BackgroundOpacity = opacity;
            if (launcherForm != null && !launcherForm.IsDisposed) launcherForm.RefreshGlass();
            Render();
        }

        void ToggleReflection()
        {
            settings.ShowReflection = !settings.ShowReflection;
            RebuildReflections();
            ApplyGeometry();
            DockStore.Save(settings);
            Render();
        }

        void RefreshIcons()
        {
            HideWindowPreview();
            RebuildCache();
            foreach (Bitmap bitmap in windowPreviews.Values) bitmap.Dispose();
            foreach (Bitmap bitmap in windowAppIcons.Values) bitmap.Dispose();
            windowPreviews.Clear();
            windowAppIcons.Clear();
            previewRefreshedAt.Clear();
            Render();
        }

        void ToggleSpectrum()
        {
            settings.ShowSpectrum = !settings.ShowSpectrum;
            DockStore.Save(settings);
            Core.SetSpectrumEnabled(settings.ShowSpectrum);
        }

        void ToggleIsland()
        {
            settings.IslandEnabled = !settings.IslandEnabled;
            DockStore.Save(settings);
            if (settings.IslandEnabled) IslandBridge.Start(true);
            else IslandBridge.Stop();
        }

        void ToggleWindows()
        {
            HideWindowPreview();
            settings.ShowWindows = !settings.ShowWindows;
            DockStore.Save(settings);
            windows.Clear();
            windowGroups.Clear();
            windowCount = 0;
            hovered = -1;
            pressed = -1;
            if (!settings.ShowWindows)
            {
                foreach (Bitmap bitmap in windowPreviews.Values) bitmap.Dispose();
                foreach (Bitmap bitmap in windowAppIcons.Values) bitmap.Dispose();
                windowPreviews.Clear();
                windowAppIcons.Clear();
                previewRefreshedAt.Clear();
            }
            ApplyGeometry();
            Render();
            if (settings.ShowWindows) RefreshWindows();
        }

        void ShowMainMenu()
        {
            ContextMenuStrip menu = UiStyle.Menu();
            menu.Items.Add(UiStyle.Heading("DeskHider"));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(UiStyle.Item("添加程序或快捷方式...", Glyph.Add, delegate { AddPrograms(-1); }));
            menu.Items.Add(UiStyle.Item("添加文件夹...", Glyph.Folder, delegate { AddFolder(-1); }));
            menu.Items.Add(new ToolStripSeparator());

            menu.Items.Add(UiStyle.Item("移动 Dock", Glyph.Move, delegate { BeginMove(); }));

            ToolStripMenuItem orientation = UiStyle.Item("Dock 朝向", Glyph.Orientation, null);
            orientation.DropDownItems.Add(OrientationItem("自动（跟随拖动位置）", 0));
            orientation.DropDownItems.Add(OrientationItem("横向（平放）", 1));
            orientation.DropDownItems.Add(OrientationItem("竖向靠左", 2));
            orientation.DropDownItems.Add(OrientationItem("竖向靠右", 3));
            menu.Items.Add(orientation);

            ToolStripMenuItem resetPosition = UiStyle.Item("重置位置到底部", Glyph.Reset,
                delegate { ResetDockPosition(); });
            resetPosition.Enabled = settings.CustomPosition;
            menu.Items.Add(resetPosition);
            menu.Items.Add(new ToolStripSeparator());

            menu.Items.Add(SliderItem("图标大小", Glyph.Size, 32, 72, settings.IconSize, " px", "",
                delegate (int value) { PreviewIconSize(value); }));
            menu.Items.Add(SliderItem("图标间距", Glyph.Spacing, 2, 30, settings.Spacing, " px", "",
                delegate (int value) { PreviewSpacing(value); }));
            menu.Items.Add(SliderItem("背景不透明度", Glyph.Opacity, 0, 80, settings.BackgroundOpacity, "%", "完全透明",
                delegate (int value) { PreviewOpacity(value); }));

            ToolStripMenuItem reflection = UiStyle.Item("显示图标倒影", settings.ShowReflection ? Glyph.Dot : Glyph.Reflection,
                delegate { ToggleReflection(); });
            menu.Items.Add(reflection);

            menu.Items.Add(UiStyle.Item("音乐频谱", settings.ShowSpectrum ? Glyph.Dot : Glyph.Wave,
                delegate { ToggleSpectrum(); }));

            menu.Items.Add(UiStyle.Item("Wisland 灵动岛", settings.IslandEnabled ? Glyph.Dot : Glyph.Wave,
                delegate { ToggleIsland(); }));

            menu.Items.Add(UiStyle.Item("显示已打开的窗口", settings.ShowWindows ? Glyph.Dot : Glyph.Window,
                delegate { ToggleWindows(); }));

            menu.Items.Add(UiStyle.Item("刷新图标", Glyph.Refresh, delegate { RefreshIcons(); }));

            menu.Items.Add(new ToolStripSeparator());

            menu.Items.Add(UiStyle.Item("显示 / 隐藏桌面图标与任务栏", Glyph.Eye, delegate { Core.ToggleFromTray(); }));
            menu.Items.Add(UiStyle.Item("退出 DeskHider", Glyph.Exit, delegate { Application.ExitThread(); }));

            menu.Closed += delegate { DockStore.Save(settings); };
            UiStyle.Show(menu, this, PointToClient(Cursor.Position));
        }

        // Builds one menu row with a live slider. Values apply to the Dock immediately while the
        // user drags; the config is written when the drag ends or the menu closes.
        ToolStripControlHost SliderItem(string title, Glyph iconKind, int min, int max, int initial,
            string suffix, string zeroText, Action<int> apply)
        {
            SliderRow row = new SliderRow();
            row.Title = title;
            row.IconKind = iconKind;
            row.MinValue = min;
            row.MaxValue = max;
            row.ValueSuffix = suffix;
            row.ZeroText = zeroText;
            row.Value = initial;
            row.Width = UiStyle.S(236);
            row.Height = UiStyle.S(54);
            row.ValueChanged += delegate { apply(row.Value); };
            row.ValueCommitted += delegate { DockStore.Save(settings); };

            ToolStripControlHost host = new ToolStripControlHost(row);
            host.AutoSize = false;
            host.Margin = Padding.Empty;
            host.Padding = Padding.Empty;
            host.Size = new Size(row.Width, row.Height);
            return host;
        }

        void ShowItemMenu(int index)
        {
            if (index < 0 || index >= settings.Items.Count) return;
            DockItem item = settings.Items[index];
            ContextMenuStrip menu = UiStyle.Menu();

            menu.Items.Add(UiStyle.Heading(item.Name));
            menu.Items.Add(new ToolStripSeparator());

            menu.Items.Add(UiStyle.Item("打开", Glyph.Open, delegate { Launch(item); }));
            menu.Items.Add(UiStyle.Item("在资源管理器中显示", Glyph.Reveal, delegate { Reveal(item); }));

            menu.Items.Add(new ToolStripSeparator());

            ToolStripMenuItem left = UiStyle.Item("向左移动", Glyph.Left, delegate { MoveItem(index, -1); });
            left.Enabled = index > 0 && settings.Items[index - 1].IsFolder == item.IsFolder;
            menu.Items.Add(left);

            ToolStripMenuItem right = UiStyle.Item("向右移动", Glyph.Right, delegate { MoveItem(index, 1); });
            right.Enabled = index < settings.Items.Count - 1 &&
                settings.Items[index + 1].IsFolder == item.IsFolder;
            menu.Items.Add(right);

            menu.Items.Add(UiStyle.Item("在此项后添加...", Glyph.Add, delegate { AddPrograms(index + 1); }));
            menu.Items.Add(UiStyle.Item("Dock 设置...", Glyph.Settings, delegate { ShowMainMenu(); }));

            menu.Items.Add(new ToolStripSeparator());

            ToolStripMenuItem remove = UiStyle.Item("从 Dock 移除", Glyph.Remove, delegate { RemoveItem(index); });
            remove.ForeColor = UiStyle.Danger;
            menu.Items.Add(remove);

            UiStyle.Show(menu, this, PointToClient(Cursor.Position));
        }

        void ShowWindowGroupMenu(WindowGroup group)
        {
            if (group == null || group.Windows.Count == 0) return;
            HideWindowPreview();
            ContextMenuStrip menu = UiStyle.Menu();

            string heading = String.IsNullOrWhiteSpace(group.Name) ? group.ProcessName : group.Name;
            if (group.Windows.Count > 1) heading += " · " + group.Windows.Count + " 个窗口";
            menu.Items.Add(UiStyle.Heading(heading));
            menu.Items.Add(new ToolStripSeparator());

            foreach (WindowEntry entry in group.Windows)
            {
                WindowEntry target = entry;
                string text = group.Windows.Count == 1 ? "切换到此窗口" : ShortTitle(target.Title, 52);
                menu.Items.Add(UiStyle.Item(text, Glyph.Window,
                    delegate { WindowWatcher.Activate(target.Handle); }));
            }

            menu.Items.Add(new ToolStripSeparator());
            ToolStripMenuItem closeAll = UiStyle.Item(
                group.Windows.Count == 1 ? "关闭窗口" : "关闭全部窗口", Glyph.Remove,
                delegate
                {
                    foreach (WindowEntry entry in group.Windows) WindowWatcher.Close(entry.Handle);
                });
            closeAll.ForeColor = UiStyle.Danger;
            menu.Items.Add(closeAll);

            UiStyle.Show(menu, this, PointToClient(Cursor.Position));
        }

        static string ShortTitle(string title, int maxLength)
        {
            if (String.IsNullOrEmpty(title)) return "";
            title = title.Replace("\r", " ").Replace("\n", " ").Replace("&", "&&").Trim();
            if (title.Length <= maxLength) return title;
            return title.Substring(0, Math.Max(1, maxLength - 1)) + "…";
        }

        static GraphicsPath RoundedRect(Rectangle bounds, int radius)
        {
            GraphicsPath path = new GraphicsPath();
            int diameter = Math.Max(1, radius * 2);
            if (bounds.Width < 2 || bounds.Height < 2)
            {
                path.AddRectangle(bounds);
                return path;
            }
            diameter = Math.Min(diameter, Math.Min(bounds.Width, bounds.Height));
            Rectangle arc = new Rectangle(bounds.Location, new Size(diameter, diameter));
            path.AddArc(arc, 180, 90);
            arc.X = bounds.Right - diameter;
            path.AddArc(arc, 270, 90);
            arc.Y = bounds.Bottom - diameter;
            path.AddArc(arc, 0, 90);
            arc.X = bounds.Left;
            path.AddArc(arc, 90, 90);
            path.CloseFigure();
            return path;
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                HideWindowPreview();
                if (launcherForm != null && !launcherForm.IsDisposed) launcherForm.Close();
                if (launcherIcon != null) { launcherIcon.Dispose(); launcherIcon = null; }
                if (animator != null) { animator.Stop(); animator.Dispose(); animator = null; }
                if (pointerTimer != null) { pointerTimer.Stop(); pointerTimer.Dispose(); pointerTimer = null; }
                if (labelFont != null) { labelFont.Dispose(); labelFont = null; }
                foreach (Bitmap bitmap in iconCache) bitmap.Dispose();
                foreach (Bitmap bitmap in reflectionCache) bitmap.Dispose();
                foreach (Bitmap bitmap in windowPreviews.Values) bitmap.Dispose();
                foreach (Bitmap bitmap in windowAppIcons.Values) bitmap.Dispose();
                iconCache.Clear();
                reflectionCache.Clear();
                windowPreviews.Clear();
                windowAppIcons.Clear();
                previewRefreshedAt.Clear();
            }
            base.Dispose(disposing);
        }
    }

    // The tray menu used to be the grey Win32 one and the Dock menu the default light one; both now
    // take their colours from the same table as the Dock glass.
    public class DarkColorTable : ProfessionalColorTable
    {
        static readonly Color Panel = Color.FromArgb(255, 22, 27, 36);

        public override Color ToolStripDropDownBackground { get { return Panel; } }
        public override Color ImageMarginGradientBegin { get { return Color.FromArgb(255, 32, 40, 54); } }
        public override Color ImageMarginGradientMiddle { get { return Panel; } }
        public override Color ImageMarginGradientEnd { get { return Panel; } }
        public override Color ImageMarginRevealedGradientBegin { get { return Panel; } }
        public override Color ImageMarginRevealedGradientMiddle { get { return Panel; } }
        public override Color ImageMarginRevealedGradientEnd { get { return Panel; } }
        public override Color MenuBorder { get { return UiStyle.Edge; } }
        public override Color MenuItemBorder { get { return UiStyle.Edge; } }
        public override Color MenuItemSelected { get { return UiStyle.HoverTop; } }
        public override Color SeparatorDark { get { return Color.FromArgb(255, 50, 60, 80); } }
        public override Color SeparatorLight { get { return Color.FromArgb(255, 50, 60, 80); } }
        public override Color CheckBackground { get { return UiStyle.HoverTop; } }
        public override Color CheckSelectedBackground { get { return UiStyle.HoverTop; } }
        public override Color CheckPressedBackground { get { return UiStyle.HoverTop; } }
    }

    public class DarkMenuRenderer : ToolStripProfessionalRenderer
    {
        public DarkMenuRenderer() : base(new DarkColorTable()) { RoundedEdges = false; }

        // The arrow on items that open a sub-menu
        protected override void OnRenderArrow(ToolStripArrowRenderEventArgs e)
        {
            e.ArrowColor = e.Item.Enabled ? UiStyle.InkMuted : UiStyle.Edge;
            base.OnRenderArrow(e);
        }

        protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
        {
            ToolStripMenuItem item = e.Item as ToolStripMenuItem;
            if (item == null || !item.Enabled) { base.OnRenderMenuItemBackground(e); return; }
            bool lit = item.Selected || item.Pressed || (item.HasDropDownItems && item.DropDown.Visible);
            if (!lit) return;
            RectangleF box = new RectangleF(UiStyle.S(3), 1, item.Width - UiStyle.S(6), item.Height - 2);
            using (GraphicsPath path = UiStyle.Rounded(box, UiStyle.S(5)))
            using (LinearGradientBrush fill = new LinearGradientBrush(box, UiStyle.HoverTop, UiStyle.HoverBottom, 90f))
            {
                e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
                e.Graphics.FillPath(fill, path);
            }
        }

        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
        {
            if (!e.Item.Enabled) e.TextColor = UiStyle.InkMuted;
            else
            {
                Color own = e.Item.ForeColor;
                e.TextColor = (own.IsEmpty || own == SystemColors.ControlText || own == Color.Black) ? UiStyle.InkStrong : own;
            }
            base.OnRenderItemText(e);
        }

        protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e)
        {
            if (e.Vertical) { base.OnRenderSeparator(e); return; }
            int y = e.Item.Height / 2;
            using (Pen line = new Pen(Color.FromArgb(255, 50, 60, 80)))
                e.Graphics.DrawLine(line, UiStyle.S(10), y, e.Item.Width - UiStyle.S(10), y);
        }
    }

    // The small notice that appears for a moment after the desktop is toggled, so the double-click
    // has an obvious result even when the wallpaper behind the icons is nearly the same colour.
    // Clicks fall straight through it and it never takes the focus.
    class Hud : Form
    {
        const int WS_EX_TOOLWINDOW = 0x00000080;
        const int WS_EX_TRANSPARENT = 0x00000020;
        const int WS_EX_NOACTIVATE = 0x08000000;
        const int WS_EX_LAYERED = 0x00080000;
        const int ULW_ALPHA = 0x00000002;
        const byte AC_SRC_ALPHA = 0x01;
        const int FadeInMs = 200, HoldMs = 1100, FadeOutMs = 300;

        [StructLayout(LayoutKind.Sequential)] struct POINT { public int x; public int y; }
        [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx; public int cy; }
        [StructLayout(LayoutKind.Sequential)] struct BLENDFUNCTION
        {
            public byte BlendOp;
            public byte BlendFlags;
            public byte SourceConstantAlpha;
            public byte AlphaFormat;
        }

        [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
        [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr dst, ref POINT dstPos,
            ref SIZE size, IntPtr src, ref POINT srcPos, int colorKey, ref BLENDFUNCTION blend, int flags);
        [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);

        readonly Bitmap surface;
        readonly Timer timer = new Timer();
        IntPtr screenDc, memoryDc, bitmap, previous;
        int started = Environment.TickCount;
        bool released;

        Hud(bool hidden)
        {
            surface = Render(hidden);
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            AutoScaleMode = AutoScaleMode.None;
            Text = "DeskHider";
            Rectangle screen = Screen.PrimaryScreen.Bounds;
            Bounds = new Rectangle(screen.Left + (screen.Width - surface.Width) / 2,
                screen.Top + (int) Math.Round(screen.Height * 0.56) - surface.Height / 2, surface.Width, surface.Height);
            timer.Interval = 15;
            timer.Tick += delegate { Tick(); };
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE;
                return cp;
            }
        }

        protected override bool ShowWithoutActivation { get { return true; } }
        protected override void OnPaintBackground(PaintEventArgs e) { }

        public static void Present(bool hidden)
        {
            try { new Hud(hidden).Show(); }
            catch { }   // purely cosmetic: never let it interfere with the toggle itself
        }

        public static Bitmap Render(bool hidden)
        {
            string title = hidden ? "桌面图标已隐藏" : "桌面图标已显示";
            string hint = hidden ? "再次双击桌面空白处即可恢复" : "双击桌面空白处可隐藏图标与任务栏";
            int pad = UiStyle.S(22), badge = UiStyle.S(38), gap = UiStyle.S(14);
            int margin = UiStyle.S(10);
            float lineTitle, lineHint;
            SizeF titleSize, hintSize;
            using (Bitmap probe = new Bitmap(1, 1))
            using (Graphics measure = Graphics.FromImage(probe))
            using (Font titleFont = UiStyle.Text(11f, FontStyle.Bold))
            using (Font hintFont = UiStyle.Text(9f, FontStyle.Regular))
            {
                lineTitle = titleFont.GetHeight(measure);
                lineHint = hintFont.GetHeight(measure);
                titleSize = measure.MeasureString(title, titleFont);
                hintSize = measure.MeasureString(hint, hintFont);
            }

            int textWidth = (int) Math.Ceiling(Math.Max(titleSize.Width, hintSize.Width));
            int width = margin * 2 + pad + badge + gap + textWidth + pad;
            int height = margin * 2 + Math.Max(badge, (int) Math.Ceiling(lineTitle + lineHint + UiStyle.S(4)));

            Bitmap surface = new Bitmap(width, height, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(surface))
            using (Font titleFont = UiStyle.Text(11f, FontStyle.Bold))
            using (Font hintFont = UiStyle.Text(9f, FontStyle.Regular))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;

                RectangleF plate = new RectangleF(margin, margin, width - margin * 2, height - margin * 2);
                for (int ring = 3; ring >= 1; ring--)
                {
                    int spread = (int) Math.Round(ring * 1.5f * UiStyle.DpiScale);
                    RectangleF shade = RectangleF.Inflate(plate, spread, spread);
                    using (GraphicsPath path = UiStyle.Rounded(shade, UiStyle.S(18)))
                    using (SolidBrush soft = new SolidBrush(Color.FromArgb(16, 0, 0, 0)))
                        g.FillPath(soft, path);
                }
                using (GraphicsPath path = UiStyle.Rounded(plate, UiStyle.S(16)))
                using (LinearGradientBrush fill = new LinearGradientBrush(plate,
                    Color.FromArgb(242, 34, 41, 56), Color.FromArgb(242, 14, 17, 24), 90f))
                using (Pen border = new Pen(Color.FromArgb(255, UiStyle.Edge), Math.Max(1f, UiStyle.DpiScale)))
                {
                    g.FillPath(fill, path);
                    g.DrawPath(border, path);
                }

                RectangleF disc = new RectangleF(margin + pad, (height - badge) / 2f, badge, badge);
                using (GraphicsPath circle = new GraphicsPath())
                using (LinearGradientBrush fill = new LinearGradientBrush(disc,
                    Color.FromArgb(255, hidden ? 120 : 86, hidden ? 136 : 170, hidden ? 170 : 255),
                    Color.FromArgb(255, hidden ? 62 : 104, hidden ? 78 : 96, hidden ? 112 : 255), 90f))
                {
                    circle.AddEllipse(disc);
                    g.FillPath(fill, circle);
                }
                using (Pen eyePen = new Pen(Color.FromArgb(255, 255, 255, 255), Math.Max(1.6f, 1.6f * UiStyle.DpiScale)))
                {
                    eyePen.StartCap = LineCap.Round;
                    eyePen.EndCap = LineCap.Round;
                    if (hidden)
                    {
                        // the familiar "eye with a slash" sign for hidden; the slash is cut out of
                        // the eye outline so it reads cleanly at this size
                        using (GraphicsPath eye = UiStyle.Eye(RectangleF.Inflate(disc, -badge * 0.17f, -badge * 0.3f)))
                            g.DrawPath(eyePen, eye);
                        using (Pen cut = new Pen(Color.FromArgb(255, 92, 108, 142), 4.5f * UiStyle.DpiScale))
                        {
                            cut.StartCap = LineCap.Round;
                            cut.EndCap = LineCap.Round;
                            g.DrawLine(cut, disc.Left + badge * 0.2f, disc.Top + badge * 0.8f, disc.Right - badge * 0.2f, disc.Top + badge * 0.2f);
                        }
                        g.DrawLine(eyePen, disc.Left + badge * 0.2f, disc.Top + badge * 0.8f, disc.Right - badge * 0.2f, disc.Top + badge * 0.2f);
                    }
                    else
                    {
                        using (GraphicsPath eye = UiStyle.Eye(RectangleF.Inflate(disc, -badge * 0.18f, -badge * 0.3f)))
                            g.DrawPath(eyePen, eye);
                        using (SolidBrush pupil = new SolidBrush(Color.FromArgb(255, 255, 255, 255)))
                            g.FillEllipse(pupil, disc.Left + badge * 0.42f, disc.Top + badge * 0.42f, badge * 0.16f, badge * 0.16f);
                    }
                }

                float textX = disc.Right + gap;
                float textY = (height - (lineTitle + lineHint + UiStyle.S(4))) / 2f;
                g.DrawString(title, titleFont, new SolidBrush(UiStyle.InkStrong), textX, textY);
                g.DrawString(hint, hintFont, new SolidBrush(UiStyle.InkMuted), textX, textY + lineTitle + UiStyle.S(4));
            }
            return surface;
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            try
            {
                screenDc = GetDC(IntPtr.Zero);
                memoryDc = CreateCompatibleDC(screenDc);
                bitmap = surface.GetHbitmap(Color.FromArgb(0));
                previous = SelectObject(memoryDc, bitmap);
                started = Environment.TickCount;
                Push(0);
                timer.Start();
            }
            catch { Close(); }
        }

        void Push(int alpha)
        {
            POINT destination = new POINT();
            destination.x = Left;
            destination.y = Top;
            SIZE size = new SIZE();
            size.cx = surface.Width;
            size.cy = surface.Height;
            POINT source = new POINT();
            BLENDFUNCTION blend = new BLENDFUNCTION();
            blend.BlendOp = 0;
            blend.SourceConstantAlpha = (byte) alpha;
            blend.AlphaFormat = AC_SRC_ALPHA;
            UpdateLayeredWindow(Handle, screenDc, ref destination, ref size, memoryDc, ref source, 0, ref blend, ULW_ALPHA);
        }

        void Tick()
        {
            int elapsed = Environment.TickCount - started;
            int alpha;
            if (elapsed < FadeInMs)
            {
                double t = elapsed / (double) FadeInMs;
                alpha = (int) Math.Round(255 * (1 - (1 - t) * (1 - t)));
            }
            else if (elapsed < FadeInMs + HoldMs) alpha = 255;
            else if (elapsed < FadeInMs + HoldMs + FadeOutMs)
            {
                double t = (elapsed - FadeInMs - HoldMs) / (double) FadeOutMs;
                alpha = (int) Math.Round(255 * (1 - t));
            }
            else { Close(); return; }
            Push(alpha);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && !released)
            {
                released = true;
                timer.Stop();
                timer.Dispose();
                if (memoryDc != IntPtr.Zero)
                {
                    SelectObject(memoryDc, previous);
                    DeleteObject(bitmap);
                    DeleteDC(memoryDc);
                }
                if (screenDc != IntPtr.Zero) ReleaseDC(IntPtr.Zero, screenDc);
                surface.Dispose();
            }
            base.Dispose(disposing);
        }
    }

    // A multi-size .ico built in memory, so the tray icon stays sharp at 125% / 150% scaling
    // instead of being one stretched 32px bitmap.
    public static class TrayGlyph
    {
        public static Icon Build()
        {
            int[] sizes = new int[] { 16, 20, 24, 32, 40, 48, 64, 256 };
            List<byte[]> images = new List<byte[]>();
            foreach (int size in sizes)
            {
                using (Bitmap bmp = Draw(size)) images.Add(size >= 256 ? Png(bmp) : Dib(bmp));
            }

            MemoryStream stream = new MemoryStream();
            BinaryWriter writer = new BinaryWriter(stream);
            writer.Write((ushort) 0);
            writer.Write((ushort) 1);
            writer.Write((ushort) sizes.Length);
            int offset = 6 + 16 * sizes.Length;
            for (int i = 0; i < sizes.Length; i++)
            {
                writer.Write((byte) (sizes[i] >= 256 ? 0 : sizes[i]));
                writer.Write((byte) (sizes[i] >= 256 ? 0 : sizes[i]));
                writer.Write((byte) 0);
                writer.Write((byte) 0);
                writer.Write((ushort) 1);
                writer.Write((ushort) 32);
                writer.Write(images[i].Length);
                writer.Write(offset);
                offset += images[i].Length;
            }
            foreach (byte[] image in images) writer.Write(image);
            writer.Flush();
            stream.Position = 0;
            return new Icon(stream);
        }

        public static Bitmap Draw(int size)
        {
            float u = size / 32f;
            Bitmap bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                RectangleF plate = new RectangleF(1f * u, 1f * u, 30f * u, 30f * u);
                using (GraphicsPath path = UiStyle.Rounded(plate, 8f * u))
                using (LinearGradientBrush fill = new LinearGradientBrush(plate,
                    Color.FromArgb(255, 62, 74, 100), Color.FromArgb(255, 16, 20, 28), 90f))
                using (Pen border = new Pen(Color.FromArgb(90, 255, 255, 255), Math.Max(1f, u)))
                {
                    g.FillPath(fill, path);
                    g.DrawPath(border, path);
                }
                using (GraphicsPath eye = UiStyle.Eye(new RectangleF(6f * u, 10.5f * u, 20f * u, 11f * u)))
                using (SolidBrush white = new SolidBrush(Color.FromArgb(255, 244, 247, 252)))
                    g.FillPath(white, eye);
                float iris = 7.5f * u;
                RectangleF irisRect = new RectangleF(16f * u - iris / 2, 16f * u - iris / 2, iris, iris);
                using (LinearGradientBrush fill = new LinearGradientBrush(irisRect,
                    Color.FromArgb(255, 116, 196, 255), Color.FromArgb(255, 118, 98, 255), 90f))
                    g.FillEllipse(fill, irisRect);
                if (size >= 24) g.FillEllipse(Brushes.White, 17.6f * u, 13.4f * u, 2.2f * u, 2.2f * u);
            }
            return bmp;
        }

        static byte[] Png(Bitmap bmp)
        {
            using (MemoryStream stream = new MemoryStream())
            {
                bmp.Save(stream, ImageFormat.Png);
                return stream.ToArray();
            }
        }

        // Classic ICONDIR entry: a 32bpp DIB (bottom-up) followed by a 1bpp AND mask.
        static byte[] Dib(Bitmap bmp)
        {
            int width = bmp.Width, height = bmp.Height;
            BitmapData data = bmp.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            int stride = data.Stride;
            byte[] pixels = new byte[stride * height];
            Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);
            bmp.UnlockBits(data);

            int maskStride = ((width + 31) / 32) * 4;
            byte[] mask = new byte[maskStride * height];
            for (int y = 0; y < height; y++)
                for (int x = 0; x < width; x++)
                    if (pixels[y * stride + x * 4 + 3] < 128) mask[y * maskStride + x / 8] |= (byte) (0x80 >> (x & 7));

            using (MemoryStream stream = new MemoryStream())
            {
                BinaryWriter writer = new BinaryWriter(stream);
                writer.Write(40);
                writer.Write(width);
                writer.Write(height * 2);
                writer.Write((ushort) 1);
                writer.Write((ushort) 32);
                writer.Write(0);
                writer.Write(pixels.Length + mask.Length);
                writer.Write(0);
                writer.Write(0);
                writer.Write(0);
                writer.Write(0);
                for (int y = height - 1; y >= 0; y--) writer.Write(pixels, y * stride, width * 4);
                for (int y = height - 1; y >= 0; y--) writer.Write(mask, y * maskStride, maskStride);
                writer.Flush();
                return stream.ToArray();
            }
        }
    }

    // ---- Music spectrum -------------------------------------------------------------------------
    // Three colours the spectrum is painted in, taken from the desktop wallpaper.
    public class Palette
    {
        public readonly Color Light;    // the near-white end of the gradient
        public readonly Color Accent;   // the wallpaper's dominant colour, made vivid
        public readonly Color Second;   // the far end: a neighbouring hue, or the wallpaper's second colour
        public readonly bool Dark;      // the wallpaper is dark overall
        public readonly string Source;

        public Palette(Color light, Color accent, Color second, bool dark, string source)
        {
            Light = light;
            Accent = accent;
            Second = second;
            Dark = dark;
            Source = source;
        }

        public string Describe()
        {
            return Source + " light=" + Html(Light) + " accent=" + Html(Accent) + " second=" + Html(Second) + (Dark ? " (dark wallpaper)" : " (light wallpaper)");
        }

        static string Html(Color color)
        {
            return "#" + color.R.ToString("X2") + color.G.ToString("X2") + color.B.ToString("X2");
        }
    }

    // Finds the current wallpaper and distils its colours into the gradient the spectrum is
    // painted with. The dominant hue becomes the accent; the bars run from a whitened tint of it
    // to a neighbouring hue, which is the way the reference picture goes from white to cyan.
    public static class WallpaperPalette
    {
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern bool SystemParametersInfo(uint action, uint parameter, StringBuilder text, uint update);
        const uint SPI_GETDESKWALLPAPER = 0x0073;

        public static string CurrentPath()
        {
            StringBuilder text = new StringBuilder(1024);
            try
            {
                if (SystemParametersInfo(SPI_GETDESKWALLPAPER, (uint) text.Capacity, text, 0) && text.Length > 0)
                    return text.ToString();
            }
            catch { }
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop"))
                {
                    if (key == null) return "";
                    byte[] cache = key.GetValue("TranscodedImageCache") as byte[];
                    if (cache != null && cache.Length > 26)
                    {
                        string path = Encoding.Unicode.GetString(cache, 24, (cache.Length - 24) / 2 * 2);
                        int end = path.IndexOf('\0');
                        if (end >= 0) path = path.Substring(0, end);
                        if (path.Length > 0) return path;
                    }
                    string wallpaper = key.GetValue("Wallpaper") as string;
                    return String.IsNullOrEmpty(wallpaper) ? "" : wallpaper;
                }
            }
            catch { return ""; }
        }

        public static Palette Current()
        {
            string path = CurrentPath();
            if (path.Length == 0 || !File.Exists(path)) return Fallback();
            using (Bitmap small = LoadSmall(path, 64, 40))
                return Extract(small);
        }

        public static Palette Fallback()
        {
            // the white-to-cyan of the reference picture
            return new Palette(Color.FromArgb(255, 236, 250, 252), Color.FromArgb(255, 110, 222, 236),
                Color.FromArgb(255, 56, 168, 205), false, "default");
        }

        // Reads the picture into a tiny thumbnail: the colour statistics only need a few
        // thousand pixels, and this never keeps a lock on the wallpaper file.
        public static Bitmap LoadSmall(string path, int width, int height)
        {
            byte[] bytes = File.ReadAllBytes(path);
            using (MemoryStream stream = new MemoryStream(bytes))
            using (Image source = Image.FromStream(stream))
            {
                Bitmap small = new Bitmap(width, height, PixelFormat.Format32bppArgb);
                using (Graphics g = Graphics.FromImage(small))
                {
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.DrawImage(source, new Rectangle(0, 0, width, height));
                }
                return small;
            }
        }

        public static Palette Extract(Bitmap image)
        {
            double[] weight = new double[24], red = new double[24], green = new double[24], blue = new double[24];
            double luminance = 0, saturation = 0;
            int count = 0;
            for (int y = 0; y < image.Height; y++)
                for (int x = 0; x < image.Width; x++)
                {
                    Color c = image.GetPixel(x, y);
                    double h, s, v;
                    ToHsv(c, out h, out s, out v);
                    luminance += (0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B) / 255.0;
                    saturation += s;
                    count++;
                    if (s < 0.12 || v < 0.05 || v > 0.985) continue;      // greys only count towards the overall brightness
                    double w = s * s;                                     // vivid colours dominate
                    int bin = (int) (h / 15.0) % 24;
                    weight[bin] += w;
                    red[bin] += w * c.R;
                    green[bin] += w * c.G;
                    blue[bin] += w * c.B;
                }
            luminance /= Math.Max(1, count);
            saturation /= Math.Max(1, count);

            int first = -1, second = -1;
            for (int i = 0; i < 24; i++)
                if (weight[i] > 0 && (first < 0 || weight[i] > weight[first])) first = i;
            if (first >= 0)
                for (int i = 0; i < 24; i++)
                {
                    int distance = Math.Abs(i - first);
                    distance = Math.Min(distance, 24 - distance);
                    // a second colour is only used when it is a neighbour on the colour wheel (60-90
                    // degrees away); a complementary one would make a garish gradient
                    if (distance < 4 || distance > 6 || weight[i] < 0.35 * weight[first]) continue;
                    if (second < 0 || weight[i] > weight[second]) second = i;
                }

            bool dark = luminance < 0.4;
            double hueA = 197, satA = 0.6, valA = 0.8, hueB = 221, satB = 0.6, valB = 0.7;
            if (first >= 0 && saturation >= 0.1)
            {
                Color a = Blend(first, weight, red, green, blue);
                ToHsv(a, out hueA, out satA, out valA);
                hueB = hueA + 24;
                satB = satA;
                valB = valA * 0.86;
                if (second >= 0)
                {
                    Color b = Blend(second, weight, red, green, blue);
                    ToHsv(b, out hueB, out satB, out valB);
                }
            }

            Color accent = Vivid(hueA, satA, valA, dark, luminance);
            Color secondColor = Vivid(hueB, satB, valB * 0.92, dark, luminance);
            Color light = Mix(accent, Color.White, dark ? 0.62 : 0.2);
            return new Palette(light, accent, secondColor, dark, "wallpaper");
        }

        // The wallpaper's own colour, pushed until it reads against the wallpaper: bright and
        // saturated on a dark one, a little deeper on a light one.
        static Color Vivid(double hue, double saturation, double value, bool dark, double luminance)
        {
            saturation = Math.Max(saturation, dark ? 0.55 : 0.7);
            if (saturation > 0.96) saturation = 0.96;
            if (dark) value = Math.Max(value, 0.78);
            else if (luminance > 0.62) value = Math.Max(0.42, Math.Min(value, 0.8));
            else value = Math.Max(value, 0.7);
            if (value > 0.97) value = 0.97;
            return FromHsv(hue, saturation, value);
        }

        // The mean colour of one hue bin and its two neighbours.
        static Color Blend(int bin, double[] weight, double[] red, double[] green, double[] blue)
        {
            double w = 0, r = 0, g = 0, b = 0;
            for (int step = -1; step <= 1; step++)
            {
                int i = (bin + step + 24) % 24;
                w += weight[i];
                r += red[i];
                g += green[i];
                b += blue[i];
            }
            if (w <= 0) return Color.Gray;
            return Color.FromArgb(255, (int) Math.Round(r / w), (int) Math.Round(g / w), (int) Math.Round(b / w));
        }

        public static Color Mix(Color from, Color to, double towards)
        {
            return Color.FromArgb(255,
                (int) Math.Round(from.R + (to.R - from.R) * towards),
                (int) Math.Round(from.G + (to.G - from.G) * towards),
                (int) Math.Round(from.B + (to.B - from.B) * towards));
        }

        static void ToHsv(Color c, out double h, out double s, out double v)
        {
            double r = c.R / 255.0, g = c.G / 255.0, b = c.B / 255.0;
            double max = Math.Max(r, Math.Max(g, b)), min = Math.Min(r, Math.Min(g, b));
            double d = max - min;
            v = max;
            s = max <= 0 ? 0 : d / max;
            if (d <= 0) h = 0;
            else if (max == r) h = 60 * (((g - b) / d) % 6);
            else if (max == g) h = 60 * ((b - r) / d + 2);
            else h = 60 * ((r - g) / d + 4);
            if (h < 0) h += 360;
        }

        static Color FromHsv(double h, double s, double v)
        {
            h = ((h % 360) + 360) % 360;
            int sector = (int) Math.Floor(h / 60);
            double f = h / 60 - sector;
            double p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
            double r, g, b;
            switch (sector % 6)
            {
                case 0: r = v; g = t; b = p; break;
                case 1: r = q; g = v; b = p; break;
                case 2: r = p; g = v; b = t; break;
                case 3: r = p; g = q; b = v; break;
                case 4: r = t; g = p; b = v; break;
                default: r = v; g = p; b = q; break;
            }
            return Color.FromArgb(255, (int) Math.Round(r * 255), (int) Math.Round(g * 255), (int) Math.Round(b * 255));
        }
    }

    // Listens to whatever Windows is playing, through a loopback stream on the default render
    // device, and reduces it to 56 band levels. No library: the three Core Audio interfaces are
    // declared here and driven through COM interop. All of the work happens on a thread of its
    // own; the UI only ever calls Read.
    public class AudioCapture : IDisposable
    {
        public const int Bands = 56;
        const int Window = 2048;                 // FFT size: 23 Hz per bin at 48 kHz
        const int ShareModeShared = 0;           // AUDCLNT_SHAREMODE_SHARED: 0; 1 would be exclusive, which forbids loopback
        const int Render = 0;                    // EDataFlow.eRender: the output device, in loopback mode
        const int ConsoleRole = 0;               // ERole.eConsole
        const uint StreamFlagsLoopback = 0x00020000;
        const uint StreamFlagsEventCallback = 0x00040000;
        const uint BufferFlagSilent = 0x2;
        const uint ClsctxAll = 0x17;
        static readonly Guid SubFormatFloat = new Guid("00000003-0000-0010-8000-00aa00389b71");

        [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
        class EnumeratorObject { }

        [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IMMDeviceEnumerator
        {
            [PreserveSig] int EnumAudioEndpoints(int dataFlow, uint stateMask, out IntPtr devices);
            [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint);
        }

        [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IMMDevice
        {
            [PreserveSig] int Activate(ref Guid iid, uint clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object service);
            [PreserveSig] int OpenPropertyStore(uint access, out IntPtr properties);
            [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
            [PreserveSig] int GetState(out uint state);
        }

        // The methods must stay in vtable order; the ones in between are needed only to keep it.
        // PreserveSig hands back the HRESULT instead of throwing, so a failure can be retried.
        [ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IAudioClient
        {
            [PreserveSig] int Initialize(int shareMode, uint streamFlags, long bufferDuration, long periodicity, IntPtr format, IntPtr sessionGuid);
            [PreserveSig] int GetBufferSize(out uint frames);
            [PreserveSig] int GetStreamLatency(out long latency);
            [PreserveSig] int GetCurrentPadding(out uint frames);
            [PreserveSig] int IsFormatSupported(int shareMode, IntPtr format, out IntPtr closestMatch);
            [PreserveSig] int GetMixFormat(out IntPtr format);
            [PreserveSig] int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
            [PreserveSig] int Start();
            [PreserveSig] int Stop();
            [PreserveSig] int Reset();
            [PreserveSig] int SetEventHandle(IntPtr handle);
            [PreserveSig] int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object service);
        }

        [ComImport, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IAudioCaptureClient
        {
            [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong devicePosition, out ulong qpcPosition);
            [PreserveSig] int ReleaseBuffer(uint frames);
            [PreserveSig] int GetNextPacketSize(out uint frames);
        }

        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateEvent(IntPtr attributes, bool manualReset, bool initialState, string name);
        [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);

        readonly object gate = new object();
        readonly Action onSound;                  // called on the capture thread when sound starts again after a pause
        readonly bool demo;                      // made-up signal instead of the audio device (-SpectrumDemo)
        readonly Random random = new Random(7);
        readonly System.Threading.Thread thread;
        readonly float[] levels = new float[Bands];
        readonly float[] frame = new float[Bands];
        readonly float[] ring = new float[Window];
        readonly double[] real = new double[Window], imag = new double[Window], window = new double[Window];
        readonly int[] bandLow = new int[Bands], bandHigh = new int[Bands];
        readonly double[] tilt = new double[Bands];
        byte[] buffer = new byte[8192];

        IMMDeviceEnumerator enumerator;
        IMMDevice device;
        IAudioClient client;
        IAudioCaptureClient capture;
        IntPtr eventHandle;
        bool eventDriven;
        bool floating;
        int formatTag, channels, rate, blockAlign;
        Guid subFormat;
        int ringPos;
        bool hasFrame;
        double peak;
        int lastSound;
        int demoTick;
        int lastData;                 // TickCount of the last analysis, published under gate
        int packets;
        volatile string lastError = "", stage = "new";
        volatile bool stopping, paused;

        public AudioCapture(Action soundCallback, bool demoMode)
            : this()
        {
            onSound = soundCallback;
            demo = demoMode;
            thread = new System.Threading.Thread(Loop);
            thread.IsBackground = true;
            thread.Priority = System.Threading.ThreadPriority.BelowNormal;
            thread.Name = "DeskHider spectrum";
            thread.Start();
        }

        AudioCapture()
        {
            for (int i = 0; i < Window; i++)
                window[i] = 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / (Window - 1));
        }

        public void Pause(bool value)
        {
            paused = value;
        }

        public string Status
        {
            get
            {
                lock (gate)
                {
                    string kind = floating ? "float" : "pcm16";
                    if (formatTag != 0) kind += (formatTag == 0xFFFE ? "/ext" : "/tag" + formatTag);
                    return kind + "/" + channels + "ch/" + rate + "Hz" +
                           " packets=" + packets + (Environment.TickCount - lastData < 350 ? " playing" : " silent") +
                           (lastError.Length == 0 ? "" : " hr=" + lastError);
                }
            }
        }

        // Feeds a known tone through the FFT and the band table, so the analysis can be checked
        // without any sound playing. A 1 kHz sine at -40 dB should land in band 29 at about 0.40.
        public static string DspProbe()
        {
            AudioCapture capture = new AudioCapture();
            capture.rate = 48000;
            capture.BuildBands();
            capture.hasFrame = true;
            for (int i = 0; i < capture.window.Length; i++)
                capture.real[i] = 0.01 * Math.Sin(2 * Math.PI * 1000 * i / 48000.0) * capture.window[i];
            capture.Measure(false);
            int best = 0;
            for (int b = 1; b < Bands; b++) if (capture.frame[b] > capture.frame[best]) best = b;
            double lo = 45 * Math.Pow(15000 / 45.0, best / (double) Bands);
            return "dsp 1kHz@-40dB -> band " + best + " (" + (int) lo + "Hz+) level " + capture.frame[best].ToString("F2") +
                   " neighbours " + capture.frame[Math.Max(0, best - 1)].ToString("F2") + "/" + capture.frame[Math.Min(Bands - 1, best + 1)].ToString("F2");
        }

        // Copies the latest band levels. active is false once the system has been silent for a moment.
        public bool Read(float[] into)
        {
            lock (gate)
            {
                Array.Copy(levels, into, Bands);
                return Environment.TickCount - lastData < 350;
            }
        }

        void Loop()
        {
            while (!stopping)
            {
                if (paused) { System.Threading.Thread.Sleep(120); continue; }
                if (demo) { Demo(); System.Threading.Thread.Sleep(33); continue; }
                if (client == null && !Open()) { System.Threading.Thread.Sleep(1500); continue; }      // no default device yet: try again shortly
                if (!Pump()) { Close(); System.Threading.Thread.Sleep(1500); continue; }
                if (eventDriven) WaitForSingleObject(eventHandle, 100);        // signalled at every device period
                else System.Threading.Thread.Sleep(10);
            }
            Close();
        }

        bool Open()
        {
            bool ok = OpenStream();
            if (!ok) Close();
            return ok;
        }

        bool OpenStream()
        {
            try
            {
                stage = "enumerator";
                enumerator = (IMMDeviceEnumerator) new EnumeratorObject();
                stage = "GetDefaultAudioEndpoint";
                int hr = enumerator.GetDefaultAudioEndpoint(Render, ConsoleRole, out device);
                if (hr != 0 || device == null) { Fail(hr); return false; }
                stage = "Activate";
                Guid clientiid = typeof(IAudioClient).GUID;
                object service;
                hr = device.Activate(ref clientiid, ClsctxAll, IntPtr.Zero, out service);
                if (hr != 0 || service == null) { Fail(hr); return false; }
                client = (IAudioClient) service;
                stage = "GetMixFormat";
                IntPtr format;
                hr = client.GetMixFormat(out format);
                if (hr != 0 || format == IntPtr.Zero) { Fail(hr); return false; }
                bool usable = ReadFormat(format);
                if (usable)
                {
                    // Event-driven with the default buffer is the arrangement the Windows loopback
                    // sample uses; polling with a generous buffer is the fallback.
                    stage = "Initialize(event)";
                    hr = client.Initialize(ShareModeShared, StreamFlagsLoopback | StreamFlagsEventCallback, 0, 0, format, IntPtr.Zero);
                    if (hr == 0)
                    {
                        eventHandle = CreateEvent(IntPtr.Zero, false, false, null);
                        hr = client.SetEventHandle(eventHandle);
                        eventDriven = hr == 0;
                    }
                    if (!eventDriven)
                    {
                        DropEvent();
                        stage = "Initialize(200ms)";
                        hr = client.Initialize(ShareModeShared, StreamFlagsLoopback, 2000000, 0, format, IntPtr.Zero);
                        if (hr != 0)
                        {
                            stage = "Initialize(0)";
                            hr = client.Initialize(ShareModeShared, StreamFlagsLoopback, 0, 0, format, IntPtr.Zero);
                        }
                    }
                }
                Marshal.FreeCoTaskMem(format);
                if (!usable) { Fail(-1); return false; }
                if (hr != 0) { Fail(hr); return false; }
                stage = "GetService";
                Guid captureiid = typeof(IAudioCaptureClient).GUID;
                hr = client.GetService(ref captureiid, out service);
                if (hr != 0 || service == null) { Fail(hr); return false; }
                capture = (IAudioCaptureClient) service;
                stage = "Start";
                hr = client.Start();
                if (hr != 0) { Fail(hr); return false; }

                BuildBands();
                ringPos = 0;
                hasFrame = false;
                peak = 0.45;
                lastError = "";
                stage = eventDriven ? "running(event)" : "running(poll)";
                return true;
            }
            catch (Exception ex)
            {
                Fail(Marshal.GetHRForException(ex), "at " + stage + ": " + ex.Message);
                return false;
            }
        }

        void DropEvent()
        {
            if (eventHandle != IntPtr.Zero) CloseHandle(eventHandle);
            eventHandle = IntPtr.Zero;
            eventDriven = false;
        }

        void Fail(int hr)
        {
            Fail(hr, "at " + stage);
        }

        void Fail(int hr, string detail)
        {
            lastError = "0x" + hr.ToString("X8") + " " + detail;
        }

        bool ReadFormat(IntPtr format)
        {
            formatTag = (ushort) Marshal.ReadInt16(format, 0);            // unsigned: 0xFFFE is the extensible tag
            channels = Marshal.ReadInt16(format, 2);
            rate = Marshal.ReadInt32(format, 4);
            blockAlign = Marshal.ReadInt16(format, 12);
            int bits = Marshal.ReadInt16(format, 14);
            floating = formatTag == 3;                                     // WAVE_FORMAT_IEEE_FLOAT
            if (formatTag == 0xFFFE)                                       // WAVE_FORMAT_EXTENSIBLE: look at the sub-format
            {
                subFormat = (Guid) Marshal.PtrToStructure(IntPtr.Add(format, 24), typeof(Guid));
                floating = subFormat == SubFormatFloat;
            }
            return channels > 0 && rate > 0 && blockAlign > 0 && (floating || bits == 16);
        }

        // Drains the capture buffer. Returns false when the stream is unusable (the default
        // device has changed or gone); the caller reopens it.
        bool Pump()
        {
            try
            {
                uint packet;
                int hr = capture.GetNextPacketSize(out packet);
                if (hr != 0) { Fail(hr); return false; }
                bool got = false;
                while (packet > 0)
                {
                    IntPtr data;
                    uint frames, flags;
                    ulong devicePosition, qpc;
                    hr = capture.GetBuffer(out data, out frames, out flags, out devicePosition, out qpc);
                    if (hr != 0) { Fail(hr); return false; }
                    if (frames > 0)
                    {
                        got = true;
                        packets++;
                        int bytes = (int) frames * blockAlign;
                        if ((flags & BufferFlagSilent) == 0) Consume(data, bytes, frames);
                        else for (int i = 0; i < frames; i++) Push(0);
                    }
                    capture.ReleaseBuffer(frames);
                    hr = capture.GetNextPacketSize(out packet);
                    if (hr != 0) { Fail(hr); return false; }
                }
                if (!got) return true;
                // Loopback delivers nothing at all while the system is silent, and a stream that
                // has been idle that long can replay stale audio when sound comes back, so it is
                // restarted on the first packet after a long pause.
                bool resumed = Environment.TickCount - lastData > 2000;
                Analyze();
                if (resumed)
                {
                    client.Stop();
                    client.Reset();
                    client.Start();
                }
                return true;
            }
            catch (Exception ex) { Fail(-1, ex.Message); return false; }
        }

        void Consume(IntPtr data, int bytes, uint frames)
        {
            if (buffer.Length < bytes) buffer = new byte[bytes];
            Marshal.Copy(data, buffer, 0, bytes);
            int sampleBytes = floating ? 4 : 2;
            for (int offset = 0; offset + blockAlign <= bytes; offset += blockAlign)
            {
                float mono = 0;
                for (int c = 0; c < channels; c++)
                {
                    int at = offset + c * sampleBytes;
                    if (at + sampleBytes > bytes) break;
                    mono += floating ? BitConverter.ToSingle(buffer, at) : BitConverter.ToInt16(buffer, at) / 32768f;
                }
                Push(mono / channels);
            }
        }

        void Push(float sample)
        {
            ring[ringPos] = sample;
            ringPos = (ringPos + 1) & (Window - 1);
            if (ringPos == 0) hasFrame = true;
        }

        // Log-spaced bands from 45 Hz to 15 kHz, with a little treble lift so cymbals and
        // voices show up next to the bass instead of disappearing under it.
        void BuildBands()
        {
            double binHz = rate / (double) Window;
            for (int b = 0; b < Bands; b++)
            {
                double low = 45 * Math.Pow(15000 / 45.0, b / (double) Bands);
                double high = 45 * Math.Pow(15000 / 45.0, (b + 1) / (double) Bands);
                int lo = Math.Max(1, (int) (low / binHz));
                int hi = Math.Max(lo + 1, (int) Math.Ceiling(high / binHz));
                if (hi > Window / 2) hi = Window / 2;
                bandLow[b] = lo;
                bandHigh[b] = hi;
                tilt[b] = Math.Max(0, 3.5 * Math.Log(Math.Sqrt(low * high) / 250.0, 2));
            }
        }

        // A made-up signal with a slow kick in the bass and a rolling swell above it: enough
        // life to judge the look of the spectrum without any sound.
        void Demo()
        {
            demoTick++;
            double max = 0;
            for (int b = 0; b < Bands; b++)
            {
                double t = b / (double) Bands;
                double kick = Math.Max(0, Math.Sin(demoTick * 0.21)) * Math.Exp(-t * 6);
                double swell = 0.5 + 0.5 * Math.Sin(demoTick * 0.07 + t * 9) * Math.Sin(demoTick * 0.031 + t * 4);
                double level = Math.Max(0, Math.Min(1, 0.06 + kick * 0.95 + swell * 0.5 * (1 - t * 0.6) + random.NextDouble() * 0.15 * (1 - t)));
                frame[b] = (float) level;
                if (level > max) max = level;
            }
            int now = Environment.TickCount;
            lock (gate)
            {
                Array.Copy(frame, levels, Bands);
                lastData = now;
            }
            if (max > 0.02)
            {
                if (now - lastSound > 400 && onSound != null)
                    try { onSound(); } catch { }
                lastSound = now;
            }
        }

        void Analyze()
        {
            if (!hasFrame) return;
            for (int i = 0; i < Window; i++)
            {
                real[i] = ring[(ringPos + i) & (Window - 1)] * window[i];
                imag[i] = 0;
            }
            double loudest = Measure(true);

            int now = Environment.TickCount;
            lock (gate)
            {
                Array.Copy(frame, levels, Bands);
                lastData = now;
            }
            if (loudest > 0.02)
            {
                if (now - lastSound > 400 && onSound != null)
                    try { onSound(); } catch { }
                lastSound = now;
            }
        }

        // FFT of real/imag in place, then the band levels into frame. With gain on, quiet output
        // is lifted (never cut) against the slow-moving maximum heard over the last seconds.
        // Returns the loudest band before any lift.
        double Measure(bool gain)
        {
            Fft(real, imag);

            double max = 0;
            for (int b = 0; b < Bands; b++)
            {
                // The mean magnitude suits the broadband parts of music, but a single sustained
                // note gets thinner the wider its band is, so half the loudest bin counts too.
                double sum = 0, loudest = 0;
                for (int k = bandLow[b]; k < bandHigh[b]; k++)
                {
                    double bin = Math.Sqrt(real[k] * real[k] + imag[k] * imag[k]);
                    sum += bin;
                    if (bin > loudest) loudest = bin;
                }
                double value = Math.Max(sum / Math.Max(1, bandHigh[b] - bandLow[b]), loudest * 0.5);
                double magnitude = value * 4 / Window;                         // a full-scale sine reads 1
                double db = 20 * Math.Log10(magnitude + 1e-7);
                double level = (db + 58 + tilt[b]) / 46;
                if (level < 0) level = 0;
                else if (level > 1) level = 1;
                frame[b] = (float) level;
                if (level > max) max = level;
            }

            double boost = 1;
            if (gain)
            {
                peak += (max - peak) * (max > peak ? 0.3 : 0.008);
                boost = Math.Max(1, Math.Min(3, 0.9 / Math.Max(peak, 0.1)));
            }
            for (int b = 0; b < Bands; b++) frame[b] = (float) Math.Min(1, frame[b] * boost);
            return max;
        }

        // In-place radix-2 FFT with a bit-reversal permutation.
        static void Fft(double[] re, double[] im)
        {
            int n = re.Length;
            for (int i = 1, j = 0; i < n; i++)
            {
                int bit = n >> 1;
                for (; (j & bit) != 0; bit >>= 1) j ^= bit;
                j ^= bit;
                if (i < j)
                {
                    double t = re[i]; re[i] = re[j]; re[j] = t;
                    t = im[i]; im[i] = im[j]; im[j] = t;
                }
            }
            for (int len = 2; len <= n; len <<= 1)
            {
                double angle = -2 * Math.PI / len, wr = Math.Cos(angle), wi = Math.Sin(angle);
                for (int i = 0; i < n; i += len)
                {
                    double cr = 1, ci = 0;
                    for (int j = 0; j < len / 2; j++)
                    {
                        int a = i + j, b = i + j + len / 2;
                        double vr = re[b] * cr - im[b] * ci, vi = re[b] * ci + im[b] * cr;
                        re[b] = re[a] - vr;
                        im[b] = im[a] - vi;
                        re[a] += vr;
                        im[a] += vi;
                        double nr = cr * wr - ci * wi, ni = cr * wi + ci * wr;
                        cr = nr;
                        ci = ni;
                    }
                }
            }
        }

        void Close()
        {
            try { if (capture != null) Marshal.ReleaseComObject(capture); } catch { }
            capture = null;
            try { if (client != null) { client.Stop(); Marshal.ReleaseComObject(client); } } catch { }
            client = null;
            DropEvent();
            try { if (device != null) Marshal.ReleaseComObject(device); } catch { }
            device = null;
            try { if (enumerator != null) Marshal.ReleaseComObject(enumerator); } catch { }
            enumerator = null;
        }

        public void Dispose()
        {
            stopping = true;
            try { thread.Join(1500); } catch { }
            lock (gate) Close();        // only reached if the thread did not get there itself
        }

        // Opens the stream for a moment and reports what came out of it, without drawing anything.
        public static string Probe()
        {
            using (AudioCapture capture = new AudioCapture(null, false))
            {
                System.Threading.Thread.Sleep(1500);
                return capture.Status + " | configs: " + ConfigProbe();
            }
        }

        // Tries the Initialize variants on the default render device, without starting any of
        // them, and reports each HRESULT: tells a loopback problem from a device problem.
        static string ConfigProbe()
        {
            StringBuilder sb = new StringBuilder();
            IMMDeviceEnumerator enumerator = null;
            IMMDevice device = null;
            try
            {
                enumerator = (IMMDeviceEnumerator) new EnumeratorObject();
                IMMDevice found;
                int hr = enumerator.GetDefaultAudioEndpoint(Render, ConsoleRole, out found);
                device = found;
                if (hr != 0) return "GetDefaultAudioEndpoint " + hr.ToString("X8");
                Guid iid = typeof(IAudioClient).GUID;
                IAudioClient first = Activate(device, iid);
                if (first == null) return "Activate failed";
                IntPtr format;
                hr = first.GetMixFormat(out format);
                if (hr != 0) return "GetMixFormat " + hr.ToString("X8");
                sb.Append("format[").Append(DescribeFormat(format)).Append("] ");
                IntPtr closest;
                hr = first.IsFormatSupported(ShareModeShared, format, out closest);
                sb.Append("IsFormatSupported=").Append(hr.ToString("X8")).Append(' ');
                Marshal.ReleaseComObject(first);

                uint[,] variants = new uint[,] { { StreamFlagsLoopback, 2000000 }, { StreamFlagsLoopback, 0 }, { 0, 2000000 }, { StreamFlagsLoopback | 0x40000, 0 } };
                string[] names = { "loopback/200ms", "loopback/0", "plain/200ms", "loopback+event/0" };
                for (int i = 0; i < names.Length; i++)
                {
                    IAudioClient client = Activate(device, iid);        // a fresh client for every try
                    sb.Append(names[i]).Append('=');
                    if (client == null) sb.Append("activate-failed ");
                    else
                    {
                        sb.Append(client.Initialize(ShareModeShared, variants[i, 0], variants[i, 1], 0, format, IntPtr.Zero).ToString("X8")).Append(' ');
                        Marshal.ReleaseComObject(client);
                    }
                }
                Marshal.FreeCoTaskMem(format);

                // the same loopback stream through the other endpoint roles and with automatic
                // sample-rate conversion: tells "this device" from "every device"
                string[] roleNames = { "console", "multimedia", "communications" };
                for (int role = 0; role < roleNames.Length; role++)
                {
                    IMMDevice other = null;
                    IAudioClient otherClient = null;
                    try
                    {
                        enumerator.GetDefaultAudioEndpoint(Render, role, out other);
                        if (other == null) { sb.Append(roleNames[role]).Append("=none "); continue; }
                        if (role == 0)
                        {
                            string id; uint state;
                            other.GetId(out id);
                            other.GetState(out state);
                            sb.Append("default=").Append(id.Substring(Math.Max(0, id.Length - 12))).Append("/state").Append(state).Append(' ');
                        }
                        otherClient = Activate(other, iid);
                        if (otherClient == null) { sb.Append(roleNames[role]).Append("=activate-failed "); continue; }
                        IntPtr otherFormat;
                        if (otherClient.GetMixFormat(out otherFormat) == 0)
                        {
                            sb.Append(roleNames[role]).Append("loopback=")
                              .Append(otherClient.Initialize(ShareModeShared, StreamFlagsLoopback | 0x40000, 0, 0, otherFormat, IntPtr.Zero).ToString("X8")).Append(' ');
                            if (role == 0)
                                sb.Append("loopback+autoconvert=")
                                  .Append(otherClient.Initialize(ShareModeShared, StreamFlagsLoopback | 0x40000 | 0x80000000, 0, 0, otherFormat, IntPtr.Zero).ToString("X8")).Append(' ');
                            Marshal.FreeCoTaskMem(otherFormat);
                        }
                    }
                    catch (Exception ex) { sb.Append(roleNames[role]).Append("=").Append(Marshal.GetHRForException(ex).ToString("X8")).Append(' '); }
                    finally
                    {
                        try { if (otherClient != null) Marshal.ReleaseComObject(otherClient); } catch { }
                        try { if (other != null) Marshal.ReleaseComObject(other); } catch { }
                    }
                }
            }
            catch (Exception ex) { sb.Append("exception " + Marshal.GetHRForException(ex).ToString("X8") + " " + ex.Message); }
            finally
            {
                try { if (device != null) Marshal.ReleaseComObject(device); } catch { }
                try { if (enumerator != null) Marshal.ReleaseComObject(enumerator); } catch { }
            }
            return sb.ToString().TrimEnd();
        }

        static IAudioClient Activate(IMMDevice device, Guid iid)
        {
            object service;
            int hr = device.Activate(ref iid, ClsctxAll, IntPtr.Zero, out service);
            if (hr != 0 || service == null) return null;
            return (IAudioClient) service;
        }

        // The WAVEFORMATEX bytes that GetMixFormat handed over, for the self-test.
        static string DescribeFormat(IntPtr format)
        {
            short tag = Marshal.ReadInt16(format, 0);
            short channels = Marshal.ReadInt16(format, 2);
            int rate = Marshal.ReadInt32(format, 4);
            short align = Marshal.ReadInt16(format, 12);
            short bits = Marshal.ReadInt16(format, 14);
            short extra = Marshal.ReadInt16(format, 16);
            string text = "tag=" + ((ushort) tag).ToString("X4") + " ch=" + channels + " rate=" + rate + " align=" + align + " bits=" + bits + " cbSize=" + extra;
            if (extra >= 22)
            {
                Guid sub = (Guid) Marshal.PtrToStructure(IntPtr.Add(format, 24), typeof(Guid));
                text += " valid=" + Marshal.ReadInt16(format, 18) + " sub=" + sub;
            }
            return text;
        }
    }

    // Draws one frame of the spectrum: thin bars standing on a glowing line, a soft halo around
    // both, and a mirrored, fading reflection under the line. The bitmap it hands back belongs
    // to the renderer and is reused for every frame.
    public class SpectrumRenderer : IDisposable
    {
        public const int Bands = AudioCapture.Bands;
        const int ReflectionStrips = 14;

        public readonly int Width, Height, BaselineY;
        readonly bool vertical;
        readonly int flatWidth, flatHeight;
        readonly int maxBarHeight, barsLeft, barWidth, pitch, lineHeight, reflectionHeight, bloom;
        readonly Bitmap sharp, surface, glowNear, glowFar, verticalSurface;
        readonly ImageAttributes glowNearAttributes, glowFarAttributes;
        readonly ImageAttributes[] reflectionAttributes;
        Palette palette;
        LinearGradientBrush barBrush, lineBrush;

        public static int Scale(float value, float dpi)
        {
            return (int) Math.Floor(value * dpi + 0.5f);
        }

        public SpectrumRenderer(float dpi) : this(dpi, false)
        {
        }

        public SpectrumRenderer(float dpi, bool vertical)
        {
            this.vertical = vertical;
            dpi = Math.Max(0.75f, dpi);
            barWidth = Math.Max(2, Scale(3, dpi));
            int gap = Math.Max(2, Scale(2.4f, dpi));
            pitch = barWidth + gap;
            int margin = Scale(44, dpi);
            flatWidth = Bands * pitch - gap + margin * 2;
            barsLeft = margin;
            maxBarHeight = Scale(50, dpi);
            lineHeight = Math.Max(2, Scale(1.6f, dpi));
            BaselineY = Scale(8, dpi) + maxBarHeight;
            reflectionHeight = Scale(20, dpi);
            flatHeight = BaselineY + lineHeight + reflectionHeight + Scale(6, dpi);
            Width = vertical ? flatHeight : flatWidth;
            Height = vertical ? flatWidth : flatHeight;
            bloom = Scale(10, dpi);

            sharp = new Bitmap(flatWidth, flatHeight, PixelFormat.Format32bppArgb);
            surface = new Bitmap(flatWidth, flatHeight, PixelFormat.Format32bppArgb);
            glowNear = new Bitmap(Ceil(flatWidth, 5), Ceil(flatHeight, 5), PixelFormat.Format32bppArgb);
            glowFar = new Bitmap(Ceil(flatWidth, 10), Ceil(flatHeight, 10), PixelFormat.Format32bppArgb);
            verticalSurface = vertical ? new Bitmap(Width, Height, PixelFormat.Format32bppArgb) : null;
            glowNearAttributes = Alpha(0.6f);
            glowFarAttributes = Alpha(0.3f);
            reflectionAttributes = new ImageAttributes[ReflectionStrips];
            for (int i = 0; i < ReflectionStrips; i++)
                reflectionAttributes[i] = Alpha(0.45f * (1f - i / (float) ReflectionStrips));
            SetPalette(WallpaperPalette.Fallback());
        }

        static int Ceil(int value, int by)
        {
            return (value + by - 1) / by;
        }

        static ImageAttributes Alpha(float factor)
        {
            ColorMatrix matrix = new ColorMatrix();
            matrix.Matrix33 = factor;              // the alpha row: scales every pixel's opacity
            ImageAttributes attributes = new ImageAttributes();
            attributes.SetColorMatrix(matrix);
            return attributes;
        }

        static ColorBlend Stops(float[] positions, params Color[] colors)
        {
            ColorBlend blend = new ColorBlend();
            blend.Positions = positions;
            blend.Colors = colors;
            return blend;
        }

        public void SetPalette(Palette value)
        {
            palette = value;
            if (barBrush != null) barBrush.Dispose();
            if (lineBrush != null) lineBrush.Dispose();
            barBrush = new LinearGradientBrush(new Rectangle(barsLeft, 0, flatWidth - barsLeft * 2, 1), value.Light, value.Second, 0f);
            barBrush.InterpolationColors = Stops(new float[] { 0f, 0.55f, 1f }, value.Light, value.Accent, value.Second);
            lineBrush = new LinearGradientBrush(new Rectangle(0, BaselineY, flatWidth, lineHeight), value.Accent, value.Second, 0f);
            lineBrush.InterpolationColors = Stops(new float[] { 0f, 0.05f, 0.55f, 0.95f, 1f },
                Color.FromArgb(0, value.Accent), Color.FromArgb(170, value.Light), Color.FromArgb(225, value.Accent),
                Color.FromArgb(170, value.Second), Color.FromArgb(0, value.Second));
        }

        public Bitmap Render(float[] heights)
        {
            // 1. The sharp layer: the line and the bars. Transparent pixels carry the accent colour
            //    at zero opacity, so the blur below interpolates between shades of the accent instead
            //    of towards black and never darkens the halo.
            using (Graphics g = Graphics.FromImage(sharp))
            {
                g.Clear(Color.FromArgb(0, palette.Accent));
                g.SmoothingMode = SmoothingMode.None;
                g.PixelOffsetMode = PixelOffsetMode.None;
                g.FillRectangle(lineBrush, 0, BaselineY, flatWidth, lineHeight);
                for (int i = 0; i < Bands && i < heights.Length; i++)
                {
                    int h = Scale(heights[i], maxBarHeight);
                    if (h < 1) continue;
                    if (h < 2) h = 2;
                    g.FillRectangle(barBrush, barsLeft + i * pitch, BaselineY - h, barWidth, h);
                }
            }

            // 2. Two shrunken copies of it, which become the halo once drawn back at full size
            Blur(glowNear);
            Blur(glowFar);

            // 3. Compose: halo, reflection of the bars under the line, then the sharp layer on top
            using (Graphics g = Graphics.FromImage(surface))
            {
                g.Clear(Color.Transparent);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(glowNear, new Rectangle(0, 0, flatWidth, flatHeight), 0, 0, glowNear.Width, glowNear.Height,
                    GraphicsUnit.Pixel, glowNearAttributes);
                g.DrawImage(glowFar, new Rectangle(-bloom, -bloom, flatWidth + bloom * 2, flatHeight + bloom * 2), 0, 0, glowFar.Width, glowFar.Height,
                    GraphicsUnit.Pixel, glowFarAttributes);

                g.InterpolationMode = InterpolationMode.NearestNeighbor;
                g.PixelOffsetMode = PixelOffsetMode.Half;
                int strip = Math.Max(1, reflectionHeight / ReflectionStrips);
                Rectangle span = new Rectangle(barsLeft - pitch, 0, flatWidth - (barsLeft - pitch) * 2, strip);
                for (int i = 0; i < ReflectionStrips; i++)
                {
                    if (BaselineY - (i + 1) * strip < 0) break;
                    Rectangle from = new Rectangle(span.X, BaselineY - (i + 1) * strip, span.Width, strip);
                    Rectangle to = new Rectangle(span.X, BaselineY + lineHeight + i * strip, span.Width, strip);
                    g.DrawImage(sharp, to, from.X, from.Y, from.Width, from.Height, GraphicsUnit.Pixel, reflectionAttributes[i]);
                }

                g.PixelOffsetMode = PixelOffsetMode.None;
                g.DrawImageUnscaled(sharp, 0, 0);
            }

            if (!vertical) return surface;

            // Turn the flat strip on its side: the bars then grow horizontally out of a vertical
            // baseline, giving the upright spectrum that sits beside a side-mounted Dock.
            using (Graphics g = Graphics.FromImage(verticalSurface))
            {
                g.Clear(Color.Transparent);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.TranslateTransform(Width / 2f, Height / 2f);
                g.RotateTransform(90f);
                g.DrawImage(surface, -flatWidth / 2f, -flatHeight / 2f, flatWidth, flatHeight);
            }
            return verticalSurface;
        }

        void Blur(Bitmap target)
        {
            using (Graphics g = Graphics.FromImage(target))
            {
                g.Clear(Color.FromArgb(0, palette.Accent));
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(sharp, new Rectangle(0, 0, target.Width, target.Height), 0, 0, flatWidth, flatHeight, GraphicsUnit.Pixel);
            }
        }

        public void Dispose()
        {
            sharp.Dispose();
            surface.Dispose();
            glowNear.Dispose();
            glowFar.Dispose();
            if (verticalSurface != null) verticalSurface.Dispose();
            glowNearAttributes.Dispose();
            glowFarAttributes.Dispose();
            foreach (ImageAttributes attributes in reflectionAttributes) attributes.Dispose();
            if (barBrush != null) barBrush.Dispose();
            if (lineBrush != null) lineBrush.Dispose();
        }
    }

    // The window the spectrum lives in: a layered, click-through, never-activating strip that
    // hangs just above the Dock and follows it.
    class SpectrumForm : Form
    {
        const int WS_EX_LAYERED = 0x00080000;
        const int WS_EX_TOOLWINDOW = 0x00000080;
        const int WS_EX_TRANSPARENT = 0x00000020;
        const int WS_EX_NOACTIVATE = 0x08000000;
        const int ULW_ALPHA = 0x00000002;
        const byte AC_SRC_ALPHA = 0x01;
        const int HWND_TOPMOST = -1;
        const int HWND_NOTOPMOST = -2;
        const uint SWP_NOMOVE = 0x0002, SWP_NOSIZE = 0x0001, SWP_NOACTIVATE = 0x0010;
        const uint SW_HIDE = 0, SW_SHOWNA = 8;
        const int FrameMs = 30, IdleMs = 250, IdleAlpha = 150;

        [StructLayout(LayoutKind.Sequential)] struct POINT { public int x; public int y; }
        [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx; public int cy; }
        [StructLayout(LayoutKind.Sequential)] struct BLENDFUNCTION
        {
            public byte BlendOp;
            public byte BlendFlags;
            public byte SourceConstantAlpha;
            public byte AlphaFormat;
        }
        [StructLayout(LayoutKind.Sequential)] struct BITMAPINFOHEADER
        {
            public uint biSize;
            public int biWidth, biHeight;
            public ushort biPlanes, biBitCount;
            public uint biCompression, biSizeImage;
            public int biXPelsPerMeter, biYPelsPerMeter;
            public uint biClrUsed, biClrImportant;
        }
        [StructLayout(LayoutKind.Sequential)] struct BITMAPINFO { public BITMAPINFOHEADER bmiHeader; public uint bmiColors; }

        [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
        [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr dst, ref POINT dstPos,
            ref SIZE size, IntPtr src, ref POINT srcPos, int colorKey, ref BLENDFUNCTION blend, int flags);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll", CharSet = CharSet.Auto)] static extern int GetClassName(IntPtr hwnd, StringBuilder className, int maxCount);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, uint command);
        [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern IntPtr CreateDIBSection(IntPtr dc, ref BITMAPINFO info, uint usage, out IntPtr bits, IntPtr section, uint offset);

        readonly Func<Rectangle> anchor;          // where the Dock is right now
        readonly Func<int> dockSide;              // 0 flat, 1 upright at the left edge, 2 at the right
        readonly float dpi;
        SpectrumRenderer renderer;                // re-created when the Dock changes orientation
        readonly AudioCapture capture;
        readonly Timer timer = new Timer();
        readonly float[] heights = new float[SpectrumRenderer.Bands], levels = new float[SpectrumRenderer.Bands];
        int[] pixels;                             // staging buffer: premultiplied for UpdateLayeredWindow
        readonly int gap, dockGap;
        float energy;                             // 0 silent → 1 loud; dims the whole strip when idle
        bool verticalMode;
        bool active, suppressed;
        bool desktopActive = true;                // same desktop-layer rule as the Dock
        IntPtr lastForeground = IntPtr.Zero;
        int wallpaperCheck;
        string wallpaperPath = "";
        DateTime wallpaperStamp = DateTime.MinValue;
        IntPtr screenDc, memoryDc, bitmap, previous, bits;
        bool released;

        public SpectrumForm(Func<Rectangle> dockBounds, Func<int> dockSide, float dpi, bool demo)
        {
            anchor = dockBounds;
            this.dockSide = dockSide;
            this.dpi = dpi;
            verticalMode = dockSide() != 0;
            renderer = new SpectrumRenderer(dpi, verticalMode);
            pixels = new int[renderer.Width * renderer.Height];
            gap = Math.Max(2, SpectrumRenderer.Scale(4, dpi));
            dockGap = SpectrumRenderer.Scale(56, dpi);
            capture = new AudioCapture(delegate
            {
                // sound after a pause: wake the timer up at once instead of on its next idle tick
                if (active || !IsHandleCreated || IsDisposed) return;
                try
                {
                    BeginInvoke((MethodInvoker) delegate { if (!IsDisposed && !released) timer.Interval = FrameMs; });
                }
                catch { }
            }, demo);

            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;

            AutoScaleMode = AutoScaleMode.None;
            Text = "DeskHider Spectrum";
            Bounds = Place(anchor());
            timer.Tick += delegate { Tick(); };
            RefreshPalette(true);
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE;
                return cp;
            }
        }

        protected override bool ShowWithoutActivation { get { return true; } }
        protected override void OnPaintBackground(PaintEventArgs e) { }

        // Beside an upright Dock, or under a flat one; if a bottom-mounted Dock leaves no room
        // underneath, the strip flips above it. Without a Dock, bottom centre of the screen.
        Rectangle Place(Rectangle dock)
        {
            Rectangle screen = Screen.PrimaryScreen.Bounds;
            int side = dockSide();
            int left, top;
            if (dock.Width > 0 && dock.Height > 0)
            {
                if (side == 1)
                {
                    left = dock.Right + gap;
                    top = dock.Top + (dock.Height - renderer.Height) / 2;
                }
                else if (side == 2)
                {
                    left = dock.Left - renderer.Width - gap;
                    top = dock.Top + (dock.Height - renderer.Height) / 2;
                }
                else
                {
                    left = dock.Left + (dock.Width - renderer.Width) / 2;
                    // A flat Dock keeps the spectrum above it until the plate has climbed past
                    // the vertical middle of the screen; only then is there room below.
                    bool dockAboveMiddle = dock.Top < screen.Top + screen.Height / 2;
                    if (dockAboveMiddle)
                    {
                        top = dock.Bottom + gap;
                        if (top + renderer.Height > screen.Bottom)
                            top = dock.Top - renderer.Height - gap;
                    }
                    else
                    {
                        top = dock.Top - renderer.Height - gap;
                        if (top < screen.Top)
                            top = dock.Bottom + gap;
                    }
                }
            }
            else
            {
                left = screen.Left + (screen.Width - renderer.Width) / 2;
                top = Screen.PrimaryScreen.WorkingArea.Bottom - renderer.Height - dockGap;
            }
            left = Math.Max(screen.Left, Math.Min(left, screen.Right - renderer.Width));
            top = Math.Max(screen.Top, Math.Min(top, screen.Bottom - renderer.Height));
            return new Rectangle(left, top, renderer.Width, renderer.Height);
        }

        public void Follow()
        {
            if (IsDisposed || !IsHandleCreated) return;
            bool wantVertical = dockSide() != 0;
            if (wantVertical != verticalMode)
            {
                verticalMode = wantVertical;
                RebuildRenderer();
            }
            Rectangle wanted = Place(anchor());
            if (wanted != Bounds) Bounds = wanted;
        }

        void RebuildRenderer()
        {
            renderer.Dispose();
            renderer = new SpectrumRenderer(dpi, verticalMode);
            pixels = new int[renderer.Width * renderer.Height];
            if (IsHandleCreated && !released)
            {
                try { CreateSurface(); }
                catch { timer.Stop(); Hide(); }
            }
        }

        public void SetRunning(bool running)
        {
            capture.Pause(!running);
            if (!running)
            {
                timer.Stop();
                suppressed = false;
                if (Visible) Hide();
                return;
            }
            if (!Visible) Show();
            Follow();
            UpdateLayer();
            timer.Interval = FrameMs;
            if (!timer.Enabled) timer.Start();
        }

        // Hidden for the moment the desktop snapshot is taken for a fade, so the bars are never
        // baked into it; shown again right after.
        public void Suppress(bool hidden)
        {
            if (!IsHandleCreated || IsDisposed) return;
            if (hidden)
            {
                suppressed = Visible;
                if (suppressed) ShowWindow(Handle, SW_HIDE);
            }
            else if (suppressed)
            {
                suppressed = false;
                ShowWindow(Handle, SW_SHOWNA);
            }
        }

        void RefreshPalette(bool force)
        {
            string path = "";
            try { path = WallpaperPalette.CurrentPath(); } catch { }
            DateTime stamp = DateTime.MinValue;
            if (path.Length > 0)
                try { stamp = File.GetLastWriteTimeUtc(path); } catch { }
            if (!force && path == wallpaperPath && stamp == wallpaperStamp) return;
            wallpaperPath = path;
            wallpaperStamp = stamp;

            Palette palette = WallpaperPalette.Fallback();
            try
            {
                if (path.Length > 0 && File.Exists(path))
                    using (Bitmap small = WallpaperPalette.LoadSmall(path, 64, 40))
                        palette = WallpaperPalette.Extract(small);
            }
            catch { }
            renderer.SetPalette(palette);
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            try
            {
                // The spectrum is part of the desktop layer too: always behind app windows.
                Core.PlaceAtDesktopLayer(Handle);
                CreateSurface();
                timer.Interval = IdleMs;
                timer.Start();
            }
            catch { Close(); }
        }

        void CreateSurface()
        {
            DisposeSurface();
            screenDc = GetDC(IntPtr.Zero);
            memoryDc = CreateCompatibleDC(screenDc);
            BITMAPINFO info = new BITMAPINFO();
            info.bmiHeader.biSize = (uint) Marshal.SizeOf(typeof(BITMAPINFOHEADER));
            info.bmiHeader.biWidth = renderer.Width;
            info.bmiHeader.biHeight = -renderer.Height;     // top-down: the same row order as the GDI+ bitmap
            info.bmiHeader.biPlanes = 1;
            info.bmiHeader.biBitCount = 32;
            bitmap = CreateDIBSection(screenDc, ref info, 0, out bits, IntPtr.Zero, 0);
            if (bitmap == IntPtr.Zero) throw new Win32Exception();
            previous = SelectObject(memoryDc, bitmap);
        }

        void DisposeSurface()
        {
            if (memoryDc != IntPtr.Zero)
            {
                if (previous != IntPtr.Zero) SelectObject(memoryDc, previous);
                if (bitmap != IntPtr.Zero) DeleteObject(bitmap);
                DeleteDC(memoryDc);
                memoryDc = IntPtr.Zero;
                bitmap = IntPtr.Zero;
                previous = IntPtr.Zero;
            }
            if (screenDc != IntPtr.Zero)
            {
                ReleaseDC(IntPtr.Zero, screenDc);
                screenDc = IntPtr.Zero;
            }
            bits = IntPtr.Zero;
        }

        void Tick()
        {
            if (IsDisposed || !IsHandleCreated || released) return;
            try { UpdateLayer(); Frame(); }
            catch { timer.Stop(); Hide(); }        // purely cosmetic: never let it take the desk helper down
        }

        bool IsDesktopForeground(IntPtr foreground)
        {
            if (foreground == IntPtr.Zero || foreground == Handle) return true;

            StringBuilder name = new StringBuilder(64);
            if (GetClassName(foreground, name, name.Capacity) == 0) return true;
            string cls = name.ToString();
            return cls == "Progman" || cls == "WorkerW" ||
                   cls == "Shell_TrayWnd" || cls == "Shell_SecondaryTrayWnd";
        }

        // Sits on the desktop with the Dock: above the wallpaper, below every normal app window.
        void UpdateLayer()
        {
            if (!IsHandleCreated || IsDisposed) return;
            IntPtr foreground = GetForegroundWindow();
            bool desktop = IsDesktopForeground(foreground);
            if (desktop == desktopActive && foreground == lastForeground) return;
            desktopActive = desktop;
            lastForeground = foreground;

            Core.PlaceAtDesktopLayer(Handle);
        }

        void Frame()
        {
            Follow();
            int now = Environment.TickCount;
            if (now - wallpaperCheck > 4000)
            {
                wallpaperCheck = now;
                RefreshPalette(false);           // the wallpaper changed: repaint in its new colours
            }

            active = capture.Read(levels);
            bool moving = false;
            for (int i = 0; i < heights.Length; i++)
            {
                float target = 0;
                if (active)
                {
                    int left = Math.Max(0, i - 1), right = Math.Min(levels.Length - 1, i + 1);
                    target = (float) Math.Pow(0.25 * levels[left] + 0.5 * levels[i] + 0.25 * levels[right], 1.3);
                }
                float difference = target - heights[i];
                heights[i] += difference * (difference > 0 ? 0.55f : 0.17f);     // quick to rise, slower to fall
                if (Math.Abs(difference) < 0.004f) heights[i] = target;
                else moving = true;
            }

            float loudness = 0;
            if (active)
            {
                foreach (float level in levels) loudness += level;
                loudness /= levels.Length;
            }
            energy += (loudness - energy) * (loudness > energy ? 0.25f : 0.06f);
            if (Math.Abs(loudness - energy) > 0.01f) moving = true;

            float lit = Math.Max(0f, Math.Min(1f, energy * 2.4f));
            Push(IdleAlpha + (int) Math.Round((255 - IdleAlpha) * lit));
            timer.Interval = active || moving ? FrameMs : IdleMs;
        }

        // Renders a frame, premultiplies it (UpdateLayeredWindow wants premultiplied alpha, and
        // GDI+ stores straight alpha), and pushes it to the screen with the whole-strip opacity.
        void Push(int alpha)
        {
            Bitmap frame = renderer.Render(heights);
            BitmapData data = frame.LockBits(new Rectangle(0, 0, frame.Width, frame.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try { Marshal.Copy(data.Scan0, pixels, 0, pixels.Length); }
            finally { frame.UnlockBits(data); }

            for (int i = 0; i < pixels.Length; i++)
            {
                int p = pixels[i];
                int a = (p >> 24) & 255;
                if (a == 255) continue;
                if (a == 0) { pixels[i] = 0; continue; }
                int r = ((p >> 16) & 255) * a / 255, g = ((p >> 8) & 255) * a / 255, b = (p & 255) * a / 255;
                pixels[i] = (a << 24) | (r << 16) | (g << 8) | b;
            }
            Marshal.Copy(pixels, 0, bits, pixels.Length);

            POINT destination = new POINT();
            destination.x = Left;
            destination.y = Top;
            SIZE size = new SIZE();
            size.cx = frame.Width;
            size.cy = frame.Height;
            POINT source = new POINT();
            BLENDFUNCTION blend = new BLENDFUNCTION();
            blend.BlendOp = 0;
            blend.SourceConstantAlpha = (byte) alpha;
            blend.AlphaFormat = AC_SRC_ALPHA;
            UpdateLayeredWindow(Handle, screenDc, ref destination, ref size, memoryDc, ref source, 0, ref blend, ULW_ALPHA);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && !released)
            {
                released = true;
                timer.Stop();
                timer.Dispose();
                capture.Dispose();
                renderer.Dispose();
                DisposeSurface();
            }
            base.Dispose(disposing);
        }
    }

    public static class IslandBridge
    {
        static string Root()
        {
            string basePath = Environment.GetEnvironmentVariable("DESKHIDER_ROOT");
            return String.IsNullOrWhiteSpace(basePath) ? null : Path.Combine(basePath, "wisland");
        }

        static string Quote(string value)
        {
            return "\"" + value.Replace("\"", "\\\"") + "\"";
        }

        static string PythonPath(string root)
        {
            string python = Path.Combine(root, ".venv", "Scripts", "pythonw.exe");
            if (File.Exists(python)) return python;
            python = Path.Combine(root, "runtime", "pythonw.exe");
            return File.Exists(python) ? python : null;
        }

        static bool RunPython(string root, string python, string arguments)
        {
            ProcessStartInfo info = new ProcessStartInfo();
            info.FileName = python;
            info.Arguments = arguments;
            info.WorkingDirectory = root;
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.WindowStyle = ProcessWindowStyle.Hidden;
            info.EnvironmentVariables["PYTHONUTF8"] = "1";
            using (Process process = Process.Start(info)) { }
            return true;
        }

        public static bool Start(bool wake)
        {
            try
            {
                string root = Root();
                if (root == null) return false;
                string runner = Path.Combine(root, "run.pyw");
                if (!File.Exists(runner)) return false;
                string python = PythonPath(root);
                if (python != null)
                    return RunPython(root, python, "-B " + Quote(runner) + (wake ? " --wake" : ""));

                // The upstream launcher offers to run setup.bat when the local environment is absent.
                string launcher = Path.Combine(root, "wisland.vbs");
                if (!File.Exists(launcher)) return false;
                ProcessStartInfo info = new ProcessStartInfo();
                info.FileName = "wscript.exe";
                info.Arguments = Quote(launcher);
                info.WorkingDirectory = root;
                info.UseShellExecute = true;
                using (Process process = Process.Start(info)) { }
                return true;
            }
            catch (Exception ex)
            {
                Trace.WriteLine("Wisland start: " + ex.Message);
                return false;
            }
        }

        public static bool Stop()
        {
            try
            {
                string root = Root();
                if (root == null) return false;
                string runner = Path.Combine(root, "run.pyw");
                string python = PythonPath(root);
                if (python == null || !File.Exists(runner)) return false;
                return RunPython(root, python, "-B " + Quote(runner) + " --quit");
            }
            catch (Exception ex)
            {
                Trace.WriteLine("Wisland stop: " + ex.Message);
                return false;
            }
        }
    }

    public static class Core
    {
        [StructLayout(LayoutKind.Sequential)] struct POINT { public int x; public int y; }
        [StructLayout(LayoutKind.Sequential)] struct RECT { public int left; public int top; public int right; public int bottom; }
        [StructLayout(LayoutKind.Sequential)] struct APPBARDATA
        {
            public uint cbSize;
            public IntPtr hWnd;
            public uint uCallbackMessage;
            public uint uEdge;
            public RECT rc;
            public IntPtr lParam;
        }
        [StructLayout(LayoutKind.Sequential)] struct MSLLHOOKSTRUCT
        {
            public POINT pt;
            public uint mouseData;
            public uint flags;
            public uint time;
            public UIntPtr dwExtraInfo;
        }
        delegate IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam);

        const int WH_MOUSE_LL = 14;
        const int WM_LBUTTONDOWN = 0x0201;
        const int GWL_EXSTYLE = -20;
        const int WS_EX_LAYERED = 0x00080000;
        const int WS_EX_TRANSPARENT = 0x00000020;
        const uint LWA_ALPHA = 0x2;
        const int SW_HIDE = 0;
        const int SW_SHOW = 5;
        const uint GA_ROOT = 2;
        const uint LVM_GETITEMCOUNT = 0x1004;
        const uint LVM_GETITEMRECT = 0x100E;
        const uint PROCESS_VM_OPERATION = 0x0008;
        const uint PROCESS_VM_READ = 0x0010;
        const uint MEM_COMMIT = 0x1000;
        const uint MEM_RELEASE = 0x8000;
        const uint PAGE_READWRITE = 0x04;
        const int HWND_BOTTOM = 1;
        const int HWND_NOTOPMOST = -2;
        const uint GW_HWNDPREV = 3;
        const uint SWP_NOACTIVATE = 0x0010;
        const uint SWP_NOMOVE = 0x0002;
        const uint SWP_NOSIZE = 0x0001;
        const uint SRCCOPY = 0x00CC0020;
        const uint SPI_GETWORKAREA = 0x0030;
        const uint ABM_GETSTATE = 0x00000004;
        const uint ABM_SETSTATE = 0x0000000A;
        const int ABS_AUTOHIDE = 0x0001;

        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr childAfter, string className, string windowName);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder text, int maxCount);
        [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint command);
        [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT point);
        [DllImport("user32.dll")] static extern bool IsWindow(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int cmdShow);
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr hwnd, int index, int value);
        [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr insertAfter, int x, int y, int cx, int cy, uint flags);
        [DllImport("user32.dll")] static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint keyColor, byte alpha, uint flags);
        [DllImport("user32.dll", SetLastError = true)] static extern bool SystemParametersInfo(
            uint action, uint parameter, ref RECT value, uint flags);
        [DllImport("shell32.dll")] static extern IntPtr SHAppBarMessage(uint message, ref APPBARDATA data);
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] static extern int MapWindowPoints(IntPtr from, IntPtr to, ref RECT rect, uint count);
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out int pid);
        [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWindowsHookEx(int idHook, HookProc proc, IntPtr module, uint threadId);
        [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hook);
        [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook, int nCode, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
        [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
        [DllImport("kernel32.dll")] static extern IntPtr VirtualAllocEx(IntPtr process, IntPtr address, uint size, uint type, uint protect);
        [DllImport("kernel32.dll")] static extern bool VirtualFreeEx(IntPtr process, IntPtr address, uint size, uint flags);
        [DllImport("kernel32.dll")] static extern bool ReadProcessMemory(IntPtr process, IntPtr baseAddress, byte[] buffer, int size, out int read);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandle(string name);
        [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
        [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr dc, int x, int y, int width, int height, IntPtr source, int sourceX, int sourceY, uint raster);
        [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);

        const int Still = 0;              // nothing is animating
        const int DissolveOut = 1;        // the veil is fading away to reveal bare wallpaper
        const int DissolveIn = 2;         // the veil is fading up over bare wallpaper
        const int HoldForRepaint = 3;     // the veil is opaque, waiting for Explorer to draw the real icons

        // Explorer needs about 300ms to draw the icon layer after it is shown again, and nothing
        // makes it quicker, so the fade is carried by our own copy of that layer instead.
        const int PaintGraceMs = 400;

        static IntPtr listView;
        static IntPtr taskbar;
        static int taskbarCleanExStyle;   // the taskbar styles with only the bits we add removed
        static HookProc hookProc;
        static IntPtr hook;
        static NotifyIcon tray;
        static Timer ticker;
        static DockForm dock;
        internal static ContextMenuStrip openMenu;
        static SpectrumForm spectrum;
        static Veil veil;
        static Bitmap shownImage;         // the desktop as it looks with the icons, kept while they are hidden
        static int fadeMs = 320;
        static int phase = Still;
        static int animStart;
        static bool pendingToggle;
        static POINT pendingPoint;
        static int lastClickTick = int.MinValue;
        static POINT lastClickPoint;

        public class WorkAreaSnapshot
        {
            public int Left { get; set; }
            public int Top { get; set; }
            public int Right { get; set; }
            public int Bottom { get; set; }
            public int TaskbarState { get; set; }
        }

        static int savedTaskbarState;
        static bool workAreaSaved;
        static bool workAreaExpanded;

        static string WorkAreaFile { get { return Path.Combine(DockStore.FolderPath, "workarea.json"); } }

        static APPBARDATA NewAppBarData()
        {
            APPBARDATA data = new APPBARDATA();
            data.cbSize = (uint) Marshal.SizeOf(typeof(APPBARDATA));
            return data;
        }

        static int GetTaskbarState()
        {
            APPBARDATA data = NewAppBarData();
            return SHAppBarMessage(ABM_GETSTATE, ref data).ToInt32();
        }

        static bool SetTaskbarState(int state)
        {
            APPBARDATA data = NewAppBarData();
            data.lParam = new IntPtr(state);
            return SHAppBarMessage(ABM_SETSTATE, ref data) != IntPtr.Zero && GetTaskbarState() == state;
        }

        static bool SaveWorkArea()
        {
            if (workAreaSaved) return true;
            RECT current = new RECT();
            if (!SystemParametersInfo(SPI_GETWORKAREA, 0, ref current, 0)) return false;
            int taskbarState = GetTaskbarState();
            try
            {
                Directory.CreateDirectory(DockStore.FolderPath);
                WorkAreaSnapshot snapshot = new WorkAreaSnapshot();
                snapshot.Left = current.left;
                snapshot.Top = current.top;
                snapshot.Right = current.right;
                snapshot.Bottom = current.bottom;
                snapshot.TaskbarState = taskbarState;
                File.WriteAllText(WorkAreaFile, new JavaScriptSerializer().Serialize(snapshot));
                savedTaskbarState = taskbarState;
                workAreaSaved = true;
                workAreaExpanded = false;
                return true;
            }
            catch (Exception ex)
            {
                Trace.WriteLine("WorkArea save: " + ex.Message);
                return false;
            }
        }

        // Direct SPI_SETWORKAREA is rejected with ACCESS_DENIED on some Windows 11 sessions.
        // The documented AppBar auto-hide state releases the same reservation and is fully restored.
        static void ExpandWorkArea()
        {
            if (!workAreaSaved || workAreaExpanded) return;
            if (!SetTaskbarState(ABS_AUTOHIDE))
            {
                Trace.WriteLine("Taskbar auto-hide expand failed.");
                return;
            }
            workAreaExpanded = true;
        }

        static void RestoreWorkArea()
        {
            if (!workAreaSaved) return;
            if (workAreaExpanded && !SetTaskbarState(savedTaskbarState))
            {
                Trace.WriteLine("Taskbar state restore failed; keeping the recovery file.");
                return;
            }
            workAreaSaved = false;
            workAreaExpanded = false;
            try { if (File.Exists(WorkAreaFile)) File.Delete(WorkAreaFile); }
            catch (Exception ex) { Trace.WriteLine("WorkArea cleanup: " + ex.Message); }
        }

        // A killed process cannot run Teardown. Reapply the last saved AppBar state before starting
        // a new session; a marker left before expansion simply restores the same state harmlessly.
        static void RecoverWorkArea()
        {
            try
            {
                if (!File.Exists(WorkAreaFile)) return;
                WorkAreaSnapshot snapshot = new JavaScriptSerializer().Deserialize<WorkAreaSnapshot>(
                    File.ReadAllText(WorkAreaFile));
                if (snapshot == null || snapshot.Right <= snapshot.Left || snapshot.Bottom <= snapshot.Top)
                    throw new FormatException("Invalid WorkArea recovery file.");
                savedTaskbarState = snapshot.TaskbarState;
                workAreaSaved = true;
                workAreaExpanded = true;
                RestoreWorkArea();
            }
            catch (Exception ex) { Trace.WriteLine("WorkArea recovery: " + ex.Message); }
        }

        // A DPI-unaware process is handed virtualized window coordinates, which do not match the
        // physical points the low level mouse hook reports, so icon hit-testing would drift by the
        // scale factor. Must run before this process touches a window or a device context.
        static Core()
        {
            SetProcessDPIAware();
        }

        // An exact copy of the desktop that is faded over the real one while the icon layer changes
        // underneath. Explorer's own window styles are never touched: making the icon list layered
        // replaces the wallpaper it paints with black, which is what the old flash came from.
        // The bitmap belongs to Core, which keeps it around for the opposite direction.
        class Veil : Form
        {
            readonly Bitmap snapshot;
            readonly IntPtr bitmap;

            public Veil(Bitmap image)
            {
                snapshot = image;
                bitmap = image.GetHbitmap();
            FormBorderStyle = FormBorderStyle.None;
            AutoScaleMode = AutoScaleMode.None;
            ShowInTaskbar = false;
                StartPosition = FormStartPosition.Manual;
                AutoScaleMode = AutoScaleMode.None;
            }

            protected override CreateParams CreateParams
            {
                get
                {
                    CreateParams cp = base.CreateParams;
                    cp.ExStyle |= 0x00000080 | 0x00000020 | 0x08000000 | WS_EX_LAYERED;   // TOOLWINDOW | TRANSPARENT | NOACTIVATE | LAYERED
                    return cp;
                }
            }

            // Driven straight through the API: Form.Opacity recreates the handle the first time it
            // drops below 1, which would throw away the z-order placement mid-animation.
            public void SetAlpha(int alpha)
            {
                if (alpha < 0) alpha = 0;
                if (alpha > 255) alpha = 255;
                SetLayeredWindowAttributes(Handle, 0, (byte) alpha, LWA_ALPHA);
            }

            protected override bool ShowWithoutActivation { get { return true; } }
            protected override void OnPaintBackground(PaintEventArgs e) { }

            // A raw blit: GDI+ DrawImage of a four megapixel snapshot costs ~130ms, which is exactly
            // the delay the user would feel between the double-click and the fade starting.
            protected override void OnPaint(PaintEventArgs e)
            {
                Graphics g = e.Graphics;
                IntPtr hdc = g.GetHdc();
                IntPtr memory = CreateCompatibleDC(hdc);
                IntPtr previous = SelectObject(memory, bitmap);
                BitBlt(hdc, 0, 0, snapshot.Width, snapshot.Height, memory, 0, 0, SRCCOPY);
                SelectObject(memory, previous);
                DeleteDC(memory);
                g.ReleaseHdc(hdc);
            }

            protected override void Dispose(bool disposing)
            {
                if (disposing && bitmap != IntPtr.Zero) DeleteObject(bitmap);
                base.Dispose(disposing);
            }
        }

        public static void Run(int milliseconds, bool demoSpectrum)
        {
            fadeMs = Math.Max(16, milliseconds);
            UiStyle.Install();
            RecoverWorkArea();
            AttachTaskbar();
            hookProc = OnMouse;               // the delegate must stay referenced while hooked
            hook = SetWindowsHookEx(WH_MOUSE_LL, hookProc, GetModuleHandle(null), 0);
            if (hook == IntPtr.Zero) throw new InvalidOperationException("SetWindowsHookEx(WH_MOUSE_LL) failed");

            ticker = new Timer();
            ticker.Interval = 15;
            ticker.Tick += OnTick;
            ticker.Start();

            try
            {
                dock = new DockForm();
                dock.Show();
                if (dock.IslandEnabled) IslandBridge.Start(false);
            }
            catch (Exception ex)
            {
                MessageBox.Show("Dock 启动失败，桌面双击隐藏功能仍可正常使用。\n" + ex.Message,
                    "DeskHider", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }

            try
            {
                spectrum = new SpectrumForm(delegate
                {
                    return dock != null && !dock.IsDisposed ? dock.Bounds : Rectangle.Empty;
                }, delegate
                {
                    return dock != null && !dock.IsDisposed ? dock.DockSide : 0;
                }, UiStyle.DpiScale, demoSpectrum);
                spectrum.Show();
                spectrum.SetRunning(dock != null && !dock.IsDisposed && dock.SpectrumEnabled);
            }
            catch (Exception ex)
            {
                spectrum = null;        // purely cosmetic: the Dock and the toggle work without it
                Trace.WriteLine("Spectrum: " + ex.Message);
            }

            tray = BuildTray();
            Application.Run(new ApplicationContext());
            Teardown();
        }

        public static void SetSpectrumEnabled(bool enabled)
        {
            if (spectrum != null && !spectrum.IsDisposed) spectrum.SetRunning(enabled);
        }

        // The Dock has moved (the taskbar was hidden or shown): the spectrum moves with it.
        public static void DockMoved()
        {
            if (spectrum != null && !spectrum.IsDisposed) spectrum.Follow();
        }

        public static string SelfTest()
        {
            StringBuilder sb = new StringBuilder();
            Version os = Environment.OSVersion.Version;
            sb.AppendLine("os=" + os + " ptr=" + (IntPtr.Size * 8) + "bit fadeMs=" + fadeMs);
            AttachTaskbar();
            sb.AppendLine("taskbar=0x" + taskbar.ToInt64().ToString("X") + " exStyle=0x" + GetWindowLong(taskbar, GWL_EXSTYLE).ToString("X"));
            IntPtr lv = FindIconsList();
            sb.AppendLine("listview=0x" + lv.ToInt64().ToString("X") + " class=" + ClassName(lv));
            if (lv == IntPtr.Zero) return sb.ToString();

            IntPtr root = GetAncestor(lv, GA_ROOT);
            sb.AppendLine("root=0x" + root.ToInt64().ToString("X") + " class=" + ClassName(root));
            sb.AppendLine("visible=" + IsWindowVisible(lv) + " items=" + ItemCount(lv));
            sb.AppendLine("exStyle=0x" + GetWindowLong(lv, GWL_EXSTYLE).ToString("X"));
            RECT bounds;
            if (GetWindowRect(lv, out bounds))
                sb.AppendLine("windowRect=" + bounds.left + "," + bounds.top + "," + bounds.right + "," + bounds.bottom);

            // what the music spectrum would be drawn from
            string wallpaper = WallpaperPalette.CurrentPath();
            sb.AppendLine("wallpaper=" + (wallpaper.Length == 0 ? "(none)" : wallpaper));
            try { sb.AppendLine("palette " + WallpaperPalette.Current().Describe()); }
            catch (Exception ex) { sb.AppendLine("palette unavailable: " + ex.Message); }
            sb.AppendLine("audio " + AudioCapture.Probe());
            sb.AppendLine(AudioCapture.DspProbe());
            return sb.ToString();
        }

        static NotifyIcon BuildTray()
        {
            NotifyIcon icon = new NotifyIcon();
            icon.Icon = TrayGlyph.Build();
            icon.Text = "DeskHider - 双击桌面空白处";
            icon.Visible = true;

            ContextMenuStrip menu = UiStyle.Menu();
            menu.Items.Add(UiStyle.Heading("DeskHider"));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(UiStyle.Item("显示 / 隐藏桌面图标与任务栏", Glyph.Eye, delegate { ToggleFromTray(); }));
            menu.Items.Add(UiStyle.Item("添加软件 / Dock 设置", Glyph.Settings, delegate
            {
                if (dock != null && !dock.IsDisposed) dock.ShowMainMenuAtCursor();
            }));
            menu.Items.Add(UiStyle.Item("打开 / 唤醒 Wisland 灵动岛", Glyph.Wave,
                delegate { IslandBridge.Start(true); }));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(UiStyle.Item("退出 DeskHider", Glyph.Exit, delegate { Application.ExitThread(); }));
            icon.ContextMenuStrip = menu;
            return icon;
        }

        // Draws every surface into PNG files without putting anything on screen. Used to check the
        // appearance from a script: powershell -File DeskHider.ps1 -Preview <folder>
        public static string RenderPreview(string folder)
        {
            UiStyle.Install();
            Directory.CreateDirectory(folder);
            StringBuilder report = new StringBuilder();
            using (DockForm preview = new DockForm(false))
            {
                SaveZoomed(report, folder, "dock-idle.png", preview.RenderToBitmap(-1, 1f));
                SaveZoomed(report, folder, "dock-hover.png", preview.RenderToBitmap(Math.Min(1, preview.ItemCount - 1), 1.28f));
                using (LauncherForm launcher = new LauncherForm(preview))
                    SaveZoomed(report, folder, "launcher-glass.png", launcher.RenderBackdropToBitmap());
            }
            SaveZoomed(report, folder, "hud-hidden.png", Hud.Render(true));
            SaveZoomed(report, folder, "hud-shown.png", Hud.Render(false));
            Save(report, folder, "tray-icon.png", TrayGlyph.Draw(128));
            SpectrumPreview(report, folder);
            return report.ToString();
        }

        // The spectrum drawn over the real wallpaper, from made-up band levels, so the colour
        // match and the shape can be judged without playing anything.
        static void SpectrumPreview(StringBuilder report, string folder)
        {
            Palette palette = WallpaperPalette.Current();
            report.AppendLine("palette " + palette.Describe());
            using (SpectrumRenderer renderer = new SpectrumRenderer(UiStyle.DpiScale))
            {
                renderer.SetPalette(palette);
                float[] heights = new float[SpectrumRenderer.Bands];
                for (int i = 0; i < heights.Length; i++)
                {
                    // heavy bass on the left, a quiet middle, some treble on the right
                    double t = i / (double) (heights.Length - 1);
                    heights[i] = (float) Math.Max(0.06,
                        0.95 * Math.Exp(-t * 9) + 0.32 * Math.Exp(-(t - 0.68) * (t - 0.68) * 90) +
                        0.1 * Math.Abs(Math.Sin(i * 1.7)) * (1 - t));
                }
                Bitmap frame = renderer.Render(heights);
                int width = frame.Width * 2, height = frame.Height * 3;
                using (Bitmap canvas = new Bitmap(width, height, PixelFormat.Format32bppArgb))
                using (Graphics g = Graphics.FromImage(canvas))
                {
                    bool backdrop = false;
                    try
                    {
                        string path = WallpaperPalette.CurrentPath();
                        if (path.Length > 0)
                            using (Bitmap wall = WallpaperPalette.LoadSmall(path, width, height)) g.DrawImageUnscaled(wall, 0, 0);
                        backdrop = true;
                    }
                    catch { }
                    if (!backdrop) g.Clear(Color.FromArgb(255, 96, 128, 160));
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.DrawImage(frame, new Rectangle(0, (height - frame.Height * 2) / 2, frame.Width * 2, frame.Height * 2));
                    canvas.Save(Path.Combine(folder, "spectrum-preview.png"), ImageFormat.Png);
                }
                report.AppendLine("spectrum-preview.png " + width + "x" + height + " (2x)");
            }
        }

        // Magnified 4x over a mid-tone backdrop, because a transparent PNG is hard to judge at 1x.
        static void SaveZoomed(StringBuilder report, string folder, string name, Bitmap bitmap)
        {
            using (bitmap)
            using (Bitmap canvas = new Bitmap(bitmap.Width * 4, bitmap.Height * 4, PixelFormat.Format32bppArgb))
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.Clear(Color.FromArgb(255, 96, 128, 160));
                g.InterpolationMode = InterpolationMode.NearestNeighbor;
                g.PixelOffsetMode = PixelOffsetMode.Half;
                g.DrawImage(bitmap, 0, 0, canvas.Width, canvas.Height);
                string path = Path.Combine(folder, name);
                canvas.Save(path, ImageFormat.Png);
                report.AppendLine(name + " " + canvas.Width + "x" + canvas.Height + " (4x)");
            }
        }

        static void Save(StringBuilder report, string folder, string name, Bitmap bitmap)
        {
            using (bitmap)
            {
                string path = Path.Combine(folder, name);
                bitmap.Save(path, ImageFormat.Png);
                report.AppendLine(name + " " + bitmap.Width + "x" + bitmap.Height);
            }
        }

        static void Teardown()
        {
            if (ticker != null) { ticker.Stop(); ticker.Dispose(); ticker = null; }
            if (hook != IntPtr.Zero) { UnhookWindowsHookEx(hook); hook = IntPtr.Zero; }
            openMenu = null;
            DropVeil();
            RestoreTaskbar();         // never leave the taskbar invisible behind us
            RestoreWorkArea();
            if (spectrum != null) { spectrum.Close(); spectrum.Dispose(); spectrum = null; }
            if (dock != null) { dock.Close(); dock.Dispose(); dock = null; }
            if (shownImage != null) { shownImage.Dispose(); shownImage = null; }
            if (tray != null)
            {
                tray.Visible = false;
                Icon glyph = tray.Icon;
                if (tray.ContextMenuStrip != null) tray.ContextMenuStrip.Dispose();
                tray.ContextMenuStrip = null;
                tray.Icon = null;
                if (glyph != null) glyph.Dispose();
                tray.Dispose();
                tray = null;
            }
        }

        static IntPtr OnMouse(int nCode, IntPtr wParam, IntPtr lParam)
        {
            // A low level hook only ever sees the raw WM_LBUTTONDOWN pair; WM_LBUTTONDBLCLK is
            // synthesised later for the target window and never reaches this callback.
            if (nCode >= 0 && (long) wParam == WM_LBUTTONDOWN)
            {
                MSLLHOOKSTRUCT info = (MSLLHOOKSTRUCT) Marshal.PtrToStructure(lParam, typeof(MSLLHOOKSTRUCT));
                bool menuActive = HandleMenuLeftClick(info.pt);
                bool launcherActive = HandleLauncherLeftClick(info.pt);
                if (!menuActive && !launcherActive) NoteLeftButtonDown(info.pt);
            }
            return CallNextHookEx(hook, nCode, wParam, lParam);
        }

        static bool MenuContains(ToolStripDropDown menu, POINT pt)
        {
            if (menu.Bounds.Contains(pt.x, pt.y)) return true;
            foreach (ToolStripItem item in menu.Items)
            {
                ToolStripMenuItem menuItem = item as ToolStripMenuItem;
                if (menuItem == null || !menuItem.HasDropDownItems || !menuItem.DropDown.Visible) continue;
                if (MenuContains(menuItem.DropDown, pt)) return true;
            }
            return false;
        }

        // The Dock and its menus never activate, so WinForms does not see clicks delivered to other
        // processes. The existing global hook supplies that missing outside-click notification.
        static bool HandleMenuLeftClick(POINT pt)
        {
            ContextMenuStrip menu = openMenu;
            if (menu == null) return false;
            if (menu.IsDisposed || !menu.Visible)
            {
                if (openMenu == menu) openMenu = null;
                return false;
            }

            // A click used to operate or dismiss a menu must never pair with a desktop double-click.
            lastClickTick = int.MinValue;
            pendingToggle = false;
            if (MenuContains(menu, pt)) return true;
            openMenu = null;

            try
            {
                if (dock != null && !dock.IsDisposed && dock.IsHandleCreated)
                {
                    dock.BeginInvoke((Action) delegate { if (!menu.IsDisposed) menu.Close(); });
                }
                else if (!menu.IsDisposed) menu.Close();
            }
            catch { }
            return true;
        }

        static bool HandleLauncherLeftClick(POINT pt)
        {
            LauncherForm launcher = dock == null || dock.IsDisposed ? null : dock.ActiveLauncher;
            if (launcher == null) return false;

            // Launcher clicks are not desktop clicks, even when the launcher did not become active.
            lastClickTick = int.MinValue;
            pendingToggle = false;
            if (launcher.HasModalDialog || launcher.Bounds.Contains(pt.x, pt.y)) return true;

            // A launcher's context menu may extend beyond the panel; it is part of the same UI.
            ContextMenuStrip menu = openMenu;
            if (menu != null && !menu.IsDisposed && menu.Visible && MenuContains(menu, pt)) return true;
            launcher.CloseFromOutsideClick();
            return true;
        }

        // Only the click rhythm is judged here. The point is re-checked on the next tick so that
        // this callback can never stall the low level hook chain past its timeout.
        static void NoteLeftButtonDown(POINT pt)
        {
            int since = Environment.TickCount - lastClickTick;
            bool quick = since >= 0 && since <= SystemInformation.DoubleClickTime;
            bool still = Math.Abs(pt.x - lastClickPoint.x) <= SystemInformation.DoubleClickSize.Width
                      && Math.Abs(pt.y - lastClickPoint.y) <= SystemInformation.DoubleClickSize.Height;
            lastClickTick = Environment.TickCount;
            lastClickPoint = pt;
            if (!quick || !still) return;
            lastClickTick = int.MinValue;
            pendingPoint = pt;
            pendingToggle = true;
        }

        static void OnTick(object sender, EventArgs e)
        {
            if (phase == Still)
            {
                if (pendingToggle) { pendingToggle = false; ToggleAt(pendingPoint); }
                return;
            }
            if (veil == null || veil.IsDisposed) { phase = Still; return; }

            int elapsed = Environment.TickCount - animStart;
            if (phase == HoldForRepaint)
            {
                if (elapsed >= PaintGraceMs) FinishShow();
                return;
            }

            double t = Math.Min(1, elapsed / (double) fadeMs);
            double eased = t * t * (3 - 2 * t);                     // smoothstep eases both ends
            int alpha = (int) Math.Round(255 * (phase == DissolveOut ? 1 - eased : eased));
            veil.SetAlpha(alpha);
            FadeTaskbar(alpha);
            if (t < 1) return;

            if (phase == DissolveIn) { phase = HoldForRepaint; animStart = Environment.TickCount; return; }
            DropVeil();
            ExpandWorkArea();
            phase = Still;
        }

        // A second double-click while the veil is only waiting out Explorer's repaint is a real
        // request: the veil is already showing the finished picture, so it can go now.
        static bool BeginToggle()
        {
            if (phase == HoldForRepaint) { DropVeil(); phase = Still; }
            return phase == Still;
        }

        static void ToggleAt(POINT pt)
        {
            if (!BeginToggle()) return;
            IntPtr root = GetAncestor(WindowFromPoint(pt), GA_ROOT);
            if (!IsDesktopRoot(root)) return;

            IntPtr found = FindIconsList();
            if (found == IntPtr.Zero) return;
            listView = found;
            bool visible = IsWindowVisible(listView);
            if (visible && IsIconAt(pt)) return;       // this double-click opens an icon instead
            StartFade(visible);
        }

        public static void ToggleFromTray()
        {
            if (!BeginToggle()) return;
            IntPtr found = FindIconsList();
            if (found == IntPtr.Zero) return;
            listView = found;
            StartFade(IsWindowVisible(listView));
        }

        static void StartFade(bool toHidden)
        {
            if (dock != null && !dock.IsDisposed) dock.SetTaskbarVisible(!toHidden);
            if (toHidden) SaveWorkArea();
            RECT bounds;
            if (!GetWindowRect(listView, out bounds))
            {
                ShowWindow(listView, toHidden ? SW_HIDE : SW_SHOW);
                if (toHidden) { FadeTaskbar(0); ExpandWorkArea(); }
                else { RestoreTaskbar(); RestoreWorkArea(); }
                return;
            }
            // The spectrum sits over the area the snapshot is taken from: hide it for the instant
            // of the grab, or a still of its bars would be baked into the fade.
            if (spectrum != null) spectrum.Suppress(true);
            try
            {
                ClipToTaskbar(ref bounds);
                if (toHidden) FadeOut(bounds);
                else FadeIn(bounds);
            }
            finally
            {
                if (spectrum != null) spectrum.Suppress(false);
            }
            Hud.Present(toHidden);       // after the snapshot, so the notice is never baked into it
        }

        // The veil has to stop where the taskbar begins: it is copied from the screen, so a strip of
        // taskbar inside it would show through the real one while that is fading and slow the fade
        // down in a way the eye does read as a smear.
        static void ClipToTaskbar(ref RECT bounds)
        {
            if (taskbar == IntPtr.Zero) return;
            RECT bar;
            if (!GetWindowRect(taskbar, out bar)) return;
            bool laidAlongTheBottom = bar.top > GetSystemMetrics(1) / 2 && bar.right - bar.left > bar.bottom - bar.top;
            if (laidAlongTheBottom && bar.top < bounds.bottom) bounds.bottom = bar.top;
        }

        // The copy is taken while the icons are still on screen, so the dissolve only has to uncover
        // bare wallpaper, which is always already drawn.
        static void FadeOut(RECT bounds)
        {
            Bitmap shot = Grab(bounds);
            if (shot == null)
            {
                ShowWindow(listView, SW_HIDE);
                FadeTaskbar(0);
                ExpandWorkArea();
                return;
            }
            if (shownImage != null) shownImage.Dispose();
            shownImage = shot;

            veil = new Veil(shot);
            PlaceVeil(bounds);
            veil.Show();
            veil.SetAlpha(255);
            veil.Update();            // a layered window shows nothing until it has actually painted
            SendToBottom();
            ShowWindow(listView, SW_HIDE);
            FadeTaskbar(255);

            phase = DissolveOut;
            animStart = Environment.TickCount;
        }

        // The icons are faded in on our copy of them, starting at the click itself, because the real
        // layer is not worth looking at for another 300ms. Once the copy is fully opaque it is
        // indistinguishable from the finished desktop, so it is held until Explorer has caught up.
        static void FadeIn(RECT bounds)
        {
            if (shownImage == null || shownImage.Width != bounds.right - bounds.left
                                     || shownImage.Height != bounds.bottom - bounds.top)
            {
                ShowWindow(listView, SW_SHOW);        // no copy to fade in with: let them appear as they may
                RestoreTaskbar();
                RestoreWorkArea();
                return;
            }

            veil = new Veil(shownImage);
            PlaceVeil(bounds);
            veil.Show();
            veil.SetAlpha(0);
            veil.Update();
            SendToBottom();
            ShowWindow(listView, SW_SHOW);
            FadeTaskbar(0);

            phase = DissolveIn;
            animStart = Environment.TickCount;
        }

        static void PlaceVeil(RECT bounds)
        {
            veil.Bounds = Rectangle.FromLTRB(bounds.left, bounds.top, bounds.right, bounds.bottom);
        }

        static void SendToBottom()
        {
            SetWindowPos(veil.Handle, (IntPtr) HWND_BOTTOM, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }

        // The taskbar rides the same curve. Unlike the icon list it survives being made layered, so
        // it can fade on its own instead of needing a copy; it is only taken out of the click path
        // once it has gone fully transparent.
        static void FadeTaskbar(int alpha)
        {
            if (taskbar == IntPtr.Zero) return;
            WantTaskbar(alpha > 0);
            SetLayeredWindowAttributes(taskbar, 0, (byte) alpha, LWA_ALPHA);
        }

        static void WantTaskbar(bool clickable)
        {
            int wanted = taskbarCleanExStyle | WS_EX_LAYERED | (clickable ? 0 : WS_EX_TRANSPARENT);
            if (GetWindowLong(taskbar, GWL_EXSTYLE) != wanted) SetWindowLong(taskbar, GWL_EXSTYLE, wanted);
        }

        static void RestoreTaskbar()
        {
            if (taskbar == IntPtr.Zero) return;
            SetLayeredWindowAttributes(taskbar, 0, 255, LWA_ALPHA);
            if (GetWindowLong(taskbar, GWL_EXSTYLE) != taskbarCleanExStyle) SetWindowLong(taskbar, GWL_EXSTYLE, taskbarCleanExStyle);
        }

        // Only ever add these two bits, so masking them off recovers what Explorer had - even after
        // an instance that was killed part way through a fade.
        static void AttachTaskbar()
        {
            taskbar = FindWindowEx(IntPtr.Zero, IntPtr.Zero, "Shell_TrayWnd", null);
            if (taskbar == IntPtr.Zero) return;
            taskbarCleanExStyle = GetWindowLong(taskbar, GWL_EXSTYLE) & ~(WS_EX_LAYERED | WS_EX_TRANSPARENT);
            RestoreTaskbar();
        }

        static void FinishShow()
        {
            DropVeil();
            RestoreTaskbar();
            RestoreWorkArea();
            if (shownImage != null) { shownImage.Dispose(); shownImage = null; }
            phase = Still;
        }

        static void DropVeil()
        {
            if (veil == null) return;
            veil.Close();
            veil.Dispose();
            veil = null;
        }

        static Bitmap Grab(RECT bounds)
        {
            int width = bounds.right - bounds.left, height = bounds.bottom - bounds.top;
            if (width <= 0 || height <= 0) return null;
            try
            {
                Bitmap shot = new Bitmap(width, height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
                using (Graphics g = Graphics.FromImage(shot))
                    g.CopyFromScreen(bounds.left, bounds.top, 0, 0, new Size(width, height));
                return shot;
            }
            catch (Win32Exception) { return null; }
        }

        static bool IsDesktopRoot(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero) return false;
            string className = ClassName(hwnd);
            return className == "Progman" || className == "WorkerW";
        }

        static IntPtr DesktopHost()
        {
            IntPtr list = FindIconsList();
            if (list != IntPtr.Zero)
            {
                IntPtr root = GetAncestor(list, GA_ROOT);
                if (root != IntPtr.Zero) return root;
            }
            foreach (IntPtr root in DesktopRoots())
            {
                if (IsWindowVisible(root)) return root;
            }
            return IntPtr.Zero;
        }

        // Puts a desktop overlay above the wallpaper but below the lowest normal top-level window.
        // The Dock and spectrum must never pop above still-open apps just because the desk was
        // clicked; re-asserting this on every foreground change keeps the desktop layer intact.
        public static void PlaceAtDesktopLayer(IntPtr handle)
        {
            if (handle == IntPtr.Zero || !IsWindow(handle)) return;
            SetWindowPos(handle, (IntPtr) HWND_NOTOPMOST, 0, 0, 0, 0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);

            IntPtr desktop = DesktopHost();
            if (desktop == IntPtr.Zero) return;

            IntPtr above = GetWindow(desktop, GW_HWNDPREV);
            while (above != IntPtr.Zero && IsDesktopRoot(above))
                above = GetWindow(above, GW_HWNDPREV);
            if (above == handle) return;

            if (above == IntPtr.Zero)
                SetWindowPos(handle, IntPtr.Zero, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            else
                SetWindowPos(handle, above, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }

        static string ClassName(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero) return "";
            StringBuilder text = new StringBuilder(64);
            GetClassName(hwnd, text, text.Capacity);
            return text.ToString();
        }

        static IntPtr FindIconsList()
        {
            foreach (IntPtr root in DesktopRoots())
            {
                IntPtr defView = FindWindowEx(root, IntPtr.Zero, "SHELLDLL_DefView", null);
                if (defView == IntPtr.Zero) continue;
                IntPtr lv = FindWindowEx(defView, IntPtr.Zero, "SysListView32", null);
                if (lv != IntPtr.Zero) return lv;
            }
            return IntPtr.Zero;
        }

        static IEnumerable<IntPtr> DesktopRoots()
        {
            IntPtr progman = FindWindowEx(IntPtr.Zero, IntPtr.Zero, "Progman", null);
            if (progman != IntPtr.Zero) yield return progman;
            for (IntPtr w = FindWindowEx(IntPtr.Zero, IntPtr.Zero, "WorkerW", null); w != IntPtr.Zero;
                 w = FindWindowEx(IntPtr.Zero, w, "WorkerW", null))
                yield return w;
        }

        static int ItemCount(IntPtr lv)
        {
            return (int) (long) SendMessage(lv, LVM_GETITEMCOUNT, IntPtr.Zero, IntPtr.Zero);
        }

        static bool ItemRect(IntPtr lv, int index, out RECT screenRect)
        {
            screenRect = new RECT();
            int pid;
            GetWindowThreadProcessId(lv, out pid);
            IntPtr process = OpenProcess(PROCESS_VM_OPERATION | PROCESS_VM_READ, false, pid);
            if (process == IntPtr.Zero) return false;
            try
            {
                // Reusing one buffer makes LVM_GETITEMRECT start returning FALSE after the first
                // column, so every item needs a fresh allocation.
                IntPtr memory = VirtualAllocEx(process, IntPtr.Zero, 16, MEM_COMMIT, PAGE_READWRITE);
                if (memory == IntPtr.Zero) return false;
                try
                {
                    SendMessage(lv, LVM_GETITEMRECT, (IntPtr) index, memory);
                    byte[] raw = new byte[16];
                    int read;
                    if (!ReadProcessMemory(process, memory, raw, 16, out read) || read < 16) return false;
                    screenRect.left = BitConverter.ToInt32(raw, 0);
                    screenRect.top = BitConverter.ToInt32(raw, 4);
                    screenRect.right = BitConverter.ToInt32(raw, 8);
                    screenRect.bottom = BitConverter.ToInt32(raw, 12);
                    // Item rectangles are client coordinates; the click point is a screen coordinate.
                    MapWindowPoints(lv, IntPtr.Zero, ref screenRect, 2);
                    return true;
                }
                finally { VirtualFreeEx(process, memory, 0, MEM_RELEASE); }
            }
            finally { CloseHandle(process); }
        }

        static bool IsIconAt(POINT pt)
        {
            int count = ItemCount(listView);
            if (count <= 0) return false;
            RECT rect;
            for (int i = 0; i < count; i++)
            {
                if (!ItemRect(listView, i, out rect)) continue;
                if (pt.x >= rect.left && pt.x < rect.right && pt.y >= rect.top && pt.y < rect.bottom) return true;
            }
            return false;
        }
    }
}
'@

Add-Type -TypeDefinition $source -Language CSharp -ReferencedAssemblies System.Windows.Forms, System.Drawing, System.Web.Extensions

if ($SelfTest) {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    Write-Output ([DeskHider.Core]::SelfTest())
    return
}

if ($Preview) {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    Write-Output ([DeskHider.Core]::RenderPreview($Preview))
    return
}

$mutex = New-Object System.Threading.Mutex($false, 'Local\DeskHider.FadeIcons')
if (-not $mutex.WaitOne(0)) {
    Write-Warning 'DeskHider is already running.'
    $mutex.Dispose()
    return
}

try {
    [DeskHider.Core]::Run($FadeMs, $SpectrumDemo.IsPresent)
}
finally {
    [void] $mutex.ReleaseMutex()
    $mutex.Dispose()
}
