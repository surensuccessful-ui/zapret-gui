#Requires -Version 5.1
# ПРОРЫВ — универсальная оболочка для любой сборки zapret-discord-youtube.
$ErrorActionPreference = 'Stop'
$script:GithubVersionUrl = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/main/.service/version.txt'
$script:GithubReleasesUrl = 'https://github.com/Flowseal/zapret-discord-youtube/releases/latest'

function Get-OwnPath {
    try {
        $proc = [Diagnostics.Process]::GetCurrentProcess()
        $file = $proc.MainModule.FileName
        $name = [IO.Path]::GetFileNameWithoutExtension([string]$file)
        if ($file -and $name -notmatch '^(powershell|pwsh)$') { return $file }
    } catch { }
    if ($PSCommandPath) { return $PSCommandPath }
    if ($MyInvocation.MyCommand.Path) { return $MyInvocation.MyCommand.Path }
    return $null
}

function Get-AppDirectory {
    $own = Get-OwnPath
    if ($own) { return [IO.Path]::GetDirectoryName($own) }
    if ($PSScriptRoot) { return $PSScriptRoot }
    return (Get-Location).Path
}

function Get-GuiStateRoot {
    $root = [string]$env:APPDATA
    if ([string]::IsNullOrWhiteSpace($root)) { $root = [string]$env:LOCALAPPDATA }
    if ([string]::IsNullOrWhiteSpace($root)) { $root = [string]$env:TEMP }
    return $root
}

function Get-GuiStateDirectory {
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GuiStateRoot }
    $dir = Join-Path $Root 'ZapretGUI'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

$script:OwnPath = Get-OwnPath
$script:IsPackaged = [bool]($script:OwnPath -and $script:OwnPath.ToLower().EndsWith('.exe'))
$script:LaunchArgs = @($args | ForEach-Object { [string]$_ })
$script:StartInTray = $false
$script:ShowUpdatedNotice = $false
$script:UiProbe = $false
$script:GuiAutostartTaskName = 'ZapretGUI'
$script:GuiAutostartRunName = 'ПРОРЫВ'
foreach ($launchArg in $script:LaunchArgs) {
    if ($launchArg -eq '-tray' -or $launchArg -eq '/tray' -or $launchArg -eq '--tray') {
        $script:StartInTray = $true
    }
    if ($launchArg -eq '-updated' -or $launchArg -eq '/updated' -or $launchArg -eq '--updated') {
        $script:ShowUpdatedNotice = $true
        $script:StartInTray = $false
    }
    if ($launchArg -eq '-UiProbe') { $script:UiProbe = $true }
}

function Get-QuotedArgumentString {
    param([string[]]$Items)
    $parts = foreach ($item in @($Items)) {
        if ([string]::IsNullOrEmpty($item)) { continue }
        if ($item -match '[\s"]') {
            '"' + ($item -replace '"', '\"') + '"'
        } else {
            $item
        }
    }
    return [string]($parts -join ' ')
}

function Get-SelfProcessArguments {
    if ($script:IsPackaged) {
        return (Get-QuotedArgumentString $script:LaunchArgs)
    }
    $text = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$($script:OwnPath)`""
    $extra = Get-QuotedArgumentString $script:LaunchArgs
    if ($extra) { return "$text $extra" }
    return $text
}

function Invoke-Schtasks {
    param([string[]]$ArgumentList)
    $schtasks = Join-Path $env:SystemRoot 'System32\schtasks.exe'
    if (-not (Test-Path -LiteralPath $schtasks)) { return 1 }
    $p = Start-Process -FilePath $schtasks -ArgumentList $ArgumentList -WindowStyle Hidden -Wait -PassThru
    if ($p) { return [int]$p.ExitCode }
    return 1
}

function Start-GuiViaScheduledTask {
    $query = Invoke-Schtasks -ArgumentList @('/Query', '/TN', $script:GuiAutostartTaskName)
    if ($query -ne 0) { return $false }
    $run = Invoke-Schtasks -ArgumentList @('/Run', '/TN', $script:GuiAutostartTaskName)
    return ($run -eq 0)
}

if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    if ($script:IsPackaged) {
        if ($script:LaunchArgs.Count -gt 0) {
            Start-Process -FilePath $script:OwnPath -ArgumentList $script:LaunchArgs
        } else {
            Start-Process -FilePath $script:OwnPath
        }
    } elseif ($script:OwnPath) {
        $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', $script:OwnPath) + @($script:LaunchArgs)
        Start-Process -FilePath 'powershell.exe' -ArgumentList $psArgs
    }
    exit
}

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $script:UiProbe -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if (Start-GuiViaScheduledTask) { exit }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.Verb = 'runas'
    $psi.UseShellExecute = $true
    if ($script:IsPackaged) {
        $psi.FileName = $script:OwnPath
        $psi.Arguments = Get-QuotedArgumentString $script:LaunchArgs
    } else {
        $psi.FileName = 'powershell.exe'
        $psi.Arguments = Get-SelfProcessArguments
    }
    try { $elevatedProcess = [Diagnostics.Process]::Start($psi) } catch { }
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

if (-not ('ZapretUiHost' -as [type])) {
    try { Add-Type -AssemblyName System.Xaml } catch { }
    try { Add-Type -AssemblyName System.Windows.Forms } catch { }
    $wpfRefs = @(
        ([System.Windows.Window].Assembly.Location)
        ([System.Windows.Threading.Dispatcher].Assembly.Location)
        ([System.Windows.Media.Visual].Assembly.Location)
        ([System.Windows.Interop.WindowInteropHelper].Assembly.Location)
    )
    if ('System.Windows.Forms.FolderBrowserDialog' -as [type]) {
        $wpfRefs += [System.Windows.Forms.FolderBrowserDialog].Assembly.Location
    }
    if ('System.Xaml.XamlObjectWriter' -as [type]) {
        $wpfRefs += [System.Xaml.XamlObjectWriter].Assembly.Location
    }
    $wpfRefs = @($wpfRefs | Select-Object -Unique)
    Add-Type -ReferencedAssemblies $wpfRefs -TypeDefinition @'
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Shell;
using System.Windows.Threading;

public static class ZapretUiHost {
    static Window _main;
    static Window _settings;
    static Window _siteTest;
    static TextBlock _aboutStatus;
    static Button _aboutUpdate;
    static Button _aboutSkip;
    static string _dialogResult = "Cancel";
    static volatile bool _exitPosted;
    static volatile bool _watchPosted;
    static FileSystemWatcher _pathWatch;

    static object Ok() { return true; }

    static Window ForegroundWindow() {
        if (_settings != null && _settings.IsVisible) return _settings;
        if (_siteTest != null && _siteTest.IsVisible) return _siteTest;
        if (_main != null && _main.IsVisible) return _main;
        return null;
    }

    static void PlaceDialog(Window dlg) {
        Window owner = ForegroundWindow();
        if (owner != null) {
            dlg.Owner = owner;
            dlg.WindowStartupLocation = WindowStartupLocation.CenterOwner;
        } else {
            dlg.WindowStartupLocation = WindowStartupLocation.CenterScreen;
        }
    }

    static Brush HexBrush(string hex) {
        return (Brush)(new BrushConverter().ConvertFrom(hex));
    }

    public static string DlgCard = "#FFFFFF";
    public static string DlgBorder = "#D5D7DE";
    public static string DlgFg = "#101114";
    public static string DlgMuted = "#747986";
    public static string DlgAccent = "#0878F9";
    public static string DlgAccentFg = "#FFFFFF";
    public static string DlgSecondary = "#F3F5F8";
    public static string DlgDangerBg = "#FEF2F2";
    public static string DlgDangerFg = "#B91C1C";
    public static string DlgDangerBorder = "#FECACA";
    public static string DlgWarn = "#D97706";
    public static string DlgSuccess = "#16A34A";
    public static string DlgDanger = "#DC2626";

    public static object SetDialogTheme(string card, string border, string fg, string muted, string accent,
            string accentFg, string secondary, string dangerBg, string dangerFg, string dangerBorder,
            string warn, string success, string danger) {
        DlgCard = card; DlgBorder = border; DlgFg = fg; DlgMuted = muted;
        DlgAccent = accent; DlgAccentFg = accentFg; DlgSecondary = secondary;
        DlgDangerBg = dangerBg; DlgDangerFg = dangerFg; DlgDangerBorder = dangerBorder;
        DlgWarn = warn; DlgSuccess = success; DlgDanger = danger;
        return true;
    }

    static Button MakeAskButton(string text, string result, string bgHex, string fgHex, Window dlg) {
        return MakeAskButton(text, result, bgHex, fgHex, dlg, null);
    }

    static Button MakeAskButton(string text, string result, string bgHex, string fgHex, Window dlg, string borderHex) {
        Button btn = new Button();
        btn.Content = text;
        btn.MinWidth = 108;
        btn.Height = 40;
        btn.Margin = new Thickness(8, 0, 0, 0);
        btn.Padding = new Thickness(18, 0, 18, 0);
        btn.FontSize = 14;
        btn.FontWeight = FontWeights.SemiBold;
        btn.Cursor = Cursors.Hand;
        btn.Foreground = HexBrush(fgHex);
        btn.Background = HexBrush(bgHex);
        btn.BorderThickness = new Thickness(borderHex == null ? 0 : 1);
        if (borderHex != null) btn.BorderBrush = HexBrush(borderHex);
        ControlTemplate tpl = new ControlTemplate(typeof(Button));
        FrameworkElementFactory border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(9));
        border.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Button.BackgroundProperty));
        border.SetValue(Border.BorderBrushProperty, new TemplateBindingExtension(Button.BorderBrushProperty));
        border.SetValue(Border.BorderThicknessProperty, new TemplateBindingExtension(Button.BorderThicknessProperty));
        border.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Button.PaddingProperty));
        FrameworkElementFactory presenter = new FrameworkElementFactory(typeof(ContentPresenter));
        presenter.SetValue(ContentPresenter.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        presenter.SetValue(ContentPresenter.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(presenter);
        tpl.VisualTree = border;
        Trigger hover = new Trigger();
        hover.Property = UIElement.IsMouseOverProperty;
        hover.Value = true;
        hover.Setters.Add(new Setter(UIElement.OpacityProperty, 0.86));
        tpl.Triggers.Add(hover);
        Trigger pressed = new Trigger();
        pressed.Property = System.Windows.Controls.Primitives.ButtonBase.IsPressedProperty;
        pressed.Value = true;
        pressed.Setters.Add(new Setter(UIElement.OpacityProperty, 0.72));
        tpl.Triggers.Add(pressed);
        Trigger disabled = new Trigger();
        disabled.Property = UIElement.IsEnabledProperty;
        disabled.Value = false;
        disabled.Setters.Add(new Setter(UIElement.OpacityProperty, 0.45));
        tpl.Triggers.Add(disabled);
        btn.Template = tpl;
        btn.Click += delegate(object s, RoutedEventArgs e) {
            _dialogResult = result;
            dlg.Close();
        };
        return btn;
    }

    static Button SecondaryButton(string text, string result, Window dlg) {
        return MakeAskButton(text, result, DlgSecondary, DlgFg, dlg, DlgBorder);
    }

    static Window CreateAskWindow(string title, string body, string buttons) {
        Window dlg = new Window();
        dlg.WindowStyle = WindowStyle.None;
        dlg.AllowsTransparency = true;
        dlg.ResizeMode = ResizeMode.NoResize;
        dlg.ShowInTaskbar = false;
        dlg.Width = 460;
        dlg.SizeToContent = SizeToContent.Height;
        dlg.Background = Brushes.Transparent;
        dlg.FontFamily = new FontFamily("Segoe UI");

        Border chrome = new Border();
        chrome.Background = HexBrush(DlgCard);
        chrome.BorderBrush = HexBrush(DlgBorder);
        chrome.BorderThickness = new Thickness(1);
        chrome.CornerRadius = new CornerRadius(14);
        chrome.Padding = new Thickness(22);

        StackPanel root = new StackPanel();
        TextBlock titleBlock = new TextBlock();
        titleBlock.Text = title;
        titleBlock.FontSize = 17;
        titleBlock.FontWeight = FontWeights.Bold;
        titleBlock.Foreground = HexBrush(DlgFg);
        titleBlock.TextWrapping = TextWrapping.Wrap;
        root.Children.Add(titleBlock);

        TextBlock bodyBlock = new TextBlock();
        bodyBlock.Text = body;
        bodyBlock.FontSize = 14;
        bodyBlock.Foreground = HexBrush(DlgMuted);
        bodyBlock.TextWrapping = TextWrapping.Wrap;
        bodyBlock.Margin = new Thickness(0, 12, 0, 22);
        root.Children.Add(bodyBlock);

        StackPanel row = new StackPanel();
        row.Orientation = Orientation.Horizontal;
        row.HorizontalAlignment = HorizontalAlignment.Right;
        string mode = (buttons == null || buttons.Length == 0) ? "OK" : buttons;
        if (mode == "YesNoCancel") {
            row.Children.Add(SecondaryButton("Отмена", "Cancel", dlg));
            row.Children.Add(SecondaryButton("Нет", "No", dlg));
            row.Children.Add(MakeAskButton("Да", "Yes", DlgAccent, DlgAccentFg, dlg));
        } else if (mode == "YesNo") {
            row.Children.Add(SecondaryButton("Нет", "No", dlg));
            row.Children.Add(MakeAskButton("Да", "Yes", DlgAccent, DlgAccentFg, dlg));
        } else if (mode == "UpdateSkip") {
            row.Children.Add(SecondaryButton("Пропустить", "Skip", dlg));
            row.Children.Add(MakeAskButton("Обновить", "Update", DlgAccent, DlgAccentFg, dlg));
        } else {
            row.Children.Add(MakeAskButton("Понятно", "OK", DlgAccent, DlgAccentFg, dlg));
        }
        root.Children.Add(row);
        chrome.Child = root;
        dlg.Content = chrome;
        dlg.KeyDown += delegate(object s, KeyEventArgs e) {
            if (e.Key == Key.Escape) {
                _dialogResult = (mode == "OK") ? "OK" : "Cancel";
                if (mode == "YesNo") _dialogResult = "No";
                if (mode == "UpdateSkip") _dialogResult = "Skip";
                dlg.Close();
            }
        };
        return dlg;
    }

    public static object Ask(string title, string body, string buttons) {
        _dialogResult = "Cancel";
        if (Application.Current == null) {
            Application app = new Application();
            app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
        }
        Window dlg = CreateAskWindow(title, body == null ? "" : body, buttons);
        PlaceDialog(dlg);
        dlg.ShowDialog();
        return _dialogResult;
    }

    public static object SetAboutUpdate(string status, bool canUpdate) {
        if (_aboutStatus == null) return false;
        _aboutStatus.Text = status == null ? "" : status;
        if (canUpdate) {
            _aboutStatus.Foreground = HexBrush(DlgWarn);
        } else if (status != null && status.IndexOf("Не удалось") >= 0) {
            _aboutStatus.Foreground = HexBrush(DlgDanger);
        } else if (status != null && status.IndexOf("Проверяю") >= 0) {
            _aboutStatus.Foreground = HexBrush(DlgWarn);
        } else {
            _aboutStatus.Foreground = HexBrush(DlgSuccess);
        }
        if (_aboutUpdate != null) {
            _aboutUpdate.Visibility = canUpdate ? Visibility.Visible : Visibility.Collapsed;
        }
        if (_aboutSkip != null) {
            _aboutSkip.Visibility = canUpdate ? Visibility.Visible : Visibility.Collapsed;
        }
        return true;
    }

    public static object ShowAbout(string version, string released, string developer, string status, bool canUpdate) {
        _dialogResult = "OK";
        if (Application.Current == null) {
            Application app = new Application();
            app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
        }
        Window dlg = new Window();
        dlg.WindowStyle = WindowStyle.None;
        dlg.AllowsTransparency = true;
        dlg.ResizeMode = ResizeMode.NoResize;
        dlg.ShowInTaskbar = false;
        dlg.Width = 460;
        dlg.SizeToContent = SizeToContent.Height;
        dlg.Background = Brushes.Transparent;
        dlg.FontFamily = new FontFamily("Segoe UI");

        Border chrome = new Border();
        chrome.Background = HexBrush(DlgCard);
        chrome.BorderBrush = HexBrush(DlgBorder);
        chrome.BorderThickness = new Thickness(1);
        chrome.CornerRadius = new CornerRadius(14);
        chrome.Padding = new Thickness(22);

        StackPanel root = new StackPanel();
        TextBlock titleBlock = new TextBlock();
        titleBlock.Text = "О программе";
        titleBlock.FontSize = 17;
        titleBlock.FontWeight = FontWeights.Bold;
        titleBlock.Foreground = HexBrush(DlgFg);
        root.Children.Add(titleBlock);

        TextBlock bodyBlock = new TextBlock();
        bodyBlock.TextWrapping = TextWrapping.Wrap;
        bodyBlock.FontSize = 14;
        bodyBlock.Foreground = HexBrush(DlgMuted);
        bodyBlock.Margin = new Thickness(0, 12, 0, 8);
        bodyBlock.Text = "Версия: " + (version ?? "") + "\n"
            + "Дата выпуска: " + (released ?? "—") + "\n\n"
            + "Разработчик: " + (developer ?? "") + "\n"
            + "GitHub: github.com/surensuccessful-ui/zapret-gui\n\n"
            + "Форк оригинального zapret (bol-van).\n"
            + "Движок: Flowseal zapret-discord-youtube.";
        root.Children.Add(bodyBlock);

        _aboutStatus = new TextBlock();
        _aboutStatus.TextWrapping = TextWrapping.Wrap;
        _aboutStatus.FontSize = 13;
        _aboutStatus.Margin = new Thickness(0, 0, 0, 16);
        _aboutStatus.Text = string.IsNullOrWhiteSpace(status) ? "Проверяю GitHub..." : status;
        _aboutStatus.Foreground = HexBrush(DlgWarn);
        root.Children.Add(_aboutStatus);

        StackPanel row = new StackPanel();
        row.Orientation = Orientation.Horizontal;
        row.HorizontalAlignment = HorizontalAlignment.Right;
        Button github = MakeAskButton("GitHub", "GitHub", DlgAccent, DlgAccentFg, dlg);
        github.Click += delegate(object s, RoutedEventArgs e) {
            try {
                Process.Start(new ProcessStartInfo("https://github.com/surensuccessful-ui/zapret-gui") { UseShellExecute = true });
            } catch { }
            _dialogResult = "OK";
        };
        row.Children.Add(github);
        _aboutSkip = SecondaryButton("Пропустить", "Skip", dlg);
        _aboutSkip.Visibility = canUpdate ? Visibility.Visible : Visibility.Collapsed;
        row.Children.Add(_aboutSkip);
        _aboutUpdate = MakeAskButton("Обновить", "Update", DlgAccent, DlgAccentFg, dlg);
        _aboutUpdate.Visibility = canUpdate ? Visibility.Visible : Visibility.Collapsed;
        row.Children.Add(_aboutUpdate);
        row.Children.Add(SecondaryButton("Понятно", "OK", dlg));
        root.Children.Add(row);
        chrome.Child = root;
        dlg.Content = chrome;
        dlg.KeyDown += delegate(object s, KeyEventArgs e) {
            if (e.Key == Key.Escape) {
                _dialogResult = "OK";
                dlg.Close();
            }
        };
        PlaceDialog(dlg);
        dlg.Closed += delegate(object s, EventArgs e) {
            _aboutStatus = null;
            _aboutUpdate = null;
            _aboutSkip = null;
        };
        SetAboutUpdate(_aboutStatus.Text, canUpdate);
        dlg.ShowDialog();
        return _dialogResult;
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    static void DisableRoundedCorners(Window win) {
        if (win == null) return;
        try {
            IntPtr hwnd = new WindowInteropHelper(win).EnsureHandle();
            if (hwnd == IntPtr.Zero) return;
            int preference = 1;
            DwmSetWindowAttribute(hwnd, 33, ref preference, 4);
        } catch { }
    }

    static void ApplyChrome(Window win) {
        if (win == null) return;
        win.AllowsTransparency = false;
        WindowChrome chrome = new WindowChrome();
        chrome.CaptionHeight = 0;
        chrome.ResizeBorderThickness = new Thickness(6);
        chrome.GlassFrameThickness = new Thickness(0);
        chrome.CornerRadius = new CornerRadius(0);
        chrome.UseAeroCaptionButtons = false;
        WindowChrome.SetWindowChrome(win, chrome);
        win.BorderThickness = new Thickness(0);
        win.SourceInitialized += delegate(object s, EventArgs e) {
            DisableRoundedCorners(win);
        };
        DisableRoundedCorners(win);
    }

    public static Window LoadMain(string xaml) {
        _main = (Window)XamlReader.Parse(xaml);
        ApplyChrome(_main);
        return _main;
    }
    public static Window LoadSettings(string xaml) {
        _settings = (Window)XamlReader.Parse(xaml);
        ApplyChrome(_settings);
        return _settings;
    }
    public static object AttachSettingsOwner() {
        if (_settings == null || _main == null || !_main.IsVisible) return Ok();
        _settings.Owner = _main;
        return Ok();
    }
    public static object ShowSettings() {
        if (_settings == null) return Ok();
        AttachSettingsOwner();
        if (!_settings.IsVisible) _settings.Show();
        if (_settings.WindowState == WindowState.Minimized) _settings.WindowState = WindowState.Normal;
        _settings.Activate();
        return Ok();
    }
    public static object HideSettings() {
        if (_settings != null) _settings.Hide();
        return Ok();
    }
    public static object CloseSettings() {
        if (_settings != null) _settings.Close();
        return Ok();
    }
    public static object MinimizeMain() {
        if (_main != null) _main.WindowState = WindowState.Minimized;
        return Ok();
    }
    public static object ToggleMaximizeMain() {
        if (_main == null) return Ok();
        _main.WindowState = _main.WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
        return Ok();
    }
    public static object ToggleMaximizeSettings() {
        if (_settings == null) return Ok();
        _settings.WindowState = _settings.WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
        return Ok();
    }
    public static object ToggleMaximizeSiteTest() {
        if (_siteTest == null) return Ok();
        _siteTest.WindowState = _siteTest.WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
        return Ok();
    }
    public static object CloseMain() {
        if (_main != null) _main.Close();
        return Ok();
    }
    public static object HideMain() {
        if (_main != null) {
            _main.ShowInTaskbar = false;
            _main.Hide();
        }
        return Ok();
    }
    public static object ShowMain() {
        if (_main == null) return Ok();
        _main.ShowInTaskbar = true;
        if (!_main.IsVisible) _main.Show();
        if (_main.WindowState == WindowState.Minimized) _main.WindowState = WindowState.Normal;
        _main.Activate();
        return Ok();
    }
    public static object QueueShowMain() {
        if (_main == null) return Ok();
        _main.Dispatcher.BeginInvoke(new Action(delegate() {
            ShowMain();
        }));
        return Ok();
    }
    public static object DragMain() {
        if (_main != null) _main.DragMove();
        return Ok();
    }
    public static object MinimizeSettings() {
        if (_settings != null) _settings.WindowState = WindowState.Minimized;
        return Ok();
    }
    public static object DragSettings() {
        if (_settings != null) _settings.DragMove();
        return Ok();
    }
    public static Window LoadSiteTest(string xaml) {
        _siteTest = (Window)XamlReader.Parse(xaml);
        ApplyChrome(_siteTest);
        return _siteTest;
    }
    public static object AttachSiteTestOwner() {
        if (_siteTest == null || _main == null || !_main.IsVisible) return Ok();
        _siteTest.Owner = _main;
        return Ok();
    }
    public static object ShowSiteTest() {
        if (_siteTest == null) return Ok();
        AttachSiteTestOwner();
        if (_siteTest.Owner == null) {
            _siteTest.WindowStartupLocation = WindowStartupLocation.CenterScreen;
        } else {
            _siteTest.WindowStartupLocation = WindowStartupLocation.CenterOwner;
        }
        _siteTest.ShowInTaskbar = true;
        if (!_siteTest.IsVisible) _siteTest.Show();
        if (_siteTest.WindowState == WindowState.Minimized) _siteTest.WindowState = WindowState.Normal;
        _siteTest.Activate();
        _siteTest.Topmost = true;
        _siteTest.Topmost = false;
        return Ok();
    }
    public static object HideSiteTest() {
        if (_siteTest != null) _siteTest.Hide();
        return Ok();
    }
    public static object CloseSiteTest() {
        if (_siteTest != null) _siteTest.Close();
        return Ok();
    }
    public static object MinimizeSiteTest() {
        if (_siteTest != null) _siteTest.WindowState = WindowState.Minimized;
        return Ok();
    }
    public static object DragSiteTest() {
        if (_siteTest != null) _siteTest.DragMove();
        return Ok();
    }
    public static object SettingsIsVisible() {
        return _settings != null && _settings.IsVisible;
    }
    public static object SiteTestIsVisible() {
        return _siteTest != null && _siteTest.IsVisible;
    }
    public static object PickFolder(string description, string selectedPath) {
        System.Windows.Forms.FolderBrowserDialog dialog = new System.Windows.Forms.FolderBrowserDialog();
        dialog.Description = description ?? "";
        if (!string.IsNullOrEmpty(selectedPath) && Directory.Exists(selectedPath)) {
            dialog.SelectedPath = selectedPath;
        }
        System.Windows.Forms.DialogResult result = dialog.ShowDialog();
        if (result == System.Windows.Forms.DialogResult.OK && !string.IsNullOrEmpty(dialog.SelectedPath)) {
            return dialog.SelectedPath;
        }
        return "";
    }
    public static object QueueExit() {
        _exitPosted = true;
        if (_main != null) {
            _main.Dispatcher.BeginInvoke(new Action(delegate() { }));
        }
        return Ok();
    }
    public static object TakeExitRequest() {
        if (!_exitPosted) return false;
        _exitPosted = false;
        return true;
    }
    public static object QueueWatchRefresh() {
        _watchPosted = true;
        if (_main != null) {
            _main.Dispatcher.BeginInvoke(new Action(delegate() { }));
        }
        return Ok();
    }
    public static object TakeWatchRefresh() {
        if (!_watchPosted) return false;
        _watchPosted = false;
        return true;
    }
    public static object StartPathWatch(string root) {
        StopPathWatch();
        if (string.IsNullOrEmpty(root) || !Directory.Exists(root)) return Ok();
        FileSystemWatcher watcher = new FileSystemWatcher(root, "*.bat");
        watcher.NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite;
        watcher.IncludeSubdirectories = false;
        FileSystemEventHandler onChange = delegate(object s, FileSystemEventArgs e) {
            QueueWatchRefresh();
        };
        watcher.Created += onChange;
        watcher.Deleted += onChange;
        watcher.Changed += onChange;
        watcher.Renamed += delegate(object s, RenamedEventArgs e) {
            QueueWatchRefresh();
        };
        watcher.EnableRaisingEvents = true;
        _pathWatch = watcher;
        return Ok();
    }
    public static object StopPathWatch() {
        if (_pathWatch != null) {
            try { _pathWatch.EnableRaisingEvents = false; } catch { }
            try { _pathWatch.Dispose(); } catch { }
            _pathWatch = null;
        }
        return Ok();
    }
    public static object StartMainLoop() {
        if (_main == null) throw new InvalidOperationException("Main window is not loaded.");
        DispatcherFrame frame = new DispatcherFrame();
        EventHandler onClosed = null;
        onClosed = delegate(object s, EventArgs e) {
            _main.Closed -= onClosed;
            frame.Continue = false;
        };
        _main.Closed += onClosed;
        _main.Show();
        Dispatcher.PushFrame(frame);
        return Ok();
    }
}

public static class ZapretSingleInstance {
    const string MutexName = @"Local\ZapretGUI.SingleInstance";
    const string ShowEventName = @"Local\ZapretGUI.ShowMain";
    static Mutex _mutex;
    static EventWaitHandle _showEvent;
    static Thread _showThread;
    static volatile bool _watch;

    public static object TryAcquire() {
        bool createdNew;
        Mutex mutex = new Mutex(true, MutexName, out createdNew);
        if (!createdNew) {
            mutex.Dispose();
            return false;
        }
        _mutex = mutex;
        return true;
    }

    public static object SignalShowMain() {
        try {
            EventWaitHandle ev = EventWaitHandle.OpenExisting(ShowEventName);
            ev.Set();
            ev.Dispose();
            return true;
        } catch {
            return false;
        }
    }

    public static object StartShowWatcher() {
        if (_showThread != null) return true;
        bool created;
        _showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName, out created);
        _watch = true;
        _showThread = new Thread(ShowWatchLoop);
        _showThread.IsBackground = true;
        _showThread.Start();
        return true;
    }

    static void ShowWatchLoop() {
        while (_watch && _showEvent != null) {
            if (!_showEvent.WaitOne(500)) continue;
            if (!_watch) break;
            ZapretUiHost.QueueShowMain();
        }
    }

    public static object Release() {
        _watch = false;
        try { if (_showEvent != null) _showEvent.Set(); } catch { }
        try { if (_showEvent != null) _showEvent.Dispose(); } catch { }
        _showEvent = null;
        if (_mutex == null) return true;
        try { _mutex.ReleaseMutex(); } catch { }
        try { _mutex.Dispose(); } catch { }
        _mutex = null;
        return true;
    }
}
'@
}

if (-not $script:UiProbe) {
    $singleInstanceOk = [ZapretSingleInstance]::TryAcquire()
    if (-not $singleInstanceOk) {
        if (-not $script:StartInTray) {
            $shown = [ZapretSingleInstance]::SignalShowMain()
            if (-not $shown) {
                $dupMsg = [ZapretUiHost]::Ask('ПРОРЫВ', "ПРОРЫВ уже запущен и свёрнут в трей.`nОткройте иконку рядом с часами или пункт «Открыть».", 'OK')
            }
        }
        exit
    }
}

# <gui-logic-inline>
$script:GuiLogicFile = $null
if ($PSScriptRoot) { $script:GuiLogicFile = Join-Path $PSScriptRoot 'zapret-gui-logic.ps1' }
if (-not $script:GuiLogicFile -or -not (Test-Path -LiteralPath $script:GuiLogicFile)) {
    $cmdPath = $MyInvocation.MyCommand.Path
    if ($cmdPath) {
        $altLogic = Join-Path (Split-Path -Parent $cmdPath) 'zapret-gui-logic.ps1'
        if (Test-Path -LiteralPath $altLogic) { $script:GuiLogicFile = $altLogic }
    }
}
if ($script:GuiLogicFile -and (Test-Path -LiteralPath $script:GuiLogicFile)) {
    . $script:GuiLogicFile
}
# </gui-logic-inline>

$script:GithubApiUrl = 'https://api.github.com/repos/Flowseal/zapret-discord-youtube/releases/latest'
$script:GuiGithubApiUrl = 'https://api.github.com/repos/surensuccessful-ui/zapret-gui/releases/latest'
$script:GuiGithubRepoUrl = 'https://github.com/surensuccessful-ui/zapret-gui'
$script:GuiDeveloperName = 'surensuccessful-ui'
$script:GuiGithubIssuesNewUrl = 'https://github.com/surensuccessful-ui/zapret-gui/issues/new'

$script:AppDir = Get-AppDirectory
$script:SettingsSchemaVersion = 1
$script:SettingsPath = $null
$script:SettingsBag = [ordered]@{}
$script:SettingsExistedAtStartup = $false
$script:SettingsMigratedFrom = ''
$script:DummyHost = 'domain.example.abc'
$script:DummyIp = '203.0.113.113/32'
$script:Root = ''
$script:Lists = ''
$script:Bin = ''
$script:Utils = ''
$script:Version = ''
$script:GuiVersion = '1.0.0'
$script:LastRunning = $null
$script:Restarting = $false
$script:TestBusy = $false
$script:TestCancel = $false
$script:SiteTestBusy = $false
$script:GuiOperationLock = $false
$script:OverlayCoversWindows = $false
$script:RestoreSettingsAfterOverlay = $false
$script:RestoreSiteTestAfterOverlay = $false
$script:NextStatusRefreshAt = [datetime]::MinValue
$script:StrategyRefreshSilent = $false
$script:InstallSnapshot = $null
$script:TestSnapshot = $null
$script:AllowSiteTestClose = $false
$script:SiteTestLogQueue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
$script:Watcher = $null
$script:WatchTimer = $null
$script:HealthIntervalMinutes = 1
$script:NextHealthCheckAt = [datetime]::MinValue
$script:HealthCheckPending = $false
$script:CustomHealthHosts = [System.Collections.Generic.List[string]]::new()
$script:FirstRunCompleted = $false
$script:FirstRunPromptActive = $false
$script:AllowMainClose = $false
$script:SetupIsUpdate = $false
$script:PendingUpdateStrategy = ''
$script:UpdateFromRoot = ''
$script:OverlayRetryUpdate = $false
$script:NotifiedZapretVersion = ''
$script:LastZapretUpdateCheck = ''
$script:LastGuiUpdateCheck = ''
$script:DeclinedGuiVersion = ''
$script:NextGithubCheckAt = [datetime]::MinValue
$script:NextGuiUpdateCheckAt = [datetime]::MaxValue
$script:GuiApplyRestart = $false
$script:MainUiReady = $false
$script:GuiUpdateCheckFromAbout = $false
$script:GuiAboutStatusText = ''
$script:GuiAboutCanUpdate = $false
$script:GuiPendingRemote = ''
$script:GuiPendingDownloadUrl = ''
$script:GuiPendingSumsUrl = ''
$script:TrayIcon = $null
$script:LogQueue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
$script:BrushConv = [Windows.Media.BrushConverter]::new()

function ConvertTo-Brush {
    param([string]$Hex)
    try { return $script:BrushConv.ConvertFromString($Hex) } catch { return [Windows.Media.Brushes]::LightGray }
}

$script:UiThemes = @{
    light = [ordered]@{
        Bg = '#FFFFFF'; Sidebar = '#F3F5F8'; CardBg = '#F8F8FA'; FieldBg = '#FFFFFF'; FieldBorder = '#D5D7DE'
        Fg = '#101114'; MutedFg = '#636A76'; Border = '#D5D7DE'
        Hover = '#ECEEF2'; Selected = '#E8F3FF'; Accent = '#0B63D6'; AccentHover = '#0A57BF'
        AccentFg = '#FFFFFF'; AccentText = '#0B63D6'; LogoBg = '#0B63D6'; LogoFg = '#FFFFFF'
        Danger = '#DC2626'; DangerBg = '#FEF2F2'; DangerFg = '#B91C1C'; DangerBorder = '#FECACA'
        Warn = '#D97706'; WarnBg = '#FFFBEB'; WarnFg = '#92400E'; WarnBorder = '#FDE68A'
        Success = '#16A34A'; Scrim = '#D9FFFFFF'; Chip = '#EEF2F6'
    }
    dark = [ordered]@{
        Bg = '#212121'; Sidebar = '#171717'; CardBg = '#292929'; FieldBg = '#1B1B1B'; FieldBorder = '#414141'
        Fg = '#ECECEC'; MutedFg = '#A6A6AF'; Border = '#414141'
        Hover = '#333333'; Selected = '#263C50'; Accent = '#2563EB'; AccentHover = '#1D4ED8'
        AccentFg = '#FFFFFF'; AccentText = '#7FB2FF'; LogoBg = '#0B63D6'; LogoFg = '#FFFFFF'
        Danger = '#EF4444'; DangerBg = '#3A2223'; DangerFg = '#FCA5A5'; DangerBorder = '#5C2F31'
        Warn = '#F59E0B'; WarnBg = '#3A2F1B'; WarnFg = '#FCD34D'; WarnBorder = '#5C4A26'
        Success = '#22C55E'; Scrim = '#D91B1B1B'; Chip = '#2E2E2E'
    }
}
$script:UiThemeName = 'light'
$script:MainWindow = $null
$script:LightAccentMap = @{
    '#B5BAC1' = '#747986'; '#8B9BB4' = '#6B7280'; '#949BA4' = '#747986'; '#A9B8C9' = '#6B7280'
    '#3DDC97' = '#15803D'; '#23A559' = '#15803D'; '#E8C36A' = '#B45309'
    '#F23F42' = '#DC2626'; '#FF8A8A' = '#B91C1C'; '#6EC6FF' = '#0369A1'
    '#5865F2' = '#0878F9'; '#A7F2DF' = '#0F766E'; '#FADAA4' = '#B45309'
    '#E1EFED' = '#1F2937'; '#F2F3F5' = '#101114'; '#C5FFEF' = '#0F766E'
    '#D7E7E4' = '#1F2937'; '#CFE3E0' = '#1F2937'; '#EDF7F5' = '#101114'
    '#EAF4F2' = '#101114'; '#B9CFCC' = '#747986'; '#80848E' = '#747986'
}

function Get-UiThemePalette {
    param([string]$Name = $script:UiThemeName)
    if ($Name -and $script:UiThemes.ContainsKey($Name)) { return $script:UiThemes[$Name] }
    return $script:UiThemes['light']
}

function Get-UiColor {
    param([string]$Key, [string]$Name = $script:UiThemeName)
    $palette = Get-UiThemePalette $Name
    if ($palette -and $palette.Contains($Key)) { return [string]$palette[$Key] }
    return '#808080'
}

function ConvertTo-ThemeBrush {
    param([string]$Key)
    return (ConvertTo-Brush (Get-UiColor $Key))
}

function Get-ThemedAccentColor {
    param([string]$Hex)
    if ($script:UiThemeName -ne 'light') { return $Hex }
    $key = ([string]$Hex).ToUpperInvariant()
    if ($script:LightAccentMap.ContainsKey($key)) { return [string]$script:LightAccentMap[$key] }
    return $Hex
}

function Set-WindowTheme {
    param($Win, [string]$Name = $script:UiThemeName)
    if (-not $Win) { return }
    $palette = Get-UiThemePalette $Name
    foreach ($key in @($palette.Keys)) {
        try { $Win.Resources[[string]$key] = ConvertTo-Brush ([string]$palette[$key]) } catch { }
    }
}

