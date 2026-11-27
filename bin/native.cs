using System;
using System.Runtime.InteropServices;
using System.Threading;

public class __NAME__ {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }

  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();

  public const uint LEFTDOWN = 0x0002, LEFTUP = 0x0004, WHEEL_FLAG = 0x0800;

  [StructLayout(LayoutKind.Sequential)] public struct KEYBDINPUT {
    public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo;
  }
  [StructLayout(LayoutKind.Explicit, Size = 40)] public struct INPUT {
    [FieldOffset(0)] public uint type;
    [FieldOffset(8)] public KEYBDINPUT ki;
  }
  [DllImport("user32.dll", SetLastError = true)] public static extern uint SendInput(uint n, INPUT[] p, int cb);

  public static void Wheel(int delta) {
    mouse_event(WHEEL_FLAG, 0, 0, (uint)delta, UIntPtr.Zero);
  }

  public static void LeftClick() {
    mouse_event(LEFTDOWN, 0, 0, 0, UIntPtr.Zero);
    Thread.Sleep(40);
    mouse_event(LEFTUP, 0, 0, 0, UIntPtr.Zero);
  }

  // Types any Unicode text as real keystrokes, so pages that block clipboard
  // paste still receive it. Paced to avoid dropped characters in rich editors.
  public static int TypeUnicode(string text) {
    int sent = 0;
    int i = 0;
    foreach (char c in text) {
      if ((++i % 4) == 0) Thread.Sleep(1);
      INPUT[] pair = new INPUT[2];
      pair[0].type = 1;
      pair[0].ki.wScan = (ushort)c;
      pair[0].ki.dwFlags = 0x0004;
      pair[1].type = 1;
      pair[1].ki.wScan = (ushort)c;
      pair[1].ki.dwFlags = 0x0004 | 0x0002;
      if (SendInput(2, pair, Marshal.SizeOf(typeof(INPUT))) == 2) sent++;
    }
    return sent;
  }
}