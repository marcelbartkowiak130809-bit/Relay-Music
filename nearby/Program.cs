using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Media.Control;
using Windows.Storage.Streams;
using System.Security.Cryptography;
using System.Text.RegularExpressions;

internal static class Program
{
    [STAThread]
    static void Main()
    {
        using var instance = new Mutex(true, @"Local\RelayNearby.Live", out var owner);
        if (!owner) { MessageBox.Show("Relay Nearby already running / Sprawdź zasobnik systemowy."); return; }
        ApplicationConfiguration.Initialize();
        Application.Run(new Nearby());
    }
}

sealed class Nearby : Form
{
    readonly Label status = new() { Dock = DockStyle.Fill, ForeColor = Color.White, TextAlign = ContentAlignment.MiddleCenter };
    readonly NotifyIcon tray = new() { Text = "Relay Nearby" };
    readonly System.Windows.Forms.Timer timer = new() { Interval = 1800 };
    readonly CancellationTokenSource lifetime = new();
    readonly Button retry = new() { Text = "Start / Ponów", Dock = DockStyle.Bottom, Height = 42, BackColor = Color.FromArgb(185,162,255), FlatStyle = FlatStyle.Flat };
    GattServiceProvider? provider;
    GattLocalCharacteristic? signal;
    GlobalSystemMediaTransportControlsSessionManager? manager;
    bool reading;
    string? last;
    string code = "";
    byte sequence;

    public Nearby()
    {
        Text = "relay.  Nearby";
        BackColor = Color.FromArgb(19,19,25);
        ClientSize = new Size(460, 275);
        Padding = new Padding(20);
        StartPosition = FormStartPosition.CenterScreen;
        Font = new Font("Segoe UI", 10);
        Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        tray.Icon = Icon ?? SystemIcons.Application;
        tray.Visible = true;
        tray.DoubleClick += (_,_) => RestoreWindow();
        tray.ContextMenuStrip = new ContextMenuStrip();
        tray.ContextMenuStrip.Items.Add("Relay Nearby", null, (_,_) => RestoreWindow());
        tray.ContextMenuStrip.Items.Add("Exit / Zakończ", null, (_,_) => Close());
        Resize += (_,_) => { if (WindowState == FormWindowState.Minimized) Hide(); };
        Controls.Add(status);
        Controls.Add(retry);
        retry.Click += async (_,_) => await StartAsync();
        Shown += async (_,_) => await StartAsync();
        timer.Tick += async (_,_) => await PollAsync();
        FormClosed += (_,_) => {
            lifetime.Cancel();
            timer.Stop();
            try { provider?.StopAdvertising(); } catch { }
            tray.Dispose();
        };
    }

    void RestoreWindow() { Show(); WindowState = FormWindowState.Normal; Activate(); }

    async Task StartAsync()
    {
        if (reading || lifetime.IsCancellationRequested) return;
        retry.Enabled = false;
        timer.Stop();
        status.Text = "Bluetooth LE…";
        try {
            provider?.StopAdvertising();
            provider = null;
            signal = null;
            last = null;
            var adapter = await BluetoothAdapter.GetDefaultAsync();
            if (adapter == null || !adapter.IsPeripheralRoleSupported)
                throw new Exception("PC requires Bluetooth LE peripheral mode.\nBrak obsługi trybu nadawania Bluetooth LE.");
            var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RelayNearby");
            Directory.CreateDirectory(folder);
            var file = Path.Combine(folder, "device.txt");
            code = File.Exists(file) ? File.ReadAllText(file).Trim() : "";
            if (!Regex.IsMatch(code, "^[0-9]{6}$")) {
                code = RandomNumberGenerator.GetInt32(100000,1000000).ToString();
                File.WriteAllText(file,code);
            }
            manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
            var service = await GattServiceProvider.CreateAsync(Guid.Parse("7d53668d-5e12-49e3-ada9-3c36fe"+code));
            if (service.Error != BluetoothError.Success) throw new Exception(service.Error.ToString());
            provider = service.ServiceProvider;
            var result = await provider.Service.CreateCharacteristicAsync(
                Guid.Parse("47db8e89-464b-433a-9b53-e769a871584e"),
                new GattLocalCharacteristicParameters { CharacteristicProperties = GattCharacteristicProperties.Notify });
            if (result.Error != BluetoothError.Success) throw new Exception(result.Error.ToString());
            signal = result.Characteristic;
            if (lifetime.IsCancellationRequested) return;
            provider.StartAdvertising(new GattServiceProviderAdvertisingParameters { IsConnectable = true, IsDiscoverable = true });
            timer.Start();
            await PollAsync();
        } catch (Exception ex) { status.Text = ex.Message; }
        finally { retry.Enabled = true; }
    }

    async Task PollAsync()
    {
        if (reading || signal == null || provider == null || manager == null) return;
        reading = true;
        try {
            int clients = signal.SubscribedClients.Count;
            status.Text = $"iPhone → … → Nearby → {code}\n\nBluetooth LE · {provider.AdvertisementStatus} · {clients} connected\n\nMinimize to tray / Zminimalizuj do zasobnika";
            if (clients == 0) { last = null; return; }
            var player = manager.GetSessions().OrderByDescending(p => p.SourceAppUserModelId == manager.GetCurrentSession()?.SourceAppUserModelId)
                .FirstOrDefault(p => Regex.IsMatch(p.SourceAppUserModelId, "apple.?music", RegexOptions.IgnoreCase));
            string current = "closed";
            if (player != null) {
                var metadata = await player.TryGetMediaPropertiesAsync();
                current = string.Join("\n",metadata.Title, metadata.Artist, metadata.AlbumTitle, player.GetPlaybackInfo().PlaybackStatus.ToString());
            }
            if (last == current || lifetime.IsCancellationRequested) return;
            // Only a sequence counter leaves this process. No track metadata or Relay credentials.
            using var writer = new DataWriter();
            writer.WriteByte(++sequence);
            var results = await signal.NotifyValueAsync(writer.DetachBuffer());
            if (results.Any(r => r.Status == GattCommunicationStatus.Success)) last = current;
        } catch (Exception ex) { status.Text = ex.Message; }
        finally { reading = false; }
    }
}