function Sync-LogTheme {
    param($Box)
    if (-not $Box -or -not $Box.Document) { return }
    try {
        foreach ($block in @($Box.Document.Blocks)) {
            $par = $block -as [Windows.Documents.Paragraph]
            if (-not $par) { continue }
            foreach ($inline in @($par.Inlines)) {
                $run = $inline -as [Windows.Documents.Run]
                if (-not $run) { continue }
                $original = [string]$run.Tag
                if ([string]::IsNullOrWhiteSpace($original)) {
                    $brush = $run.Foreground -as [Windows.Media.SolidColorBrush]
                    if (-not $brush) { continue }
                    $original = '#{0:X2}{1:X2}{2:X2}' -f $brush.Color.R, $brush.Color.G, $brush.Color.B
                    $run.Tag = $original
                }
                $run.Foreground = ConvertTo-Brush (Get-ThemedAccentColor $original)
            }
        }
    } catch { }
}

function Sync-HealthDots {
    foreach ($panel in @($script:PnlDiscord, $script:PnlYoutube, $script:PnlCustom)) {
        if (-not $panel) { continue }
        foreach ($row in @($panel.Children)) {
            $dock = $row -as [Windows.Controls.DockPanel]
            if (-not $dock) { continue }
            foreach ($child in @($dock.Children)) {
                $dot = $child -as [Windows.Shapes.Ellipse]
                if (-not $dot -or -not $dot.Tag) { continue }
                $dot.Fill = ConvertTo-Brush (Get-ThemedAccentColor ([string]$dot.Tag))
            }
        }
    }
}

function Update-ThemeButtons {
    $lightChecked = ($script:UiThemeName -ne 'dark')
    foreach ($pair in @(
        @($script:BtnThemeLight, $script:BtnThemeDark),
        @($script:BtnSettingsThemeLight, $script:BtnSettingsThemeDark)
    )) {
        $light = $pair[0]
        $dark = $pair[1]
        if ($light) { $light.IsChecked = $lightChecked }
        if ($dark) { $dark.IsChecked = -not $lightChecked }
    }
}

function Set-UiTheme {
    param([string]$Name, [bool]$Persist = $true, [bool]$Refresh = $true)
    if (-not $script:UiThemes.ContainsKey($Name)) { $Name = 'light' }
    Add-Log "Тема: $Name (было $($script:UiThemeName))" '#8B9BB4'
    $script:UiThemeName = $Name
    foreach ($win in @($script:MainWindow, $script:SettingsWindow, $script:SiteTestWindow)) {
        Set-WindowTheme $win $Name
    }
    try {
        [ZapretUiHost]::SetDialogTheme(
            (Get-UiColor 'CardBg'), (Get-UiColor 'Border'), (Get-UiColor 'Fg'), (Get-UiColor 'MutedFg'),
            (Get-UiColor 'Accent'), (Get-UiColor 'AccentFg'), (Get-UiColor 'Sidebar'),
            (Get-UiColor 'DangerBg'), (Get-UiColor 'DangerFg'), (Get-UiColor 'DangerBorder'),
            (Get-UiColor 'Warn'), (Get-UiColor 'Success'), (Get-UiColor 'Danger')) | Out-Null
    } catch { }
    try { Update-ThemeButtons } catch { }
    try { Sync-LogTheme $script:LogBox } catch { }
    try { Sync-LogTheme $script:SiteTestLog } catch { }
    try { Sync-HealthDots } catch { }
    if ($Refresh) { try { Refresh-Status } catch { } }
    if ($Persist -and $script:SettingsBag) {
        $script:SettingsBag['Theme'] = [string]$Name
        try { Save-SettingsSafe } catch { }
    }
}

function ConvertTo-FriendlyError {
    param([string]$Message)
    if ([string]::IsNullOrWhiteSpace($Message)) { return 'Неизвестная ошибка. Подробности — в журнале.' }
    $m = $Message.Trim()

    if ($m -match 'не распознано как имя командлета|is not recognized as the name of a cmdlet') {
        return 'Внутренняя ошибка программы: не найдена нужная функция. Закройте и запустите программу заново.'
    }
    if ($m -match 'Access is denied|Отказано в доступе|доступ запрещ|UnauthorizedAccess') {
        return 'Нет прав администратора. Закройте программу и запустите её от имени администратора.'
    }
    if ($m -match 'Cannot create a file when that file already exists|уже существует') {
        return 'Служба zapret уже установлена. Остановите её и повторите попытку.'
    }
    if ($m -match 'WinDivert') {
        return 'Драйвер WinDivert не загрузился. Перезагрузите Windows и запустите программу снова.'
    }
    if ($m -match 'dependency service|группа зависимостей|service did not respond|служба не ответила') {
        return 'Движок winws не запустился как служба. Проверьте стратегию и папку zapret.'
    }
    if ($m -match 'The system cannot find the file specified|Не удается найти указанный файл|не найден|not found') {
        return 'Нужный файл не найден. Проверьте, что папка zapret подключена в настройках и сборка скачана полностью.'
    }
    if ($m -match 'remote name could not be resolved|Unable to connect|не удалось установить соединение|The operation has timed out|истекло время') {
        return 'Нет связи с интернетом или GitHub. Проверьте подключение и повторите попытку.'
    }
    if ($m -match 'Описание:|Использование:|DESCRIPTION:') {
        return 'Служба zapret не создалась: система не приняла параметры запуска. Проверьте папку zapret.'
    }
    if ($m -match 'System\.|SystemException|at line:|InvocationInfo|ErrorRecord') {
        return 'Программа столкнулась с системной ошибкой. Подробности записаны в журнал.'
    }
    return $m
}

function Show-ZapretDialog {
    param(
        [string]$Message,
        [string]$Title = 'ПРОРЫВ',
        [string]$Buttons = 'OK'
    )
    return [string][ZapretUiHost]::Ask($Title, (ConvertTo-FriendlyError $Message), $Buttons)
}

function Get-GuiVersion {
    if ($script:IsPackaged) { return '1.0.0' }
    $candidates = @(
        (Join-Path $script:AppDir 'VERSION')
        (Join-Path $script:AppDir 'zapret-gui.version')
    )
    foreach ($p in $candidates) {
        if ($p -and (Test-Path -LiteralPath $p)) {
            $text = ([IO.File]::ReadAllText($p)).Trim()
            if ($text -match '^[0-9][0-9A-Za-z.\-+]*$') { return $text }
        }
    }
    return '1.0.0'
}
$script:GuiVersion = Get-GuiVersion

function Get-GuiReleaseDate {
    if ($script:IsPackaged) { return '1970-01-01' }
    $candidates = @(
        (Join-Path $script:AppDir 'RELEASE_DATE')
        (Join-Path $script:AppDir 'zapret-gui.release-date')
    )
    foreach ($p in $candidates) {
        if ($p -and (Test-Path -LiteralPath $p)) {
            $text = ([IO.File]::ReadAllText($p)).Trim()
            if ($text -match '^\d{4}-\d{2}-\d{2}') { return $text.Substring(0, 10) }
        }
    }
    if ($script:IsPackaged -and $script:OwnPath -and (Test-Path -LiteralPath $script:OwnPath)) {
        try { return ([IO.File]::GetLastWriteTime($script:OwnPath).ToString('yyyy-MM-dd')) } catch { }
    }
    return '1970-01-01'
}

function Format-GuiReleaseDate {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw) -or $Raw -eq '1970-01-01') { return '—' }
    try {
        $dt = [datetime]::ParseExact($Raw.Substring(0, [Math]::Min(10, $Raw.Length)), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        return $dt.ToString('d MMMM yyyy', [Globalization.CultureInfo]::GetCultureInfo('ru-RU'))
    } catch {
        return $Raw
    }
}
$script:GuiReleaseDate = Get-GuiReleaseDate
$script:EmbeddedUiIconBrand = ''
$script:EmbeddedUiIconSignal = ''
$script:EmbeddedUiIconDiscord = ''
$script:EmbeddedUiIconYoutube = ''
$script:EmbeddedTrayGearIco = ''

function ConvertTo-PlainSettingsTable {
    param($Obj, [int]$Depth = 0)
    if ($Depth -gt 16) { return $Obj }
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [string] -or $Obj -is [bool] -or $Obj -is [byte] -or $Obj -is [int] -or $Obj -is [long] -or $Obj -is [double] -or $Obj -is [decimal]) {
        return $Obj
    }
    if ($Obj -is [datetime]) { return $Obj.ToString('o') }
    if ($Obj -is [System.Collections.IDictionary]) {
        $table = [ordered]@{}
        foreach ($key in $Obj.Keys) {
            $table[[string]$key] = ConvertTo-PlainSettingsTable -Obj $Obj[$key] -Depth ($Depth + 1)
        }
        return $table
    }
    if ($Obj -is [System.Collections.IEnumerable]) {
        $items = [System.Collections.Generic.List[object]]::new()
        foreach ($one in $Obj) {
            $items.Add((ConvertTo-PlainSettingsTable -Obj $one -Depth ($Depth + 1)))
        }
        return $items.ToArray()
    }
    if ($Obj -is [psobject]) {
        $table = [ordered]@{}
        foreach ($prop in $Obj.PSObject.Properties) {
            if ($prop.MemberType -ne 'NoteProperty') { continue }
            $table[[string]$prop.Name] = ConvertTo-PlainSettingsTable -Obj $prop.Value -Depth ($Depth + 1)
        }
        return $table
    }
    return $Obj
}

function Expand-SettingsObject {
    param($Obj)
    if ($null -eq $Obj) { return $null }
    $values = $null
    try { $values = $Obj.Values } catch { $values = $null }
    if ($values -and $values -is [psobject] -and -not ($values -is [string])) {
        foreach ($prop in $values.PSObject.Properties) {
            if ($prop.MemberType -ne 'NoteProperty') { continue }
            if ($Obj.PSObject.Properties[[string]$prop.Name]) { continue }
            $Obj | Add-Member -NotePropertyName ([string]$prop.Name) -NotePropertyValue $prop.Value -Force
        }
    }
    return $Obj
}

function Add-SettingsCandidate {
    param(
        [System.Collections.Generic.List[string]]$List,
        [string]$Path
    )
    if ($null -eq $List -or [string]::IsNullOrWhiteSpace($Path)) { return }
    foreach ($existing in $List) {
        if ([string]::Equals($existing, $Path, [StringComparison]::OrdinalIgnoreCase)) { return }
    }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $List.Add($Path)
    }
}

function Get-LegacySettingsCandidatePaths {
    $list = [System.Collections.Generic.List[string]]::new()
    $appDataDir = Join-Path (Get-GuiStateRoot) 'ZapretGUI'
    $localDir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'ZapretGUI' } else { '' }
    $tempDir = if ($env:TEMP) { Join-Path $env:TEMP 'ZapretGUI' } else { '' }
    Add-SettingsCandidate -List $list -Path (Join-Path $appDataDir 'settings.json')
    Add-SettingsCandidate -List $list -Path (Join-Path $appDataDir 'zapret-gui.settings.json')
    if ($localDir) {
        Add-SettingsCandidate -List $list -Path (Join-Path $localDir 'settings.json')
        Add-SettingsCandidate -List $list -Path (Join-Path $localDir 'zapret-gui.settings.json')
    }
    if ($tempDir) {
        Add-SettingsCandidate -List $list -Path (Join-Path $tempDir 'settings.json')
        Add-SettingsCandidate -List $list -Path (Join-Path $tempDir 'zapret-gui.settings.json')
    }
    if ($script:AppDir) {
        Add-SettingsCandidate -List $list -Path (Join-Path $script:AppDir 'zapret-gui.settings.json')
        Add-SettingsCandidate -List $list -Path (Join-Path $script:AppDir 'settings.json')
        $parent = Split-Path -Parent $script:AppDir
        if ($parent -and (Test-Path -LiteralPath $parent -PathType Container)) {
            try {
                $siblingDirs = [string[]][IO.Directory]::GetDirectories($parent, 'ZapretGUI-*')
                foreach ($sibling in $siblingDirs) {
                    Add-SettingsCandidate -List $list -Path (Join-Path $sibling 'zapret-gui.settings.json')
                    Add-SettingsCandidate -List $list -Path (Join-Path $sibling 'settings.json')
                }
            } catch { }
        }
    }
    try {
        $run = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $script:GuiAutostartRunName -ErrorAction SilentlyContinue
        $cmd = ''
        if ($run) {
            $prop = $run.PSObject.Properties[$script:GuiAutostartRunName]
            if ($prop) { $cmd = [string]$prop.Value }
        }
        if ($cmd -match '^"([^"]+)"') {
            $exeDir = [IO.Path]::GetDirectoryName($Matches[1])
            if ($exeDir) {
                Add-SettingsCandidate -List $list -Path (Join-Path $exeDir 'zapret-gui.settings.json')
                Add-SettingsCandidate -List $list -Path (Join-Path $exeDir 'settings.json')
            }
        }
    } catch { }
    return $list.ToArray()
}

function Test-SettingsJsonFile {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try {
        $parsed = [IO.File]::ReadAllText($Path) | ConvertFrom-Json
        return ($parsed -is [System.Management.Automation.PSCustomObject])
    } catch {
        return $false
    }
}

function Write-GuiSettingsPointer {
    param([string]$SettingsFile)
    try {
        $dir = Get-GuiStateDirectory
        $pointer = Join-Path $dir 'settings.path'
        $text = @(
            [string]$SettingsFile
            ('GuiVersion={0}' -f [string]$script:GuiVersion)
            ('SchemaVersion={0}' -f [int]$script:SettingsSchemaVersion)
            ('SavedAt={0}' -f (Get-Date).ToString('o'))
        ) -join [Environment]::NewLine
        [IO.File]::WriteAllText($pointer, $text, [Text.UTF8Encoding]::new($false))
    } catch { }
}

function Update-SettingsSchema {
    if (-not $script:SettingsBag) { $script:SettingsBag = [ordered]@{} }
    $ver = 0
    try { $ver = [int]$script:SettingsBag['SchemaVersion'] } catch { $ver = 0 }
    if ($ver -lt 1) { $script:SettingsBag['SchemaVersion'] = 1 }
}

function Initialize-GuiSettingsStore {
    $canonical = Join-Path (Get-GuiStateDirectory) 'settings.json'
    $script:SettingsPath = $canonical
    $best = $null
    $bestTime = [datetime]::MinValue
    $candidates = Get-LegacySettingsCandidatePaths
    foreach ($path in $candidates) {
        if ([string]::Equals($path, $canonical, [StringComparison]::OrdinalIgnoreCase)) { continue }
        if (-not (Test-SettingsJsonFile $path)) { continue }
        try {
            $stamp = [IO.File]::GetLastWriteTime($path)
            if ($stamp -ge $bestTime) {
                $bestTime = $stamp
                $best = $path
            }
        } catch { }
    }
    $haveCanonical = Test-SettingsJsonFile $canonical
    if (-not $haveCanonical -and $best) {
        try {
            [IO.File]::Copy($best, $canonical, $true)
            $script:SettingsMigratedFrom = $best
        } catch {
            $script:SettingsPath = $best
        }
    }
    $script:SettingsExistedAtStartup = Test-SettingsJsonFile $script:SettingsPath
    $loaded = Get-Settings
    if ($script:SettingsMigratedFrom -and $script:SettingsBag) {
        $script:SettingsBag['MigratedFrom'] = [string]$script:SettingsMigratedFrom
        $script:SettingsBag['MigratedAt'] = (Get-Date).ToString('o')
    }
    Update-SettingsSchema
    Write-GuiSettingsPointer -SettingsFile $script:SettingsPath
}

function Save-Settings {
    if ([string]::IsNullOrWhiteSpace($script:SettingsPath)) {
        $script:SettingsPath = Join-Path (Get-GuiStateDirectory) 'settings.json'
    }
    if (-not $script:SettingsBag) { $script:SettingsBag = [ordered]@{} }
    $table = $script:SettingsBag
    if ($table -isnot [System.Collections.IDictionary]) { $table = [ordered]@{} }
    Update-SettingsSchema
    $table['SchemaVersion'] = [int]$script:SettingsSchemaVersion
    $table['GuiVersion'] = [string]$script:GuiVersion
    $table['SavedAt'] = (Get-Date).ToString('o')
    if (-not [string]::IsNullOrWhiteSpace($script:Root)) {
        $table['ZapretPath'] = [string]$script:Root
    } elseif (-not $table.Contains('ZapretPath')) {
        $table['ZapretPath'] = ''
    }
    if ($script:CmbStrategy) {
        $table['LastStrategy'] = [string]$script:CmbStrategy.SelectedItem
    } elseif (-not $table.Contains('LastStrategy')) {
        $table['LastStrategy'] = ''
    }
    $currentList = $null
    try { $currentList = Get-CurrentListInfo } catch { $currentList = $null }
    if ($currentList) {
        $table['LastList'] = [string]$currentList.Name
    } elseif (-not $table.Contains('LastList')) {
        $table['LastList'] = ''
    }
    if ($script:ChkRestart) {
        $table['RestartAfterEdit'] = [bool]$script:ChkRestart.IsChecked
    } elseif (-not $table.Contains('RestartAfterEdit')) {
        $table['RestartAfterEdit'] = $true
    }
    $table['HealthIntervalMinutes'] = [int]$script:HealthIntervalMinutes
    $table['CustomHealthHosts'] = $(if ($script:CustomHealthHosts -and $script:CustomHealthHosts.Count -gt 0) { $script:CustomHealthHosts -join "`n" } else { '' })
    $table['FirstRunCompleted'] = [bool]$script:FirstRunCompleted
    $table['LastZapretUpdateCheck'] = [string]$script:LastZapretUpdateCheck
    $table['LastGuiUpdateCheck'] = [string]$script:LastGuiUpdateCheck
    $table['DeclinedGuiVersion'] = [string]$script:DeclinedGuiVersion
    $table['NotifiedZapretVersion'] = [string]$script:NotifiedZapretVersion
    if ($script:SettingsMigratedFrom -and -not $table.Contains('MigratedFrom')) {
        $table['MigratedFrom'] = [string]$script:SettingsMigratedFrom
    }
    $script:SettingsBag = $table
    $json = $table | ConvertTo-Json -Depth 16
    $enc = [System.Text.UTF8Encoding]::new($false)
    $settingsDir = Split-Path -Parent $script:SettingsPath
    if ($settingsDir -and -not (Test-Path -LiteralPath $settingsDir)) {
        New-Item -ItemType Directory -Path $settingsDir -Force | Out-Null
    }
    $tempPath = "$($script:SettingsPath).tmp"
    [IO.File]::WriteAllText($tempPath, $json, $enc)
    if (Test-Path -LiteralPath $script:SettingsPath) {
        $backupPath = "$($script:SettingsPath).bak"
        if (Test-Path -LiteralPath $backupPath) {
            Remove-Item -LiteralPath $backupPath -Force
        }
        [IO.File]::Replace($tempPath, $script:SettingsPath, $backupPath)
        if (Test-Path -LiteralPath $backupPath) {
            Remove-Item -LiteralPath $backupPath -Force
        }
    } else {
        [IO.File]::Move($tempPath, $script:SettingsPath)
    }
    Write-GuiSettingsPointer -SettingsFile $script:SettingsPath
}

function Get-Settings {
    if ([string]::IsNullOrWhiteSpace($script:SettingsPath) -or -not (Test-Path -LiteralPath $script:SettingsPath)) {
        return $null
    }
    try {
        $obj = Expand-SettingsObject ([IO.File]::ReadAllText($script:SettingsPath) | ConvertFrom-Json)
        $bag = ConvertTo-PlainSettingsTable -Obj $obj
        if ($bag -is [System.Collections.IDictionary]) {
            $script:SettingsBag = $bag
            if ($script:SettingsBag.Contains('Values') -and $script:SettingsBag['Values'] -is [System.Collections.IDictionary]) {
                $inner = $script:SettingsBag['Values']
                foreach ($key in $inner.Keys) {
                    $name = [string]$key
                    if (-not $script:SettingsBag.Contains($name)) {
                        $script:SettingsBag[$name] = $inner[$key]
                    }
                }
            }
        } else {
            $script:SettingsBag = [ordered]@{}
        }
        Update-SettingsSchema
        return $obj
    } catch {
        return $null
    }
}

function Write-Utf8Lines {
    param([string]$Path, [string[]]$Lines)
    $enc = [System.Text.UTF8Encoding]::new($false)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    [IO.File]::WriteAllLines($Path, $Lines, $enc)
}

function Add-Log {
    param(
        [string]$Message,
        [string]$Color = '#B5BAC1'
    )
    $script:LogQueue.Enqueue([pscustomobject]@{ Message = $Message; Color = $Color; Time = (Get-Date) })
}

Initialize-GuiSettingsStore
$script:FirstRunCompleted = $script:SettingsExistedAtStartup
if ($script:SettingsMigratedFrom) {
    Add-Log "Настройки перенесены в AppData из $($script:SettingsMigratedFrom)" '#8B9BB4'
}

function Get-GuiAutostartCommand {
    if ($script:IsPackaged) {
        return @{
            Path = [string]$script:OwnPath
            Arguments = '-tray'
            WorkingDirectory = [string]$script:AppDir
        }
    }
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    return @{
        Path = $psExe
        Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$($script:OwnPath)`" -tray"
        WorkingDirectory = [string]$script:AppDir
    }
}

function Get-GuiAutostartRunCommand {
    $cmd = Get-GuiAutostartCommand
    if ($cmd.Arguments) {
        return ('"{0}" {1}' -f $cmd.Path, $cmd.Arguments)
    }
    return ('"{0}"' -f $cmd.Path)
}

function Register-GuiStartupApproved {
    param([string]$Name)
    $approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
    if (-not (Test-Path -LiteralPath $approved)) {
        New-Item -Path $approved -Force | Out-Null
    }
    $enabled = [byte[]](2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    New-ItemProperty -Path $approved -Name $Name -PropertyType Binary -Value $enabled -Force | Out-Null
}

function Register-GuiTaskManagerStartup {
    param([string]$Command)
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (-not (Test-Path -LiteralPath $runKey)) {
        New-Item -Path $runKey -Force | Out-Null
    }
    Set-ItemProperty -Path $runKey -Name $script:GuiAutostartRunName -Value $Command -Type String
    Register-GuiStartupApproved -Name $script:GuiAutostartRunName
}

function Register-GuiScheduledTask {
    param($Command)
    $userId = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $taskName = $script:GuiAutostartTaskName
    $service = New-Object -ComObject 'Schedule.Service'
    $service.Connect()
    $folder = $service.GetFolder('\')
    $task = $service.NewTask(0)
    $task.RegistrationInfo.Description = 'Автозапуск ПРОРЫВ при входе в Windows'
    $task.Principal.UserId = $userId
    $task.Principal.LogonType = 3
    $task.Principal.RunLevel = 1
    $task.Settings.Enabled = $true
    $task.Settings.AllowDemandStart = $true
    $task.Settings.DisallowStartIfOnBatteries = $false
    $task.Settings.StopIfGoingOnBatteries = $false
    $task.Settings.StartWhenAvailable = $true
    $task.Settings.MultipleInstances = 2
    $trigger = $task.Triggers.Create(9)
    $trigger.Enabled = $true
    $trigger.UserId = $userId
    $trigger.Delay = 'PT20S'
    $action = $task.Actions.Create(0)
    $action.Path = $Command.Path
    $action.Arguments = $Command.Arguments
    $action.WorkingDirectory = $Command.WorkingDirectory
    $registered = $folder.RegisterTaskDefinition($taskName, $task, 6, $userId, $null, 3)
}

function Register-GuiScheduledTaskFallback {
    param($Command)
    $tr = Get-GuiAutostartRunCommand
    $code = Invoke-Schtasks -ArgumentList @(
        '/Create',
        '/TN', $script:GuiAutostartTaskName,
        '/TR', $tr,
        '/SC', 'ONLOGON',
        '/RL', 'HIGHEST',
        '/F',
        '/IT'
    )
    if ($code -ne 0) { throw "schtasks /Create завершился с кодом $code" }
}

function Register-GuiWindowsAutostart {
    if (-not $script:OwnPath -or -not (Test-Path -LiteralPath $script:OwnPath)) { return }
    $cmd = Get-GuiAutostartCommand
    if (-not $cmd.Path -or -not (Test-Path -LiteralPath $cmd.Path)) { return }
    $runOk = $false
    $taskOk = $false
    try {
        Register-GuiTaskManagerStartup -Command (Get-GuiAutostartRunCommand)
        $runOk = $true
    } catch {
        Add-Log "Автозагрузка (диспетчер задач): $($_.Exception.Message)" '#E8C36A'
    }
    try {
        Register-GuiScheduledTask -Command $cmd
        $taskOk = $true
    } catch {
        try {
            Register-GuiScheduledTaskFallback -Command $cmd
            $taskOk = $true
        } catch {
            Add-Log "Задача автозапуска: $($_.Exception.Message)" '#E8C36A'
        }
    }
    if ($runOk -and $taskOk) {
        Add-Log 'Автозапуск Windows для GUI включён' '#8B9BB4'
    } elseif ($runOk) {
        Add-Log 'Автозагрузка добавлена в Windows. Задача Планировщика не создана.' '#E8C36A'
    } elseif ($taskOk) {
        Add-Log 'Задача автозапуска создана. В диспетчере задач запись может не появиться.' '#E8C36A'
    }
}

function Flush-LogQueue {
    if (-not $script:LogBox) { return }
    $item = $null
    $n = 0
    while ($script:LogQueue.TryDequeue([ref]$item)) {
        $run = [Windows.Documents.Run]::new()
        $run.Text = '{0}  {1}' -f $item.Time.ToString('HH:mm:ss'), $item.Message
        $run.Tag = [string]$item.Color
        $run.Foreground = ConvertTo-Brush (Get-ThemedAccentColor ([string]$item.Color))
        $p = [Windows.Documents.Paragraph]::new()
        $p.Margin = [Windows.Thickness]::new(0)
        $p.Inlines.Add($run)
        $script:LogBox.Document.Blocks.Add($p)
        Append-GuiSessionLog -Time $item.Time -Message $item.Message
        $n++
    }
    if ($n -gt 0) {
        while ($script:LogBox.Document.Blocks.Count -gt 400) {
            $script:LogBox.Document.Blocks.Remove($script:LogBox.Document.Blocks.FirstBlock)
        }
        $script:LogBox.ScrollToEnd()
    }
}

function Get-GuiLogDirectory {
    return (Get-GuiStateDirectory)
}

function Get-GuiSessionLogPath {
    return (Join-Path (Get-GuiLogDirectory) 'gui.log')
}

function Get-GuiCrashLogPath {
    return (Join-Path (Get-GuiLogDirectory) 'crash.log')
}

function Append-GuiSessionLog {
    param([datetime]$Time, [string]$Message)
    try {
        $line = '{0}  {1}' -f $Time.ToString('yyyy-MM-dd HH:mm:ss'), $Message
        $path = Get-GuiSessionLogPath
        [IO.File]::AppendAllText($path, $line + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
        $info = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
        if ($info -and $info.Length -gt 256KB) {
            $text = [IO.File]::ReadAllText($path)
            $keep = $text.Substring([Math]::Max(0, $text.Length - 128KB))
            $cut = $keep.IndexOf([Environment]::NewLine)
            if ($cut -ge 0) { $keep = $keep.Substring($cut + [Environment]::NewLine.Length) }
            [IO.File]::WriteAllText($path, $keep, [Text.UTF8Encoding]::new($false))
        }
    } catch { }
}

function Get-BugReportBody {
    Flush-LogQueue
    $nl = [Environment]::NewLine
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('ПРОРЫВ — отчёт об ошибке')
    $lines.Add(('Время: {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    $lines.Add(('GUI: {0}' -f [string]$script:GuiVersion))
    $lines.Add(('Дата выпуска GUI: {0}' -f [string]$script:GuiReleaseDate))
    $lines.Add(('zapret: {0}' -f $(if ($script:Version) { $script:Version } else { '—' })))
    $lines.Add(('Папка zapret: {0}' -f $(if ($script:Root) { $script:Root } else { '—' })))
    $lines.Add(('Программа: {0}' -f [string]$script:OwnPath))
    $lines.Add(('Windows: {0}' -f [string][Environment]::OSVersion.VersionString))
    $lines.Add(('64-bit OS: {0}' -f [Environment]::Is64BitOperatingSystem))
    $lines.Add('')
    $lines.Add('--- Лог сессии ---')
    $uiLog = ''
    if ($script:LogBox) {
        $range = New-Object Windows.Documents.TextRange($script:LogBox.Document.ContentStart, $script:LogBox.Document.ContentEnd)
        $uiLog = [string]$range.Text
    }
    if ([string]::IsNullOrWhiteSpace($uiLog)) {
        $sessionPath = Get-GuiSessionLogPath
        if (Test-Path -LiteralPath $sessionPath) {
            $uiLog = [IO.File]::ReadAllText($sessionPath)
        }
    }
    if ([string]::IsNullOrWhiteSpace($uiLog)) {
        $lines.Add('(лог пуст)')
    } else {
        $lines.Add($uiLog.TrimEnd())
    }
    $crashPath = Get-GuiCrashLogPath
    if (Test-Path -LiteralPath $crashPath) {
        $lines.Add('')
        $lines.Add('--- crash.log ---')
        $lines.Add(([IO.File]::ReadAllText($crashPath)).TrimEnd())
    }
    return ($lines -join $nl)
}

function Copy-TextToClipboard {
    param([string]$Text)
    try {
        [Windows.Clipboard]::SetText([string]$Text)
        return $true
    } catch {
        try {
            [System.Windows.Forms.Clipboard]::SetText([string]$Text)
            return $true
        } catch {
            return $false
        }
    }
}

function Open-BugReportGithub {
    param([string]$ReportPath, [string]$ReportText)
    $copied = Copy-TextToClipboard -Text $ReportText
    $title = 'ПРОРЫВ {0} — ошибка' -f [string]$script:GuiVersion
    $bodyLines = New-Object System.Collections.Generic.List[string]
    $bodyLines.Add('## Что случилось')
    $bodyLines.Add('')
    $bodyLines.Add('(кратко опишите, что произошло)')
    $bodyLines.Add('')
    $bodyLines.Add('## Среда')
    $bodyLines.Add('')
    $bodyLines.Add(('- GUI: {0}' -f [string]$script:GuiVersion))
    $bodyLines.Add(('- zapret: {0}' -f $(if ($script:Version) { $script:Version } else { '—' })))
    $bodyLines.Add('')
    $bodyLines.Add('## Лог')
    $bodyLines.Add('')
    if ($copied) {
        $bodyLines.Add('Полный лог уже в буфере обмена — вставьте его сюда (Ctrl+V).')
    } else {
        $bodyLines.Add('Вставьте сюда содержимое файла лога.')
    }
    $bodyLines.Add('')
    $bodyLines.Add(('Файл: `{0}`' -f $ReportPath))
    $body = $bodyLines -join "`n"
    $url = '{0}?labels={1}&title={2}&body={3}' -f `
        $script:GuiGithubIssuesNewUrl, `
        [Uri]::EscapeDataString('bug'), `
        [Uri]::EscapeDataString($title), `
        [Uri]::EscapeDataString($body)
    $started = $false
    try {
        Start-Process $url
        $started = $true
    } catch { }
    if (-not $started) {
        try {
            Start-Process $script:GuiGithubIssuesNewUrl
            $started = $true
        } catch { }
    }
    return $started
}

function Send-BugReport {
    param([switch]$SkipConfirm)
    if (-not $SkipConfirm) {
        $ask = Show-ZapretDialog -Title 'Сообщить об ошибке' -Buttons 'YesNo' -Message "Открыть GitHub с логом ошибки?`n`nЛог скопируется в буфер обмена. Опишите, что случилось, вставьте лог (Ctrl+V) и нажмите «Submit new issue». Нужен бесплатный вход в GitHub."
        if ($ask -ne 'Yes') { return }
    }
    try {
        Flush-LogQueue
        $text = Get-BugReportBody
        $dir = Join-Path ([IO.Path]::GetTempPath()) 'zapret-gui-bug'
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $reportPath = Join-Path $dir ('zapret-gui-log-{0}.txt' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        [IO.File]::WriteAllText($reportPath, $text, [Text.UTF8Encoding]::new($true))
        $opened = Open-BugReportGithub -ReportPath $reportPath -ReportText $text
        if ($opened) {
            Add-Log "Баг-репорт: GitHub Issues, лог $reportPath" '#5865F2'
        } else {
            Add-Log "Не удалось открыть GitHub. Лог сохранён: $reportPath" '#E8C36A'
            $failDlg = Show-ZapretDialog -Title 'Сообщить об ошибке' -Buttons 'OK' -Message "Не удалось открыть браузер.`nЛог сохранён:`n$reportPath`n`nСоздайте issue вручную:`n$($script:GuiGithubIssuesNewUrl)"
        }
    } catch {
        Add-Log "Баг-репорт: $($_.Exception.Message)" '#F23F42'
        $errDlg = Show-ZapretDialog -Title 'Сообщить об ошибке' -Buttons 'OK' -Message $_.Exception.Message
    }
}

function Test-ZapretRoot {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) { return $false }
    if (Test-Path -LiteralPath (Join-Path $Path 'service.bat')) { return $true }
    if (Get-ZapretEnginePath $Path) { return $true }
    if (Test-Path -LiteralPath (Join-Path $Path 'lists')) { return $true }
    return @((Get-StrategyBats $Path)).Count -gt 0
}

function Find-ZapretNear {
    param([string]$Base)
    $found = [System.Collections.Generic.List[string]]::new()
    if (-not $Base -or -not (Test-Path -LiteralPath $Base)) { return @() }
    if (Test-ZapretRoot $Base) { $found.Add((Get-Item -LiteralPath $Base).FullName) }
    Get-ChildItem -LiteralPath $Base -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $name = $_.Name
        $looksLike = $name -match 'zapret|discord.?youtube|winws|flowseal'
        if ($looksLike -or (Test-Path -LiteralPath (Join-Path $_.FullName 'service.bat')) -or (Get-ZapretEnginePath $_.FullName)) {
            if (Test-ZapretRoot $_.FullName) { $found.Add($_.FullName) }
        }
    }
    $uniq = @($found | Select-Object -Unique)
    return @(
        $uniq | ForEach-Object {
            $ver = Get-ZapretVersion $_
            $n = @((Get-StrategyBats $_)).Count
            [pscustomobject]@{ Path = $_; Version = $ver; Strategies = $n }
        } | Sort-Object @{Expression = {
            try { [version](($_.Version -replace '[^0-9.].*$', '')) } catch { [version]'0.0' }
        }; Descending = $true }, @{Expression = 'Strategies'; Descending = $true }
    )
}

function Start-GithubCheck {
    if ($script:GithubSync -and -not $script:GithubSync.Done) { return }
    $sync = [hashtable]::Synchronized(@{ Done = $false; Version = ''; Error = '' })
    $script:GithubSync = $sync
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $githubPipeline = $ps.AddScript({
        param($Url, $Sync)
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $wc = New-Object Net.WebClient
            $wc.Headers['User-Agent'] = 'ZapretGUI'
            $wc.Headers['Cache-Control'] = 'no-cache'
            $Sync.Version = ([string]$wc.DownloadString($Url)).Trim()
            $wc.Dispose()
        } catch {
            $Sync.Error = $_.Exception.Message
        }
        $Sync.Done = $true
    }).AddArgument($script:GithubVersionUrl).AddArgument($sync)
    $script:GithubPs = $ps
    $script:GithubRs = $rs
    $script:GithubHandle = $ps.BeginInvoke()
}

function Show-WindowsNotify {
    param([string]$Title, [string]$Text)
    if (-not $script:TrayIcon) { return }
    try {
        $script:TrayIcon.BalloonTipTitle = $Title
        $script:TrayIcon.BalloonTipText = $Text
        $script:TrayIcon.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
        $script:TrayIcon.ShowBalloonTip(8000)
    } catch { }
}

function Initialize-TrayIcon {
    if ($script:TrayIcon) { return }
    $ni = [System.Windows.Forms.NotifyIcon]::new()
    $ni.Text = 'ПРОРЫВ'
    $ni.Visible = $true
    try {
        if ($script:OwnPath -and (Test-Path -LiteralPath $script:OwnPath)) {
            $ni.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($script:OwnPath)
        }
    } catch { }
    if (-not $ni.Icon) { $ni.Icon = [System.Drawing.SystemIcons]::Application }
    $menu = [System.Windows.Forms.ContextMenuStrip]::new()
    $openItem = [System.Windows.Forms.ToolStripMenuItem]::new('Открыть')
    $openItem.Add_Click({ $shown = [ZapretUiHost]::QueueShowMain() })
    $exitItem = [System.Windows.Forms.ToolStripMenuItem]::new('Выход')
    $exitItem.Add_Click({ $queued = [ZapretUiHost]::QueueExit() })
    $addedOpen = $menu.Items.Add($openItem)
    $addedExit = $menu.Items.Add($exitItem)
    $ni.ContextMenuStrip = $menu
    $ni.Add_DoubleClick({ $shown = [ZapretUiHost]::QueueShowMain() })
    $script:TrayIcon = $ni
}

function Hide-MainToTray {
    if ($script:SettingsWindow) { $hiddenSettings = [ZapretUiHost]::HideSettings() }
    try { $hiddenSite = [ZapretUiHost]::HideSiteTest() } catch { }
    $hidden = [ZapretUiHost]::HideMain()
    Show-WindowsNotify 'ПРОРЫВ' 'Программа свёрнута в трей. Обход продолжает работать.'
}

function Exit-ZapretGui {
    if ($script:TestBusy -or $script:SiteTestBusy) {
        $answer = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'YesNo' -Message "Сейчас выполняется тест стратегий.`nЗавершить тест и закрыть программу?"
        if ($answer -ne 'Yes') { return }
        if ($script:TestSync) { $script:TestSync.Cancel = $true }
        if ($script:SiteTestSync) { $script:SiteTestSync.Cancel = $true }
        Add-Log 'Тест остановлен при выходе из программы' '#E8C36A'
    }
    $script:AllowMainClose = $true
    $closed = [ZapretUiHost]::CloseMain()
}

