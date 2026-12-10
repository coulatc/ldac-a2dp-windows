using System.Windows;

namespace LdacConfig;

public partial class MainWindow : Window
{
    private readonly MainViewModel _vm = new();

    public MainWindow()
    {
        InitializeComponent();
        DataContext = _vm;
        var area = SystemParameters.WorkArea;
        Width = Math.Min(Width, area.Width - 40);
        Height = Math.Min(Height, area.Height - 40);
        MinWidth = Math.Min(MinWidth, Width);
        MinHeight = Math.Min(MinHeight, Height);
        Loaded += async (_, _) => await _vm.RefreshDevicesAsync();
    }

    private async void OnRefresh(object sender, RoutedEventArgs e) => await _vm.RefreshDevicesAsync();
    private void OnPreset(object sender, RoutedEventArgs e) => _vm.ApplyPreset();
}
