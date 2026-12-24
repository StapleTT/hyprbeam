namespace Hyprbeam;

/// <summary>Writes to <c>%LOCALAPPDATA%\hyprbeam\hyprbeam.log</c>, which starts over with every run.</summary>
internal static class Log {
  private static readonly Lock Gate = new();
  private static readonly StreamWriter? File = Open();

  public static void Write(string line) {
    lock (Gate) File?.WriteLine($"{DateTime.Now:HH:mm:ss.fff} {line}");
  }

  private static StreamWriter? Open() {
    try {
      var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "hyprbeam");
      Directory.CreateDirectory(folder);
      return new(new FileStream(Path.Combine(folder, "hyprbeam.log"), FileMode.Create, FileAccess.Write, FileShare.ReadWrite)) { AutoFlush = true };
    } catch (IOException) {
      return null;  // another hyprbeam writes to it
    }
  }
}