function Dispose-TrayIcon {
    if (-not $script:TrayIcon) { return }
    $script:TrayIcon.Visible = $false
    $script:TrayIcon.Dispose()
    $script:TrayIcon = $null
}

function Get-PreferredStrategyName {
    $installed = Get-InstalledStrategy
    if ($script:CmbStrategy) {
        if ($installed) {
            foreach ($it in $script:CmbStrategy.Items) {
                $name = [string]$it
                $base = [IO.Path]::GetFileNameWithoutExtension($name)
                if ($base -eq $installed -or $name -eq $installed) { return $name }
            }
        }
        $sel = [string]$script:CmbStrategy.SelectedItem
        if ($sel) { return $sel }
    }
    $cfg = Get-Settings
    if ($cfg -and $cfg.LastStrategy) { return [string]$cfg.LastStrategy }
    return [string]$installed
}

function Copy-ZapretUserLists {
    param([string]$FromRoot, [string]$ToRoot)
    if (-not $FromRoot -or -not $ToRoot) { return }
    $src = Join-Path $FromRoot 'lists'
    $dst = Join-Path $ToRoot 'lists'
    if (-not (Test-Path -LiteralPath $src) -or -not (Test-Path -LiteralPath $dst)) { return }
    foreach ($file in @(Get-ChildItem -LiteralPath $src -File -Filter '*user*.txt' -ErrorAction SilentlyContinue)) {
        Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $dst $file.Name) -Force
        Add-Log "Перенёс пользовательский список: $($file.Name)" '#8B9BB4'
    }
}

function Test-BypassLooksWorking {
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { return $true }
    foreach ($url in @('https://discord.com', 'https://www.youtube.com')) {
        $raw = & curl.exe @('-s', '-o', 'NUL', '-w', '%{http_code}', '-m', '6', '--connect-timeout', '3', '--tlsv1.2', $url)
        $code = ([string]$raw).Trim()
        if ($code -match '^\d{3}$' -and $code -ne '000') { return $true }
    }
    return $false
}

function Offer-FullStrategyTest {
    param([string]$Reason)
    Add-Log $Reason '#E8C36A'
    $shown = [ZapretUiHost]::ShowMain()
    $names = @()
    if ($script:CmbStrategy) {
        $names = @($script:CmbStrategy.Items | ForEach-Object { [string]$_ })
    }
    if ($names.Count -eq 0) {
        $offer = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message "$Reason`nВ новой сборке нет стратегий для теста."
        return
    }
    $answer = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'YesNo' -Message "$Reason`n`nЗапустить полный тест всех стратегий и поставить лучшую службой?"
    if ($answer -eq 'Yes') {
        Start-StrategyTestsSafe $names -AutoInstallBest
    }
}

function Complete-ZapretUpdate {
    param([string]$NewPath, [string]$StrategyName)
    $oldRoot = [string]$script:UpdateFromRoot
    $snapshot = Get-ZapretRuntimeSnapshot
    Copy-ZapretUserLists -FromRoot $oldRoot -ToRoot $NewPath
    Set-ZapretRoot $NewPath
    Hide-BusyOverlay
    Show-WindowsNotify 'ПРОРЫВ' "Zapret обновлён до $($script:Version)."
    if ([string]::IsNullOrWhiteSpace($StrategyName)) {
        Exit-GuiOperation
        $script:SetupHandoff = $true
        Offer-FullStrategyTest 'Новая сборка zapret установлена, но предыдущая стратегия неизвестна.'
        return
    }
    if (-not (Test-ComboHasItem $script:CmbStrategy $StrategyName)) {
        Exit-GuiOperation
        $script:SetupHandoff = $true
        Offer-FullStrategyTest "Стратегия $StrategyName отсутствует в новой сборке zapret."
        return
    }
    $script:StrategyRefreshSilent = $true
    try { $script:CmbStrategy.SelectedItem = $StrategyName } finally { $script:StrategyRefreshSilent = $false }
    try {
        Start-ZapretServiceInstall -StrategyName $StrategyName -Nested -Snapshot $snapshot -VerifyConnectivity
        $script:SetupHandoff = $true
    } catch {
        Set-ZapretRoot $oldRoot -Silent
        throw
    }
}

function ConvertTo-GuiVersionText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    return ($Text.Trim() -replace '^v', '')
}

function Test-GuiUpdateIsSuppressed {
    param([string]$Remote)
    $skipped = ConvertTo-GuiVersionText ([string]$script:DeclinedGuiVersion)
    $ver = ConvertTo-GuiVersionText $Remote
    if ([string]::IsNullOrWhiteSpace($skipped) -or [string]::IsNullOrWhiteSpace($ver)) { return $false }
    return ((Compare-ZapretVersion $ver $skipped) -le 0)
}

function Save-SkippedGuiUpdate {
    param([string]$Remote)
    $ver = ConvertTo-GuiVersionText $Remote
    if ([string]::IsNullOrWhiteSpace($ver)) { return }
    $script:DeclinedGuiVersion = $ver
    Save-SettingsSafe
    Add-Log "Обновление GUI $ver пропущено — напомню, когда выйдет версия новее" '#8B9BB4'
}

function Test-GuiDownloadUri {
    param([string]$Url)
    try {
        $uri = [Uri]$Url
        if ($uri.Scheme -ne 'https') { return $false }
        $hostName = $uri.Host.ToLowerInvariant()
        return (
            $hostName -eq 'github.com' -or
            $hostName.EndsWith('.github.com') -or
            $hostName -eq 'objects.githubusercontent.com' -or
            $hostName.EndsWith('.githubusercontent.com')
        )
    } catch {
        return $false
    }
}

function Show-AboutWindow {
    $released = Format-GuiReleaseDate $script:GuiReleaseDate
    $script:GuiUpdateCheckFromAbout = $true
    $script:GuiAboutStatusText = 'Проверяю GitHub...'
    $script:GuiAboutCanUpdate = $false
    Complete-GuiUpdateCheck
    Start-GuiUpdateCheck -Force
    Complete-GuiUpdateCheck
    $status = if ([string]::IsNullOrWhiteSpace($script:GuiAboutStatusText)) { 'Проверяю GitHub...' } else { [string]$script:GuiAboutStatusText }
    $about = [ZapretUiHost]::ShowAbout(
        [string]$script:GuiVersion,
        [string]$released,
        [string]$script:GuiDeveloperName,
        [string]$status,
        [bool]$script:GuiAboutCanUpdate
    )
    if ($about -eq 'Update' -and (Test-GuiDownloadUri ([string]$script:GuiPendingDownloadUrl))) {
        Start-GuiSelfUpdate -Version ([string]$script:GuiPendingRemote) -Url ([string]$script:GuiPendingDownloadUrl) -SumsUrl ([string]$script:GuiPendingSumsUrl)
    } elseif ($about -eq 'Skip') {
        Save-SkippedGuiUpdate ([string]$script:GuiPendingRemote)
    }
}

function Start-GuiUpdateCheck {
    param([switch]$Force)
    if ($script:ShowUpdatedNotice -and -not $Force) { return }
    if ($script:GuiUpdateCheckSync -and -not $script:GuiUpdateCheckSync.Done) { return }
    if ($script:GuiUpdateSync -and -not $script:GuiUpdateSync.Done) { return }
    $sync = [hashtable]::Synchronized(@{ Done = $false; Version = ''; Error = ''; DownloadUrl = ''; SumsUrl = ''; Published = '' })
    $script:GuiUpdateCheckSync = $sync
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $guiCheckPipeline = $ps.AddScript({
        param($ApiUrl, $Sync)
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $wc = New-Object Net.WebClient
            $wc.Headers['User-Agent'] = 'ZapretGUI'
            $wc.Headers['Accept'] = 'application/vnd.github+json'
            $wc.Headers['Cache-Control'] = 'no-cache'
            $json = $wc.DownloadString($ApiUrl)
            $wc.Dispose()
            $rel = $json | ConvertFrom-Json
            $Sync.Version = [string]$rel.tag_name
            $Sync.Published = [string]$rel.published_at
            $assetLines = [System.Collections.Generic.List[string]]::new()
            foreach ($asset in @($rel.assets)) {
                $assetLines.Add(([string]$asset.name) + "`t" + ([string]$asset.browser_download_url))
            }
            $Sync.AssetTable = [string]::Join("`n", $assetLines.ToArray())
        } catch {
            $Sync.Error = $_.Exception.Message
        }
        $Sync.Done = $true
    }).AddArgument($script:GuiGithubApiUrl).AddArgument($sync)
    $script:GuiUpdateCheckPs = $ps
    $script:GuiUpdateCheckRs = $rs
    $script:GuiUpdateCheckHandle = $ps.BeginInvoke()
}

function Complete-GuiUpdateCheck {
    if (-not $script:MainUiReady) { return }
    if (-not $script:GuiUpdateCheckSync -or -not $script:GuiUpdateCheckSync.Done) { return }
    $sync = $script:GuiUpdateCheckSync
    $script:GuiUpdateCheckSync = $null
    try { $ignored = $script:GuiUpdateCheckPs.EndInvoke($script:GuiUpdateCheckHandle) } catch { }
    try { $script:GuiUpdateCheckPs.Dispose() } catch { }
    try { $script:GuiUpdateCheckRs.Close(); $script:GuiUpdateCheckRs.Dispose() } catch { }
    $script:LastGuiUpdateCheck = (Get-Date).ToString('yyyy-MM-dd')
    $script:NextGuiUpdateCheckAt = (Get-Date).Date.AddDays(1)
    Save-SettingsSafe
    $local = ConvertTo-GuiVersionText ([string]$script:GuiVersion)
    $remote = ConvertTo-GuiVersionText ([string]$sync.Version)
    $picked = Resolve-GuiReleaseAssets $sync
    $url = [string]$picked.DownloadUrl
    $script:GuiPendingRemote = $remote
    $script:GuiPendingDownloadUrl = $url
    $script:GuiPendingSumsUrl = [string]$picked.SumsUrl
    if ($script:GuiUpdateCheckFromAbout) {
        $script:GuiUpdateCheckFromAbout = $false
        if ($sync.Error) {
            $script:GuiAboutStatusText = "Не удалось проверить: $($sync.Error)"
            $script:GuiAboutCanUpdate = $false
            $script:NextGuiUpdateCheckAt = (Get-Date).AddHours(6)
            $aboutStatus = [ZapretUiHost]::SetAboutUpdate([string]$script:GuiAboutStatusText, $false)
            return
        }
        if ([string]::IsNullOrWhiteSpace($remote)) {
            $script:GuiAboutStatusText = 'На GitHub нет сведений о версии.'
            $script:GuiAboutCanUpdate = $false
            $aboutStatus = [ZapretUiHost]::SetAboutUpdate([string]$script:GuiAboutStatusText, $false)
            return
        }
        if ((Compare-ZapretVersion $remote $local) -le 0) {
            $script:GuiAboutStatusText = "Установлена актуальная версия $local."
            $script:GuiAboutCanUpdate = $false
            $aboutStatus = [ZapretUiHost]::SetAboutUpdate([string]$script:GuiAboutStatusText, $false)
            return
        }
        $can = [bool](Test-GuiDownloadUri $url)
        $script:GuiAboutCanUpdate = $can
        $script:GuiAboutStatusText = if ($can) {
            "На GitHub есть новая версия $remote."
        } else {
            "На GitHub есть $remote, но файла ZapretGUI.exe нет."
        }
        $aboutStatus = [ZapretUiHost]::SetAboutUpdate([string]$script:GuiAboutStatusText, $can)
        return
    }
    if ($sync.Error) {
        Add-Log "Проверка обновления GUI: $($sync.Error)" '#8B9BB4'
        $script:NextGuiUpdateCheckAt = (Get-Date).AddHours(6)
        return
    }
    if ([string]::IsNullOrWhiteSpace($remote)) { return }
    if ((Compare-ZapretVersion $remote $local) -le 0) {
        Add-Log "Оболочка GUI актуальна ($local, GitHub $remote)" '#8B9BB4'
        return
    }
    if (Test-GuiUpdateIsSuppressed $remote) {
        Add-Log "Обновление GUI $remote пропущено пользователем, жду версию новее $($script:DeclinedGuiVersion)" '#8B9BB4'
        return
    }
    if ($script:GuiOperationLock -or $script:TestBusy -or $script:SiteTestBusy -or ($script:SetupSync -and -not $script:SetupSync.Done) -or ($script:GuiUpdateSync -and -not $script:GuiUpdateSync.Done)) {
        $script:NextGuiUpdateCheckAt = (Get-Date).AddMinutes(15)
        return
    }
    if (-not (Test-GuiDownloadUri $url)) {
        Add-Log 'Релиз GUI на GitHub есть, но файла ZapretGUI.exe в нём нет.' '#E8C36A'
        return
    }
    $shown = [ZapretUiHost]::ShowMain()
    $answer = Show-ZapretDialog -Title 'Обновление ПРОРЫВ' -Buttons 'UpdateSkip' -Message "Доступна новая версия оболочки $remote (у вас $local).`n`nОбновить — скачать и заменить программу. Старая закроется, новая откроется сама.`nПропустить — не напоминать, пока не выйдет версия новее $remote."
    if ($answer -ne 'Update') {
        Save-SkippedGuiUpdate $remote
        return
    }
    Start-GuiSelfUpdate -Version $remote -Url $url -SumsUrl ([string]$script:GuiPendingSumsUrl)
}

function Resolve-GuiReleaseAssets {
    param($Sync)
    $names = [System.Collections.Generic.List[string]]::new()
    $urls = @{}
    $table = ''
    if ($Sync -and $Sync.AssetTable) { $table = [string]$Sync.AssetTable }
    foreach ($line in ($table -split "`n")) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $splitAt = $line.IndexOf("`t")
        if ($splitAt -le 0) { continue }
        $name = $line.Substring(0, $splitAt)
        $assetUrl = $line.Substring($splitAt + 1)
        $names.Add($name)
        $urls[$name] = $assetUrl
    }
    $nameArray = [string[]]::new($names.Count)
    if ($names.Count -gt 0) { $names.CopyTo($nameArray, 0) }
    $chosen = Select-GuiUpdateAsset $nameArray
    $download = ''
    if ($chosen -and $urls.ContainsKey($chosen)) { $download = [string]$urls[$chosen] }
    $sums = ''
    if ($urls.ContainsKey('SHA256SUMS.txt')) { $sums = [string]$urls['SHA256SUMS.txt'] }
    return @{ DownloadUrl = $download; SumsUrl = $sums }
}

function Start-GuiSelfUpdate {
    param(
        [string]$Version,
        [string]$Url,
        [string]$SumsUrl
    )
    if ($script:GuiUpdateSync -and -not $script:GuiUpdateSync.Done) { return }
    if ($script:GuiOperationLock) { return }
    $script:GuiOperationLock = $true
    Show-BusyOverlay 'Обновление ПРОРЫВ' "Скачиваю $Version..." 0
    Add-Log "Скачиваю ПРОРЫВ $Version" '#5865F2'
    $sync = [hashtable]::Synchronized(@{
        Done = $false; Error = ''; Path = ''; Percent = 0; Status = 'Подключение к GitHub...'; Version = $Version
    })
    $script:GuiUpdateSync = $sync
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $guiDlPipeline = $ps.AddScript({
        param($DownloadUrl, $SumsUrl, $Version, $Sync)
        function Fail($msg) { $Sync.Error = $msg; $Sync.Done = $true }
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            function TestHost([string]$u) {
                $uri = [Uri]$u
                if ($uri.Scheme -ne 'https') { return $false }
                $h = $uri.Host.ToLowerInvariant()
                return ($h -eq 'github.com' -or $h.EndsWith('.github.com') -or $h -eq 'objects.githubusercontent.com' -or $h.EndsWith('.githubusercontent.com'))
            }
            if (-not (TestHost $DownloadUrl)) { throw "Недопустимый адрес загрузки: $DownloadUrl" }
            $Sync.SumsText = ''
            if ($SumsUrl -and (TestHost $SumsUrl)) {
                try {
                    $wc = New-Object Net.WebClient
                    $wc.Headers['User-Agent'] = 'ZapretGUI'
                    $Sync.SumsText = [string]$wc.DownloadString($SumsUrl)
                    $wc.Dispose()
                } catch { }
            }
            $Sync.Status = "Скачиваю ПРОРЫВ $Version"
            $tmpDir = Join-Path $env:TEMP ('zapret-gui-self-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
            $tmpPath = Join-Path $tmpDir 'ZapretGUI.exe'
            $req = [Net.HttpWebRequest]::Create($DownloadUrl)
            $req.UserAgent = 'ZapretGUI'
            $req.AllowAutoRedirect = $true
            $req.Timeout = 60000
            $resp = $req.GetResponse()
            try {
                $finalHost = ([Uri]$resp.ResponseUri).Host.ToLowerInvariant()
                if (-not ($finalHost -eq 'github.com' -or $finalHost.EndsWith('.github.com') -or $finalHost -eq 'objects.githubusercontent.com' -or $finalHost.EndsWith('.githubusercontent.com'))) {
                    throw "GitHub перенаправил загрузку на недопустимый хост: $finalHost"
                }
                $total = $resp.ContentLength
                if ($total -gt 30MB) { throw 'Файл обновления слишком большой.' }
                $input = $resp.GetResponseStream()
                $output = [IO.File]::Create($tmpPath)
                try {
                    $buf = New-Object byte[] 65536
                    $readTotal = [int64]0
                    $header = New-Object byte[] 2
                    $headerGot = 0
                    while (($n = $input.Read($buf, 0, $buf.Length)) -gt 0) {
                        if ($headerGot -lt 2) {
                            $need = [Math]::Min(2 - $headerGot, $n)
                            [Array]::Copy($buf, 0, $header, $headerGot, $need)
                            $headerGot += $need
                            if ($headerGot -ge 2 -and -not ($header[0] -eq 0x4D -and $header[1] -eq 0x5A)) {
                                throw 'Файл обновления не является программой Windows (EXE).'
                            }
                        }
                        $output.Write($buf, 0, $n)
                        $readTotal += $n
                        if ($readTotal -gt 30MB) { throw 'Файл обновления слишком большой.' }
                        if ($total -gt 0) { $Sync.Percent = [int][Math]::Min(100, (100.0 * $readTotal / $total)) }
                        $Sync.Status = ('Скачиваю {0}  ({1:N1} МБ)' -f $Version, ($readTotal / 1MB))
                    }
                    if ($headerGot -lt 2) { throw 'Файл обновления пуст или повреждён.' }
                } finally {
                    $output.Dispose()
                    $input.Dispose()
                }
            } finally {
                $resp.Close()
            }
            $Sync.Percent = 100
            $Sync.Status = 'Файл скачан'
            $Sync.Path = $tmpPath
            $Sync.Done = $true
        } catch {
            Fail $_.Exception.Message
        }
    }).AddArgument($Url).AddArgument($SumsUrl).AddArgument($Version).AddArgument($sync)
    $script:GuiUpdatePs = $ps
    $script:GuiUpdateRs = $rs
    $script:GuiUpdateHandle = $ps.BeginInvoke()
}

function Complete-GuiSelfUpdate {
    if (-not $script:GuiUpdateSync -or -not $script:GuiUpdateSync.Done) { return }
    $sync = $script:GuiUpdateSync
    $script:GuiUpdateSync = $null
    try { $ignored = $script:GuiUpdatePs.EndInvoke($script:GuiUpdateHandle) } catch { }
    try { $script:GuiUpdatePs.Dispose() } catch { }
    try { $script:GuiUpdateRs.Close(); $script:GuiUpdateRs.Dispose() } catch { }
    if ($sync.Error) {
        Hide-BusyOverlay
        Exit-GuiOperation
        Add-Log "Обновление GUI не удалось: $($sync.Error)" '#F23F42'
        $failDlg = Show-ZapretDialog -Title 'Обновление ПРОРЫВ' -Buttons 'OK' -Message "Не удалось скачать обновление:`n$($sync.Error)"
        return
    }
    $src = [string]$sync.Path
    $ver = [string]$sync.Version
    if (-not $src -or -not (Test-Path -LiteralPath $src)) {
        Hide-BusyOverlay
        Exit-GuiOperation
        return
    }
    $expectedHash = Get-GuiUpdateHashFromSums ([string]$sync.SumsText)
    if (-not $expectedHash) {
        Hide-BusyOverlay
        Exit-GuiOperation
        Add-Log 'В релизе нет проверенной строки SHA-256 для ZapretGUI.exe.' '#F23F42'
        $hashDlg = Show-ZapretDialog -Title 'Обновление ПРОРЫВ' -Buttons 'OK' -Message 'В релизе нет проверенной строки SHA-256 для ZapretGUI.exe. Обновление остановлено.'
        return
    }
    $actualHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $expectedHash) {
        Hide-BusyOverlay
        Exit-GuiOperation
        Add-Log 'SHA-256 скачанного файла не совпал с SHA256SUMS.txt.' '#F23F42'
        $hashDlg = Show-ZapretDialog -Title 'Обновление ПРОРЫВ' -Buttons 'OK' -Message 'SHA-256 скачанного файла не совпал с SHA256SUMS.txt.'
        return
    }
    try {
        Apply-GuiUpdate -SourcePath $src -Version $ver
    } catch {
        Hide-BusyOverlay
        Exit-GuiOperation
        Add-Log "Не удалось установить обновление: $($_.Exception.Message)" '#F23F42'
        $failDlg = Show-ZapretDialog -Title 'Обновление ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
    }
}

function Get-GuiUpdateTargetPath {
    param([string]$Version)
    $dir = [string]$script:AppDir
    if (-not $script:IsPackaged) {
        return Join-Path $dir 'ZapretGUI.exe'
    }
    $ownName = [IO.Path]::GetFileName([string]$script:OwnPath)
    $ver = ConvertTo-GuiVersionText $Version
    if ($ownName -match '^ZapretGUI-\d' -and $ver -match '^\d+(\.\d+)+$') {
        return Join-Path $dir ("ZapretGUI-$ver-win10-win11.exe")
    }
    if ($script:OwnPath) { return [string]$script:OwnPath }
    return Join-Path $dir 'ZapretGUI.exe'
}

function Apply-GuiUpdate {
    param([string]$SourcePath, [string]$Version)
    $oldPath = [string]$script:OwnPath
    $target = Get-GuiUpdateTargetPath -Version $Version
    if ([string]::IsNullOrWhiteSpace($target)) { throw 'Не удалось определить путь программы для замены.' }
    $updaterDir = Join-Path $env:TEMP ('zapret-gui-apply-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $updaterDir -Force | Out-Null
    $updaterPath = Join-Path $updaterDir 'apply-update.ps1'
    $updater = @'
param(
    [string]$TargetPath,
    [string]$SourcePath,
    [string]$OldPath,
    [int]$WaitPid,
    [string]$Version,
    [string]$RunName,
    [string]$TaskName
)
$ErrorActionPreference = 'Continue'
$deadline = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $deadline) {
    $alive = $null
    try { $alive = Get-Process -Id $WaitPid -ErrorAction Stop } catch { $alive = $null }
    if (-not $alive) { break }
    Start-Sleep -Milliseconds 400
}
$copied = $false
foreach ($i in 1..30) {
    try {
        Copy-Item -LiteralPath $SourcePath -Destination $TargetPath -Force
        $copied = $true
        break
    } catch {
        Start-Sleep -Milliseconds 400
    }
}
if (-not $copied) { exit 1 }
try { Remove-Item -LiteralPath $SourcePath -Force -ErrorAction SilentlyContinue } catch { }
$canonical = Join-Path ([IO.Path]::GetDirectoryName($TargetPath)) 'ZapretGUI.exe'
if ($canonical -and ($canonical -ne $TargetPath) -and (Test-Path -LiteralPath $canonical)) {
    try { Copy-Item -LiteralPath $TargetPath -Destination $canonical -Force } catch { }
}
$runCmd = '"{0}" -tray' -f $TargetPath
try {
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (Test-Path -LiteralPath $runKey) {
        Set-ItemProperty -Path $runKey -Name $RunName -Value $runCmd -Type String
    }
} catch { }
if ($TaskName) {
    try {
        $sch = Join-Path $env:SystemRoot 'System32\schtasks.exe'
        $p = Start-Process -FilePath $sch -ArgumentList @('/Change', '/TN', $TaskName, '/TR', $runCmd) -Wait -PassThru -WindowStyle Hidden
    } catch { }
}
if ($OldPath -and ($OldPath -ne $TargetPath) -and (Test-Path -LiteralPath $OldPath)) {
    try { Remove-Item -LiteralPath $OldPath -Force -ErrorAction SilentlyContinue } catch { }
}
$psi = New-Object Diagnostics.ProcessStartInfo
$psi.FileName = $TargetPath
$psi.Arguments = '-updated'
$psi.UseShellExecute = $true
$psi.WorkingDirectory = [IO.Path]::GetDirectoryName($TargetPath)
$started = [Diagnostics.Process]::Start($psi)
exit 0
'@
    $enc = [Text.UTF8Encoding]::new($true)
    [IO.File]::WriteAllText($updaterPath, $updater, $enc)
    Show-BusyOverlay 'Обновление ПРОРЫВ' 'Перезапуск программы...' 100
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $psExe
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
    $quotedUpdater = '"' + ($updaterPath -replace '"', '\"') + '"'
    $quotedTarget = '"' + ($target -replace '"', '\"') + '"'
    $quotedSource = '"' + ($SourcePath -replace '"', '\"') + '"'
    $quotedOld = '"' + ($oldPath -replace '"', '\"') + '"'
    $quotedRun = '"' + ($script:GuiAutostartRunName -replace '"', '\"') + '"'
    $quotedTask = '"' + ($script:GuiAutostartTaskName -replace '"', '\"') + '"'
    $startInfo.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $quotedUpdater -TargetPath $quotedTarget -SourcePath $quotedSource -OldPath $quotedOld -WaitPid $PID -Version `"$Version`" -RunName $quotedRun -TaskName $quotedTask"
    $updaterProc = [Diagnostics.Process]::Start($startInfo)
    if (-not $updaterProc) { throw 'Не удалось запустить установщик обновления.' }
    $released = [ZapretSingleInstance]::Release()
    $script:AllowMainClose = $true
    $script:AllowSettingsClose = $true
    $script:AllowSiteTestClose = $true
    $script:GuiApplyRestart = $true
    Save-SettingsSafe
    Stop-Watcher
    Dispose-TrayIcon
    $closed = [ZapretUiHost]::CloseMain()
}

function Complete-GithubCheck {
    if (-not $script:GithubSync -or -not $script:GithubSync.Done) { return }
    $sync = $script:GithubSync
    $script:GithubSync = $null
    try { $githubOutput = $script:GithubPs.EndInvoke($script:GithubHandle) } catch { }
    try { $script:GithubPs.Dispose() } catch { }
    try { $script:GithubRs.Close(); $script:GithubRs.Dispose() } catch { }
    $script:LastZapretUpdateCheck = (Get-Date).ToString('yyyy-MM-dd')
    $script:NextGithubCheckAt = (Get-Date).Date.AddDays(1)
    Save-SettingsSafe
    if ($sync.Error) {
        Add-Log "GitHub недоступен: $($sync.Error)" '#8B9BB4'
        $script:NextGithubCheckAt = (Get-Date).AddHours(6)
        return
    }
    $remote = [string]$sync.Version
    if ([string]::IsNullOrWhiteSpace($remote)) { return }
    $local = [string]$script:Version
    if ($local -and (Compare-ZapretVersion $remote $local) -gt 0) {
        if ($script:PnlUpdate) { $script:PnlUpdate.Visibility = 'Visible' }
        if ($script:LblUpdate) { $script:LblUpdate.Text = "На GitHub новая версия $remote (у вас $local). Программа скачает её автоматически." }
        Add-Log "Доступно обновление zapret $remote (сейчас $local)" '#E8C36A'
        if ($script:NotifiedZapretVersion -ne $remote) {
            Show-WindowsNotify 'ПРОРЫВ' "Доступна новая версия zapret $remote. Начинаю загрузку."
            $script:NotifiedZapretVersion = $remote
            Save-SettingsSafe
        }
        if ($script:Root -and -not $script:TestBusy -and -not ($script:SetupSync -and -not $script:SetupSync.Done)) {
            Start-ZapretAutoSetup -Update
        } elseif ($script:TestBusy) {
            $script:NextGithubCheckAt = (Get-Date).AddMinutes(15)
        }
    } elseif ($local -and ((Compare-ZapretVersion $remote $local) -eq 0)) {
        Add-Log "Сборка zapret актуальна ($local)" '#3DDC97'
        if ($script:PnlUpdate) { $script:PnlUpdate.Visibility = 'Collapsed' }
    } else {
        Add-Log "Последний релиз на GitHub: $remote" '#8B9BB4'
        if (-not $local -and $script:PnlUpdate) {
            $script:PnlUpdate.Visibility = 'Visible'
            if ($script:LblUpdate) { $script:LblUpdate.Text = "Последний релиз Flowseal: $remote. Укажите папку своей сборки zapret." }
        }
    }
}

function Resolve-ZapretPath {
    $cfg = Get-Settings
    if ($cfg -and $cfg.ZapretPath -and (Test-ZapretRoot $cfg.ZapretPath)) {
        Add-Log "Взял сохранённый путь: $($cfg.ZapretPath)" '#8B9BB4'
        return [string]$cfg.ZapretPath
    }
    $near = @(Find-ZapretNear $script:AppDir)
    if ($near.Count -gt 0) {
        if ($near.Count -gt 1) {
            Add-Log ('Рядом найдено несколько сборок: ' + (($near | ForEach-Object { $_.Path }) -join ' | ')) '#E8C36A'
        }
        return $near[0].Path
    }
    return $null
}

function Show-BusyOverlay {
    param([string]$Title, [string]$Sub = '', [int]$Percent = -1, [switch]$AllowCancel)
    if (-not $script:PnlOverlay) { return }
    if (-not $script:OverlayCoversWindows) {
        $script:RestoreSettingsAfterOverlay = $false
        $script:RestoreSiteTestAfterOverlay = $false
        try {
            if ([ZapretUiHost]::SettingsIsVisible()) {
                $script:RestoreSettingsAfterOverlay = $true
                $hiddenSettings = [ZapretUiHost]::HideSettings()
            }
        } catch { }
        try {
            if ([ZapretUiHost]::SiteTestIsVisible()) {
                $script:RestoreSiteTestAfterOverlay = $true
                $hiddenSite = [ZapretUiHost]::HideSiteTest()
            }
        } catch { }
        try { $shownMain = [ZapretUiHost]::ShowMain() } catch { }
        $script:OverlayCoversWindows = $true
    }
    $script:PnlOverlay.Visibility = 'Visible'
    if ($script:BtnOverlayRetry) { $script:BtnOverlayRetry.Visibility = 'Collapsed' }
    if ($script:BtnOverlayCancel) {
        $showCancel = $AllowCancel -or $script:TestBusy -or $script:SiteTestBusy
        $script:BtnOverlayCancel.Visibility = $(if ($showCancel) { 'Visible' } else { 'Collapsed' })
    }
    if ($script:LblOverlayTitle) { $script:LblOverlayTitle.Text = $Title }
    if ($script:LblOverlaySub) { $script:LblOverlaySub.Text = $Sub }
    if ($script:PrgOverlay) {
        if ($Percent -lt 0) {
            $script:PrgOverlay.IsIndeterminate = $true
        } else {
            $script:PrgOverlay.IsIndeterminate = $false
            $script:PrgOverlay.Value = [Math]::Max(0, [Math]::Min(100, $Percent))
        }
    }
    if ($script:LblOverlayPct) {
        $script:LblOverlayPct.Text = if ($Percent -ge 0) { "$Percent%" } else { '' }
    }
}

function Hide-BusyOverlay {
    if ($script:PnlOverlay) { $script:PnlOverlay.Visibility = 'Collapsed' }
    if ($script:PrgOverlay) { $script:PrgOverlay.IsIndeterminate = $false }
    if ($script:BtnOverlayCancel) { $script:BtnOverlayCancel.Visibility = 'Collapsed' }
    if (-not $script:OverlayCoversWindows) { return }
    $script:OverlayCoversWindows = $false
    $restoreSite = [bool]$script:RestoreSiteTestAfterOverlay
    $restoreSettings = [bool]$script:RestoreSettingsAfterOverlay
    $script:RestoreSiteTestAfterOverlay = $false
    $script:RestoreSettingsAfterOverlay = $false
    if ($restoreSite) {
        try { $shownSite = [ZapretUiHost]::ShowSiteTest() } catch { }
    }
    if ($restoreSettings) {
        try { $shownSettings = [ZapretUiHost]::ShowSettings() } catch { }
    }
}

function Exit-GuiOperation {
    $script:GuiOperationLock = $false
}

function New-ZapretRunspace {
    param([string[]]$Functions = @('Get-OwnedZapretProcess', 'Stop-OwnedWinws', 'Wait-OwnedWinws', 'Test-ZapretEnginePathOwner'))
    $state = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($name in $Functions) {
        $command = Get-Command -Name $name -CommandType Function -ErrorAction Stop
        $state.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new($name, $command.Definition))
    }
    $runspace = [runspacefactory]::CreateRunspace($state)
    $runspace.ApartmentState = 'MTA'
    $runspace.Open()
    return $runspace
}

function Start-ZapretAutoSetup {
    param([switch]$Update)
    if ($script:SetupSync -and -not $script:SetupSync.Done) { return }
    if ($script:GuiOperationLock) { return }
    $script:GuiOperationLock = $true
    if ($Update) {
        $script:SetupIsUpdate = $true
        $script:PendingUpdateStrategy = Get-PreferredStrategyName
        $script:UpdateFromRoot = [string]$script:Root
        Show-BusyOverlay 'Обновляю zapret' 'Запрос к GitHub Flowseal...' -1
        Add-Log 'Найдена новая версия zapret — скачиваю официальную сборку' '#5865F2'
    } else {
        $script:SetupIsUpdate = $false
        Show-BusyOverlay 'Скачиваю zapret' 'Запрос к GitHub Flowseal...' -1
        Add-Log 'zapret рядом не найден — скачиваю официальную сборку с GitHub' '#5865F2'
    }
    $sync = [hashtable]::Synchronized(@{
        Done = $false; Error = ''; Path = ''; Percent = 0; Status = 'Подключение к GitHub...'; Stage = 'info'; Version = ''
    })
    $script:SetupSync = $sync
    $destRoot = $script:AppDir
    $api = $script:GithubApiUrl
    $versionUrl = $script:GithubVersionUrl
    $rs = New-ZapretRunspace -Functions 'Find-ZapretInTree', 'Get-ZapretEnginePath'
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $setupPipeline = $ps.AddScript({
        param($DestRoot, $ApiUrl, $VersionUrl, $Sync)
        function Fail($msg) { $Sync.Error = $msg; $Sync.Stage = 'error'; $Sync.Done = $true }
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $wc = New-Object Net.WebClient
            $wc.Headers['User-Agent'] = 'ZapretGUI'
            $wc.Headers['Accept'] = 'application/vnd.github+json'
            $zipUrl = $null
            $version = ''
            try {
                $json = $wc.DownloadString($ApiUrl)
                $rel = $json | ConvertFrom-Json
                $version = [string]$rel.tag_name
                $asset = @($rel.assets) | Where-Object { $_.name -like '*.zip' } | Select-Object -First 1
                if ($asset) { $zipUrl = [string]$asset.browser_download_url }
            } catch { }
            if (-not $zipUrl) {
                $version = ([string]$wc.DownloadString($VersionUrl)).Trim()
                $zipUrl = "https://github.com/Flowseal/zapret-discord-youtube/releases/download/$version/zapret-discord-youtube-$version.zip"
            }
            $zipUri = [Uri]$zipUrl
            if ($zipUri.Scheme -ne 'https' -or $zipUri.Host -ne 'github.com') {
                throw "GitHub вернул недопустимый адрес архива: $zipUrl"
            }
            $Sync.Version = $version
            $Sync.Status = "Скачиваю zapret $version"
            $Sync.Stage = 'download'
            $tmpDir = Join-Path $env:TEMP ("zapret-gui-dl-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
            $zipPath = Join-Path $tmpDir "zapret.zip"
            $req = [Net.HttpWebRequest]::Create($zipUrl)
            $req.UserAgent = 'ZapretGUI'
            $req.AllowAutoRedirect = $true
            $req.Timeout = 60000
            $resp = $req.GetResponse()
            try {
                $finalHost = ([Uri]$resp.ResponseUri).Host.ToLowerInvariant()
                if (-not ($finalHost -eq 'github.com' -or $finalHost.EndsWith('.github.com') -or $finalHost -eq 'objects.githubusercontent.com' -or $finalHost.EndsWith('.githubusercontent.com'))) {
                    throw "GitHub перенаправил загрузку на недопустимый хост: $finalHost"
                }
                $total = $resp.ContentLength
                if ($total -gt 500MB) { throw 'Архив zapret имеет недопустимо большой размер.' }
                $input = $resp.GetResponseStream()
                $output = [IO.File]::Create($zipPath)
                try {
                    $buf = New-Object byte[] 65536
                    $readTotal = [int64]0
                    while (($n = $input.Read($buf, 0, $buf.Length)) -gt 0) {
                        $output.Write($buf, 0, $n)
                        $readTotal += $n
                        if ($readTotal -gt 500MB) { throw 'Архив zapret имеет недопустимо большой размер.' }
                        if ($total -gt 0) { $Sync.Percent = [int][Math]::Min(100, (100.0 * $readTotal / $total)) }
                        $Sync.Status = ('Скачиваю zapret {0}  ({1:N1} МБ)' -f $version, ($readTotal / 1MB))
                    }
                } finally {
                    $output.Close()
                    $input.Close()
                }
            } finally {
                $resp.Close()
            }
            $zipStream = [IO.File]::OpenRead($zipPath)
            try {
                $firstByte = $zipStream.ReadByte()
                $secondByte = $zipStream.ReadByte()
            } finally {
                $zipStream.Dispose()
            }
            if ($firstByte -ne 0x50 -or $secondByte -ne 0x4B) {
                throw 'Загруженный файл не является ZIP-архивом.'
            }
            $Sync.Percent = 100
            $Sync.Stage = 'extract'
            $Sync.Status = 'Распаковываю архив...'
            $extract = Join-Path $tmpDir 'extract'
            New-Item -ItemType Directory -Path $extract -Force | Out-Null
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extract)
            $found = Find-ZapretInTree -Root $extract -Depth 4
            if (-not $found) { Fail 'В архиве не найден winws.exe или winws2.exe.'; return }
            $leaf = Split-Path -Leaf $found
            if ($leaf -eq 'extract' -or $leaf -eq 'bin') { $leaf = "zapret-discord-youtube-$version" }
            $dest = Join-Path $DestRoot $leaf
            if (Test-Path -LiteralPath $dest) {
                $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
                $dest = Join-Path $DestRoot ("$leaf-$stamp")
            }
            Move-Item -LiteralPath $found -Destination $dest
            try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
            $Sync.Path = $dest
            $Sync.Status = "Готово: $dest"
            $Sync.Stage = 'done'
            $Sync.Done = $true
        } catch {
            Fail $_.Exception.Message
        }
    }).AddArgument($destRoot).AddArgument($api).AddArgument($versionUrl).AddArgument($sync)
    $script:SetupPs = $ps
    $script:SetupRs = $rs
    $script:SetupHandle = $ps.BeginInvoke()
}

