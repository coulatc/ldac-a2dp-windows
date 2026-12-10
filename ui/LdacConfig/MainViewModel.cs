using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Globalization;
using System.Windows.Data;
using System.Windows.Threading;

namespace LdacConfig;

public sealed class MainViewModel : Observable
{
    private BtAudioDevice? _selected;
    private string _message = "";
    private bool _loading;
    private readonly DispatcherTimer _statusTimer;
    private LinkStatus? _status;
    private string _serviceState = "";

    public ObservableCollection<BtAudioDevice> Devices { get; } = new();

    public MainViewModel()
    {
        SettingsStore.Load();
        _statusTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _statusTimer.Tick += (_, _) => RaiseStatus();
        _statusTimer.Start();
        RaiseStatus();
    }

    public BtAudioDevice? Selected
    {
        get => _selected;
        set
        {
            if (!Set(ref _selected, value))
                return;
            Message = "";
            Raise(nameof(HasDevice));
            RaiseStatus();
        }
    }

    public bool HasDevice => _selected is not null;
    public bool Loading
    {
        get => _loading;
        private set
        {
            if (Set(ref _loading, value))
                Raise(nameof(NoDevices));
        }
    }
    public bool NoDevices => !Loading && Devices.Count == 0;
    public string Message { get => _message; private set => Set(ref _message, value); }

    // A report from an old session stops counting as live after five seconds.
    private LinkStatus? Status => _status is { } s && DateTime.UtcNow - s.Written < TimeSpan.FromSeconds(5) ? s : null;
    public string ServiceState => _serviceState;
    public string StatusStreaming => Status is { } s ? (s.Streaming ? "正在传输" : "暂停") : "等待连接";
    public string StatusQuality => Status is { } s && s.Quality.Length > 0 ? s.Quality : "—";
    public string StatusVolume => Status is { } s
        ? (s.Muted ? "静音" : $"{s.VolumeDb:0.0} dB") + (s.AbsoluteVolume ? "（耳机）" : "（软件）")
        : "—";
    public string StatusAvrcp => Status?.Avrcp switch
    {
        "absoluteVolume" => "已连接，启用绝对音量",
        "noAbsoluteVolume" => "已连接，绝对音量不可用",
        "connected" => "已连接",
        "opening" => "正在连接",
        "closed" => "未连接",
        "none" => "无 AVRCP 设备",
        _ => "—",
    };
    public string StatusDropped => Status?.DroppedPackets.ToString(CultureInfo.CurrentCulture) ?? "—";
    public string StatusCodec => Status?.Codec ?? "—";
    public string StatusSampleRate => Status is { } s ? FormatRate(s.SampleRate) : "—";
    public string StatusBitDepth => Status is { } s ? $"{s.BitDepth} 位" : "—";
    public string StatusBitrate => Status is { } s ? $"{s.BitrateKbps} kbps" : "—";

    private static string FormatRate(int hz) =>
        (hz / 1000.0).ToString(hz % 1000 == 0 ? "0" : "0.0", CultureInfo.InvariantCulture) + " kHz";

    private void RaiseStatus()
    {
        _status = _selected is null ? null : SettingsStore.ReadStatus(_selected.AddressText);
        _serviceState = EncoderService.State();
        foreach (var property in new[] { nameof(StatusCodec), nameof(StatusSampleRate), nameof(StatusBitDepth),
                                        nameof(StatusBitrate), nameof(ServiceState), nameof(StatusStreaming),
                                        nameof(StatusQuality), nameof(StatusVolume), nameof(StatusAvrcp),
                                        nameof(StatusDropped) })
            Raise(property);
    }

    public async Task RefreshDevicesAsync()
    {
        if (Loading)
            return;
        Loading = true;
        var previousAddress = _selected?.Address;
        try
        {
            var found = await BluetoothAudioDevices.FindPairedAsync();
            foreach (var device in Devices)
                device.Settings.PropertyChanged -= OnSettingsChanged;
            Devices.Clear();
            foreach (var (name, address, connected) in found)
            {
                var device = new BtAudioDevice
                {
                    Name = name,
                    Address = address,
                    Connected = connected,
                    Settings = SettingsStore.For(BtAudioDevice.FormatAddress(address)),
                };
                device.Settings.PropertyChanged += OnSettingsChanged;
                Devices.Add(device);
            }
            Selected = Devices.FirstOrDefault(d => d.Address == previousAddress) ??
                       Devices.FirstOrDefault(d => d.Connected) ?? Devices.FirstOrDefault();
        }
        catch (Exception ex)
        {
            Message = "无法读取蓝牙设备列表。 " + ex.Message;
        }
        finally
        {
            Loading = false;
        }
    }

    private void OnSettingsChanged(object? sender, PropertyChangedEventArgs e)
    {
        try
        {
            SettingsStore.Save();
            Message = "设置已保存。";
        }
        catch (Exception ex)
        {
            Message = "无法保存设置。 " + ex.Message;
        }
    }

    public void ApplyPreset() => _selected?.Settings.ApplyPreset();
}

/// <summary>Binds a RadioButton to one value of an enum property.</summary>
public sealed class EnumEqualsConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
        value?.ToString() == parameter?.ToString();

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        value is true ? Enum.Parse(targetType, (string)parameter) : Binding.DoNothing;
}