function Complete-ZapretAutoSetup {
    if (-not $script:SetupSync -or -not $script:SetupSync.Done) { return }
    $sync = $script:SetupSync
    $script:SetupSync = $null
    try { $setupOutput = $script:SetupPs.EndInvoke($script:SetupHandle) } catch { }
    try { $script:SetupPs.Dispose() } catch { }
    try { $script:SetupRs.Close(); $script:SetupRs.Dispose() } catch { }
    if ($sync.Error) {
        Add-Log "Не удалось скачать zapret: $($sync.Error)" '#F23F42'
        Show-BusyOverlay 'Не удалось скачать zapret' $sync.Error -1
        if ($script:BtnOverlayRetry) { $script:BtnOverlayRetry.Visibility = 'Visible' }
        $script:OverlayRetryUpdate = [bool]$script:SetupIsUpdate
        Exit-GuiOperation
        return
    }
    $isUpdate = [bool]$script:SetupIsUpdate
    $keepStrategy = [string]$script:PendingUpdateStrategy
    $script:SetupIsUpdate = $false
    try {
        if ($isUpdate) {
            Complete-ZapretUpdate -NewPath $sync.Path -StrategyName $keepStrategy
            return
        }
        Set-ZapretRoot $sync.Path
        Add-Log "Скачано и подключено: $($sync.Path)" '#23A559'
        Hide-BusyOverlay
        Start-GithubCheck
    } catch {
        Add-Log $_.Exception.Message '#F23F42'
        Show-BusyOverlay 'Ошибка подключения' $_.Exception.Message -1
        if ($script:BtnOverlayRetry) { $script:BtnOverlayRetry.Visibility = 'Visible' }
        $script:OverlayRetryUpdate = $isUpdate
    } finally {
        if (-not $script:SetupHandoff) { Exit-GuiOperation }
        $script:SetupHandoff = $false
    }
    if (-not $isUpdate -and $script:Root -and -not $script:FirstRunCompleted -and -not $script:GuiOperationLock) {
        Show-FirstRunStrategyOffer
    }
}

function Complete-FirstRun {
    $script:FirstRunCompleted = $true
    Save-SettingsSafe
}

function Show-FirstRunStrategyOffer {
    if ($script:FirstRunCompleted -or $script:FirstRunPromptActive -or -not $script:Root) { return }
    $script:FirstRunPromptActive = $true
    try {
        $state = Get-ZapretState
        if ($state.ServiceInstalled) {
            Complete-FirstRun
            Add-Log 'Первичная настройка завершена: служба zapret уже установлена.' '#23A559'
            return
        }
        $names = @($script:CmbStrategy.Items | ForEach-Object { [string]$_ })
        if ($names.Count -eq 0) {
            $noStrategies = Show-ZapretDialog -Title 'Первый запуск' -Buttons 'OK' -Message 'В подключённой папке не найдено стратегий для проверки.'
            return
        }
        $answer = Show-ZapretDialog -Title 'Первый запуск · подбор стратегии' -Buttons 'YesNo' -Message "Zapret подключён. Проверить все $($names.Count) стратегий, выбрать лучшую и установить её как службу с автозапуском Windows?`n`nВо время проверки интернет может кратковременно переключаться."
        Complete-FirstRun
        if ($answer -eq 'Yes') {
            Add-Log 'Первый запуск: начинаю подбор лучшей стратегии.' '#5865F2'
            Start-StrategyTestsSafe $names -AutoInstallBest
        } else {
            Add-Log 'Первый запуск: автоматический подбор стратегии пропущен пользователем.' '#E8C36A'
        }
    } finally {
        $script:FirstRunPromptActive = $false
    }
}

function Show-ZapretSetupOffer {
    if ($script:FirstRunPromptActive -or $script:Root) { return }
    $script:FirstRunPromptActive = $true
    try {
        $answer = Show-ZapretDialog -Title 'Настройка zapret' -Buttons 'YesNoCancel' -Message "Zapret рядом с программой и в сохранённых настройках не найден.`n`nДа — скачать последнюю официальную версию Flowseal с GitHub.`nНет — выбрать уже установленную папку.`nОтмена — продолжить без настройки."
        if ($answer -eq 'Yes') {
            Add-Log 'Загрузка подтверждена пользователем.' '#5865F2'
            Start-ZapretAutoSetup
        } elseif ($answer -eq 'No') {
            Invoke-Browse
        } else {
            Add-Log 'Настройка zapret отложена.' '#E8C36A'
        }
    } finally {
        $script:FirstRunPromptActive = $false
    }
    if ($script:Root -and -not $script:FirstRunCompleted) {
        Show-FirstRunStrategyOffer
    }
}

function Update-BusyOverlayFromState {
    if ($script:GuiUpdateSync -and -not $script:GuiUpdateSync.Done) {
        $st = [string]$script:GuiUpdateSync.Status
        $pct = [int]$script:GuiUpdateSync.Percent
        Show-BusyOverlay 'Обновление ПРОРЫВ' $st $(if ($pct -gt 0) { $pct } else { -1 })
        return
    }
    if ($script:SetupSync -and -not $script:SetupSync.Done) {
        $st = [string]$script:SetupSync.Status
        $pct = [int]$script:SetupSync.Percent
        $stage = [string]$script:SetupSync.Stage
        $title = if ($stage -eq 'extract') { 'Распаковка' } else { 'Скачиваю zapret' }
        Show-BusyOverlay $title $st $(if ($stage -eq 'extract') { -1 } else { $pct })
        return
    }
    if ($script:TestBusy -and $script:TestSync) {
        $i = [int]$script:TestSync.Index
        $n = [int]$script:TestSync.Total
        $name = [string]$script:TestSync.Name
        if ($n -gt 0 -and $i -gt 0) {
            $pct = [int][Math]::Floor(100.0 * ($i - 1) / $n)
            Show-BusyOverlay 'Проверка стратегий' ("[$i / $n]  $name") $pct
        } else {
            Show-BusyOverlay 'Проверка стратегий' 'Запуск тестов...' -1
        }
    }
}

function Save-SettingsSafe {
    $paths = [System.Collections.Generic.List[string]]::new()
    if ($script:SettingsPath) { $paths.Add([string]$script:SettingsPath) }
    $paths.Add((Join-Path (Get-GuiStateDirectory) 'settings.json'))
    if ($env:LOCALAPPDATA) {
        $paths.Add((Join-Path (Get-GuiStateDirectory -Root $env:LOCALAPPDATA) 'settings.json'))
    }
    if ($env:TEMP) {
        $paths.Add((Join-Path (Get-GuiStateDirectory -Root $env:TEMP) 'settings.json'))
    }
    $seen = [System.Collections.Generic.List[string]]::new()
    $lastError = $null
    foreach ($path in $paths) {
        $dup = $false
        foreach ($prev in $seen) {
            if ([string]::Equals($prev, $path, [StringComparison]::OrdinalIgnoreCase)) { $dup = $true; break }
        }
        if ($dup) { continue }
        $seen.Add($path)
        try {
            $script:SettingsPath = $path
            Save-Settings
            return
        } catch {
            $lastError = $_
        }
    }
    if ($lastError) {
        Add-Log "Не удалось сохранить настройки: $($lastError.Exception.Message)" '#F23F42'
    }
}

function Set-HealthIntervalMinutes {
    param(
        $Value,
        [switch]$Save
    )
    try { $minutes = [int]$Value } catch { $minutes = 1 }
    $minutes = [Math]::Max(1, [Math]::Min(1440, $minutes))
    $script:HealthIntervalMinutes = $minutes
    $script:NextHealthCheckAt = (Get-Date).AddMinutes($minutes)
    if ($script:TxtHealthInterval -and $script:TxtHealthInterval.Text -ne [string]$minutes) {
        $script:TxtHealthInterval.Text = [string]$minutes
    }
    if ($Save) {
        Save-SettingsSafe
        Add-Log "Автопроверка серверов: каждые $minutes мин." '#8B9BB4'
    }
}

function Get-ZapretVersion {
    param([string]$Root)
    $service = Join-Path $Root 'service.bat'
    if (Test-Path -LiteralPath $service) {
        foreach ($line in [IO.File]::ReadAllLines($service)) {
            if ($line -match 'LOCAL_VERSION=([0-9.]+)') { return $Matches[1] }
        }
    }
    $name = Split-Path -Leaf $Root
    if ($name -match '(\d+\.\d+[\.\d]*)') { return $Matches[1] }
    return ''
}

function Get-ReferencedListPaths {
    param([string]$BatPath)
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-Path -LiteralPath $BatPath)) { return @() }
    $text = [IO.File]::ReadAllText($BatPath)
    foreach ($m in [regex]::Matches($text, '--(?:hostlist|hostlist-exclude|ipset|ipset-exclude)="([^"]+)"')) {
        $raw = $m.Groups[1].Value
        $raw = $raw -replace '%LISTS%', (Join-Path $script:Root 'lists\')
        $raw = $raw -replace '%~dp0lists\\', (Join-Path $script:Root 'lists\')
        $raw = $raw -replace '%~dp0', ($script:Root.TrimEnd('\') + '\')
        $pathAdded = $set.Add([IO.Path]::GetFullPath($raw))
    }
    $paths = [string[]]::new($set.Count)
    $set.CopyTo($paths)
    return $paths
}

function Get-UserListInfos {
    $result = [System.Collections.Generic.List[object]]::new()
    if (-not $script:Lists -or -not (Test-Path -LiteralPath $script:Lists)) { return @() }

    $selectedBat = $null
    if ($script:CmbStrategy -and $script:CmbStrategy.SelectedItem) {
        $selectedBat = Join-Path $script:Root ([string]$script:CmbStrategy.SelectedItem)
    }
    $wired = @()
    if ($selectedBat) { $wired = Get-ReferencedListPaths $selectedBat }

    $files = @(Get-ChildItem -LiteralPath $script:Lists -File -Filter '*.txt' -ErrorAction SilentlyContinue)
    foreach ($file in $files) {
        $isUser = $file.Name -match 'user'
        $isDummyOnly = $file.Name -match 'example'
        if (-not $isUser) { continue }
        $kind = 'host'
        if ($file.Name -match 'ipset') { $kind = 'ip' }
        $role = 'bypass'
        if ($file.Name -match 'exclude') { $role = 'exclude' }
        $full = $file.FullName
        $isWired = $false
        foreach ($w in $wired) {
            if ([string]::Equals($w, $full, 'OrdinalIgnoreCase')) { $isWired = $true; break }
        }
        $result.Add([pscustomobject]@{
            Name    = $file.Name
            Path    = $full
            Kind    = $kind
            Role    = $role
            Wired   = $isWired
            Display = if ($isWired) { $file.Name } else { "$($file.Name)  (не в этой стратегии)" }
        })
    }
    return @($result | Sort-Object { if ($_.Wired) { 0 } else { 1 } }, Name)
}

function Read-ListEntries {
    param([string]$Path, [string]$Dummy)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    $items = [System.Collections.Generic.List[string]]::new()
    foreach ($raw in [IO.File]::ReadAllLines($Path)) {
        $line = $raw.Trim()
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
        if ($line -eq $Dummy) { continue }
        $items.Add($line)
    }
    return $items.ToArray()
}

function Save-ListEntries {
    param([string]$Path, [string[]]$Entries, [string]$Dummy, [switch]$KeepComment)
    $unique = [System.Collections.Generic.List[string]]::new()
    $seen = @{}
    foreach ($item in $Entries) {
        $key = $item.Trim().ToLowerInvariant()
        if ([string]::IsNullOrWhiteSpace($key) -or $seen.ContainsKey($key) -or $key -eq $Dummy) { continue }
        $seen[$key] = $true
        $unique.Add($item.Trim())
    }
    $lines = [System.Collections.Generic.List[string]]::new()
    if ($KeepComment) { $lines.Add('# Never leave this file empty') }
    if ($unique.Count -eq 0) { $lines.Add($Dummy) } else { foreach ($u in $unique) { $lines.Add($u) } }
    Write-Utf8Lines $Path $lines.ToArray()
}

function Test-HostInFiles {
    param([string]$HostName, [string[]]$Files)
    $needle = $HostName.ToLowerInvariant()
    foreach ($file in $Files) {
        if (-not (Test-Path -LiteralPath $file)) { continue }
        foreach ($raw in [IO.File]::ReadAllLines($file)) {
            $line = $raw.Trim().ToLowerInvariant()
            if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
            $plain = $line.TrimStart('^')
            if ($plain -eq $needle) { return $true }
            if (-not $line.StartsWith('^') -and $needle.EndsWith('.' + $plain)) { return $true }
        }
    }
    return $false
}

function Get-InstalledStrategy {
    try {
        $val = Get-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Services\zapret' -Name 'zapret-discord-youtube' -ErrorAction Stop
        return [string]$val.'zapret-discord-youtube'
    } catch { return $null }
}

function Get-ZapretState {
    $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    $winws = @(Get-Process -Name 'winws', 'winws2' -ErrorAction SilentlyContinue)
    $svcRunning = [bool]($svc -and $svc.Status -eq 'Running')
    $ours = $false
    $other = $false
    $root = [string]$script:Root
    foreach ($proc in $winws) {
        $path = ''
        try { $path = [string]$proc.Path } catch { $path = '' }
        if (-not $path) {
            try { $path = [string]$proc.MainModule.FileName } catch { $path = '' }
        }
        if (Test-ZapretEnginePathOwner -Path $path -Root $root) {
            $ours = $true
        } else {
            $other = $true
        }
    }
    $running = $svcRunning -or $ours
    $mode = 'нет'
    if ($svcRunning) { $mode = 'служба' }
    elseif ($ours) { $mode = 'winws' }
    elseif ($winws.Count -gt 0) { $mode = 'чужой winws' }
    [pscustomobject]@{
        ServiceInstalled = [bool]$svc
        ServiceRunning   = $svcRunning
        WinwsRunning     = $winws.Count -gt 0
        ThisBuildRunning = $svcRunning -or $ours
        OtherWinws       = $other -and -not $ours -and -not $svcRunning
        Running          = $running
        Mode             = $mode
        WinwsCount       = $winws.Count
        Strategy         = Get-InstalledStrategy
    }
}

function Enable-TcpTimestamps {
    try {
        $show = netsh interface tcp show global
        if ($show -notmatch 'timestamps\s+enabled') {
            netsh interface tcp set global timestamps=enabled | Out-Null
        }
    } catch { }
}

function Stop-Zapret {
    param([switch]$Quiet)
    $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Stopped') {
        Stop-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue
        if (-not $Quiet) { Add-Log 'Служба zapret остановлена' '#E8C36A' }
    }
    Stop-OwnedWinws -Root $script:Root
}

function Get-ZapretServiceImagePath {
    try {
        $item = Get-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Services\zapret' -Name 'ImagePath' -ErrorAction Stop
        return [string]$item.ImagePath
    } catch {
        return ''
    }
}

function Invoke-ScExe {
    param([string[]]$ArgumentList)
    $exe = Join-Path $env:SystemRoot 'System32\sc.exe'
    $output = & $exe @ArgumentList 2>&1 | Out-String
    return $output.Trim()
}

function ConvertTo-AbsoluteServiceArgs {
    param([string]$Arguments, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Arguments)) { return $Arguments }
    if ([string]::IsNullOrWhiteSpace($Root)) { return $Arguments }
    $rootPath = $Root.TrimEnd('\')
    $pattern = '(?<=["=])(?:\.\.?\\)+'
    $evaluator = [System.Text.RegularExpressions.MatchEvaluator] {
        param($Match)
        return $rootPath + '\'
    }
    return [System.Text.RegularExpressions.Regex]::Replace($Arguments, $pattern, $evaluator)
}

function New-ZapretServiceEntry {
    param([string]$ImagePath)
    if ([string]::IsNullOrWhiteSpace($ImagePath)) {
        throw 'Пустой путь к движку winws — службу создать нельзя. Проверьте папку zapret.'
    }
    $existing = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    if ($existing) {
        try { Stop-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue } catch { }
        $null = Invoke-ScExe @('delete', 'zapret')
        Start-Sleep -Milliseconds 500
    }
    $detail = ''
    try {
        New-Service -Name 'zapret' -BinaryPathName $ImagePath -DisplayName 'zapret' -StartupType Automatic -ErrorAction Stop | Out-Null
    } catch {
        $detail = $_.Exception.Message
    }
    $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    if (-not $svc) {
        throw ("Не удалось создать службу zapret. {0}" -f $(if ($detail) { ConvertTo-FriendlyError $detail } else { 'Система отклонила создание службы.' }))
    }
    $null = Invoke-ScExe @('description', 'zapret', 'Zapret DPI bypass software')
    return $true
}

function Restore-ZapretServiceImage {
    param([string]$ImagePath, [string]$StrategyValue)
    if ([string]::IsNullOrWhiteSpace($ImagePath)) { return $false }
    $current = [string](Get-ZapretServiceImagePath)
    if ($current -and [string]::Equals($current.Trim(), $ImagePath.Trim(), [StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }
    try {
        $null = New-ZapretServiceEntry -ImagePath $ImagePath
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        return $false
    }
    if ($StrategyValue) {
        $regPath = 'HKLM:\System\CurrentControlSet\Services\zapret'
        if (Test-Path -LiteralPath $regPath) {
            New-ItemProperty -Path $regPath -Name 'zapret-discord-youtube' -Value $StrategyValue -PropertyType String -Force | Out-Null
        }
    }
    $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    return [bool]$svc
}

function Get-ZapretRuntimeSnapshot {
    $state = Get-ZapretState
    return @{
        Root             = [string]$script:Root
        ServiceInstalled = [bool]$state.ServiceInstalled
        ServiceRunning   = [bool]$state.ServiceRunning
        ManualRunning    = [bool]($state.ThisBuildRunning -and -not $state.ServiceInstalled)
        Strategy         = [string](Get-PreferredStrategyName)
        StrategyValue    = [string](Get-InstalledStrategy)
        ImagePath        = [string](Get-ZapretServiceImagePath)
    }
}

function Restore-ZapretRuntimeSnapshot {
    param($Snap)
    if (-not $Snap) { return }
    Stop-OwnedWinws -Root $script:Root
    if ($Snap.ServiceInstalled) {
        if (-not [string]::IsNullOrWhiteSpace([string]$Snap.ImagePath)) {
            $imageBefore = [string](Get-ZapretServiceImagePath)
            $restored = Restore-ZapretServiceImage -ImagePath ([string]$Snap.ImagePath) -StrategyValue ([string]$Snap.StrategyValue)
            $imageAfter = [string](Get-ZapretServiceImagePath)
            if ($restored -and -not [string]::Equals($imageBefore.Trim(), $imageAfter.Trim(), [StringComparison]::OrdinalIgnoreCase)) {
                Add-Log 'Служба zapret восстановлена из снимка' '#6EC6FF'
            }
        }
        $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
        if ($svc -and $Snap.ServiceRunning) {
            try { Start-Service -Name 'zapret' -ErrorAction Stop } catch {
                Add-Log "Не удалось запустить прежнюю службу: $($_.Exception.Message)" '#FF8A8A'
                return
            }
            Add-Log 'Прежняя служба zapret снова запущена' '#6EC6FF'
        }
        return
    }
    if ($Snap.ManualRunning -and $Snap.Strategy) {
        try {
            Start-StrategyFile $Snap.Strategy
            Add-Log "Стратегия возвращена после теста: $($Snap.Strategy)" '#6EC6FF'
        } catch {
            Add-Log "Не удалось вернуть стратегию: $($_.Exception.Message)" '#FF8A8A'
        }
    }
}

function Suspend-ZapretForSiteTest {
    $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Stopped') {
        Stop-Service -Name 'zapret' -Force -ErrorAction Stop
        Add-Log 'Служба zapret временно остановлена для теста сайтов' '#E8C36A'
    }
    Stop-OwnedWinws -Root $script:Root
}

function Start-StrategyFile {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { throw 'Выберите стратегию.' }
    $bat = Join-Path $script:Root $Name
    if (-not (Test-Path -LiteralPath $bat)) { throw "Стратегия не найдена: $Name" }
    $state = Get-ZapretState
    if ($state.ServiceInstalled) {
        throw 'Установлена служба zapret. Снимите её, чтобы запускать стратегии из GUI.'
    }
    Enable-TcpTimestamps
    Invoke-LoadUserLists
    Save-SettingsSafe
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $bat
    $psi.WorkingDirectory = $script:Root
    $psi.UseShellExecute = $true
    $psi.WindowStyle = 'Hidden'
    $strategyProcess = [Diagnostics.Process]::Start($psi)
    Add-Log "Запуск $Name" '#3DDC97'
}

function Test-ZapretServiceNeedsRepair {
    $img = [string](Get-ZapretServiceImagePath)
    if ([string]::IsNullOrWhiteSpace($img)) { return $false }
    return [bool]($img -match '(?<=["=])\.\.?\\')
}

function Invoke-ZapretSetup {
    $answer = Show-ZapretDialog -Title 'Установка zapret' -Buttons 'YesNoCancel' -Message "Рядом с программой нет папки zapret — обход работать не будет.`n`nДа — скачать официальную сборку Flowseal с GitHub и подключить её.`nНет — указать папку с zapret вручную.`nОтмена — ничего не делать."
    if ($answer -eq 'Yes') {
        Add-Log 'Загрузка zapret с GitHub.' '#0878F9'
        Start-ZapretAutoSetup
    } elseif ($answer -eq 'No') {
        Invoke-Browse
    } else {
        Add-Log 'Установка zapret отменена.' '#E8C36A'
    }
}

function Start-ZapretFromMain {
    $state = Get-ZapretState
    $enginePath = $null
    if ($script:Root) { try { $enginePath = Get-ZapretEnginePath $script:Root } catch { } }
    if (-not $script:Root -or -not $enginePath) {
        Add-Log 'Движок zapret не найден рядом с программой.' '#E8C36A'
        Invoke-ZapretSetup
        return
    }
    if ($state.ServiceInstalled) {
        if (Test-ZapretServiceNeedsRepair) {
            Add-Log 'Служба zapret настроена с относительными путями — пересоздаю.' '#E8C36A'
            $name = if ($script:CmbStrategy) { [string]$script:CmbStrategy.SelectedItem } else { '' }
            if (-not $name) { throw 'Стратегия не выбрана. Откройте «Настройки» и выберите стратегию обхода.' }
            Start-ZapretServiceInstall -StrategyName $name
            return
        }
        Invoke-LoadUserLists
        if ($state.ServiceRunning) {
            Stop-Service -Name 'zapret' -Force -ErrorAction Stop
            Add-Log 'Служба zapret остановлена для перезапуска' '#E8C36A'
        }
        Start-Service -Name 'zapret' -ErrorAction Stop
        $strategy = if ($state.Strategy) { " ($($state.Strategy))" } else { '' }
        Add-Log "Служба zapret запущена$strategy" '#3DDC97'
        Start-LiveHealthCheck -Force
        return
    }
    $name = if ($script:CmbStrategy) { [string]$script:CmbStrategy.SelectedItem } else { '' }
    if (-not $name) {
        throw 'Стратегия не выбрана. Откройте «Настройки» и выберите стратегию обхода.'
    }
    Add-Log "Служба не установлена — устанавливаю выбранную стратегию: $name" '#6EC6FF'
    Start-ZapretServiceInstall -StrategyName $name
}

function Start-InstalledZapretService {
    $state = Get-ZapretState
    if (-not $state.ServiceInstalled -or $state.ServiceRunning) { return }
    Invoke-LoadUserLists
    Start-Service -Name 'zapret' -ErrorAction Stop
    $strategy = if ($state.Strategy) { " ($($state.Strategy))" } else { '' }
    Add-Log "Установленная служба zapret запущена автоматически$strategy" '#3DDC97'
    Refresh-Status
    Start-LiveHealthCheck -Force
}

function Invoke-LoadUserLists {
    param([switch]$Wait)
    $service = Join-Path $script:Root 'service.bat'
    if (-not (Test-Path -LiteralPath $service)) { return }
    $loader = Start-Process -FilePath $service -ArgumentList 'load_user_lists' -WorkingDirectory $script:Root -WindowStyle Hidden -PassThru
    if ($Wait -and $loader) { $loader.WaitForExit() }
}

function Get-CurrentListInfo {
    if (-not $script:CmbList) { return $null }
    if ($script:CmbList.SelectedItem) {
        $item = $script:CmbList.SelectedItem
        if ($item -is [Windows.Controls.ComboBoxItem]) { return $item.Tag }
        return $item
    }
    foreach ($it in @($script:CmbList.Items)) {
        $tag = if ($it -is [Windows.Controls.ComboBoxItem]) { $it.Tag } else { $it }
        if ($tag -and $tag.Name -eq 'list-general-user.txt') { return $tag }
    }
    if ($script:CmbList.Items.Count -gt 0) {
        $first = $script:CmbList.Items[0]
        if ($first -is [Windows.Controls.ComboBoxItem]) { return $first.Tag }
        return $first
    }
    return $null
}

function Restart-ZapretIfNeeded {
    if ($script:ChkRestart -and -not $script:ChkRestart.IsChecked) { return }
    $state = Get-ZapretState
    if (-not $state.Running -and -not $state.ServiceInstalled) { return }
    $script:Restarting = $true
    try {
        if ($state.ServiceInstalled) {
            Restart-Service -Name 'zapret' -Force -ErrorAction Stop
            Add-Log 'Служба перезапущена, список применён' '#3DDC97'
            return
        }
        $name = [string]$script:CmbStrategy.SelectedItem
        Stop-Zapret -Quiet
        Start-Sleep -Milliseconds 400
        if ($name) { Start-StrategyFile $name }
    } catch {
        Add-Log "Перезапуск не удался: $($_.Exception.Message)" '#FF8A8A'
    } finally {
        $script:Restarting = $false
    }
}

function ConvertTo-CustomHealthTarget {
    param([string]$Raw)
    $s = [string]$Raw
    if ([string]::IsNullOrWhiteSpace($s)) { return $null }
    $s = $s.Trim()
    if ($s -match '\s') { $s = ($s -split '\s+', 2)[0] }
    if ($s -match '^(javascript|file|data):') { return $null }
    $url = $s
    if ($url -notmatch '^[a-z][a-z0-9+.-]*://') {
        $url = "https://$url"
    }
    try {
        $uri = [Uri]::new($url)
        if (-not $uri.IsAbsoluteUri) { return $null }
        if ($uri.Scheme -ne 'http' -and $uri.Scheme -ne 'https') { return $null }
        if ([string]::IsNullOrWhiteSpace($uri.Host)) { return $null }
        if (-not [string]::IsNullOrWhiteSpace($uri.UserInfo)) { return $null }
        $ping = $uri.Host
        if (-not $uri.IsDefaultPort) { $ping = '{0}:{1}' -f $uri.Host, $uri.Port }
        $abs = $uri.GetLeftPart([UriPartial]::Path)
        if ($abs.EndsWith('/') -and $uri.AbsolutePath -eq '/') {
            $abs = $abs.TrimEnd('/')
        }
        return [pscustomobject]@{
            Name = ('Custom:{0}' -f $abs)
            Url  = $abs
            Ping = $ping
        }
    } catch {
        return $null
    }
}

function Get-CustomHealthTargets {
    $list = [System.Collections.Generic.List[object]]::new()
    if ($script:CustomHealthHosts) {
        foreach ($h in $script:CustomHealthHosts) {
            $t = ConvertTo-CustomHealthTarget $h
            if ($t) { $list.Add($t) }
        }
    }
    return $list.ToArray()
}

function Import-CustomHealthHosts {
    param($Raw)
    if ($script:CustomHealthHosts) {
        $script:CustomHealthHosts.Clear()
    } else {
        $script:CustomHealthHosts = [System.Collections.Generic.List[string]]::new()
    }
    if ($null -eq $Raw) { return }
    $items = [System.Collections.Generic.List[string]]::new()
    if ($Raw -is [string]) {
        foreach ($line in ([string]$Raw -split '\r?\n')) {
            if (-not [string]::IsNullOrWhiteSpace($line)) { $items.Add($line.Trim()) }
        }
    } else {
        foreach ($one in $Raw) {
            $s = [string]$one
            if (-not [string]::IsNullOrWhiteSpace($s)) { $items.Add($s.Trim()) }
        }
    }
    foreach ($item in $items) {
        $url = $null
        $t = ConvertTo-CustomHealthTarget $item
        if ($t) { $url = [string]$t.Url }
        if (-not $url) { continue }
        $dup = $false
        foreach ($h in $script:CustomHealthHosts) {
            if ([string]::Equals($h, $url, [StringComparison]::OrdinalIgnoreCase)) { $dup = $true; break }
        }
        if (-not $dup) { $script:CustomHealthHosts.Add($url) }
    }
}

function Refresh-CustomHealthListBox {
    if (-not $script:LstCustomHealth) { return }
    $script:LstCustomHealth.Items.Clear()
    if (-not $script:CustomHealthHosts) { return }
    foreach ($h in $script:CustomHealthHosts) {
        $added = $script:LstCustomHealth.Items.Add($h)
    }
}

function Update-CustomHealthColumn {
    $show = $script:CustomHealthHosts -and $script:CustomHealthHosts.Count -gt 0
    if ($script:CardCustom) {
        $script:CardCustom.Visibility = if ($show) {
            [Windows.Visibility]::Visible
        } else {
            [Windows.Visibility]::Collapsed
        }
    }
    if ($script:ColHealthCustomGap) {
        $script:ColHealthCustomGap.Width = if ($show) {
            [Windows.GridLength]::new(8)
        } else {
            [Windows.GridLength]::new(0)
        }
    }
    if ($script:ColHealthCustom) {
        $script:ColHealthCustom.Width = if ($show) {
            [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star)
        } else {
            [Windows.GridLength]::new(0)
        }
    }
}

function Add-CustomHealthHost {
    param([string]$Raw)
    $t = ConvertTo-CustomHealthTarget $Raw
    if (-not $t) { throw 'Укажите сайт или сервер: example.com или https://example.com' }
    $url = [string]$t.Url
    foreach ($h in $script:CustomHealthHosts) {
        if ([string]::Equals($h, $url, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Этот адрес уже в опросе: $url"
        }
    }
    if ($script:CustomHealthHosts.Count -ge 20) { throw 'Можно добавить не больше 20 адресов' }
    $script:CustomHealthHosts.Add($url)
    Refresh-CustomHealthListBox
    Update-CustomHealthColumn
    Save-SettingsSafe
    Add-Log "Опрос своего адреса: $url" '#5865F2'
    Start-LiveHealthCheck -Force
}

function Remove-SelectedCustomHealthHost {
    if (-not $script:LstCustomHealth) { return }
    $sel = [string]$script:LstCustomHealth.SelectedItem
    if ([string]::IsNullOrWhiteSpace($sel)) { return }
    $idx = -1
    for ($i = 0; $i -lt $script:CustomHealthHosts.Count; $i++) {
        if ([string]::Equals($script:CustomHealthHosts[$i], $sel, [StringComparison]::OrdinalIgnoreCase)) {
            $idx = $i
            break
        }
    }
    if ($idx -lt 0) { return }
    $script:CustomHealthHosts.RemoveAt($idx)
    Refresh-CustomHealthListBox
    Update-CustomHealthColumn
    Save-SettingsSafe
    Add-Log "Адрес убран из опроса: $sel" '#8B9BB4'
    Start-LiveHealthCheck -Force
}

function Get-DefaultTargets {
    $file = Join-Path $script:Utils 'targets.txt'
    $map = [System.Collections.Specialized.OrderedDictionary]::new()
    if (Test-Path -LiteralPath $file) {
        foreach ($line in [IO.File]::ReadAllLines($file)) {
            if ($line -match '^\s*(\w+)\s*=\s*"(.+)"\s*$') {
                if ($map.Contains($Matches[1])) { $map[$Matches[1]] = $Matches[2] } else { $map.Add($Matches[1], $Matches[2]) }
            }
        }
    }
    if ($map.Count -eq 0) {
        $map.Add('DiscordMain', 'https://discord.com')
        $map.Add('YouTubeWeb', 'https://www.youtube.com')
        $map.Add('GoogleMain', 'https://www.google.com')
        $map.Add('CloudflareWeb', 'https://www.cloudflare.com')
    }
    $list = @()
    foreach ($key in $map.Keys) {
        $val = [string]$map[$key]
        if ($val -like 'PING:*') {
            $list += [pscustomobject]@{ Name = $key; Url = $null; Ping = ($val -replace '^PING:\s*', '') }
        } else {
            $hostName = ($val -replace '^https?://', '' -replace '/.*$', '')
            $list += [pscustomobject]@{ Name = $key; Url = $val; Ping = $hostName }
        }
    }
    return $list
}

function Get-LiveCheckTargets {
    $all = @(Get-DefaultTargets | Where-Object { $_.Url })
    $discord = @($all | Where-Object { $_.Name -match 'Discord' })
    $youtube = @($all | Where-Object { $_.Name -match 'YouTube' })
    if ($discord.Count -eq 0) {
        $discord = @(
            [pscustomobject]@{ Name = 'DiscordMain'; Url = 'https://discord.com'; Ping = 'discord.com' }
            [pscustomobject]@{ Name = 'DiscordGateway'; Url = 'https://gateway.discord.gg'; Ping = 'gateway.discord.gg' }
            [pscustomobject]@{ Name = 'DiscordCDN'; Url = 'https://cdn.discordapp.com'; Ping = 'cdn.discordapp.com' }
            [pscustomobject]@{ Name = 'DiscordUpdates'; Url = 'https://updates.discord.com'; Ping = 'updates.discord.com' }
        )
    }
    if ($youtube.Count -eq 0) {
        $youtube = @(
            [pscustomobject]@{ Name = 'YouTubeWeb'; Url = 'https://www.youtube.com'; Ping = 'www.youtube.com' }
            [pscustomobject]@{ Name = 'YouTubeShort'; Url = 'https://youtu.be'; Ping = 'youtu.be' }
            [pscustomobject]@{ Name = 'YouTubeImage'; Url = 'https://i.ytimg.com'; Ping = 'i.ytimg.com' }
            [pscustomobject]@{ Name = 'YouTubeVideoRedirect'; Url = 'https://redirector.googlevideo.com'; Ping = 'redirector.googlevideo.com' }
        )
    }
    $custom = Get-CustomHealthTargets
    return @{ Discord = $discord; Youtube = $youtube; Custom = $custom }
}

function Get-TargetLabel {
    param([string]$Name, [string]$HostName)
    switch -Regex ($Name) {
        'DiscordMain' { return 'Discord' }
        'Gateway' { return 'Gateway' }
        'CDN' { return 'CDN' }
        'Updates' { return 'Updates' }
        'YouTubeWeb' { return 'YouTube' }
        'YouTubeShort' { return 'youtu.be' }
        'Image' { return 'Превью' }
        'Video|googlevideo' { return 'Видео' }
        '^Custom:' { return $HostName }
        default { return $HostName }
    }
}

function New-HealthRow {
    param($Item)
    $row = [Windows.Controls.DockPanel]::new()
    $row.Margin = [Windows.Thickness]::new(0, 0, 0, 3)
    $row.MinHeight = 20

    $dot = [Windows.Shapes.Ellipse]::new()
    $dot.Width = 7
    $dot.Height = 7
    $dot.Margin = [Windows.Thickness]::new(0, 0, 8, 0)
    $dot.Tag = [string]$Item.Color
    $dot.Fill = ConvertTo-Brush (Get-ThemedAccentColor ([string]$Item.Color))
    $dot.VerticalAlignment = [Windows.VerticalAlignment]::Center

    $label = [Windows.Controls.TextBlock]::new()
    $label.Text = [string]$Item.Label
    $label.ToolTip = [string]$Item.Host
    $label.TextTrimming = [Windows.TextTrimming]::CharacterEllipsis
    $label.VerticalAlignment = [Windows.VerticalAlignment]::Center
    $label.FontSize = 13
    $label.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'Fg')

    $st = [Windows.Controls.TextBlock]::new()
    $st.Text = [string]$Item.Status
    $st.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'MutedFg')
    $st.FontSize = 12
    $st.Margin = [Windows.Thickness]::new(8, 0, 0, 0)
    $st.TextTrimming = [Windows.TextTrimming]::CharacterEllipsis
    $st.VerticalAlignment = [Windows.VerticalAlignment]::Center

    [Windows.Controls.DockPanel]::SetDock($st, [Windows.Controls.Dock]::Right)
    [void]$row.Children.Add($st)
    [void]$row.Children.Add($dot)
    [void]$row.Children.Add($label)
    return $row
}

function Show-HealthPlaceholders {
    $targets = Get-LiveCheckTargets
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($t in $targets.Discord) {
        $rows.Add([pscustomobject]@{
            Group = 'Discord'; Name = $t.Name; Host = $t.Ping; Label = (Get-TargetLabel $t.Name $t.Ping)
            Ok = $false; Status = 'проверка...'; Color = '#80848E'
        })
    }
    foreach ($t in $targets.Youtube) {
        $rows.Add([pscustomobject]@{
            Group = 'Youtube'; Name = $t.Name; Host = $t.Ping; Label = (Get-TargetLabel $t.Name $t.Ping)
            Ok = $false; Status = 'проверка...'; Color = '#80848E'
        })
    }
    if ($targets.Custom) {
        foreach ($t in $targets.Custom) {
            $rows.Add([pscustomobject]@{
                Group = 'Custom'; Name = $t.Name; Host = $t.Ping; Label = (Get-TargetLabel $t.Name $t.Ping)
                Ok = $false; Status = 'проверка...'; Color = '#80848E'
            })
        }
    }
    $script:HealthResults = $rows
    Update-HealthPanels $rows
}

function Update-HealthPanels {
    param($Results)
    if (-not $script:PnlDiscord) { return }
    Update-CustomHealthColumn
    $script:PnlDiscord.Children.Clear()
    $script:PnlYoutube.Children.Clear()
    if ($script:PnlCustom) { $script:PnlCustom.Children.Clear() }
    $dOk = 0; $dN = 0; $yOk = 0; $yN = 0; $cOk = 0; $cN = 0
    foreach ($item in $Results) {
        try {
            $row = New-HealthRow $item
            if ($item.Group -eq 'Discord') {
                $script:PnlDiscord.Children.Insert($script:PnlDiscord.Children.Count, $row)
                $dN++; if ($item.Ok) { $dOk++ }
            } elseif ($item.Group -eq 'Custom') {
                if ($script:PnlCustom) {
                    $script:PnlCustom.Children.Insert($script:PnlCustom.Children.Count, $row)
                }
                $cN++; if ($item.Ok) { $cOk++ }
            } else {
                $script:PnlYoutube.Children.Insert($script:PnlYoutube.Children.Count, $row)
                $yN++; if ($item.Ok) { $yOk++ }
            }
        } catch {
            Add-Log "Статус $($item.Host): $($_.Exception.Message)" '#F23F42'
        }
    }
    if ($script:LblDiscordSummary) { $script:LblDiscordSummary.Text = if ($dN) { "$dOk/$dN" } else { '' } }
    if ($script:LblYoutubeSummary) { $script:LblYoutubeSummary.Text = if ($yN) { "$yOk/$yN" } else { '' } }
    if ($script:LblCustomSummary) { $script:LblCustomSummary.Text = if ($cN) { "$cOk/$cN" } else { '' } }
}

function Start-LiveHealthCheck {
    param([switch]$Force)
    if ($Force) { $script:HealthCheckPending = $true }
    if ($script:HealthBusy) { return }
    if ($script:TestBusy) { return }
    if ($script:SiteTestBusy) { return }
    if ($script:SetupSync -and -not $script:SetupSync.Done) { return }
    if (-not $script:Root) { return }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { return }
    $script:HealthCheckPending = $false
    $script:NextHealthCheckAt = (Get-Date).AddMinutes($script:HealthIntervalMinutes)
    $targets = Get-LiveCheckTargets
    Show-HealthPlaceholders
    $script:HealthBusy = $true
    $queue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
    $script:HealthQueue = $queue
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $healthPipeline = $ps.AddScript({
        param($Discord, $Youtube, $Custom, $Queue)
        function CheckOne($t, $group) {
            $ok = $false
            $code = '000'
            $ms = 0
            $sw = [Diagnostics.Stopwatch]::StartNew()
            try {
                $raw = & curl.exe @('-I', '-s', '-m', '4', '--connect-timeout', '2', '-o', 'NUL', '-w', '%{http_code}', '--tlsv1.2', $t.Url) 2>&1 | Out-String
                $code = ($raw -replace '(?s).*?(\d{3})\s*$', '$1').Trim()
                if ($code -notmatch '^\d{3}$') { $code = '000' }
                $ok = ($code -ne '000')
            } catch { $ok = $false }
            $ms = [int]$sw.ElapsedMilliseconds
            $status = if ($ok) { "OK · ${ms} мс" } else { 'Нет ответа' }
            $color = if ($ok) { '#23A559' } else { '#F23F42' }
            $Queue.Enqueue([pscustomobject]@{
                Group = $group; Name = $t.Name; Host = $t.Ping; Ok = $ok; Status = $status; Color = $color; Code = $code
            })
        }
        foreach ($t in @($Discord)) { CheckOne $t 'Discord' }
        foreach ($t in @($Youtube)) { CheckOne $t 'Youtube' }
        foreach ($t in @($Custom)) { if ($t) { CheckOne $t 'Custom' } }
        $Queue.Enqueue([pscustomobject]@{ Done = $true })
    }).AddArgument(@($targets.Discord)).AddArgument(@($targets.Youtube)).AddArgument($targets.Custom).AddArgument($queue)
    $script:HealthPs = $ps
    $script:HealthRs = $rs
    $script:HealthHandle = $ps.BeginInvoke()
}

function Complete-LiveHealthCheck {
    if (-not $script:HealthQueue) { return }
    $item = $null
    while ($script:HealthQueue.TryDequeue([ref]$item)) {
        if ($item.Done) {
            $script:HealthBusy = $false
            try { $script:HealthPs.EndInvoke($script:HealthHandle) } catch { }
            try { $script:HealthPs.Dispose() } catch { }
            try { $script:HealthRs.Close(); $script:HealthRs.Dispose() } catch { }
            $script:HealthQueue = $null
            if ($script:HealthCheckPending) {
                $script:NextHealthCheckAt = [datetime]::MinValue
            }
            return
        }
        $item | Add-Member -NotePropertyName Label -NotePropertyValue (Get-TargetLabel $item.Name $item.Host) -Force
        if (-not $script:HealthResults) { $script:HealthResults = [System.Collections.Generic.List[object]]::new() }
        $existing = $null
        foreach ($r in $script:HealthResults) {
            if ($r.Name -eq $item.Name -and $r.Group -eq $item.Group) { $existing = $r; break }
        }
        if ($existing) { $removed = $script:HealthResults.Remove($existing) }
        $script:HealthResults.Add($item)
        Update-HealthPanels $script:HealthResults
    }
}

function Test-OneUrl {
    param([string]$Url, [int]$TimeoutSec = 5)
    $tests = @(
        @{ Label = 'HTTP'; Args = @('--http1.1') }
        @{ Label = 'TLS1.2'; Args = @('--tlsv1.2', '--tls-max', '1.2') }
        @{ Label = 'TLS1.3'; Args = @('--tlsv1.3', '--tls-max', '1.3') }
    )
    $pieces = @()
    foreach ($t in $tests) {
        $args = @('-I', '-s', '-m', "$TimeoutSec", '--connect-timeout', '3', '-o', 'NUL', '-w', '%{http_code}') + $t.Args + @($Url)
        $output = & curl.exe @args 2>&1 | Out-String
        $code = ($output -replace '(?s).*?(\d{3})\s*$', '$1').Trim()
        $ok = ($LASTEXITCODE -eq 0)
        if ($ok) { $pieces += "$($t.Label):OK" } else { $pieces += "$($t.Label):ERROR" }
    }
    return $pieces
}

function Save-TestReport {
    param([string]$Text)
    if (-not $script:Utils) { return $null }
    $dir = Join-Path $script:Utils 'test results'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $path = Join-Path $dir ('gui_test_{0}.txt' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
    Write-Utf8Lines $path @($Text -split "`n")
    return $path
}

function Remove-ZapretService {
    param([switch]$Quiet)
    $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    if ($svc) {
        try { Stop-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue } catch { }
        $deleted = Invoke-ScExe @('delete', 'zapret')
        if (-not $Quiet -and $deleted) { Add-Log $deleted '#8B9BB4' }
        if (-not $Quiet) { Add-Log 'Служба zapret снята' '#E8C36A' }
    }
    Stop-Zapret -Quiet
}

function Start-ZapretServiceInstall {
    param([string]$StrategyName, [switch]$Nested, [hashtable]$Snapshot, [switch]$VerifyConnectivity)
    if ([string]::IsNullOrWhiteSpace($StrategyName)) { throw 'Нет стратегии для установки в службу.' }
    if (-not $Nested) {
        if ($script:GuiOperationLock) { return }
        $script:GuiOperationLock = $true
        $Snapshot = Get-ZapretRuntimeSnapshot
    } else {
        if (-not $Snapshot) { $Snapshot = $script:TestSnapshot }
    }
    $script:InstallSnapshot = $Snapshot
    $installOwnsLock = -not $Nested
    try {
    if ([string]::IsNullOrWhiteSpace($script:Root)) { throw 'Папка zapret не подключена. Откройте «Настройки» и укажите её.' }
    if (-not (Test-Path -LiteralPath $script:Root)) { throw "Папка zapret не найдена:`n$($script:Root)" }
    $bat = Join-Path $script:Root $StrategyName
    if (-not (Test-Path -LiteralPath $bat)) { throw "Стратегия не найдена: $StrategyName" }
    if (-not (Get-ZapretEnginePath $script:Root)) { throw 'В этой сборке zapret не найден winws.exe или winws2.exe.' }

    $script:TestBusy = $true
    Set-TestUi $true
    Show-BusyOverlay 'Установка службы' $StrategyName -1 -AllowCancel
    Add-Log "Ставлю службу zapret для $StrategyName (автозапуск с Windows)..." '#6EC6FF'
    $sync = [hashtable]::Synchronized(@{
        Done = $false; Error = ''; Strategy = $StrategyName; Cancel = $false
        ServiceCreated = $false; ConnectivityFailed = $false
    })
    $script:InstallSync = $sync
    $root = [string]$script:Root
    $queue = $script:LogQueue
    $serviceBat = Join-Path $root 'service.bat'
    $script:InstallRs = New-ZapretRunspace -Functions 'Get-OwnedZapretProcess', 'Stop-OwnedWinws', 'Wait-OwnedWinws', 'Test-ZapretEnginePathOwner', 'Test-BypassLooksWorking', 'New-ZapretServiceEntry', 'Invoke-ScExe', 'ConvertTo-FriendlyError', 'ConvertTo-AbsoluteServiceArgs'
    $ps = [powershell]::Create()
    $ps.Runspace = $script:InstallRs
    $installPipeline = $ps.AddScript({
        param($Root, $StrategyName, $Bat, $ServiceBat, $Queue, $Sync, $PreviousRoot, $VerifyConnectivity)
        function QLog($msg, $color) {
            $Queue.Enqueue([pscustomobject]@{ Message = $msg; Color = $color; Time = Get-Date })
        }
        try {
            if ($Sync.Cancel) { throw 'Установка службы отменена.' }
            try {
                $show = netsh interface tcp show global
                if ($show -notmatch 'timestamps\s+enabled') {
                    netsh interface tcp set global timestamps=enabled | Out-Null
                }
            } catch { }
            if ($ServiceBat -and (Test-Path -LiteralPath $ServiceBat)) {
                $loader = Start-Process -FilePath $ServiceBat -ArgumentList 'load_user_lists' -WorkingDirectory $Root -WindowStyle Hidden -PassThru -Wait
            }
            if ($Sync.Cancel) { throw 'Установка службы отменена.' }
            $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
            if ($svc) {
                try { Stop-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue } catch { }
                & "$env:SystemRoot\System32\sc.exe" delete zapret | Out-Null
            }
            if ($PreviousRoot -and $PreviousRoot -ne $Root) { Stop-OwnedWinws -Root $PreviousRoot }
            Stop-OwnedWinws -Root $Root
            $psi = New-Object Diagnostics.ProcessStartInfo
            $psi.FileName = $Bat
            $psi.WorkingDirectory = $Root
            $psi.UseShellExecute = $true
            $psi.WindowStyle = 'Hidden'
            $started = [Diagnostics.Process]::Start($psi)
            if (-not (Wait-OwnedWinws -Root $Root -TimeoutMs 12000 -Sync $Sync)) { throw 'Движок этой сборки не запустился — службу поставить нельзя.' }
            $process = Get-OwnedZapretProcess $Root | Where-Object CommandLine | Select-Object -First 1
            $cmd = [string]$process.CommandLine
            if ([string]::IsNullOrWhiteSpace($cmd)) { throw 'Не удалось прочитать командную строку движка.' }
            QLog 'Командная строка службы получена' '#8B9BB4'
            if ($cmd.StartsWith('"')) {
                $end = $cmd.IndexOf('"', 1)
                $exePath = $cmd.Substring(1, $end - 1)
                $winArgs = $cmd.Substring($end + 1).Trim()
            } else {
                $sp = $cmd.IndexOf(' ')
                if ($sp -lt 0) { $exePath = $cmd; $winArgs = '' } else {
                    $exePath = $cmd.Substring(0, $sp)
                    $winArgs = $cmd.Substring($sp + 1).Trim()
                }
            }
            if (-not (Test-ZapretEnginePathOwner -Path $exePath -Root $Root)) {
                throw 'Командная строка winws не принадлежит подключённой папке.'
            }
            if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
                throw "Движок winws не найден: $exePath. Перекачайте zapret."
            }
            Stop-OwnedWinws -Root $Root
            if ($Sync.Cancel) { throw 'Установка службы отменена.' }
            try { Stop-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue } catch { }
            $winArgs = ConvertTo-AbsoluteServiceArgs -Arguments $winArgs -Root $Root
            $image = ('"{0}" {1}' -f $exePath, $winArgs).Trim()
            if ([string]::IsNullOrWhiteSpace($winArgs)) { $image = ('"{0}"' -f $exePath) }
            $null = New-ZapretServiceEntry -ImagePath $image
            QLog 'Служба zapret создана' '#3DDC97'
            $Sync.ServiceCreated = $true
            $valueName = [IO.Path]::GetFileNameWithoutExtension($StrategyName)
            $regPath = 'HKLM:\System\CurrentControlSet\Services\zapret'
            if (Test-Path -LiteralPath $regPath) {
                New-ItemProperty -Path $regPath -Name 'zapret-discord-youtube' -Value $valueName -PropertyType String -Force | Out-Null
            }
            $startOut = & "$env:SystemRoot\System32\sc.exe" start zapret 2>&1 | Out-String
            QLog $startOut.Trim() '#8B9BB4'
            if ($startOut -match 'StartService:[^\r\n]*(Ошибка|error|FAILED)') {
                throw ("Служба zapret создана, но не запустилась. {0}" -f (ConvertTo-FriendlyError $startOut.Trim()))
            }
            $deadline = (Get-Date).AddSeconds(8)
            $running = $false
            while ((Get-Date) -lt $deadline) {
                $svc2 = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
                if ($svc2 -and $svc2.Status -eq 'Running') { $running = $true; break }
                Start-Sleep -Milliseconds 300
            }
            if (-not $running) { throw 'Служба создана, но не запустилась: движок winws не стартовал. Проверьте стратегию.' }
            Start-Sleep -Milliseconds 1200
            $svcAlive = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
            if (-not $svcAlive -or $svcAlive.Status -ne 'Running') {
                throw 'Служба запустилась и сразу остановилась: движок winws завершился. Выберите другую стратегию.'
            }
            if ($VerifyConnectivity) {
                $Sync.ConnectivityFailed = -not (Test-BypassLooksWorking)
            }
            $Sync.Done = $true
        } catch {
            $Sync.Error = $_.Exception.Message
            $Sync.Done = $true
        }
    }).AddArgument($root).AddArgument($StrategyName).AddArgument($bat).AddArgument($serviceBat).AddArgument($queue).AddArgument($sync).AddArgument([string]$Snapshot.Root).AddArgument([bool]$VerifyConnectivity)
    $script:InstallPs = $ps
    $script:InstallHandle = $ps.BeginInvoke()
    } catch {
        $script:TestBusy = $false
        $script:InstallSync = $null
        try { Set-TestUi $false } catch { }
        try { Hide-BusyOverlay } catch { }
        if ($installOwnsLock) { Exit-GuiOperation }
        throw
    }
}

function Finish-GuiOperation {
    $script:TestBusy = $false
    $script:SiteTestBusy = $false
    $script:AutoInstallBest = $false
    $script:TestSnapshot = $null
    $script:InstallSnapshot = $null
    $script:InstallSync = $null
    Set-TestUi $false
    Hide-BusyOverlay
    Exit-GuiOperation
    Refresh-Status
}

function Complete-ZapretServiceInstall {
    if (-not $script:InstallSync -or -not $script:InstallSync.Done) { return }
    $sync = $script:InstallSync
    $script:InstallSync = $null
    $name = [string]$sync.Strategy
    try { $ignored = $script:InstallPs.EndInvoke($script:InstallHandle) } catch { }
    try { $script:InstallPs.Dispose() } catch { }
    try { $script:InstallRs.Close(); $script:InstallRs.Dispose() } catch { }
    if ($sync.Error) {
        Add-Log "Установка службы не удалась: $($sync.Error)" '#FF8A8A'
        try {
            if ($sync.ServiceCreated -and -not $script:InstallSnapshot.ServiceInstalled) {
                Remove-ZapretService -Quiet
            }
            $previousRoot = [string]$script:InstallSnapshot.Root
            if ($previousRoot -and $previousRoot -ne $script:Root) {
                Stop-OwnedWinws -Root $script:Root
                Set-ZapretRoot $previousRoot -Silent
            }
            Restore-ZapretRuntimeSnapshot $script:InstallSnapshot
        } catch {
            Add-Log $_.Exception.Message '#FF8A8A'
        }
        $errDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message ([string]$sync.Error)
        Finish-GuiOperation
        return
    }
    if ($name -and (Test-ComboHasItem $script:CmbStrategy $name)) {
        $script:StrategyRefreshSilent = $true
        try { $script:CmbStrategy.SelectedItem = $name } finally { $script:StrategyRefreshSilent = $false }
    }
    Save-SettingsSafe
    Add-Log "Готово: $name работает как служба и будет стартовать вместе с Windows." '#3DDC97'
    Finish-GuiOperation
    Start-LiveHealthCheck -Force
    if ($sync.ConnectivityFailed) {
        Offer-FullStrategyTest "Стратегия $name не проходит проверку Discord/YouTube на новой сборке."
    }
}

function Get-StrategyScoreTargets {
    $live = Get-LiveCheckTargets
    $list = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($group in @('Discord', 'Youtube')) {
        $rows = $live[$group]
        if (-not $rows) { continue }
        foreach ($t in $rows) {
            if ($t -and $t.Url) { $list.Add(@{ Name = [string]$t.Name; Url = [string]$t.Url }) }
        }
    }
    return $list
}

function Suspend-ZapretForStrategyTest {
    $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Stopped') {
        Stop-Service -Name 'zapret' -Force -ErrorAction Stop
        Add-Log 'Служба zapret временно остановлена для автотеста' '#E8C36A'
    }
    Stop-OwnedWinws -Root $script:Root
}

function Start-StrategyTestsSafe {
    param(
        [string[]]$StrategyNames,
        [switch]$AutoInstallBest
    )
    if ($script:GuiOperationLock -or $script:TestBusy) { return }
    if (-not $StrategyNames -or $StrategyNames.Count -eq 0) { Add-Log 'Нет стратегий для теста' '#E8C36A'; return }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { Add-Log 'curl.exe не найден' '#FF8A8A'; return }
    $script:GuiOperationLock = $true
    $script:TestSnapshot = Get-ZapretRuntimeSnapshot
    try {
        Suspend-ZapretForStrategyTest
        $targets = Get-StrategyScoreTargets
        if ($targets.Count -eq 0) { throw 'Нет целей Discord и YouTube для автотеста.' }
        $script:TestBusy = $true
        $script:TestCancel = $false
        $script:AutoInstallBest = [bool]$AutoInstallBest
        Set-TestUi $true
        Show-BusyOverlay 'Проверка стратегий' 'Запуск тестов...' -1 -AllowCancel
        $root = $script:Root
        $queue = $script:LogQueue
        $sync = [hashtable]::Synchronized(@{ Cancel = $false; Report = ''; Done = $false; Best = ''; Cancelled = $false; Index = 0; Total = $StrategyNames.Count; Name = ''; Stage = 'test' })
        $script:TestSync = $sync
        if ($AutoInstallBest) {
            Add-Log ("Автотест лучшей стратегии: {0} шт., затем установка в службу" -f $StrategyNames.Count) '#6EC6FF'
        } else {
            Add-Log ("Старт теста: {0} стратегий, {1} целей" -f $StrategyNames.Count, $targets.Count) '#6EC6FF'
        }
        $script:TestRunspace = New-ZapretRunspace
        $ps = [powershell]::Create()
        $ps.Runspace = $script:TestRunspace
        $testPipeline = $ps.AddScript({
            param($Root, $Names, $Targets, $Queue, $Sync)
            function QLog($msg, $color) {
                $Queue.Enqueue([pscustomobject]@{ Message = $msg; Color = $color; Time = Get-Date })
            }
            function Test-UrlCode([string]$Url) {
                $raw = & curl.exe @('-s', '-o', 'NUL', '-w', '%{http_code}', '-m', '6', '--connect-timeout', '3', '--tlsv1.2', $Url) 2>$null
                $code = ([string]$raw).Trim()
                if ($code -notmatch '^\d{3}$') { return '000' }
                return $code
            }
            $report = [System.Collections.Generic.List[string]]::new()
            $best = $null
            $bestOk = 0
            $i = 0
            try {
                foreach ($name in $Names) {
                    $i++
                    if ($Sync.Cancel) { QLog 'Тест прерван' '#E8C36A'; break }
                    $Sync.Index = $i
                    $Sync.Total = $Names.Count
                    $Sync.Name = [string]$name
                    $bat = Join-Path $Root $name
                    QLog ("[{0}/{1}] {2}" -f $i, $Names.Count, $name) '#E8C36A'
                    $report.Add("Config: $name")
                    Stop-OwnedWinws -Root $Root
                    Start-Sleep -Milliseconds 250
                    try {
                        $psi = New-Object Diagnostics.ProcessStartInfo
                        $psi.FileName = $bat
                        $psi.WorkingDirectory = $Root
                        $psi.UseShellExecute = $true
                        $psi.WindowStyle = 'Hidden'
                        $p = [Diagnostics.Process]::Start($psi)
                    } catch {
                        QLog "  не удалось запустить: $($_.Exception.Message)" '#FF8A8A'
                        continue
                    }
                    if (-not (Wait-OwnedWinws -Root $Root -TimeoutMs 8000 -Sync $Sync)) {
                        QLog '  winws этой сборки не стартовал, стратегия пропущена' '#FF8A8A'
                        $report.Add('  START FAILED')
                        if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
                        continue
                    }
                    $okCount = 0
                    foreach ($t in $Targets) {
                        if ($Sync.Cancel) { break }
                        $Sync.Name = ('{0} · {1}' -f $name, $t.Name)
                        $code = Test-UrlCode ([string]$t.Url)
                        if ($code -ne '000') {
                            $okCount++
                            $line = "  $($t.Name)  OK · HTTP $code"
                            QLog $line '#3DDC97'
                        } else {
                            $line = "  $($t.Name)  нет ответа"
                            QLog $line '#FF8A8A'
                        }
                        $report.Add($line)
                    }
                    Stop-OwnedWinws -Root $Root
                    Start-Sleep -Milliseconds 250
                    if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
                    $report.Add("  OK=$okCount")
                    $report.Add('')
                    QLog "  итог ${name}: OK=$okCount" '#6EC6FF'
                    if ($okCount -gt $bestOk) { $bestOk = $okCount; $best = $name }
                }
            } catch {
                QLog "Автотест остановился: $($_.Exception.Message)" '#FF8A8A'
            } finally {
                Stop-OwnedWinws -Root $Root
                Start-Sleep -Milliseconds 250
                if ($Sync.Cancel) { $Sync.Cancelled = $true }
                if ($best -and $bestOk -gt 0) {
                    QLog "Лучшая стратегия: $best (OK=$bestOk)" '#3DDC97'
                    $report.Add("Best strategy: $best")
                    $Sync.Best = $best
                } else {
                    QLog 'Ни одна стратегия не открыла Discord или YouTube' '#FF8A8A'
                }
                $Sync.Report = [string]::Join([Environment]::NewLine, $report)
                $Sync.Done = $true
            }
        }).AddArgument($root).AddArgument($StrategyNames).AddArgument($targets).AddArgument($queue).AddArgument($sync)
        $script:TestPs = $ps
        $script:TestHandle = $ps.BeginInvoke()
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        try { Restore-ZapretRuntimeSnapshot $script:TestSnapshot } catch { }
        Finish-GuiOperation
    }
}

function Complete-StrategyTests {
    if (-not $script:TestSync -or -not $script:TestSync.Done) { return }
    if ($script:InstallSync) { return }
    try {
        $best = [string]$script:TestSync.Best
        $cancelled = [bool]$script:TestSync.Cancelled
        $auto = [bool]$script:AutoInstallBest
        $text = [string]$script:TestSync.Report
        $saved = Save-TestReport $text
        if ($saved) { Add-Log "Отчёт сохранён: $saved" '#8B9BB4' }
        try { $ended = $script:TestPs.EndInvoke($script:TestHandle) } catch { }
        try { $script:TestPs.Dispose() } catch { }
        try { $script:TestRunspace.Close(); $script:TestRunspace.Dispose() } catch { }
        $script:TestSync = $null
        $script:TestPs = $null
        $winner = $null
        if (-not $cancelled -and $best) {
            $winner = Select-BestStrategy @(@{ Name = $best; Ok = 1 })
        }
        if ($auto -and $winner) {
            $launchDlg = Show-ZapretDialog -Title 'Лучшая стратегия' -Buttons 'OK' -Message "Лучшая стратегия: $winner.`nСейчас она будет запущена как служба zapret."
            try {
                if (Test-ComboHasItem $script:CmbStrategy $winner) {
                    $script:StrategyRefreshSilent = $true
                    try { $script:CmbStrategy.SelectedItem = $winner } finally { $script:StrategyRefreshSilent = $false }
                }
                Start-ZapretServiceInstall -StrategyName $winner -Nested
            } catch {
                Add-Log "Автоустановка службы не удалась: $($_.Exception.Message)" '#FF8A8A'
                try { Restore-ZapretRuntimeSnapshot $script:TestSnapshot } catch { }
                Finish-GuiOperation
            }
            return
        }
        if ($auto -and -not $winner) {
            Add-Log 'Автотест не нашёл рабочую стратегию — прежняя служба сохранена.' '#FF8A8A'
        }
        try { Restore-ZapretRuntimeSnapshot $script:TestSnapshot } catch {
            Add-Log $_.Exception.Message '#FF8A8A'
        }
        Finish-GuiOperation
    } catch {
        $script:TestSync = $null
        try { Restore-ZapretRuntimeSnapshot $script:TestSnapshot } catch { }
        Finish-GuiOperation
        Add-Log "Автотест: $($_.Exception.Message)" '#F23F42'
    }
}

function Set-TestUi {
    param([bool]$Busy)
    if (-not $script:BtnTestCurrent) { return }
    $script:BtnTestCurrent.IsEnabled = -not $Busy
    $script:BtnTestAll.IsEnabled = -not $Busy
    if ($script:BtnAutoBest) { $script:BtnAutoBest.IsEnabled = -not $Busy }
    if ($script:BtnInstallService) { $script:BtnInstallService.IsEnabled = -not $Busy }
    if ($script:BtnCheckSite) { $script:BtnCheckSite.IsEnabled = -not $Busy }
    if ($script:BtnCancelTest) { $script:BtnCancelTest.IsEnabled = $Busy }
    $script:BtnStart.IsEnabled = -not $Busy
    $script:BtnRestart.IsEnabled = -not $Busy
    if ($script:BtnSiteTest) { $script:BtnSiteTest.IsEnabled = -not $Busy }
    if ($script:BtnExclude) { $script:BtnExclude.IsEnabled = -not $Busy }
    if ($script:BtnSiteTestSettings) { $script:BtnSiteTestSettings.IsEnabled = -not $Busy }
    if ($script:BtnSiteTestStart) { $script:BtnSiteTestStart.IsEnabled = -not $Busy }
    if ($script:BtnSiteTestStop) { $script:BtnSiteTestStop.IsEnabled = $Busy }
    if ($script:TxtSiteUrls) { $script:TxtSiteUrls.IsEnabled = -not $Busy }
}

function ConvertTo-SiteTestTarget {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }
    $value = $Raw.Trim()
    if ($value.StartsWith('#')) { return $null }
    $hostName = ConvertTo-HostName $value
    if (-not $hostName) { return $null }
    $scheme = 'https'
    if ($value -match '^(https?)://') { $scheme = $Matches[1].ToLowerInvariant() }
    return [pscustomobject]@{
        Name = $hostName
        Host = $hostName
        Url  = "${scheme}://${hostName}/"
    }
}

function Parse-SiteTestTargets {
    param([string]$Text)
    $seen = @{}
    $list = [System.Collections.Generic.List[object]]::new()
    if ([string]::IsNullOrWhiteSpace($Text)) { return @() }
    foreach ($part in @($Text -split '[\r\n,;]+')) {
        $t = ConvertTo-SiteTestTarget $part
        if (-not $t) { continue }
        $key = [string]$t.Host
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $list.Add($t)
    }
    return $list.ToArray()
}

function Ensure-HostsInGeneralUserList {
    param([string[]]$Hosts)
    if (-not $script:Lists) { return }
    if (-not (Test-Path -LiteralPath $script:Lists)) {
        New-Item -ItemType Directory -Path $script:Lists -Force | Out-Null
    }
    $path = Join-Path $script:Lists 'list-general-user.txt'
    $current = [System.Collections.Generic.List[string]]::new()
    if (Test-Path -LiteralPath $path) {
        foreach ($item in (Read-ListEntries -Path $path -Dummy $script:DummyHost)) { $current.Add($item) }
    }
    $added = [System.Collections.Generic.List[string]]::new()
    foreach ($h in $Hosts) {
        if ([string]::IsNullOrWhiteSpace($h)) { continue }
        $exists = $false
        foreach ($item in $current) {
            if ([string]::Equals($item, $h, 'OrdinalIgnoreCase')) { $exists = $true; break }
        }
        if ($exists) { continue }
        $current.Add($h)
        $added.Add($h)
    }
    if ($added.Count -gt 0) {
        Save-ListEntries -Path $path -Entries $current.ToArray() -Dummy $script:DummyHost -KeepComment
        Add-Log ('В list-general-user.txt добавлено: ' + ($added.ToArray() -join ', ')) '#3DDC97'
        Refresh-SiteList
    }
    Invoke-LoadUserLists
}

function Add-SiteTestLog {
    param([string]$Message, [string]$Color = '#B5BAC1')
    Add-Log $Message $Color
    $script:SiteTestLogQueue.Enqueue([pscustomobject]@{ Message = $Message; Color = $Color; Time = (Get-Date) })
}

function Flush-SiteTestLogQueue {
    if (-not $script:SiteTestLog) { return }
    $item = $null
    $n = 0
    while ($script:SiteTestLogQueue.TryDequeue([ref]$item)) {
        $run = [Windows.Documents.Run]::new()
        $run.Text = '{0}  {1}' -f $item.Time.ToString('HH:mm:ss'), $item.Message
        $run.Tag = [string]$item.Color
        $run.Foreground = ConvertTo-Brush (Get-ThemedAccentColor ([string]$item.Color))
        $p = [Windows.Documents.Paragraph]::new()
        $p.Margin = [Windows.Thickness]::new(0)
        $p.Inlines.Add($run)
        $script:SiteTestLog.Document.Blocks.Add($p)
        $n++
    }
    if ($n -gt 0) {
        while ($script:SiteTestLog.Document.Blocks.Count -gt 500) {
            $script:SiteTestLog.Document.Blocks.Remove($script:SiteTestLog.Document.Blocks.FirstBlock)
        }
        $script:SiteTestLog.ScrollToEnd()
    }
}

function Update-SiteTestProgress {
    if (-not $script:LblSiteTestStatus -or -not $script:SiteTestSync) { return }
    $i = [int]$script:SiteTestSync.Index
    $n = [int]$script:SiteTestSync.Total
    $name = [string]$script:SiteTestSync.Name
    $stage = [string]$script:SiteTestSync.Stage
    if ($stage -eq 'done') { return }
    if ($n -gt 0 -and $i -gt 0) {
        $script:LblSiteTestStatus.Text = "Стратегия $i из $n · $name"
        if ($script:PrgSiteTest) {
            $script:PrgSiteTest.IsIndeterminate = $false
            $script:PrgSiteTest.Value = [Math]::Floor(100.0 * ($i - 1) / $n)
        }
    } else {
        $script:LblSiteTestStatus.Text = 'Запуск теста...'
        if ($script:PrgSiteTest) { $script:PrgSiteTest.IsIndeterminate = $true }
    }
}

function Clear-SiteTestLog {
    if (-not $script:SiteTestLog) { return }
    $script:SiteTestLog.Document = [Windows.Documents.FlowDocument]::new()
}

function Add-SiteTestSeedLine {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$Value
    )
    if (-not $Lines -or [string]::IsNullOrWhiteSpace($Value)) { return }
    $trim = $Value.Trim()
    foreach ($existing in $Lines) {
        if ([string]::Equals($existing, $trim, 'OrdinalIgnoreCase')) { return }
    }
    $Lines.Add($trim)
}

function Show-SiteTestWindow {
    param([string[]]$Seed)
    try {
        if (-not $script:SiteTestWindow) {
            $missingDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message 'Окно теста сайтов не создано. Перезапустите программу.'
            return
        }
        $lines = [System.Collections.Generic.List[string]]::new()
        if ($Seed) {
            foreach ($item in $Seed) { Add-SiteTestSeedLine $lines $item }
        }
        if ($lines.Count -eq 0 -and $script:TxtHost -and -not [string]::IsNullOrWhiteSpace($script:TxtHost.Text)) {
            Add-SiteTestSeedLine $lines ([string]$script:TxtHost.Text)
        }
        if ($lines.Count -eq 0 -and $script:LstSites -and $script:LstSites.SelectedItems) {
            foreach ($s in $script:LstSites.SelectedItems) {
                Add-SiteTestSeedLine $lines ([string]$s)
            }
        }
        if ($script:TxtSiteUrls -and -not $script:SiteTestBusy -and $lines.Count -gt 0) {
            if ([string]::IsNullOrWhiteSpace($script:TxtSiteUrls.Text)) {
                $script:TxtSiteUrls.Text = [string]::Join([Environment]::NewLine, $lines.ToArray())
            } else {
                $current = [System.Collections.Generic.List[string]]::new()
                foreach ($part in @($script:TxtSiteUrls.Text -split '[\r\n]+')) {
                    Add-SiteTestSeedLine $current $part
                }
                foreach ($item in $lines) { Add-SiteTestSeedLine $current $item }
                $script:TxtSiteUrls.Text = [string]::Join([Environment]::NewLine, $current.ToArray())
            }
        }
        Update-SiteTestHint
        $shown = [ZapretUiHost]::ShowSiteTest()
        if ($script:TxtSiteUrls -and -not $script:SiteTestBusy) { $focused = $script:TxtSiteUrls.Focus() }
    } catch {
        Add-Log "Окно теста сайтов: $($_.Exception.Message)" '#FF8A8A'
        $failDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message $_.Exception.Message
    }
}

function Update-SiteTestHint {
    if (-not $script:TxtSiteUrlsHint -or -not $script:TxtSiteUrls) { return }
    $has = -not [string]::IsNullOrWhiteSpace($script:TxtSiteUrls.Text)
    $script:TxtSiteUrlsHint.Visibility = if ($has) { 'Collapsed' } else { 'Visible' }
}

function Start-SiteStrategyTests {
    if ($script:SiteTestBusy -or $script:TestBusy -or $script:GuiOperationLock) {
        $busyDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message 'Сначала дождитесь окончания текущего теста.'
        return
    }
    if (-not $script:Root) {
        $needDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message 'Сначала подключите папку zapret.'
        return
    }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) {
        $curlDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message 'curl.exe не найден.'
        return
    }
    $targets = Parse-SiteTestTargets ([string]$script:TxtSiteUrls.Text)
    if ($targets.Count -eq 0) {
        $emptyDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message 'Введите URL или домен — по одному в строке.`nНапример: instagram.com'
        return
    }
    $names = @()
    if ($script:CmbStrategy) {
        foreach ($it in $script:CmbStrategy.Items) { $names += [string]$it }
    }
    if ($names.Count -eq 0) {
        foreach ($f in @(Get-StrategyBats $script:Root)) { $names += $f.Name }
    }
    if ($names.Count -eq 0) {
        $noDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message 'В подключённой папке нет стратегий для теста.'
        return
    }

    $warn = "Проверю $($targets.Count) сайт(ов) на $($names.Count) стратегиях.`nСлужба zapret будет временно остановлена и вернётся после теста.`nВо время проверки интернет может кратко переключаться."
    $ok = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'YesNo' -Message $warn
    if ($ok -ne 'Yes') { return }

    $hosts = @($targets | ForEach-Object { [string]$_.Host })
    try {
        Ensure-HostsInGeneralUserList $hosts
    } catch {
        Add-SiteTestLog "Список сайтов: $($_.Exception.Message)" '#E8C36A'
    }

    $snap = Get-ZapretRuntimeSnapshot
    try {
        Suspend-ZapretForSiteTest
    } catch {
        Restore-ZapretRuntimeSnapshot $snap
        $failDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message "Не удалось временно остановить zapret:`n$($_.Exception.Message)"
        return
    }

    $payload = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($t in $targets) {
        $payload.Add(@{ Name = [string]$t.Name; Url = [string]$t.Url })
    }

    $script:GuiOperationLock = $true
    $script:SiteTestBusy = $true
    $script:TestBusy = $true
    $script:SiteTestSnapshot = $snap
    if ($script:BtnSiteTestApplyBest) { $script:BtnSiteTestApplyBest.IsEnabled = $false }
    Set-TestUi $true
    Clear-SiteTestLog
    $script:LblSiteTestStatus.Text = 'Запуск теста...'
    if ($script:PrgSiteTest) { $script:PrgSiteTest.IsIndeterminate = $true; $script:PrgSiteTest.Value = 0 }

    $sync = [hashtable]::Synchronized(@{
        Cancel = $false; Done = $false; Cancelled = $false
        Index = 0; Total = $names.Count; Name = ''; Stage = 'test'
        Best = ''; BestOk = 0; Report = ''; Error = ''
    })
    $script:SiteTestSync = $sync
    Add-SiteTestLog ("Тест сайтов: {0} URL, {1} стратегий" -f $targets.Count, $names.Count) '#6EC6FF'

    $root = $script:Root
    $logQ = $script:LogQueue
    $uiQ = $script:SiteTestLogQueue
    $script:SiteTestRunspace = New-ZapretRunspace
    $ps = [powershell]::Create()
    $ps.Runspace = $script:SiteTestRunspace
    $nameList = [System.Collections.Generic.List[string]]::new()
    foreach ($n in $names) { $nameList.Add($n) }
    $sitePipeline = $ps.AddScript({
        param($Root, $Names, $Targets, $LogQueue, $UiQueue, $Sync)
        function QLog($msg, $color) {
            $item = [pscustomobject]@{ Message = $msg; Color = $color; Time = Get-Date }
            $LogQueue.Enqueue($item)
            $UiQueue.Enqueue($item)
        }
        function CheckUrl([string]$Url) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $ok = $false
            $code = '000'
            try {
                $raw = & curl.exe @('-s', '-o', 'NUL', '-w', '%{http_code}', '-m', '6', '--connect-timeout', '3', '--tlsv1.2', $Url) 2>&1 | Out-String
                $code = ($raw -replace '(?s).*?(\d{3})\s*$', '$1').Trim()
                if ($code -notmatch '^\d{3}$') { $code = '000' }
                $ok = ($code -ne '000')
            } catch { $ok = $false }
            return @{ Ok = $ok; Code = $code; Ms = [int]$sw.ElapsedMilliseconds }
        }
        $report = [System.Collections.Generic.List[string]]::new()
        $best = $null
        $bestOk = 0
        $i = 0
        try {
            foreach ($name in $Names) {
                $i++
                if ($Sync.Cancel) { QLog 'Тест сайтов прерван' '#E8C36A'; break }
                $Sync.Index = $i
                $Sync.Total = $Names.Count
                $Sync.Name = $name
                $bat = Join-Path $Root $name
                QLog ("[{0}/{1}] {2}" -f $i, $Names.Count, $name) '#E8C36A'
                $report.Add("Config: $name")
                Stop-OwnedWinws -Root $Root
                Start-Sleep -Milliseconds 250
                try {
                    $psi = New-Object Diagnostics.ProcessStartInfo
                    $psi.FileName = $bat
                    $psi.WorkingDirectory = $Root
                    $psi.UseShellExecute = $true
                    $psi.WindowStyle = 'Hidden'
                    $p = [Diagnostics.Process]::Start($psi)
                } catch {
                    QLog "  не удалось запустить: $($_.Exception.Message)" '#FF8A8A'
                    $report.Add('  START FAILED')
                    continue
                }
                if (-not (Wait-OwnedWinws -Root $Root -TimeoutMs 8000 -Sync $Sync)) {
                    QLog '  winws этой сборки не стартовал, стратегия пропущена' '#FF8A8A'
                    $report.Add('  START FAILED')
                    if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
                    continue
                }
                $okUrls = 0
                foreach ($t in $Targets) {
                    if ($Sync.Cancel) { break }
                    $res = CheckUrl ([string]$t.Url)
                    if ($res.Ok) {
                        $okUrls++
                        $line = "  $($t.Name)  OK · $($res.Ms) мс · HTTP $($res.Code)"
                        QLog $line '#3DDC97'
                    } else {
                        $line = "  $($t.Name)  нет ответа"
                        QLog $line '#FF8A8A'
                    }
                    $report.Add($line)
                }
                Stop-OwnedWinws -Root $Root
                Start-Sleep -Milliseconds 250
                if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
                $report.Add("  OPEN=$okUrls / $($Targets.Count)")
                $report.Add('')
                QLog "  итог ${name}: открылось $okUrls из $($Targets.Count)" '#6EC6FF'
                if ($okUrls -gt $bestOk) { $bestOk = $okUrls; $best = $name }
            }
        } catch {
            QLog "Тест сайтов остановился: $($_.Exception.Message)" '#FF8A8A'
            $Sync.Error = $_.Exception.Message
        } finally {
            Stop-OwnedWinws -Root $Root
            Start-Sleep -Milliseconds 250
            if ($Sync.Cancel) { $Sync.Cancelled = $true }
            if ($best -and $bestOk -gt 0) {
                QLog "Лучшая для этих сайтов: $best (открылось $bestOk)" '#3DDC97'
                $report.Add("Best strategy: $best")
                $Sync.Best = $best
                $Sync.BestOk = $bestOk
            } else {
                QLog 'Ни одна стратегия не открыла эти сайты' '#FF8A8A'
            }
            $Sync.Report = [string]::Join([Environment]::NewLine, $report)
            $Sync.Stage = 'done'
            $Sync.Done = $true
        }
    }).AddArgument($root).AddArgument($nameList).AddArgument($payload).AddArgument($logQ).AddArgument($uiQ).AddArgument($sync)
    $script:SiteTestPs = $ps
    $script:SiteTestHandle = $ps.BeginInvoke()
}

function Complete-SiteStrategyTests {
    if (-not $script:SiteTestSync -or -not $script:SiteTestSync.Done) { return }
    $best = [string]$script:SiteTestSync.Best
    $bestOk = [int]$script:SiteTestSync.BestOk
    $cancelled = [bool]$script:SiteTestSync.Cancelled
    $snap = $script:SiteTestSnapshot
    $text = [string]$script:SiteTestSync.Report
    try { $script:SiteTestPs.EndInvoke($script:SiteTestHandle) } catch { }
    try { $script:SiteTestPs.Dispose() } catch { }
    try { $script:SiteTestRunspace.Close(); $script:SiteTestRunspace.Dispose() } catch { }
    $script:SiteTestSync = $null
    $script:SiteTestPs = $null
    if ($script:PrgSiteTest) {
        $script:PrgSiteTest.IsIndeterminate = $false
        $script:PrgSiteTest.Value = 100
    }
    $saved = Save-TestReport $text
    if ($saved) { Add-SiteTestLog "Отчёт сохранён: $saved" '#8B9BB4' }

    $winner = $null
    if (-not $cancelled) { $winner = Select-BestStrategy @(@{ Name = $best; Ok = $bestOk }) }
    if ($script:BtnSiteTestApplyBest) { $script:BtnSiteTestApplyBest.IsEnabled = [bool]$winner }
    $script:SiteTestBestName = if ($winner) { $winner } else { '' }

    if (-not $winner) {
        if ($cancelled) {
            if ($script:LblSiteTestStatus) { $script:LblSiteTestStatus.Text = 'Тест прерван' }
        } elseif ($script:LblSiteTestStatus) {
            $script:LblSiteTestStatus.Text = 'Ни одна стратегия не открыла эти сайты'
        }
        try { Restore-ZapretRuntimeSnapshot $snap } catch { Add-SiteTestLog $_.Exception.Message '#FF8A8A' }
        Finish-GuiOperation
        Start-LiveHealthCheck -Force
        return
    }

    if ($script:LblSiteTestStatus) { $script:LblSiteTestStatus.Text = "Лучшая: $winner · открылось $bestOk" }
    $ask = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'YesNo' -Message "Лучшая стратегия для этих сайтов: $winner.`nОткрылось $bestOk.`n`nПоставить её службой zapret? Если нет — вернётся прежняя конфигурация."
    if ($ask -eq 'Yes') {
        try {
            $script:TestSnapshot = $snap
            Start-ZapretServiceInstall -StrategyName $winner -Nested
            Add-SiteTestLog "Ставлю службу: $winner" '#3DDC97'
            if ($script:BtnSiteTestApplyBest) { $script:BtnSiteTestApplyBest.IsEnabled = $false }
        } catch {
            Add-SiteTestLog "Не удалось поставить службу: $($_.Exception.Message)" '#FF8A8A'
            try { Restore-ZapretRuntimeSnapshot $snap } catch { }
            $errDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message $_.Exception.Message
            Finish-GuiOperation
        }
        return
    }
    try { Restore-ZapretRuntimeSnapshot $snap } catch { Add-SiteTestLog $_.Exception.Message '#FF8A8A' }
    Finish-GuiOperation
    Start-LiveHealthCheck -Force
}

function Stop-Watcher {
    try { $stopped = [ZapretUiHost]::StopPathWatch() } catch { }
    $script:Watcher = $null
}

function Start-Watcher {
    Stop-Watcher
    if (-not (Test-Path -LiteralPath $script:Root)) { return }
    try { $started = [ZapretUiHost]::StartPathWatch([string]$script:Root) } catch {
        Add-Log "Наблюдение за стратегиями: $($_.Exception.Message)" '#E8C36A'
        return
    }
    $script:Watcher = $true
}

function Set-ZapretRoot {
    param([string]$Path, [switch]$Silent)
    $Path = $Path.Trim().Trim('"')
    if (-not (Test-ZapretRoot $Path)) {
        throw "Это не папка zapret: нет service.bat, движка или стратегий.`n$Path"
    }
    $script:Root = [IO.Path]::GetFullPath($Path)
    $script:Lists = Join-Path $script:Root 'lists'
    $script:Bin = Join-Path $script:Root 'bin'
    $script:Utils = Join-Path $script:Root 'utils'
    $script:Version = Get-ZapretVersion $script:Root
    if ($script:TxtPath) { $script:TxtPath.Text = $script:Root }
    Invoke-LoadUserLists
    Refresh-Strategies
    Refresh-ListCombo
    Refresh-SiteList
    Refresh-Status
    Start-Watcher
    Save-SettingsSafe
    if (-not $Silent) {
        $n = @($script:CmbStrategy.Items).Count
        $ver = if ($script:Version) { "v$($script:Version)" } else { 'версия не определена' }
        Add-Log "Папка zapret: $script:Root ($ver, стратегий: $n)" '#6EC6FF'
    }
    $script:NextHealthCheckAt = [datetime]::MinValue
    Start-LiveHealthCheck -Force
}

function Test-ComboHasItem {
    param($Combo, [string]$Name)
    if (-not $Combo -or [string]::IsNullOrWhiteSpace($Name)) { return $false }
    foreach ($it in $Combo.Items) {
        if ([string]$it -eq $Name) { return $true }
    }
    return $false
}

function Refresh-Strategies {
    if (-not $script:CmbStrategy) { return }
    $prev = [string]$script:CmbStrategy.SelectedItem
    $script:StrategyRefreshSilent = $true
    try {
    $script:CmbStrategy.Items.Clear()
    $bats = @(Get-StrategyBats $script:Root)
    foreach ($b in $bats) { $script:CmbStrategy.Items.Add($b.Name) | Out-Null }
    if ($prev -and (Test-ComboHasItem $script:CmbStrategy $prev)) {
        $script:CmbStrategy.SelectedItem = $prev
    } elseif ($script:CmbStrategy.Items.Count -gt 0) {
        $cfg = Get-Settings
        if ($cfg -and $cfg.LastStrategy -and (Test-ComboHasItem $script:CmbStrategy $cfg.LastStrategy)) {
            $script:CmbStrategy.SelectedItem = $cfg.LastStrategy
        } else {
            $script:CmbStrategy.SelectedIndex = 0
        }
    }
    if ($script:LblStrategies) {
        $script:LblStrategies.Text = "Стратегии ($($bats.Count))"
    }
    } finally {
        $script:StrategyRefreshSilent = $false
    }
}

function Refresh-ListCombo {
    if (-not $script:CmbList) { return }
    $prev = $null
    $cur = Get-CurrentListInfo
    if ($cur) { $prev = $cur.Path }
    $script:CmbList.Items.Clear()
    $infos = @(Get-UserListInfos)
    foreach ($info in $infos) {
        $item = [Windows.Controls.ComboBoxItem]::new()
        $item.Content = $info.Display
        $item.Tag = $info
        $item.Foreground = $null
        $item.SetResourceReference([Windows.Controls.Control]::ForegroundProperty, 'Fg')
        $item.SetResourceReference([Windows.Controls.Control]::BackgroundProperty, 'CardBg')
        $script:CmbList.Items.Add($item) | Out-Null
        if ($prev -and [string]::Equals($prev, $info.Path, 'OrdinalIgnoreCase')) {
            $script:CmbList.SelectedItem = $item
        }
    }
    if ($script:CmbList.SelectedIndex -lt 0 -and $script:CmbList.Items.Count -gt 0) {
        $prefer = $null
        $cfg = Get-Settings
        if ($cfg -and $cfg.LastList) {
            foreach ($it in $script:CmbList.Items) {
                if ($it.Tag.Name -eq [string]$cfg.LastList) { $prefer = $it; break }
            }
        }
        foreach ($it in $script:CmbList.Items) {
            if (-not $prefer -and $it.Tag.Name -eq 'list-general-user.txt') { $prefer = $it; break }
        }
        $script:CmbList.SelectedItem = $(if ($prefer) { $prefer } else { $script:CmbList.Items[0] })
    }
}

function Refresh-SiteList {
    if (-not $script:LstSites) { return }
    $info = Get-CurrentListInfo
    $script:LstSites.Items.Clear()
    if (-not $info) {
        if ($script:LblCount) { $script:LblCount.Text = 'Нет пользовательских списков' }
        if ($script:LblListHint) { $script:LblListHint.Text = 'В этой сборке нет *-user.txt. Обновите zapret или создайте list-general-user.txt в lists.' }
        return
    }
    $dummy = if ($info.Kind -eq 'ip') { $script:DummyIp } else { $script:DummyHost }
    $items = Read-ListEntries -Path $info.Path -Dummy $dummy
    foreach ($item in $items) { $script:LstSites.Items.Add($item) | Out-Null }
    if ($items.Count -eq 0) {
        $emptyItem = [Windows.Controls.ListBoxItem]::new()
        $emptyItem.Content = 'Добавленных записей пока нет'
        $emptyItem.SetResourceReference([Windows.Controls.Control]::ForegroundProperty, 'MutedFg')
        $emptyItem.IsEnabled = $false
        $script:LstSites.Items.Add($emptyItem) | Out-Null
    }
    if ($script:LblCount) {
        $script:LblCount.Text = if ($items.Count -eq 0) { 'Список пуст' } else { "Записей: $($items.Count)" }
    }
    if ($script:LblListHint) {
        if ($info.Role -eq 'exclude' -and $info.Kind -eq 'host') {
            $script:LblListHint.Text = if ($info.Wired) {
                "Не трогать: эти домены zapret не режет. IPv4 всё равно нужен в ipset-exclude-user.txt, иначе сработает фильтр по IP."
            } else {
                "Файл $($info.Path) есть, но текущая стратегия его не читает."
            }
        } elseif ($info.Role -eq 'exclude' -and $info.Kind -eq 'ip') {
            $script:LblListHint.Text = if ($info.Wired) {
                "Не трогать по IP: desync не применяется к этим адресам, даже без имени сайта в TLS."
            } else {
                "Файл $($info.Path) есть, но текущая стратегия его не читает."
            }
        } elseif ($info.Wired) {
            $script:LblListHint.Text = "Читается файл $($info.Path). Текущая стратегия его использует."
        } else {
            $script:LblListHint.Text = "Читается файл $($info.Path), но выбранная стратегия его не подключает. Для обхода обычно нужен list-general-user.txt."
        }
    }
}

function Refresh-Status {
    if (-not $script:LblStatus) { return }
    $state = Get-ZapretState
    $enginePath = $null
    if ($script:Root) { try { $enginePath = Get-ZapretEnginePath $script:Root } catch { } }
    $script:HasEngine = [bool]$enginePath
    if ($script:BtnRefreshHealth) { $script:BtnRefreshHealth.IsEnabled = [bool]$enginePath }
    if ($script:BtnStart) {
        if (-not $script:Root -or -not $enginePath) {
            $script:BtnStart.Content = 'Установить zapret'
        } elseif ($state.ServiceInstalled -and -not (Test-ZapretServiceNeedsRepair)) {
            $script:BtnStart.Content = if ($state.ServiceRunning) { 'Перезапустить' } else { 'Запустить' }
        } else {
            $script:BtnStart.Content = 'Установить и настроить'
        }
    }
    if ($script:LblGuiVersion) {
        $script:LblGuiVersion.Text = "GUI $($script:GuiVersion)"
    }
    if ($script:LblZapretVer) {
        if ($script:Root -and $script:Version) {
            $script:LblZapretVer.Text = "zapret $($script:Version)"
        } elseif ($script:Root) {
            $script:LblZapretVer.Text = 'zapret (версия неизвестна)'
        } else {
            $script:LblZapretVer.Text = 'zapret не подключен'
        }
    }
    if ($state.Running) {
        $script:DotStatus.Fill = ConvertTo-ThemeBrush 'Success'
        $label = switch ($state.Mode) {
            'служба' { 'Запущен · служба' }
            'winws' { 'Запущен · winws' }
            'чужой winws' { 'Запущен · другой winws' }
            default { 'Запущен' }
        }
        if ($state.Strategy -and $state.ServiceRunning) { $label = "$label · $($state.Strategy)" }
        $script:LblStatus.Text = $label
        $script:LblStatus.Foreground = ConvertTo-ThemeBrush 'Fg'
    } elseif (-not $enginePath) {
        $script:DotStatus.Fill = ConvertTo-ThemeBrush 'MutedFg'
        $script:LblStatus.Text = if ($script:Root) { 'zapret не найден в выбранной папке' } else { 'zapret не установлен' }
        $script:LblStatus.Foreground = ConvertTo-ThemeBrush 'MutedFg'
    } elseif ($state.OtherWinws) {
        $script:DotStatus.Fill = ConvertTo-ThemeBrush 'Warn'
        $script:LblStatus.Text = 'Не запущен · рядом другой winws'
        $script:LblStatus.Foreground = ConvertTo-ThemeBrush 'Fg'
    } else {
        $script:DotStatus.Fill = ConvertTo-ThemeBrush 'Danger'
        $script:LblStatus.Text = 'Не запущен'
        $script:LblStatus.Foreground = ConvertTo-ThemeBrush 'Fg'
    }
    if ($script:LastRunning -ne $state.Running) {
        if ($null -ne $script:LastRunning) {
            if ($state.Running) { Add-Log "zapret запущен ($($state.Mode))" '#23A559' }
            else { Add-Log 'zapret остановлен' '#E8C36A' }
        } elseif ($state.Running) {
            Add-Log "Скан: zapret уже работает ($($state.Mode))" '#23A559'
        } else {
            Add-Log 'Скан: zapret сейчас не запущен' '#949BA4'
        }
        $script:LastRunning = $state.Running
    }
    if ($script:LblMode) {
        if ($state.ServiceInstalled) {
            $run = if ($state.ServiceRunning) { 'Служба работает' } else { 'Служба остановлена' }
            if ($state.Strategy) { $run = "$run · $($state.Strategy)" }
            $script:LblMode.Text = $run
        } else {
            $script:LblMode.Text = if ($state.Running) { 'Запущен вручную' } else { 'Служба не установлена' }
        }
    }
}

function Add-CurrentHost {
    $raw = [string]$script:TxtHost.Text
    $info = Get-CurrentListInfo
    if (-not $info) { throw 'Нет пользовательского списка в этой сборке zapret.' }
    $added = $null
    if ($info.Kind -eq 'ip') {
        $null = Add-IpEntry -Raw $raw -Path $info.Path
        $added = ConvertTo-HostName $raw
        if (-not $added) { $added = $raw.Trim() }
    } else {
        Add-HostEntry -Raw $raw -Info $info
        $added = ConvertTo-HostName $raw
    }
    $script:TxtHost.Clear()
    Refresh-SiteList
    Restart-ZapretIfNeeded
    return $added
}

function Add-HostEntry {
    param([string]$Raw, $Info)
    $hostName = ConvertTo-HostName $Raw
    if (-not $hostName) { throw 'Введите домен или ссылку: instagram.com или https://x.com/home' }
    if ($Info.Role -ne 'exclude') {
        $excludeFiles = @(Get-ChildItem -LiteralPath $script:Lists -Filter '*exclude*.txt' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        if (Test-HostInFiles -HostName $hostName -Files $excludeFiles) {
            throw "Домен $hostName в исключениях — обход на него не действует. Уберите его из exclude-списка, если уверены."
        }
    }
    $dummy = $script:DummyHost
    $current = [System.Collections.Generic.List[string]]::new()
    foreach ($item in (Read-ListEntries -Path $Info.Path -Dummy $dummy)) { $current.Add($item) }
    if ($current | Where-Object { $_.ToLowerInvariant() -eq $hostName }) { throw "Уже есть: $hostName" }
    $current.Add($hostName)
    Save-ListEntries -Path $Info.Path -Entries $current.ToArray() -Dummy $dummy -KeepComment:($Info.Role -ne 'exclude')
    Add-Log "Добавлен $hostName → $($Info.Name)" '#3DDC97'
    if (-not $Info.Wired) {
        Add-Log 'Внимание: текущая стратегия этот файл не читает. Выберите list-general-user.txt или другую стратегию.' '#E8C36A'
    }
}

function Add-IpEntry {
    param([string]$Raw, [string]$Path, [switch]$Quiet)
    $value = $Raw.Trim()
    $ips = [System.Collections.Generic.List[string]]::new()
    if ($value -match '^(\d{1,3}(?:\.\d{1,3}){3})(?:/\d{1,2})?$') {
        $ips.Add("$($Matches[1])/32")
    } else {
        $hostName = ConvertTo-HostName $value
        if (-not $hostName) { throw 'Для IP-списка нужен домен или IPv4.' }
        $addrs = [Net.Dns]::GetHostAddresses($hostName)
        foreach ($a in $addrs) {
            if ($a.AddressFamily -eq 'InterNetwork') { $ips.Add($a.IPAddressToString + '/32') }
        }
        if ($ips.Count -eq 0) { throw "Нет IPv4 у $hostName" }
    }
    $current = [System.Collections.Generic.List[string]]::new()
    foreach ($item in (Read-ListEntries -Path $Path -Dummy $script:DummyIp)) { $current.Add($item) }
    $added = @()
    foreach ($ip in $ips) {
        if ($ip -eq $script:DummyIp) { continue }
        if ($current -contains $ip) { continue }
        $current.Add($ip)
        $added += $ip
    }
    if ($added.Count -eq 0) { throw 'Эти IP уже в списке.' }
    Save-ListEntries -Path $Path -Entries $current.ToArray() -Dummy $script:DummyIp
    if (-not $Quiet) { Add-Log ("IP: " + ($added -join ', ')) '#3DDC97' }
    return $added
}

function Remove-HostFromListFile {
    param([string]$Path, [string]$HostName, [string]$Dummy, [switch]$KeepComment)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    $current = @(Read-ListEntries -Path $Path -Dummy $Dummy)
    $remain = @($current | Where-Object { -not [string]::Equals($_, $HostName, 'OrdinalIgnoreCase') })
    if ($remain.Count -eq $current.Count) { return $false }
    Save-ListEntries -Path $Path -Entries $remain -Dummy $Dummy -KeepComment:$KeepComment
    return $true
}

function Add-ExcludeHost {
    param([string]$Raw)
    if (-not $script:Lists) { throw 'Папка zapret не подключена.' }
    $hostName = ConvertTo-HostName $Raw
    if (-not $hostName) { throw 'Введите домен, который открывается без VPN: manaro.ru или https://manaro.ru/' }
    if (-not (Test-Path -LiteralPath $script:Lists)) {
        New-Item -ItemType Directory -Path $script:Lists -Force | Out-Null
    }

    $excludePath = Join-Path $script:Lists 'list-exclude-user.txt'
    $ipPath = Join-Path $script:Lists 'ipset-exclude-user.txt'
    if (-not (Test-Path -LiteralPath $excludePath)) {
        Save-ListEntries -Path $excludePath -Entries @() -Dummy $script:DummyHost
    }
    if (-not (Test-Path -LiteralPath $ipPath)) {
        Save-ListEntries -Path $ipPath -Entries @() -Dummy $script:DummyIp
    }

    $current = [System.Collections.Generic.List[string]]::new()
    foreach ($item in (Read-ListEntries -Path $excludePath -Dummy $script:DummyHost)) { $current.Add($item) }
    $already = $false
    foreach ($item in $current) {
        if ([string]::Equals($item, $hostName, 'OrdinalIgnoreCase')) { $already = $true; break }
    }
    if (-not $already) {
        $current.Add($hostName)
        Save-ListEntries -Path $excludePath -Entries $current.ToArray() -Dummy $script:DummyHost
        Add-Log "Не трогать: $hostName → list-exclude-user.txt" '#3DDC97'
    } else {
        Add-Log "Домен $hostName уже в исключениях DPI" '#8B9BB4'
    }

    foreach ($name in @('list-general-user.txt', 'list-google-user.txt')) {
        $bypassPath = Join-Path $script:Lists $name
        if (Remove-HostFromListFile -Path $bypassPath -HostName $hostName -Dummy $script:DummyHost -KeepComment) {
            Add-Log "Убран из обхода ($name): $hostName" '#E8C36A'
        }
    }

    try {
        Add-IpEntry -Raw $hostName -Path $ipPath -Quiet | Out-Null
        Add-Log "IPv4 $hostName → ipset-exclude-user.txt (без подделки пакетов по IP)" '#3DDC97'
    } catch {
        if ($_.Exception.Message -match 'уже') {
            Add-Log "IPv4 $hostName уже в ipset-exclude-user.txt" '#8B9BB4'
        } else {
            Add-Log "IP для $hostName не добавлены: $($_.Exception.Message)" '#E8C36A'
        }
    }

    Invoke-LoadUserLists
    Refresh-SiteList
    Restart-ZapretIfNeeded
    return $hostName
}

function Add-CurrentHostAsExclude {
    $raw = [string]$script:TxtHost.Text
    $added = Add-ExcludeHost $raw
    $script:TxtHost.Clear()
    return $added
}

function Remove-SelectedEntry {
    $info = Get-CurrentListInfo
    if (-not $info) { return }
    $selected = [System.Collections.Generic.List[string]]::new()
    if ($script:LstSites -and $script:LstSites.SelectedItems) {
        foreach ($s in $script:LstSites.SelectedItems) {
            $v = [string]$s
            if (-not [string]::IsNullOrWhiteSpace($v)) { $selected.Add($v) }
        }
    }
    if ($selected.Count -eq 0) { return }
    $dummy = if ($info.Kind -eq 'ip') { $script:DummyIp } else { $script:DummyHost }
    $current = @(Read-ListEntries -Path $info.Path -Dummy $dummy)
    $drop = @{}
    foreach ($s in $selected) { $drop[[string]$s] = $true }
    $remain = @($current | Where-Object { -not $drop.ContainsKey($_) })
    Save-ListEntries -Path $info.Path -Entries $remain -Dummy $dummy -KeepComment:($info.Kind -ne 'ip' -and $info.Role -ne 'exclude')
    Add-Log ('Удалено: ' + ($selected -join ', ')) '#E8C36A'
    Refresh-SiteList
    Restart-ZapretIfNeeded
}

function Open-LatestReport {
    $dir = Join-Path $script:Utils 'test results'
    if (-not (Test-Path -LiteralPath $dir)) { Add-Log 'Папка test results ещё не создана' '#E8C36A'; return }
    $file = Get-ChildItem -LiteralPath $dir -File -Filter '*.txt' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $file) { Add-Log 'Отчётов пока нет' '#E8C36A'; return }
    Add-Log "Отчёт: $($file.FullName)" '#6EC6FF'
    foreach ($line in [IO.File]::ReadAllLines($file.FullName)) {
        $color = '#A9B8C9'
        if ($line -match 'ERROR|FAIL|BLOCKED') { $color = '#FF8A8A' }
        elseif ($line -match 'Best strategy|HTTP:OK' -and $line -notmatch 'ERROR') { $color = '#3DDC97' }
        elseif ($line -match '^Config:') { $color = '#E8C36A' }
        Add-Log $line $color
    }
}

function Find-OfficialTest {
    $candidates = @(
        (Join-Path $script:Utils 'test zapret.ps1')
        (Join-Path $script:Utils 'test.ps1')
        (Join-Path $script:Root 'blockcheck.bat')
        (Join-Path $script:Root 'blockcheck.cmd')
    )
    Get-ChildItem -LiteralPath $script:Utils -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match 'test' -and $_.Extension -in '.ps1', '.bat', '.cmd' } |
        ForEach-Object { $candidates += $_.FullName }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

$xamlCommon = @'
    <SolidColorBrush x:Key="Bg" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="Sidebar" Color="#F3F5F8"/>
    <SolidColorBrush x:Key="CardBg" Color="#F8F8FA"/>
    <SolidColorBrush x:Key="FieldBg" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="FieldBorder" Color="#D5D7DE"/>
    <SolidColorBrush x:Key="Fg" Color="#101114"/>
    <SolidColorBrush x:Key="MutedFg" Color="#747986"/>
    <SolidColorBrush x:Key="Border" Color="#D5D7DE"/>
    <SolidColorBrush x:Key="Hover" Color="#ECEEF2"/>
    <SolidColorBrush x:Key="Selected" Color="#E8F3FF"/>
    <SolidColorBrush x:Key="Accent" Color="#0878F9"/>
    <SolidColorBrush x:Key="AccentHover" Color="#066BE0"/>
    <SolidColorBrush x:Key="AccentFg" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="AccentText" Color="#0B63D6"/>
    <SolidColorBrush x:Key="LogoBg" Color="#0878F9"/>
    <SolidColorBrush x:Key="LogoFg" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="Danger" Color="#DC2626"/>
    <SolidColorBrush x:Key="DangerBg" Color="#FEF2F2"/>
    <SolidColorBrush x:Key="DangerFg" Color="#B91C1C"/>
    <SolidColorBrush x:Key="DangerBorder" Color="#FECACA"/>
    <SolidColorBrush x:Key="Warn" Color="#D97706"/>
    <SolidColorBrush x:Key="WarnBg" Color="#FFFBEB"/>
    <SolidColorBrush x:Key="WarnFg" Color="#92400E"/>
    <SolidColorBrush x:Key="WarnBorder" Color="#FDE68A"/>
    <SolidColorBrush x:Key="Success" Color="#16A34A"/>
    <SolidColorBrush x:Key="Scrim" Color="#D9FFFFFF"/>
    <SolidColorBrush x:Key="Chip" Color="#EEF2F6"/>

    <Style x:Key="ButtonFocus" TargetType="Control">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Control">
            <Border BorderBrush="{DynamicResource Accent}" BorderThickness="2" CornerRadius="9"/>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="IconPath" TargetType="Path">
      <Setter Property="Width" Value="18"/>
      <Setter Property="Height" Value="18"/>
      <Setter Property="Stretch" Value="Uniform"/>
      <Setter Property="StrokeThickness" Value="1.8"/>
      <Setter Property="StrokeStartLineCap" Value="Round"/>
      <Setter Property="StrokeEndLineCap" Value="Round"/>
      <Setter Property="StrokeLineJoin" Value="Round"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Control}}"/>
    </Style>

    <Style x:Key="IconPathFill" TargetType="Path">
      <Setter Property="Width" Value="16"/>
      <Setter Property="Height" Value="16"/>
      <Setter Property="Stretch" Value="Uniform"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Fill" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Control}}"/>
    </Style>

    <Style x:Key="BaseButton" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderBrush" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="12,6"/>
      <Setter Property="MinHeight" Value="32"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource ButtonFocus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Surface" Background="{TemplateBinding Background}" CornerRadius="9"
                    BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                    Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center" RecognizesAccessKey="True"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Surface" Property="Opacity" Value="0.86"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Surface" Property="Opacity" Value="0.72"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Surface" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Btn" TargetType="Button" BasedOn="{StaticResource BaseButton}">
      <Setter Property="Background" Value="{DynamicResource CardBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
    </Style>

    <Style x:Key="BtnAccent" TargetType="Button" BasedOn="{StaticResource BaseButton}">
      <Setter Property="Background" Value="{DynamicResource Accent}"/>
      <Setter Property="Foreground" Value="{DynamicResource AccentFg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Accent}"/>
    </Style>

    <Style x:Key="BtnBlurple" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Foreground" Value="{DynamicResource AccentText}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
    </Style>

    <Style x:Key="BtnDanger" TargetType="Button" BasedOn="{StaticResource BaseButton}">
      <Setter Property="Background" Value="{DynamicResource DangerBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource DangerFg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource DangerBorder}"/>
    </Style>

    <Style x:Key="BtnWarn" TargetType="Button" BasedOn="{StaticResource BaseButton}">
      <Setter Property="Background" Value="{DynamicResource WarnBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource WarnFg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource WarnBorder}"/>
    </Style>

    <Style x:Key="NavButton" TargetType="Button" BasedOn="{StaticResource BaseButton}">
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="MinHeight" Value="36"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="Normal"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Surface" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Surface" Property="Background" Value="{DynamicResource Hover}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="NavButtonActive" TargetType="Button" BasedOn="{StaticResource BaseButton}">
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="MinHeight" Value="36"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Background" Value="{DynamicResource Accent}"/>
      <Setter Property="Foreground" Value="{DynamicResource AccentFg}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Surface" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Surface" Property="Background" Value="{DynamicResource AccentHover}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="WindowButton" TargetType="Button" BasedOn="{StaticResource BaseButton}">
      <Setter Property="Width" Value="30"/>
      <Setter Property="Height" Value="26"/>
      <Setter Property="MinHeight" Value="26"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Surface" Background="{TemplateBinding Background}" CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Surface" Property="Background" Value="{DynamicResource Hover}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="CaptionButton" TargetType="Button" BasedOn="{StaticResource WindowButton}"/>

    <Style x:Key="ThemeButton" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{DynamicResource MutedFg}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Width" Value="30"/>
      <Setter Property="Height" Value="26"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource ButtonFocus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="Surface" Background="{TemplateBinding Background}" CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Surface" Property="Background" Value="{DynamicResource Hover}"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Surface" Property="Background" Value="{DynamicResource Bg}"/>
                <Setter Property="Foreground" Value="{DynamicResource Accent}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource CardBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="12"/>
      <Setter Property="Padding" Value="14"/>
    </Style>

    <Style x:Key="Field" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource FieldBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource FieldBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="8"/>
      <Setter Property="MinHeight" Value="32"/>
    </Style>

    <Style x:Key="Heading" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="FontSize" Value="20"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>

    <Style x:Key="SectionTitle" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>

    <Style x:Key="Section" TargetType="TextBlock" BasedOn="{StaticResource SectionTitle}"/>

    <Style x:Key="Muted" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{DynamicResource MutedFg}"/>
      <Setter Property="FontSize" Value="12"/>
    </Style>

    <Style x:Key="CardTitle" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>

    <Style TargetType="TextBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="8,6"/>
      <Setter Property="CaretBrush" Value="{DynamicResource Fg}"/>
      <Setter Property="FontSize" Value="13"/>
    </Style>

    <Style TargetType="RichTextBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="BorderThickness" Value="0"/>
    </Style>

    <Style TargetType="Label">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
    </Style>

    <ControlTemplate x:Key="ComboToggle" TargetType="ToggleButton">
      <Border x:Name="Chrome" Background="{DynamicResource FieldBg}" BorderBrush="{DynamicResource FieldBorder}"
              BorderThickness="1" CornerRadius="8" MinHeight="32">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="30"/>
          </Grid.ColumnDefinitions>
          <Path Grid.Column="1" Stroke="{DynamicResource MutedFg}" StrokeThickness="1.8" StrokeStartLineCap="Round"
                StrokeEndLineCap="Round" HorizontalAlignment="Center" VerticalAlignment="Center"
                Data="M7 10 L12 15 L17 10" Width="18" Height="18" Stretch="Uniform"/>
        </Grid>
      </Border>
    </ControlTemplate>

    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{DynamicResource Hover}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Foreground" Value="{DynamicResource MutedFg}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBox">
      <Setter Property="Padding" Value="8,5"/>
      <Setter Property="Margin" Value="0,0,0,6"/>
      <Setter Property="Background" Value="{DynamicResource FieldBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="SnapsToDevicePixels" Value="True"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="ScrollViewer.VerticalScrollBarVisibility" Value="Auto"/>
      <Setter Property="MaxDropDownHeight" Value="280"/>
      <Setter Property="MinHeight" Value="32"/>
      <Setter Property="OverridesDefaultStyle" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton x:Name="ToggleButton" Focusable="False" ClickMode="Press"
                            HorizontalAlignment="Stretch" VerticalAlignment="Stretch"
                            Template="{StaticResource ComboToggle}"
                            IsChecked="{Binding Path=IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
              <ContentPresenter x:Name="ContentSite" IsHitTestVisible="False" Margin="11,6,30,6"
                                VerticalAlignment="Center" HorizontalAlignment="Left"
                                Content="{TemplateBinding SelectionBoxItem}"
                                ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}"/>
              <Popup x:Name="PART_Popup" Placement="Bottom" AllowsTransparency="True" Focusable="False"
                     PopupAnimation="Slide" IsOpen="{TemplateBinding IsDropDownOpen}">
                <Border MinWidth="{TemplateBinding ActualWidth}" MaxHeight="{TemplateBinding MaxDropDownHeight}"
                        Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource Border}"
                        BorderThickness="1" CornerRadius="10" Padding="4">
                  <ScrollViewer SnapsToDevicePixels="True">
                    <ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/>
                  </ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBox">
            <Border Background="{TemplateBinding Background}" CornerRadius="8" Padding="2">
              <ScrollViewer Focusable="False">
                <ItemsPresenter/>
              </ScrollViewer>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Padding" Value="9,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{DynamicResource Hover}"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{DynamicResource Selected}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="FontSize" Value="13"/>
    </Style>

    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="{DynamicResource MutedFg}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource ButtonFocus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="TabSurface" CornerRadius="8" Padding="14,7" Background="Transparent" Margin="0,0,4,0">
              <ContentPresenter ContentSource="Header" RecognizesAccessKey="True"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="TabSurface" Property="Background" Value="{DynamicResource Hover}"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="TabSurface" Property="Background" Value="{DynamicResource Accent}"/>
                <Setter Property="Foreground" Value="{DynamicResource AccentFg}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
'@

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ПРОРЫВ" Width="760" Height="500" MinWidth="680" MinHeight="430"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResize"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        Background="{DynamicResource Bg}" Foreground="{DynamicResource Fg}"
        FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <!-- common styles -->
  </Window.Resources>
  <Border BorderBrush="{DynamicResource Border}" BorderThickness="1">
    <Grid>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="188"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>

      <Border Grid.Column="0" Background="{DynamicResource Sidebar}"
              BorderBrush="{DynamicResource Border}" BorderThickness="0,0,1,0">
        <DockPanel Margin="8,14,8,10">
          <StackPanel DockPanel.Dock="Top">
            <StackPanel Orientation="Horizontal" Margin="10,0,0,0">
              <Border Width="30" Height="30" CornerRadius="8" Background="{DynamicResource LogoBg}">
                <Grid>
                  <Image x:Name="ImgBrand" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality" Visibility="Collapsed"/>
                  <TextBlock x:Name="BrandFallback" Text="П" Foreground="{DynamicResource LogoFg}" FontWeight="Bold" FontSize="16"
                             HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Grid>
              </Border>
              <TextBlock Text="ПРОРЫВ" FontSize="14" FontWeight="SemiBold" VerticalAlignment="Center"
                         Margin="9,0,0,0" Foreground="{DynamicResource Fg}"/>
            </StackPanel>
            <StackPanel Margin="0,18,0,0">
              <Button x:Name="BtnNavHome" Style="{StaticResource NavButtonActive}" Margin="0,0,0,2"
                      ToolTip="Главная" AutomationProperties.Name="Главная">
                <StackPanel Orientation="Horizontal">
                  <Path Style="{StaticResource IconPath}" Width="16" Height="16" Margin="0,0,9,0"
                        Data="M3 10.5 L12 3 L21 10.5 V21 H15 V14 H9 V21 H3 Z"/>
                  <TextBlock Text="Главная" VerticalAlignment="Center"/>
                </StackPanel>
              </Button>
              <Button x:Name="BtnSettings" Style="{StaticResource NavButton}" Margin="0,0,0,2"
                      ToolTip="Настройки" AutomationProperties.Name="Настройки">
                <StackPanel Orientation="Horizontal">
                  <Path Style="{StaticResource IconPath}" Width="16" Height="16" Margin="0,0,9,0"
                        Data="M12 15.2 A3.2 3.2 0 1 0 12 8.8 A3.2 3.2 0 1 0 12 15.2 Z M12 2 V5 M12 19 V22 M2 12 H5 M19 12 H22 M4.9 4.9 L7 7 M17 17 L19.1 19.1 M19.1 4.9 L17 7 M7 17 L4.9 19.1"/>
                  <TextBlock Text="Настройки" VerticalAlignment="Center"/>
                </StackPanel>
              </Button>
              <Button x:Name="BtnAbout" Style="{StaticResource NavButton}" Margin="0,0,0,2"
                      ToolTip="О программе" AutomationProperties.Name="О программе">
                <StackPanel Orientation="Horizontal">
                  <Path Style="{StaticResource IconPath}" Width="16" Height="16" Margin="0,0,9,0"
                        Data="M12 22 A10 10 0 1 0 12 2 A10 10 0 1 0 12 22 Z M12 11 V16.5 M12 7.4 V8"/>
                  <TextBlock Text="О программе" VerticalAlignment="Center"/>
                </StackPanel>
              </Button>
            </StackPanel>
          </StackPanel>
        </DockPanel>
      </Border>

      <Grid Grid.Column="1">
        <Grid.RowDefinitions>
          <RowDefinition Height="50"/>
          <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <Border Grid.Row="0" Background="{DynamicResource Bg}"
                BorderBrush="{DynamicResource Border}" BorderThickness="0,0,0,1">
          <DockPanel Margin="14,0,8,0" LastChildFill="False">
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
              <Border Background="{DynamicResource Sidebar}" CornerRadius="8" Padding="2" Margin="0,0,8,0">
                <StackPanel Orientation="Horizontal">
                  <RadioButton x:Name="BtnThemeLight" Style="{StaticResource ThemeButton}" GroupName="MainTheme"
                               ToolTip="Светлая тема" AutomationProperties.Name="Светлая тема">
                    <Path Style="{StaticResource IconPath}" Width="15" Height="15"
                          Data="M12 16.5 A4.5 4.5 0 1 0 12 7.5 A4.5 4.5 0 1 0 12 16.5 Z M12 2 V4 M12 20 V22 M2 12 H4 M20 12 H22 M5 5 L6.5 6.5 M17.5 17.5 L19 19 M19 5 L17.5 6.5 M6.5 17.5 L5 19"/>
                  </RadioButton>
                  <RadioButton x:Name="BtnThemeDark" Style="{StaticResource ThemeButton}" GroupName="MainTheme"
                               ToolTip="Тёмная тема" AutomationProperties.Name="Тёмная тема">
                    <Path Style="{StaticResource IconPath}" Width="15" Height="15"
                          Data="M20.5 14.5 A9 9 0 0 1 9.5 3.5 A9 9 0 1 0 20.5 14.5 Z"/>
                  </RadioButton>
                </StackPanel>
              </Border>
              <Button x:Name="BtnBugReport" Style="{StaticResource WindowButton}" ToolTip="Сообщить об ошибке"
                      AutomationProperties.Name="Сообщить об ошибке">
                <Path x:Name="IcoBug" Style="{StaticResource IconPath}" Width="15" Height="15"
                      Data="M9 8 A3 3 0 0 1 15 8 M8 12 H16 M8 16 H16 M12 8 V20 M7.5 10 L5 8.5 M16.5 10 L19 8.5 M7.5 14 L5 15 M16.5 14 L19 15"/>
              </Button>
              <Border Width="1" Height="18" Background="{DynamicResource Border}" Margin="6,0"/>
              <Button x:Name="BtnMinimizeMain" Style="{StaticResource WindowButton}" ToolTip="Свернуть" AutomationProperties.Name="Свернуть">
                <Path Style="{StaticResource IconPath}" Width="13" Height="13" Data="M5 12 H19"/>
              </Button>
              <Button x:Name="BtnMaximizeMain" Style="{StaticResource WindowButton}" ToolTip="Развернуть" AutomationProperties.Name="Развернуть">
                <Path Style="{StaticResource IconPath}" Width="12" Height="12" Data="M6 6 H18 V18 H6 Z"/>
              </Button>
              <Button x:Name="BtnCloseMain" Style="{StaticResource WindowButton}" ToolTip="Закрыть окно"
                      Foreground="{DynamicResource Danger}" AutomationProperties.Name="Закрыть окно">
                <Path Style="{StaticResource IconPath}" Width="13" Height="13" Data="M6 6 L18 18 M18 6 L6 18"/>
              </Button>
            </StackPanel>
            <Border x:Name="DragMain" Background="Transparent"/>
          </DockPanel>
        </Border>

        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
          <StackPanel Margin="16,14,16,14">
            <TextBlock Text="Главная" Style="{StaticResource Heading}"/>

            <Border Style="{StaticResource Card}" Padding="14,12" Margin="0,12,0,0">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <Border Width="38" Height="38" CornerRadius="11" Background="{DynamicResource Chip}" VerticalAlignment="Center">
                  <Ellipse x:Name="DotStatus" Width="12" Height="12" Fill="{DynamicResource MutedFg}"/>
                </Border>
                <StackPanel Grid.Column="1" Margin="12,0,12,0" VerticalAlignment="Center">
                  <TextBlock x:Name="LblStatus" Text="Проверяю состояние…" FontSize="17" FontWeight="SemiBold"
                             Foreground="{DynamicResource Fg}" TextTrimming="CharacterEllipsis"/>
                  <StackPanel Orientation="Horizontal" Margin="0,3,0,0">
                    <TextBlock x:Name="LblGuiVersion" Text="GUI" Style="{StaticResource Muted}"/>
                    <TextBlock Text="  ·  " Style="{StaticResource Muted}"/>
                    <TextBlock x:Name="LblZapretVer" Text="zapret —" Style="{StaticResource Muted}"/>
                  </StackPanel>
                </StackPanel>
                <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                  <Button x:Name="BtnStop" Content="Остановить" Style="{StaticResource Btn}"
                          MinHeight="34" Padding="14,7" Margin="0,0,7,0"/>
                  <Button x:Name="BtnStart" Content="Запустить" Style="{StaticResource BtnAccent}"
                          MinHeight="34" Padding="16,7"/>
                </StackPanel>
              </Grid>
            </Border>

            <Border x:Name="PnlUpdate" Visibility="Collapsed" Style="{StaticResource Card}"
                    Background="{DynamicResource WarnBg}" BorderBrush="{DynamicResource WarnBorder}"
                    Padding="12,9" Margin="0,8,0,0">
              <DockPanel>
                <Button x:Name="BtnRelease" DockPanel.Dock="Right" Content="Релиз" Style="{StaticResource Btn}"
                        Foreground="{DynamicResource WarnFg}" BorderBrush="{DynamicResource WarnBorder}"
                        Margin="8,0,0,0" Padding="12,5"/>
                <TextBlock x:Name="LblUpdate" TextWrapping="Wrap" Foreground="{DynamicResource WarnFg}" VerticalAlignment="Center"/>
              </DockPanel>
            </Border>

            <DockPanel Margin="1,16,1,8">
              <Button x:Name="BtnRefreshHealth" DockPanel.Dock="Right" Content="Проверить" Style="{StaticResource Btn}"
                      MinHeight="28" Padding="11,4" ToolTip="Проверить доступность сейчас"/>
              <TextBlock Text="Доступность" Style="{StaticResource SectionTitle}" VerticalAlignment="Center"/>
            </DockPanel>

            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="8"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition x:Name="ColHealthCustomGap" Width="0"/>
                <ColumnDefinition x:Name="ColHealthCustom" Width="0"/>
              </Grid.ColumnDefinitions>
              <Border x:Name="CardDiscord" Grid.Column="0" Style="{StaticResource Card}" Padding="12,10">
                <DockPanel>
                  <DockPanel DockPanel.Dock="Top" Margin="0,0,0,7" MinHeight="22">
                    <TextBlock x:Name="LblDiscordSummary" DockPanel.Dock="Right" Style="{StaticResource Muted}"
                               Margin="4,0,0,0" VerticalAlignment="Center"/>
                    <Image x:Name="ImgDiscordMark" DockPanel.Dock="Left" Width="22" Height="22" Margin="0,0,7,0"
                           Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality" Visibility="Collapsed"/>
                    <Ellipse x:Name="DotDiscord" DockPanel.Dock="Left" Width="8" Height="8" Fill="#5865F2"
                             VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <TextBlock Text="Discord" Style="{StaticResource CardTitle}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                  </DockPanel>
                  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="0,0,2,0">
                    <StackPanel x:Name="PnlDiscord"/>
                  </ScrollViewer>
                </DockPanel>
              </Border>
              <Border x:Name="CardYoutube" Grid.Column="2" Style="{StaticResource Card}" Padding="12,10">
                <DockPanel>
                  <DockPanel DockPanel.Dock="Top" Margin="0,0,0,7" MinHeight="22">
                    <TextBlock x:Name="LblYoutubeSummary" DockPanel.Dock="Right" Style="{StaticResource Muted}"
                               Margin="4,0,0,0" VerticalAlignment="Center"/>
                    <Image x:Name="ImgYoutubeMark" DockPanel.Dock="Left" Width="22" Height="22" Margin="0,0,7,0"
                           Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality" Visibility="Collapsed"/>
                    <Ellipse x:Name="DotYoutube" DockPanel.Dock="Left" Width="8" Height="8" Fill="#EF4444"
                             VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <TextBlock Text="YouTube" Style="{StaticResource CardTitle}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                  </DockPanel>
                  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="0,0,2,0">
                    <StackPanel x:Name="PnlYoutube"/>
                  </ScrollViewer>
                </DockPanel>
              </Border>
              <Border x:Name="CardCustom" Grid.Column="4" Style="{StaticResource Card}" Padding="12,10" Visibility="Collapsed">
                <DockPanel>
                  <DockPanel DockPanel.Dock="Top" Margin="0,0,0,7" MinHeight="22">
                    <TextBlock x:Name="LblCustomSummary" DockPanel.Dock="Right" Style="{StaticResource Muted}"
                               Margin="4,0,0,0" VerticalAlignment="Center"/>
                    <Ellipse DockPanel.Dock="Left" Width="8" Height="8" Fill="{DynamicResource Warn}"
                             VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <TextBlock Text="Мои адреса" Style="{StaticResource CardTitle}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                  </DockPanel>
                  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="0,0,2,0">
                    <StackPanel x:Name="PnlCustom"/>
                  </ScrollViewer>
                </DockPanel>
              </Border>
            </Grid>

            <Border x:Name="PnlSiteBar" Style="{StaticResource Card}" Padding="12,10" Margin="0,10,0,0" Visibility="Collapsed">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="7"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="7"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="7"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <Border Style="{StaticResource Field}">
                  <Grid>
                    <TextBlock x:Name="TxtHostHint" Text="не открывается — Добавить; тормозит без VPN — Не трогать"
                               Foreground="{DynamicResource MutedFg}" VerticalAlignment="Center" Margin="10,0,0,0" IsHitTestVisible="False"/>
                    <TextBox x:Name="TxtHost" Background="Transparent" VerticalContentAlignment="Center"
                             ToolTip="Добавить сайт — в обход DPI. Не трогать — не подделывать пакеты рабочего сайта"/>
                  </Grid>
                </Border>
                <Button x:Name="BtnAdd" Grid.Column="2" Content="Добавить сайт" Style="{StaticResource BtnAccent}"
                        Padding="12,6" ToolTip="Сайт заблокирован — включить обход DPI"/>
                <Button x:Name="BtnExclude" Grid.Column="4" Content="Не трогать" Style="{StaticResource BtnWarn}"
                        Padding="12,6" ToolTip="Сайт открывается без VPN, но zapret его режет. Домен и IPv4 уйдут в исключения"/>
                <Button x:Name="BtnSiteTest" Grid.Column="6" Content="Тест сайтов" Style="{StaticResource Btn}"
                        Padding="12,6" ToolTip="Проверить URL разными стратегиями"/>
              </Grid>
            </Border>
          </StackPanel>
        </ScrollViewer>
      </Grid>

      <Border x:Name="PnlOverlay" Grid.ColumnSpan="2" Visibility="Collapsed"
              Background="{DynamicResource Scrim}" Panel.ZIndex="80">
        <Border Width="340" HorizontalAlignment="Center" VerticalAlignment="Center"
                Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource Border}" BorderThickness="1"
                CornerRadius="14" Padding="18">
          <StackPanel>
            <Grid Width="38" Height="38" HorizontalAlignment="Center" Margin="0,0,0,12">
              <Border x:Name="OverlayBrandFallback" CornerRadius="11" Background="{DynamicResource LogoBg}">
                <TextBlock Text="П" Foreground="{DynamicResource LogoFg}" FontWeight="Bold" FontSize="19"
                           HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <Image x:Name="ImgOverlayBrand" Stretch="Uniform" Visibility="Collapsed"/>
            </Grid>
            <TextBlock x:Name="LblOverlayTitle" Text="Подготовка zapret" FontSize="16" FontWeight="SemiBold"
                       Foreground="{DynamicResource Fg}" HorizontalAlignment="Center" Margin="0,0,0,6"/>
            <TextBlock x:Name="LblOverlaySub" Text="Проверяю файлы..." TextWrapping="Wrap" TextAlignment="Center"
                       Foreground="{DynamicResource MutedFg}" Margin="0,0,0,14"/>
            <ProgressBar Height="5" Foreground="{DynamicResource Accent}" Background="{DynamicResource Hover}"
                         x:Name="PrgOverlay" Minimum="0" Maximum="100" Value="0" BorderThickness="0"/>
            <TextBlock x:Name="LblOverlayPct" Text="" Foreground="{DynamicResource MutedFg}"
                       HorizontalAlignment="Center" FontSize="12" Margin="0,6,0,12"/>
            <Button x:Name="BtnOverlayRetry" Content="Указать папку вручную" Style="{StaticResource Btn}"
                    Visibility="Collapsed" HorizontalAlignment="Center" Width="230" Margin="0"/>
            <Button x:Name="BtnOverlayCancel" Content="Остановить" Style="{StaticResource BtnDanger}"
                    Visibility="Collapsed" HorizontalAlignment="Center" Width="230" Margin="0,7,0,0"/>
          </StackPanel>
        </Border>
      </Border>
    </Grid>
  </Border>
</Window>
'@



$xamlSettings = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Настройки" Width="600" Height="470" MinWidth="540" MinHeight="400"
        WindowStartupLocation="CenterOwner" WindowStyle="None" ResizeMode="CanResize"
        ShowInTaskbar="False" UseLayoutRounding="True" SnapsToDevicePixels="True"
        Background="{DynamicResource Bg}" Foreground="{DynamicResource Fg}"
        FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <!-- common styles -->
  </Window.Resources>
  <Border BorderBrush="{DynamicResource Border}" BorderThickness="1">
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="50"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>

      <Border Grid.Row="0" Background="{DynamicResource Bg}"
              BorderBrush="{DynamicResource Border}" BorderThickness="0,0,0,1">
        <DockPanel Margin="14,0,8,0" LastChildFill="True">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="BtnMinimizeSettings" Style="{StaticResource WindowButton}" ToolTip="Свернуть"
                    AutomationProperties.Name="Свернуть настройки">
              <Path Style="{StaticResource IconPath}" Width="13" Height="13" Data="M5 12 H19"/>
            </Button>
            <Button x:Name="BtnMaximizeSettings" Style="{StaticResource WindowButton}" ToolTip="Развернуть"
                    AutomationProperties.Name="Развернуть настройки">
              <Path Style="{StaticResource IconPath}" Width="12" Height="12" Data="M6 6 H18 V18 H6 Z"/>
            </Button>
            <Button x:Name="BtnCloseSettings" Style="{StaticResource WindowButton}" ToolTip="Закрыть настройки"
                    Foreground="{DynamicResource Danger}" AutomationProperties.Name="Закрыть настройки">
              <Path Style="{StaticResource IconPath}" Width="13" Height="13" Data="M6 6 L18 18 M18 6 L6 18"/>
            </Button>
          </StackPanel>
          <Border x:Name="DragSettings" Background="Transparent">
            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
              <Image x:Name="ImgSettingsBrand" Width="22" Height="22" Margin="0,0,8,0" Stretch="Uniform" Visibility="Collapsed"/>
              <TextBlock Text="Настройки" FontSize="16" FontWeight="SemiBold" Foreground="{DynamicResource Fg}" VerticalAlignment="Center"/>
            </StackPanel>
          </Border>
        </DockPanel>
      </Border>

      <TabControl x:Name="SettingsTabs" Grid.Row="1" Margin="16,12,16,14" Background="Transparent" BorderThickness="0">
        <TabControl.Template>
          <ControlTemplate TargetType="TabControl">
            <Grid KeyboardNavigation.TabNavigation="Local">
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
              </Grid.RowDefinitions>
              <TabPanel IsItemsHost="True" Margin="0,0,0,10"/>
              <ContentPresenter x:Name="PART_SelectedContentHost" Grid.Row="1" ContentSource="SelectedContent"/>
            </Grid>
          </ControlTemplate>
        </TabControl.Template>

        <TabItem x:Name="TabService" Header="_Служба">
          <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
            <StackPanel>
              <Border Style="{StaticResource Card}" Margin="0,0,0,8">
                <StackPanel>
                  <Label Content="_Папка Flowseal" Target="{Binding ElementName=TxtPath}" FontWeight="SemiBold"
                         FontSize="13" Padding="0" Margin="0,0,0,6"/>
                  <DockPanel>
                    <Button x:Name="BtnScan" DockPanel.Dock="Right" Content="Сканировать" Style="{StaticResource Btn}"
                            Visibility="Collapsed" Margin="7,0,0,0"/>
                    <Button x:Name="BtnBrowse" DockPanel.Dock="Right" Content="Обзор…" Style="{StaticResource Btn}"
                            Margin="7,0,0,0"/>
                    <Border Style="{StaticResource Field}">
                      <TextBox x:Name="TxtPath" Background="Transparent" VerticalContentAlignment="Center"
                               AutomationProperties.Name="Папка Flowseal"/>
                    </Border>
                  </DockPanel>
                </StackPanel>
              </Border>

              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <DockPanel Margin="0,0,0,6">
                    <TextBlock x:Name="LblStrategies" DockPanel.Dock="Right" Style="{StaticResource Muted}" VerticalAlignment="Center"/>
                    <Label Content="С_тратегия" Target="{Binding ElementName=CmbStrategy}" FontWeight="SemiBold"
                           FontSize="13" Padding="0"/>
                  </DockPanel>
                  <ComboBox x:Name="CmbStrategy" Margin="0,0,0,8" AutomationProperties.Name="Стратегия"/>
                  <WrapPanel>
                    <Button x:Name="BtnInstallService" Content="Включить выбранную" Style="{StaticResource BtnAccent}"
                            Margin="0,0,7,7"/>
                    <Button x:Name="BtnAutoBest" Content="Подобрать лучшую и включить" Style="{StaticResource Btn}"
                            Foreground="{DynamicResource AccentText}" Margin="0,0,7,7"
                            ToolTip="Проверить доступные стратегии и запустить лучшую"/>
                  </WrapPanel>
                  <TextBlock x:Name="LblMode" Style="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,2,0,8"/>
                  <WrapPanel>
                    <Button x:Name="BtnRestart" Content="Перезапустить" Style="{StaticResource Btn}" Margin="0,0,7,0"/>
                    <Button x:Name="BtnRemoveService" Content="Выключить" Style="{StaticResource BtnDanger}"/>
                    <Button x:Name="BtnTestCurrent" Content="Тест текущей" Visibility="Collapsed"/>
                    <Button x:Name="BtnTestAll" Content="Тест всех" Visibility="Collapsed"/>
                    <Button x:Name="BtnCancelTest" Content="Стоп теста" IsEnabled="False" Visibility="Collapsed"/>
                    <Button x:Name="BtnSiteTestSettings" Content="Тест сайтов" Visibility="Collapsed"/>
                    <Button x:Name="BtnOfficialTest" Content="Консольный тест" Visibility="Collapsed"/>
                  </WrapPanel>
                </StackPanel>
              </Border>

              <Border x:Name="PnlExtraSettings" Padding="0" Margin="0,8,0,0" Visibility="Collapsed">
                <Grid>
                  <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="Auto"/>
                  </Grid.RowDefinitions>
                  <TextBlock Grid.Row="4" Text="Списки сайтов" Style="{StaticResource SectionTitle}" Margin="0,0,0,7"/>
                  <Border Grid.Row="5" Style="{StaticResource Field}" Margin="0,0,0,7">
                    <ComboBox x:Name="CmbList" Margin="0" Background="Transparent"/>
                  </Border>
                  <DockPanel Grid.Row="6" Margin="0,0,0,7">
                    <CheckBox x:Name="ChkRestart" Content="Перезапускать после изменения" IsChecked="True" VerticalAlignment="Center"/>
                    <TextBlock x:Name="LblListHint" TextWrapping="Wrap" Style="{StaticResource Muted}" Margin="10,0,0,0"/>
                  </DockPanel>
                  <Grid Grid.Row="7" Margin="0,0,0,7">
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="*"/>
                      <ColumnDefinition Width="7"/>
                      <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <Border Style="{StaticResource Field}">
                      <TextBox x:Name="TxtCheckHost" Background="Transparent" VerticalContentAlignment="Center"
                               ToolTip="Проверка сайта через curl, как в тестах zapret"/>
                    </Border>
                    <Button x:Name="BtnCheckSite" Grid.Column="2" Content="Проверить сайт" Style="{StaticResource Btn}"
                            Margin="0" Padding="11,5"/>
                  </Grid>
                  <Border Grid.Row="8" Style="{StaticResource Field}" Padding="4" Margin="0,0,0,7">
                    <ListBox x:Name="LstSites" Background="Transparent"/>
                  </Border>
                  <DockPanel Grid.Row="9">
                    <StackPanel Orientation="Horizontal" DockPanel.Dock="Right">
                      <Button x:Name="BtnRemove" Content="Удалить" Style="{StaticResource BtnDanger}" Margin="0,0,7,0" Padding="11,5"/>
                      <Button x:Name="BtnFolder" Content="Папка lists" Style="{StaticResource Btn}" Margin="0" Padding="11,5"/>
                    </StackPanel>
                    <TextBlock x:Name="LblCount" Text="" VerticalAlignment="Center"/>
                  </DockPanel>
                </Grid>
              </Border>
            </StackPanel>
          </ScrollViewer>
        </TabItem>

        <TabItem x:Name="TabHealth" Header="_Проверка адресов">
          <Grid>
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/>
              <RowDefinition Height="*"/>
            </Grid.RowDefinitions>
            <Border Style="{StaticResource Card}" Margin="0,0,0,8" Padding="14,10">
              <DockPanel>
                <TextBlock DockPanel.Dock="Right" Text="мин" Style="{StaticResource Muted}" Margin="7,0,0,0" VerticalAlignment="Center"/>
                <Border DockPanel.Dock="Right" Style="{StaticResource Field}" Width="52">
                  <TextBox x:Name="TxtHealthInterval" Text="1" Padding="4,2" HorizontalContentAlignment="Center"
                           VerticalContentAlignment="Center" AutomationProperties.Name="Интервал автопроверки в минутах"/>
                </Border>
                <Label Content="_Интервал автопроверки" Target="{Binding ElementName=TxtHealthInterval}"
                       Padding="0" VerticalAlignment="Center" FontWeight="SemiBold" FontSize="13"/>
              </DockPanel>
            </Border>
            <Border Grid.Row="1" Style="{StaticResource Card}">
              <Grid>
                <Grid.RowDefinitions>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="*"/>
                  <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <Label Content="_Мои адреса" Target="{Binding ElementName=TxtCustomHealth}" FontWeight="SemiBold"
                       FontSize="13" Padding="0" Margin="0,0,0,6"/>
                <DockPanel Grid.Row="1" Margin="0,0,0,8">
                  <Button x:Name="BtnAddCustomHealth" DockPanel.Dock="Right" Content="Добавить" Style="{StaticResource BtnAccent}"
                          Margin="7,0,0,0"/>
                  <Border Style="{StaticResource Field}">
                    <Grid>
                      <TextBlock x:Name="TxtCustomHealthHint" Text="example.com" Style="{StaticResource Muted}"
                                 VerticalAlignment="Center" Margin="10,0,0,0" IsHitTestVisible="False"/>
                      <TextBox x:Name="TxtCustomHealth" Background="Transparent" VerticalContentAlignment="Center"
                               AutomationProperties.Name="Адрес сайта для проверки"/>
                    </Grid>
                  </Border>
                </DockPanel>
                <Grid Grid.Row="2">
                  <Border Style="{StaticResource Field}" Padding="4">
                    <ListBox x:Name="LstCustomHealth" AutomationProperties.Name="Мои адреса"
                             ScrollViewer.HorizontalScrollBarVisibility="Auto"/>
                  </Border>
                  <TextBlock Text="Добавленные адреса появятся в главном окне." Margin="10,9" TextWrapping="Wrap" IsHitTestVisible="False">
                    <TextBlock.Style>
                      <Style TargetType="TextBlock" BasedOn="{StaticResource Muted}">
                        <Setter Property="Visibility" Value="Collapsed"/>
                        <Style.Triggers>
                          <DataTrigger Binding="{Binding ElementName=LstCustomHealth, Path=HasItems}" Value="False">
                            <Setter Property="Visibility" Value="Visible"/>
                          </DataTrigger>
                        </Style.Triggers>
                      </Style>
                    </TextBlock.Style>
                  </TextBlock>
                </Grid>
                <Button Grid.Row="3" x:Name="BtnRemoveCustomHealth" HorizontalAlignment="Right" Margin="0,8,0,0" IsEnabled="False"
                        Content="Удалить выбранный адрес" Style="{StaticResource BtnDanger}"/>
              </Grid>
            </Border>
          </Grid>
        </TabItem>

        <TabItem x:Name="TabLog" Header="_Журнал">
          <Border Style="{StaticResource Card}">
            <Grid>
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
              </Grid.RowDefinitions>
              <DockPanel Grid.Row="0" Margin="0,0,0,8">
                <StackPanel Orientation="Horizontal" DockPanel.Dock="Right">
                  <Button x:Name="BtnLatestReport" Content="Последний отчёт" Style="{StaticResource Btn}" Margin="0,0,7,0" Padding="10,5"/>
                  <Button x:Name="BtnCopyLog" Content="Копировать журнал" Style="{StaticResource Btn}" Margin="0,0,7,0" Padding="10,5"/>
                  <Button x:Name="BtnClearLog" Content="Очистить" Style="{StaticResource Btn}" Margin="0" Padding="10,5"/>
                </StackPanel>
                <TextBlock Text="Журнал работы" Style="{StaticResource SectionTitle}" VerticalAlignment="Center"/>
              </DockPanel>
              <Border Grid.Row="1" Style="{StaticResource Field}" Padding="6">
                <RichTextBox x:Name="LogBox" IsReadOnly="True" VerticalScrollBarVisibility="Auto"
                             Background="Transparent" BorderThickness="0" FontFamily="Consolas" FontSize="12"
                             AcceptsReturn="True" AutomationProperties.Name="Журнал работы"/>
              </Border>
            </Grid>
          </Border>
        </TabItem>
      </TabControl>
    </Grid>
  </Border>
</Window>
'@



$xamlSiteTest = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Тест сайтов"
        Width="620" Height="520" MinWidth="560" MinHeight="440"
        WindowStartupLocation="CenterOwner"
        WindowStyle="None" ResizeMode="CanResize"
        AllowsTransparency="False" BorderThickness="0"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        Background="{DynamicResource Bg}"
        FontFamily="Segoe UI" FontSize="13"
        Foreground="{DynamicResource Fg}"
        ShowInTaskbar="True">
  <Window.Resources>
    <!-- common styles -->
  </Window.Resources>
  <Border BorderBrush="{DynamicResource Border}" BorderThickness="1">
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="50"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>

      <Border Grid.Row="0" Background="{DynamicResource Bg}"
              BorderBrush="{DynamicResource Border}" BorderThickness="0,0,0,1">
        <DockPanel Margin="14,0,8,0" LastChildFill="True">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="BtnMinimizeSiteTest" Style="{StaticResource WindowButton}" ToolTip="Свернуть"
                    AutomationProperties.Name="Свернуть">
              <Path Style="{StaticResource IconPath}" Width="13" Height="13" Data="M5 12 H19"/>
            </Button>
            <Button x:Name="BtnMaximizeSiteTest" Style="{StaticResource WindowButton}" ToolTip="Развернуть"
                    AutomationProperties.Name="Развернуть">
              <Path Style="{StaticResource IconPath}" Width="12" Height="12" Data="M6 6 H18 V18 H6 Z"/>
            </Button>
            <Button x:Name="BtnCloseSiteTest" Style="{StaticResource WindowButton}" ToolTip="Закрыть"
                    Foreground="{DynamicResource Danger}" AutomationProperties.Name="Закрыть">
              <Path Style="{StaticResource IconPath}" Width="13" Height="13" Data="M6 6 L18 18 M18 6 L6 18"/>
            </Button>
          </StackPanel>
          <Border x:Name="DragSiteTest" Background="Transparent">
            <TextBlock Text="Тест сайтов" FontSize="16" FontWeight="SemiBold" Foreground="{DynamicResource Fg}" VerticalAlignment="Center"/>
          </Border>
        </DockPanel>
      </Border>

      <Grid Grid.Row="1" Margin="16,12,16,14">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="96"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <TextBlock TextWrapping="Wrap" Style="{StaticResource Muted}" Margin="1,0,0,7"
                   Text="Введите URL или домены — по одному в строке. Программа прогонит все стратегии и покажет, на какой сайт открывается. Домены попадут в list-general-user.txt, иначе обход их не увидит."/>
        <Border Grid.Row="1" Style="{StaticResource Field}" Padding="4">
          <Grid>
            <TextBlock x:Name="TxtSiteUrlsHint" Text="instagram.com&#x0a;https://x.com" Foreground="{DynamicResource MutedFg}"
                       Margin="10,8,0,0" IsHitTestVisible="False"/>
            <TextBox x:Name="TxtSiteUrls" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                     Background="Transparent" VerticalContentAlignment="Top" AutomationProperties.Name="Сайты для теста"/>
          </Grid>
        </Border>
        <TextBlock x:Name="LblSiteTestStatus" Grid.Row="2" Text="Введите сайты и нажмите «Начать тест»"
                   Foreground="{DynamicResource Fg}" Margin="1,10,0,7"/>
        <ProgressBar x:Name="PrgSiteTest" Grid.Row="3" Minimum="0" Maximum="100" Value="0" Height="5" Margin="0,0,0,10"
                     Foreground="{DynamicResource Accent}" Background="{DynamicResource Hover}" BorderThickness="0"/>
        <Border Grid.Row="4" Style="{StaticResource Card}" Padding="6" Margin="0,0,0,10">
          <RichTextBox x:Name="SiteTestLog" IsReadOnly="True" VerticalScrollBarVisibility="Auto"
                       Background="Transparent" BorderThickness="0" FontFamily="Consolas" FontSize="12"
                       AcceptsReturn="True" AutomationProperties.Name="Результат теста"/>
        </Border>
        <StackPanel Grid.Row="5" Orientation="Horizontal" HorizontalAlignment="Right">
          <Button x:Name="BtnSiteTestApplyBest" Content="Поставить лучшую службой" Style="{StaticResource BtnAccent}" Margin="0,0,7,0" IsEnabled="False"/>
          <Button x:Name="BtnSiteTestStop" Content="Стоп" Style="{StaticResource BtnDanger}" Margin="0,0,7,0" IsEnabled="False"/>
          <Button x:Name="BtnSiteTestStart" Content="Начать тест" Style="{StaticResource BtnAccent}" Padding="14,6"/>
        </StackPanel>
      </Grid>
    </Grid>
  </Border>
</Window>
'@



try {
    $window = [ZapretUiHost]::LoadMain($xaml.Replace('<!-- common styles -->', $xamlCommon))
    $script:SettingsWindow = [ZapretUiHost]::LoadSettings($xamlSettings.Replace('<!-- common styles -->', $xamlCommon))
    $script:SiteTestWindow = [ZapretUiHost]::LoadSiteTest($xamlSiteTest.Replace('<!-- common styles -->', $xamlCommon))
} catch {
    $buildDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message "Не удалось построить окно:`n$($_.Exception.Message)"
    exit 1
}

function Bind-GuiNames {
    param($Win, [string[]]$List)
    foreach ($n in $List) {
        $ctrl = $Win.FindName($n)
        if ($ctrl) { Set-Variable -Name $n -Scope Script -Value $ctrl }
    }
}
Bind-GuiNames $window @(
    'DragMain','BtnMinimizeMain','BtnMaximizeMain','BtnCloseMain','BtnThemeLight','BtnThemeDark',
    'BtnSettings','BtnAbout','BtnBugReport','BtnStart','BtnStop','DotStatus','LblStatus','LblGuiVersion','LblZapretVer','PnlUpdate','LblUpdate','BtnRelease',
    'ImgBrand','BrandFallback','ImgDiscordMark','DotDiscord','ImgYoutubeMark','DotYoutube','ImgOverlayBrand','OverlayBrandFallback','BtnRefreshHealth',
    'CardDiscord','CardYoutube','CardCustom','ColHealthCustomGap','ColHealthCustom','PnlDiscord','PnlYoutube','PnlCustom','LblDiscordSummary','LblYoutubeSummary','LblCustomSummary','TxtHost','TxtHostHint','BtnAdd','BtnExclude','BtnSiteTest',
    'PnlOverlay','LblOverlayTitle','LblOverlaySub','PrgOverlay','LblOverlayPct','BtnOverlayRetry','BtnOverlayCancel','PnlSiteBar'
)
Bind-GuiNames $script:SettingsWindow @(
    'DragSettings','BtnMinimizeSettings','BtnMaximizeSettings','BtnCloseSettings',
    'ImgSettingsBrand','SettingsTabs','TabService','TabHealth','TabLog',
    'TxtPath','BtnBrowse','BtnScan','CmbStrategy','BtnRestart','BtnInstallService','BtnRemoveService','PnlExtraSettings',
    'BtnAutoBest','BtnTestCurrent','BtnTestAll','BtnCancelTest','BtnSiteTestSettings','BtnOfficialTest','LblStrategies','LblMode',
    'TxtHealthInterval','TxtCustomHealth','TxtCustomHealthHint','BtnAddCustomHealth','LstCustomHealth','BtnRemoveCustomHealth',
    'CmbList','ChkRestart','LblListHint','TxtCheckHost','LstSites','BtnCheckSite','BtnRemove','BtnFolder','LblCount',
    'BtnLatestReport','BtnCopyLog','BtnClearLog','LogBox'
)
Bind-GuiNames $script:SiteTestWindow @(
    'DragSiteTest','BtnMinimizeSiteTest','BtnMaximizeSiteTest','BtnCloseSiteTest',
    'TxtSiteUrls','TxtSiteUrlsHint','LblSiteTestStatus','PrgSiteTest','SiteTestLog',
    'BtnSiteTestStart','BtnSiteTestStop','BtnSiteTestApplyBest'
)
$script:MainWindow = $window
$window.Title = "ПРОРЫВ  $($script:GuiVersion)"
$script:SettingsWindow.Title = "Настройки · GUI $($script:GuiVersion)"
if ($script:LblGuiVersion) { $script:LblGuiVersion.Text = "GUI $($script:GuiVersion)" }
function Get-UiIconImage {
    param([string]$Name)
    $fileName = switch ($Name) {
        'Brand' { 'brand-v3.png' }
        'Signal' { 'signal-v2.png' }
        'Discord' { 'discord.png' }
        'Youtube' { 'youtube.png' }
        default { return $null }
    }
    $embedded = switch ($Name) {
        'Brand' { [string]$script:EmbeddedUiIconBrand }
        'Signal' { [string]$script:EmbeddedUiIconSignal }
        'Discord' { [string]$script:EmbeddedUiIconDiscord }
        'Youtube' { [string]$script:EmbeddedUiIconYoutube }
        default { '' }
    }
    $filePath = Join-Path $script:AppDir ('assets\ui\' + $fileName)
    $hasFile = Test-Path -LiteralPath $filePath -PathType Leaf
    if (-not $hasFile -and [string]::IsNullOrWhiteSpace($embedded)) { return $null }
    $stream = $null
    try {
        $icon = [Windows.Media.Imaging.BitmapImage]::new()
        $icon.BeginInit()
        $icon.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        if ($hasFile) {
            $icon.UriSource = [Uri]::new($filePath, [UriKind]::Absolute)
        } else {
            $stream = [IO.MemoryStream]::new([Convert]::FromBase64String($embedded))
            $icon.StreamSource = $stream
        }
        $icon.EndInit()
        $icon.Freeze()
        return $icon
    } finally {
        if ($stream) { $stream.Dispose() }
    }
}

function Set-UiIcon {
    param($Image, [string]$Name, $Fallback)
    $icon = Get-UiIconImage $Name
    if (-not $icon -or -not $Image) { return $null }
    $Image.Source = $icon
    $Image.Visibility = 'Visible'
    if ($Fallback) { $Fallback.Visibility = 'Collapsed' }
    return $icon
}

function Apply-UiIcons {
    $brand = Set-UiIcon $script:ImgBrand 'Brand' $script:BrandFallback
    [void](Set-UiIcon $script:ImgDiscordMark 'Discord' $script:DotDiscord)
    [void](Set-UiIcon $script:ImgYoutubeMark 'Youtube' $script:DotYoutube)
    if ($brand) {
        $script:ImgSettingsBrand.Source = $brand
        $script:ImgSettingsBrand.Visibility = 'Visible'
        $script:ImgOverlayBrand.Source = $brand
        $script:ImgOverlayBrand.Visibility = 'Visible'
        $script:OverlayBrandFallback.Visibility = 'Collapsed'
        if ($window) { $window.Icon = $brand }
        if ($script:SettingsWindow) { $script:SettingsWindow.Icon = $brand }
        if ($script:SiteTestWindow) { $script:SiteTestWindow.Icon = $brand }
    }
    Set-TrayGearIcon
}

function Set-TrayGearIcon {
    if (-not $script:TrayIcon) { return }
    $icoPath = Join-Path $script:AppDir 'assets\ui\tray-rocket.ico'
    $loaded = $null
    if (Test-Path -LiteralPath $icoPath -PathType Leaf) {
        $loaded = [System.Drawing.Icon]::new($icoPath)
    } else {
        $raw = [string]$script:EmbeddedTrayGearIco
        if (-not [string]::IsNullOrWhiteSpace($raw)) {
            $script:TrayIconStream = [IO.MemoryStream]::new([Convert]::FromBase64String($raw))
            $loaded = [System.Drawing.Icon]::new($script:TrayIconStream)
        }
    }
    if ($loaded) { $script:TrayIcon.Icon = $loaded }
}

Initialize-TrayIcon
try { Apply-UiIcons } catch { Add-Log "Значки интерфейса не загружены: $($_.Exception.Message)" '#E8C36A' }

$initialTheme = 'light'
try {
    $themeCfg = Get-Settings
    if ($themeCfg -and $themeCfg.Theme) {
        $themeCandidate = [string]$themeCfg.Theme
        if ($script:UiThemes.ContainsKey($themeCandidate)) { $initialTheme = $themeCandidate }
    } elseif ($script:SettingsBag -and $script:SettingsBag.Contains('Theme')) {
        $themeCandidate = [string]$script:SettingsBag['Theme']
        if ($script:UiThemes.ContainsKey($themeCandidate)) { $initialTheme = $themeCandidate }
    }
} catch { }
try { Set-UiTheme -Name $initialTheme -Persist $false -Refresh $false } catch { }
if ($script:BtnThemeLight) { $script:BtnThemeLight.Add_Click({ Set-UiTheme -Name 'light' }) }
if ($script:BtnThemeDark) { $script:BtnThemeDark.Add_Click({ Set-UiTheme -Name 'dark' }) }
if ($script:BtnMaximizeMain) { $script:BtnMaximizeMain.Add_Click({ $windowAction = [ZapretUiHost]::ToggleMaximizeMain() }) }
if ($script:BtnMaximizeSettings) { $script:BtnMaximizeSettings.Add_Click({ $windowAction = [ZapretUiHost]::ToggleMaximizeSettings() }) }
if ($script:BtnMaximizeSiteTest) { $script:BtnMaximizeSiteTest.Add_Click({ $windowAction = [ZapretUiHost]::ToggleMaximizeSiteTest() }) }
$script:AllowSettingsClose = $false
$script:AllowSiteTestClose = $false
$script:SettingsWindow.Add_Closing({
    param($s, $e)
    if (-not $script:AllowSettingsClose) {
        $e.Cancel = $true
        try { $hiddenSettings = [ZapretUiHost]::HideSettings() } catch { }
    }
})
if ($script:SiteTestWindow) {
    $script:SiteTestWindow.Add_Closing({
        param($s, $e)
        if (-not $script:AllowSiteTestClose) {
            $e.Cancel = $true
            try { $hiddenSite = [ZapretUiHost]::HideSiteTest() } catch { }
        }
    })
}
if ($script:SiteTestLog) { $script:SiteTestLog.Document = [Windows.Documents.FlowDocument]::new() }

if ($script:LstSites) { $script:LstSites.SelectionMode = 'Extended' }
if ($script:LogBox) { $script:LogBox.Document = New-Object Windows.Documents.FlowDocument }
$script:HealthBusy = $false
$script:HealthResults = [System.Collections.Generic.List[object]]::new()

function Show-SettingsWindow {
    try { Set-UiTheme -Name $script:UiThemeName -Persist $false -Refresh $false } catch { }
    $shownSettings = [ZapretUiHost]::ShowSettings()
}

function Invoke-Browse {
    $start = ''
    if ($script:Root -and (Test-Path -LiteralPath $script:Root)) { $start = [string]$script:Root }
    $picked = [string][ZapretUiHost]::PickFolder('Укажите папку zapret (там service.bat и стратегии .bat)', $start)
    if ([string]::IsNullOrWhiteSpace($picked)) { return }
    try {
        Set-ZapretRoot $picked
        if (-not $script:FirstRunCompleted) { Show-FirstRunStrategyOffer }
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        $warnDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
    }
}

if ($script:DragMain) {
    $script:DragMain.Add_MouseLeftButtonDown({
        param($s, $e)
        if ($e.ChangedButton -eq [Windows.Input.MouseButton]::Left) {
            $windowAction = [ZapretUiHost]::DragMain()
        }
    })
}
if ($script:BtnMinimizeMain) {
    $script:BtnMinimizeMain.Add_Click({ $windowAction = [ZapretUiHost]::MinimizeMain() })
}
if ($script:BtnCloseMain) {
    $script:BtnCloseMain.Add_Click({ $windowAction = [ZapretUiHost]::CloseMain() })
}
if ($script:DragSettings) {
    $script:DragSettings.Add_MouseLeftButtonDown({
        param($s, $e)
        if ($e.ChangedButton -eq [Windows.Input.MouseButton]::Left) {
            $windowAction = [ZapretUiHost]::DragSettings()
        }
    })
}
if ($script:BtnMinimizeSettings) {
    $script:BtnMinimizeSettings.Add_Click({ $windowAction = [ZapretUiHost]::MinimizeSettings() })
}
if ($script:BtnCloseSettings) {
    $script:BtnCloseSettings.Add_Click({ $windowAction = [ZapretUiHost]::CloseSettings() })
}
if ($script:DragSiteTest) {
    $script:DragSiteTest.Add_MouseLeftButtonDown({
        $windowAction = [ZapretUiHost]::DragSiteTest()
    })
}
if ($script:BtnMinimizeSiteTest) {
    $script:BtnMinimizeSiteTest.Add_Click({ $windowAction = [ZapretUiHost]::MinimizeSiteTest() })
}
if ($script:BtnCloseSiteTest) {
    $script:BtnCloseSiteTest.Add_Click({ $windowAction = [ZapretUiHost]::HideSiteTest() })
}
if ($script:BtnSettings) {
    $script:BtnSettings.Add_Click({ Show-SettingsWindow })
}
if ($script:BtnAbout) {
    $script:BtnAbout.Add_Click({ Show-AboutWindow })
}
if ($script:BtnBugReport) {
    $script:BtnBugReport.Add_Click({ Send-BugReport })
}
if ($script:BtnRefreshHealth) {
    $script:BtnRefreshHealth.Add_Click({ Start-LiveHealthCheck -Force })
}
if ($script:LstCustomHealth -and $script:BtnRemoveCustomHealth) {
    $script:LstCustomHealth.Add_SelectionChanged({
        $script:BtnRemoveCustomHealth.IsEnabled = $null -ne $script:LstCustomHealth.SelectedItem
    })
}
$script:BtnBrowse.Add_Click({ Invoke-Browse })
$script:BtnScan.Add_Click({
    try {
        $p = [string]$script:TxtPath.Text
        Set-ZapretRoot $p
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        $warnDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
    }
})
$script:TxtPath.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq 'Return') { $script:BtnScan.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Button]::ClickEvent))) }
})
$script:CmbStrategy.Add_SelectionChanged({
    if ($script:StrategyRefreshSilent) { return }
    if ([string]::IsNullOrWhiteSpace([string]$script:CmbStrategy.SelectedItem)) { return }
    Refresh-ListCombo
    Refresh-SiteList
    Save-SettingsSafe
})
$script:CmbList.Add_SelectionChanged({
    Refresh-SiteList
    Save-SettingsSafe
})
if ($script:ChkRestart) {
    $script:ChkRestart.Add_Click({ Save-SettingsSafe })
}
if ($script:TxtHealthInterval) {
    $script:TxtHealthInterval.Add_LostKeyboardFocus({
        Set-HealthIntervalMinutes -Value $script:TxtHealthInterval.Text -Save
    })
    $script:TxtHealthInterval.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq 'Return') {
            Set-HealthIntervalMinutes -Value $script:TxtHealthInterval.Text -Save
        }
    })
}
function Invoke-AddCustomHealthFromBox {
    try {
        $raw = if ($script:TxtCustomHealth) { [string]$script:TxtCustomHealth.Text } else { '' }
        Add-CustomHealthHost $raw
        if ($script:TxtCustomHealth) { $script:TxtCustomHealth.Clear() }
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        $warnDlg = Show-ZapretDialog -Title 'Опрос адресов' -Buttons 'OK' -Message $_.Exception.Message
    }
}
if ($script:BtnAddCustomHealth) {
    $script:BtnAddCustomHealth.Add_Click({ Invoke-AddCustomHealthFromBox })
}
if ($script:BtnRemoveCustomHealth) {
    $script:BtnRemoveCustomHealth.Add_Click({
        try { Remove-SelectedCustomHealthHost } catch {
            Add-Log $_.Exception.Message '#FF8A8A'
        }
    })
}
if ($script:TxtCustomHealth) {
    $script:TxtCustomHealth.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq 'Return') { Invoke-AddCustomHealthFromBox }
    })
    $script:TxtCustomHealth.Add_TextChanged({
        if ($script:TxtCustomHealthHint) {
            $has = -not [string]::IsNullOrWhiteSpace($script:TxtCustomHealth.Text)
            $script:TxtCustomHealthHint.Visibility = if ($has) { 'Collapsed' } else { 'Visible' }
        }
    })
}
$script:BtnAdd.Add_Click({
    try {
        $added = Add-CurrentHost
        if ($added) { Show-SiteTestWindow -Seed @($added) }
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        $warnDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
    }
})
if ($script:BtnExclude) {
    $script:BtnExclude.Add_Click({
        try {
            $added = Add-CurrentHostAsExclude
            if ($added) {
                $okDlg = Show-ZapretDialog -Title 'Не трогать' -Buttons 'OK' -Message "Zapret больше не подделывает пакеты $added (домен и IPv4 в исключениях). Перезагрузите страницу в Chrome без кэша."
            }
        } catch {
            Add-Log $_.Exception.Message '#FF8A8A'
            $warnDlg = Show-ZapretDialog -Title 'Не трогать' -Buttons 'OK' -Message $_.Exception.Message
        }
    })
}
if ($script:BtnSiteTest) {
    $script:BtnSiteTest.Add_Click({
        try { Show-SiteTestWindow } catch {
            Add-Log $_.Exception.Message '#FF8A8A'
            $warnDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message $_.Exception.Message
        }
    })
}
if ($script:BtnSiteTestSettings) {
    $script:BtnSiteTestSettings.Add_Click({ Show-SiteTestWindow })
}
if ($script:BtnSiteTestStart) {
    $script:BtnSiteTestStart.Add_Click({ Start-SiteStrategyTests })
}
if ($script:BtnSiteTestStop) {
    $script:BtnSiteTestStop.Add_Click({
        if ($script:SiteTestSync) { $script:SiteTestSync.Cancel = $true }
        Add-SiteTestLog 'Остановка теста сайтов...' '#E8C36A'
    })
}
if ($script:BtnSiteTestApplyBest) {
    $script:BtnSiteTestApplyBest.Add_Click({
        $name = [string]$script:SiteTestBestName
        if (-not $name) { return }
        if ($script:GuiOperationLock) { return }
        $script:GuiOperationLock = $true
        $script:TestSnapshot = Get-ZapretRuntimeSnapshot
        try {
            Start-ZapretServiceInstall -StrategyName $name -Nested
            Add-SiteTestLog "Ставлю службу: $name" '#3DDC97'
            $script:BtnSiteTestApplyBest.IsEnabled = $false
        } catch {
            try { Restore-ZapretRuntimeSnapshot $script:TestSnapshot } catch { }
            Exit-GuiOperation
            Add-SiteTestLog $_.Exception.Message '#FF8A8A'
            $warnDlg = Show-ZapretDialog -Title 'Тест сайтов' -Buttons 'OK' -Message $_.Exception.Message
        }
    })
}
if ($script:TxtSiteUrls) {
    $script:TxtSiteUrls.Add_TextChanged({ Update-SiteTestHint })
}
$script:TxtHost.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq 'Return') {
        try {
            $added = Add-CurrentHost
            if ($added) { Show-SiteTestWindow -Seed @($added) }
        } catch {
            Add-Log $_.Exception.Message '#FF8A8A'
            $warnDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
        }
    }
})
if ($script:TxtHost) {
    $script:TxtHost.Add_TextChanged({
        if ($script:TxtHostHint) {
            $has = -not [string]::IsNullOrWhiteSpace($script:TxtHost.Text)
            $script:TxtHostHint.Visibility = if ($has) { 'Collapsed' } else { 'Visible' }
        }
    })
}
$script:BtnRemove.Add_Click({ Remove-SelectedEntry })
$script:BtnFolder.Add_Click({
    if ($script:Lists -and (Test-Path -LiteralPath $script:Lists)) {
        Start-Process explorer.exe -ArgumentList "`"$script:Lists`""
    }
})
$script:BtnStart.Add_Click({
    try {
        Start-ZapretFromMain
        Refresh-Status
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        $warnDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
    }
})
$script:BtnStop.Add_Click({
    Stop-Zapret
    Add-Log 'Обход остановлен' '#E8C36A'
    Refresh-Status
    Start-LiveHealthCheck -Force
})
$script:BtnRestart.Add_Click({
    try {
        $state = Get-ZapretState
        if ($state.ServiceInstalled) {
            Restart-Service -Name 'zapret' -Force
            Add-Log 'Служба перезапущена' '#3DDC97'
        } else {
            Stop-Zapret -Quiet
            Start-StrategyFile ([string]$script:CmbStrategy.SelectedItem)
        }
        Refresh-Status
        Start-LiveHealthCheck -Force
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        $warnDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
    }
})
$script:BtnRemoveService.Add_Click({
    try {
        Stop-Zapret
        Add-Log 'Обход выключен' '#E8C36A'
        Refresh-Status
        Start-LiveHealthCheck -Force
    } catch { Add-Log $_.Exception.Message '#FF8A8A' }
})
$script:BtnTestCurrent.Add_Click({
    $name = [string]$script:CmbStrategy.SelectedItem
    if (-not $name) { Add-Log 'Сначала выберите стратегию' '#E8C36A'; return }
    Start-StrategyTestsSafe @($name)
})
$script:BtnTestAll.Add_Click({
    $names = @($script:CmbStrategy.Items | ForEach-Object { [string]$_ })
    Start-StrategyTestsSafe $names
})
$script:BtnAutoBest.Add_Click({
    $names = @($script:CmbStrategy.Items | ForEach-Object { [string]$_ })
    if ($names.Count -eq 0) { Add-Log 'Сначала укажите папку zapret со стратегиями' '#F0B232'; return }
    $ok = Show-ZapretDialog -Title 'Автотест лучшей стратегии' -Buttons 'YesNo' -Message "Прогоню все стратегии, выберу лучшую и поставлю её службой zapret.`nОбход будет стартовать вместе с Windows."
    if ($ok -ne 'Yes') { return }
    Start-StrategyTestsSafe $names -AutoInstallBest
})
$script:BtnInstallService.Add_Click({
    $name = [string]$script:CmbStrategy.SelectedItem
    if (-not $name) { Add-Log 'Сначала выберите стратегию' '#F0B232'; return }
    try { Start-ZapretServiceInstall -StrategyName $name } catch {
        Add-Log $_.Exception.Message '#F23F42'
        $warnDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
    }
})
$script:BtnCancelTest.Add_Click({
    if ($script:TestSync) { $script:TestSync.Cancel = $true }
    if ($script:SiteTestSync) { $script:SiteTestSync.Cancel = $true }
    $script:TestCancel = $true
    Add-Log 'Остановка теста...' '#E8C36A'
})
$script:BtnCheckSite.Add_Click({
    try {
        $raw = ''
        if ($script:TxtCheckHost -and $script:TxtCheckHost.Text) { $raw = [string]$script:TxtCheckHost.Text }
        if (-not $raw -and $script:TxtHost) { $raw = [string]$script:TxtHost.Text }
        if (-not $raw -and $script:LstSites -and $script:LstSites.SelectedItem) { $raw = [string]$script:LstSites.SelectedItem }
        $hostName = ConvertTo-HostName $raw
        if (-not $hostName) { throw 'Введите сайт для проверки' }
        if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { throw 'curl.exe не найден' }
        $url = "https://$hostName"
        Add-Log "Проверка $url ..." '#6EC6FF'
        $tok = Test-OneUrl $url
        $color = if ($tok -match 'ERROR') { '#FF8A8A' } else { '#3DDC97' }
        Add-Log ("  " + ($tok -join '  ')) $color
        $state = Get-ZapretState
        if (-not $state.Running) { Add-Log 'zapret сейчас не запущен — это проверка без обхода' '#E8C36A' }
    } catch {
        Add-Log $_.Exception.Message '#FF8A8A'
        $warnDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message $_.Exception.Message
    }
})
$script:BtnOfficialTest.Add_Click({
    $test = Find-OfficialTest
    if (-not $test) {
        Add-Log 'В этой сборке не найден test zapret.ps1 / blockcheck' '#E8C36A'
        return
    }
    Add-Log "Консольный тест: $test" '#6EC6FF'
    if ($test -like '*.ps1') {
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$test`"" -WorkingDirectory $script:Root -WindowStyle Hidden
    } else {
        Start-Process $test -WorkingDirectory $script:Root -WindowStyle Hidden
    }
})
$script:BtnLatestReport.Add_Click({ Open-LatestReport })
$script:BtnClearLog.Add_Click({ $script:LogBox.Document.Blocks.Clear() })
$script:BtnCopyLog.Add_Click({
    $range = New-Object Windows.Documents.TextRange($script:LogBox.Document.ContentStart, $script:LogBox.Document.ContentEnd)
    [Windows.Clipboard]::SetText($range.Text)
    Add-Log 'Лог скопирован' '#8B9BB4'
})
$script:BtnRelease.Add_Click({ Start-Process $script:GithubReleasesUrl })
if ($script:BtnOverlayCancel) {
    $script:BtnOverlayCancel.Add_Click({
        if ($script:TestSync) { $script:TestSync.Cancel = $true }
        if ($script:SiteTestSync) { $script:SiteTestSync.Cancel = $true }
        if ($script:InstallSync) { $script:InstallSync.Cancel = $true }
        $script:TestCancel = $true
        Add-Log 'Остановка...' '#E8C36A'
    })
}
if ($script:BtnOverlayRetry) {
    $script:BtnOverlayRetry.Add_Click({
        Hide-BusyOverlay
        if ($script:OverlayRetryUpdate) {
            $script:OverlayRetryUpdate = $false
            Start-ZapretAutoSetup -Update
        } else {
            Invoke-Browse
            if ($script:Root) { Start-GithubCheck }
        }
    })
}

function Get-ContrastRatio {
    param([string]$Hex1, [string]$Hex2)
    $lum = {
        param([string]$hex)
        $h = $hex.TrimStart('#')
        $vals = @()
        foreach ($i in 0, 2, 4) {
            $c = [Convert]::ToInt32($h.Substring($i, 2), 16) / 255.0
            if ($c -le 0.03928) { $vals += ($c / 12.92) } else { $vals += [Math]::Pow((($c + 0.055) / 1.055), 2.4) }
        }
        return (0.2126 * $vals[0] + 0.7152 * $vals[1] + 0.0722 * $vals[2])
    }
    $l1 = & $lum $Hex1
    $l2 = & $lum $Hex2
    $hi = [Math]::Max($l1, $l2)
    $lo = [Math]::Min($l1, $l2)
    return [Math]::Round((($hi + 0.05) / ($lo + 0.05)), 2)
}

function Test-ThemeContrast {
    param([string]$ThemeName)
    $fails = [System.Collections.Generic.List[string]]::new()
    Set-UiTheme -Name $ThemeName -Persist $false -Refresh $false
    $pairs = @(
        @{ Fg = 'Fg'; Bg = 'Bg'; Min = 4.5 },
        @{ Fg = 'Fg'; Bg = 'CardBg'; Min = 4.5 },
        @{ Fg = 'Fg'; Bg = 'Sidebar'; Min = 4.5 },
        @{ Fg = 'Fg'; Bg = 'FieldBg'; Min = 4.5 },
        @{ Fg = 'MutedFg'; Bg = 'Bg'; Min = 4.5 },
        @{ Fg = 'MutedFg'; Bg = 'CardBg'; Min = 4.5 },
        @{ Fg = 'AccentFg'; Bg = 'Accent'; Min = 4.5 },
        @{ Fg = 'AccentText'; Bg = 'CardBg'; Min = 4.5 },
        @{ Fg = 'DangerFg'; Bg = 'DangerBg'; Min = 4.5 },
        @{ Fg = 'WarnFg'; Bg = 'WarnBg'; Min = 4.5 }
    )
    foreach ($pair in $pairs) {
        $fg = Get-UiColor $pair.Fg $ThemeName
        $bg = Get-UiColor $pair.Bg $ThemeName
        $ratio = Get-ContrastRatio $fg $bg
        if ($ratio -lt $pair.Min) { $fails.Add("$ThemeName $($pair.Fg)/$($pair.Bg)=$ratio") }
    }
    return $fails
}

function Invoke-UiProbe {
    $fails = [System.Collections.Generic.List[string]]::new()
    if (-not $script:PnlSiteBar -or $script:PnlSiteBar.Visibility -ne 'Collapsed') { $fails.Add('site bar') }
    if (-not $script:BtnScan -or $script:BtnScan.Visibility -ne 'Collapsed') { $fails.Add('scan') }
    foreach ($name in @('BtnTestCurrent', 'BtnTestAll', 'BtnCancelTest', 'BtnSiteTestSettings', 'BtnOfficialTest')) {
        $control = Get-Variable -Name $name -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        if (-not $control -or $control.Visibility -ne 'Collapsed') { $fails.Add($name) }
    }
    if (-not $script:PnlExtraSettings -or $script:PnlExtraSettings.Visibility -ne 'Collapsed') { $fails.Add('extra settings') }
    if (-not $script:BtnOverlayCancel) { $fails.Add('overlay cancel') }
    if (-not $script:BtnAutoBest -or [string]$script:BtnAutoBest.Content -ne 'Подобрать лучшую и включить') { $fails.Add('auto label') }
    try { $shownSettings = [ZapretUiHost]::ShowSettings() } catch { $fails.Add('show settings') }
    if (-not $script:ImgBrand.Source -or -not $script:ImgSettingsBrand.Source) { $fails.Add('UI graphics') }
    if (-not $script:BtnRefreshHealth.IsVisible) { $fails.Add('refresh button') }
    $script:SettingsWindow.Width = $script:SettingsWindow.MinWidth
    $script:SettingsWindow.Height = $script:SettingsWindow.MinHeight
    foreach ($check in @(
        @{ Tab = $script:TabHealth; Control = $script:BtnAddCustomHealth },
        @{ Tab = $script:TabLog; Control = $script:LogBox },
        @{ Tab = $script:TabService; Control = $script:BtnBrowse }
    )) {
        $script:SettingsTabs.SelectedItem = $check.Tab
        $script:SettingsWindow.UpdateLayout()
        if (-not $check.Control.IsVisible -or $check.Control.ActualHeight -le 0) { $fails.Add("settings tab $($check.Tab.Name)") }
    }
    Show-BusyOverlay 'Проверка' 'probe' -1 -AllowCancel
    if ([bool][ZapretUiHost]::SettingsIsVisible()) { $fails.Add('overlay hides settings') }
    if (-not $script:PnlOverlay -or $script:PnlOverlay.Visibility -ne 'Visible') { $fails.Add('overlay visible') }
    if (-not $script:BtnOverlayCancel -or $script:BtnOverlayCancel.Visibility -ne 'Visible') { $fails.Add('cancel visible') }
    Hide-BusyOverlay
    if (-not [bool][ZapretUiHost]::SettingsIsVisible()) { $fails.Add('settings restored') }

    foreach ($themeName in @('light', 'dark')) {
        foreach ($msg in @(Test-ThemeContrast -ThemeName $themeName)) { $fails.Add($msg) }
    }
    Set-UiTheme -Name $script:UiThemeName -Persist $false -Refresh $false

    $script:SettingsTabs.SelectedItem = $script:TabService
    foreach ($winPair in @(
        @{ Win = $script:MainWindow; Name = 'main' },
        @{ Win = $script:SettingsWindow; Name = 'settings' }
    )) {
        $w = $winPair.Win
        if (-not $w) { continue }
        foreach ($limit in @(
            @{ W = $w.MinWidth; H = $w.MinHeight; Tag = 'min' },
            @{ W = $w.Width; H = $w.Height; Tag = 'default' }
        )) {
            if ($limit.W -le 0 -or $limit.H -le 0) { continue }
            if ($limit.W -gt [Windows.SystemParameters]::WorkArea.Width -or $limit.H -gt [Windows.SystemParameters]::WorkArea.Height) {
                $fails.Add("$($winPair.Name) $($limit.Tag) too big")
            }
        }
    }

    $path = Join-Path ([IO.Path]::GetTempPath()) 'ZapretGUI-uiprobe.txt'
    $text = if ($fails.Count -eq 0) { 'OK' } else { 'FAIL ' + ($fails -join '; ') }
    [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))
    [Environment]::Exit($(if ($fails.Count -eq 0) { 0 } else { 2 }))
}

$window.Add_Loaded({
    try {
        try { $attachedSettings = [ZapretUiHost]::AttachSettingsOwner() } catch { }
        if ($script:UiProbe) {
            $queuedProbe = $window.Dispatcher.BeginInvoke([Action]{ Invoke-UiProbe })
            return
        }
        try { $attachedSite = [ZapretUiHost]::AttachSiteTestOwner() } catch { }
        if ($script:TxtHost) { $script:TxtHost.Focus() }
        Add-Log 'Ищу zapret рядом с программой...' '#B5BAC1'
        Register-GuiWindowsAutostart
        $cfg = Get-Settings
        if ($cfg -and $null -ne $cfg.FirstRunCompleted) {
            $script:FirstRunCompleted = [bool]$cfg.FirstRunCompleted
        }
        if ($cfg -and $null -ne $cfg.RestartAfterEdit -and $script:ChkRestart) {
            $script:ChkRestart.IsChecked = [bool]$cfg.RestartAfterEdit
        }
        if ($cfg -and $null -ne $cfg.HealthIntervalMinutes) {
            Set-HealthIntervalMinutes -Value $cfg.HealthIntervalMinutes
        } else {
            Set-HealthIntervalMinutes -Value $script:HealthIntervalMinutes
        }
        if ($cfg -and $null -ne $cfg.CustomHealthHosts) {
            Import-CustomHealthHosts $cfg.CustomHealthHosts
        }
        Refresh-CustomHealthListBox
        Update-CustomHealthColumn
        if ($cfg -and $cfg.NotifiedZapretVersion) {
            $script:NotifiedZapretVersion = [string]$cfg.NotifiedZapretVersion
        }
        if ($cfg -and $cfg.LastZapretUpdateCheck) {
            $script:LastZapretUpdateCheck = [string]$cfg.LastZapretUpdateCheck
        }
        if ($cfg -and $cfg.LastGuiUpdateCheck) {
            $script:LastGuiUpdateCheck = [string]$cfg.LastGuiUpdateCheck
        }
        if ($cfg -and $cfg.DeclinedGuiVersion) {
            $script:DeclinedGuiVersion = [string]$cfg.DeclinedGuiVersion
        }
        if ($script:ShowUpdatedNotice) {
            $shownUpdated = [ZapretUiHost]::ShowMain()
            $updatedDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message "Оболочка успешно обновлена до $($script:GuiVersion)."
            $script:ShowUpdatedNotice = $false
        }
        $path = Resolve-ZapretPath
        if ($path) {
            if (-not $script:Root) {
                try { Set-ZapretRoot $path -Silent; Add-Log "Подключено: $path" '#00A8FC' } catch { Add-Log $_.Exception.Message '#F23F42' }
            } else {
                Add-Log "Подключено: $($script:Root)" '#00A8FC'
            }
            try {
                Start-InstalledZapretService
            } catch {
                Add-Log "Не удалось автоматически запустить службу: $($_.Exception.Message)" '#F23F42'
            }
            Start-GithubCheck
            if (-not $script:FirstRunCompleted) {
                Show-FirstRunStrategyOffer
            }
        } else {
            Show-ZapretSetupOffer
        }
        if ($script:StartInTray -and $script:FirstRunCompleted -and $script:Root) {
            $hiddenMain = [ZapretUiHost]::HideMain()
        }
    } catch {
        Add-Log $_.Exception.Message '#F23F42'
    } finally {
        $script:MainUiReady = $true
        if ($script:NextGuiUpdateCheckAt -eq [datetime]::MaxValue) {
            $script:NextGuiUpdateCheckAt = [datetime]::MinValue
        }
    }
})
$window.Add_Closing({
    param($s, $e)
    if ($script:GuiApplyRestart) {
        $script:AllowSettingsClose = $true
        $script:AllowSiteTestClose = $true
        if ($script:SettingsWindow) {
            try { $closedSettings = [ZapretUiHost]::CloseSettings() } catch { }
        }
        if ($script:SiteTestWindow) {
            try { $closedSite = [ZapretUiHost]::CloseSiteTest() } catch { }
        }
        return
    }
    if (-not $script:AllowMainClose) {
        $e.Cancel = $true
        Hide-MainToTray
        return
    }
    if ($script:TestBusy -or $script:SiteTestBusy) {
        $answer = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'YesNo' -Message "Сейчас выполняется тест стратегий.`nЗавершить тест и закрыть программу?"
        if ($answer -ne 'Yes') {
            $e.Cancel = $true
            $script:AllowMainClose = $false
            return
        }
        if ($script:TestSync) { $script:TestSync.Cancel = $true }
        if ($script:SiteTestSync) { $script:SiteTestSync.Cancel = $true }
        Add-Log 'Тест остановлен при закрытии программы' '#E8C36A'
    } elseif ($script:TestSync) {
        $script:TestSync.Cancel = $true
    } elseif ($script:SiteTestSync) {
        $script:SiteTestSync.Cancel = $true
    }
    Save-SettingsSafe
    Stop-Watcher
    Dispose-TrayIcon
    $script:AllowSettingsClose = $true
    $script:AllowSiteTestClose = $true
    if ($script:SettingsWindow) {
        try { $closedSettings = [ZapretUiHost]::CloseSettings() } catch { }
    }
    if ($script:SiteTestWindow) {
        try { $closedSite = [ZapretUiHost]::CloseSiteTest() } catch { }
    }
})

$uiTimer = New-Object Windows.Threading.DispatcherTimer
$uiTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$uiTimer.Add_Tick({
    try {
        if ($script:UiProbe) { return }
        Flush-LogQueue
        Flush-SiteTestLogQueue
        Update-BusyOverlayFromState
        Update-SiteTestProgress
        Complete-ZapretAutoSetup
        Complete-StrategyTests
        Complete-SiteStrategyTests
        Complete-GithubCheck
        Complete-GuiUpdateCheck
        Complete-GuiSelfUpdate
        Complete-ZapretServiceInstall
        Complete-LiveHealthCheck
        if ([ZapretUiHost]::TakeExitRequest()) { Exit-ZapretGui }
        if ([ZapretUiHost]::TakeWatchRefresh()) {
            if ($script:WatchTimer) { $script:WatchTimer.Stop(); $script:WatchTimer.Start() }
        }
        $statusBusy = $script:Restarting -or $script:TestBusy -or $script:SiteTestBusy -or $script:GuiOperationLock
        if (-not $statusBusy -and (Get-Date) -ge $script:NextStatusRefreshAt) {
            $script:NextStatusRefreshAt = (Get-Date).AddSeconds(2)
            Refresh-Status
        }
        $now = Get-Date
        if ($now -ge $script:NextHealthCheckAt) {
            $script:NextHealthCheckAt = $now.AddMinutes($script:HealthIntervalMinutes)
            Start-LiveHealthCheck
        }
        if ($now -ge $script:NextGithubCheckAt) {
            $script:NextGithubCheckAt = $now.Date.AddDays(1)
            Start-GithubCheck
        }
        if ($now -ge $script:NextGuiUpdateCheckAt -and $script:MainUiReady) {
            $script:NextGuiUpdateCheckAt = $now.Date.AddDays(1)
            Start-GuiUpdateCheck
        }
    } catch {
        Add-Log $_.Exception.Message '#F23F42'
    }
})
$uiTimer.Start()

$script:WatchTimer = New-Object Windows.Threading.DispatcherTimer
$script:WatchTimer.Interval = [TimeSpan]::FromMilliseconds(800)
$script:WatchTimer.Add_Tick({
    $script:WatchTimer.Stop()
    try {
        if ($script:Root) {
            $old = @($script:CmbStrategy.Items | ForEach-Object { "$_" })
            Refresh-Strategies
            Refresh-ListCombo
            $new = @($script:CmbStrategy.Items | ForEach-Object { "$_" })
            $added = @($new | Where-Object { $old -notcontains $_ })
            $removed = @($old | Where-Object { $new -notcontains $_ })
            if ($added) { Add-Log ('Новые стратегии: ' + ($added -join ', ')) '#3DDC97' }
            if ($removed) { Add-Log ('Удалены стратегии: ' + ($removed -join ', ')) '#E8C36A' }
        }
    } catch {
        Add-Log $_.Exception.Message '#F23F42'
    }
})

$window.Add_Closed({
    $uiTimer.Stop()
    if ($script:WatchTimer) { $script:WatchTimer.Stop() }
})

try {
    $startedWatch = [ZapretSingleInstance]::StartShowWatcher()
    if ($script:StartInTray) {
        $window.ShowInTaskbar = $false
        $window.WindowState = [Windows.WindowState]::Minimized
    }
    $mainLoopDone = [ZapretUiHost]::StartMainLoop()
} catch {
    $crashPath = Get-GuiCrashLogPath
    try {
        $details = @(
            "Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff')"
            "Message: $($_.Exception.Message)"
            "Exception: $($_.Exception.ToString())"
            "ScriptStackTrace: $($_.ScriptStackTrace)"
            "Position: $($_.InvocationInfo.PositionMessage)"
            "ErrorRecord:"
            ($_ | Out-String)
        ) -join [Environment]::NewLine
        [IO.File]::WriteAllText($crashPath, $details, [Text.UTF8Encoding]::new($false))
    } catch { }
    $crashDlg = Show-ZapretDialog -Title 'ПРОРЫВ' -Buttons 'OK' -Message "$($_.Exception.Message)`nПодробности: $crashPath"
    $sendCrash = Show-ZapretDialog -Title 'Сообщить об ошибке' -Buttons 'YesNo' -Message "Открыть баг-репорт на GitHub с этим сбоем?"
    if ($sendCrash -eq 'Yes') {
        try { Send-BugReport -SkipConfirm } catch { }
    }
} finally {
    $releasedInstance = [ZapretSingleInstance]::Release()
}
