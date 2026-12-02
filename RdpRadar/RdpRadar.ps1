[CmdletBinding()]
param([switch]$ValidateUi,[string]$DataDirectory)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:scanner = $null
$script:timer = $null
$script:mutex = $null
$script:ownsMutex = $false
$script:clients = [System.Collections.Generic.List[System.Diagnostics.Process]]::new()
$originalTemp = $env:TEMP
$originalTmp = $env:TMP

function Write-AppLog {
    param([string]$Message)
    Add-Content -LiteralPath $script:logPath -Value "$(Get-Date -Format o) $Message" -Encoding utf8
}

function Show-AppError {
    param([object]$Failure)
    Write-AppLog "ERREUR : $Failure"
    [void][System.Windows.MessageBox]::Show([string]$Failure,'RDP Radar','OK','Error')
}

function New-HostRow {
    param([string]$Address,[int]$Port,[string]$Name,[bool]$IsFavorite = $false,[string]$Status = 'Non testé')
    [pscustomobject]@{Address=$Address;Port=$Port;Name=$Name;Favorite=$IsFavorite;Star=$(if ($IsFavorite) {'★'} else {''});Status=$Status}
}

function Get-RdpTarget {
    param([string]$Address,[int]$Port)
    $parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($Address,[ref]$parsed) -or
        $parsed.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork -or $Port -lt 1 -or $Port -gt 65535) {
        throw 'Adresse IPv4 ou port invalide.'
    }
    "$($parsed.IPAddressToString):$Port"
}

function Save-Settings {
    $favorites = @($script:rows | Where-Object Favorite | ForEach-Object {
        @{Address=$_.Address;Port=$_.Port;Name=$_.Name}
    })
    $payload = @{Version=1;Network=$Network.Text;Port=$Port.Text;Favorites=$favorites} | ConvertTo-Json -Depth 5
    # Publier le JSON uniquement après l'écriture complète dans le dossier temporaire.
    $tempFile = Join-Path 'C:\TMP\Codex\RdpRadar\runtime' ('settings.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [System.IO.File]::WriteAllText($tempFile,$payload,[System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::Move($tempFile,$script:settingsPath,$true)
    } finally {
        if (Test-Path -LiteralPath $tempFile) { Remove-Item -LiteralPath $tempFile }
    }
}

function Connect-SelectedHost {
    $selected = $Hosts.SelectedItem
    if ($null -eq $selected) { $Status.Text = 'Sélectionnez un poste dans la liste.'; return }
    try {
        $target = Get-RdpTarget $selected.Address $selected.Port
        $id = [guid]::NewGuid().ToString('N')
        Write-AppLog "Commande : mstsc.exe /v:$target"
        $client = Start-Process -FilePath $script:mstsc -ArgumentList @("/v:$target") -PassThru `
            -RedirectStandardOutput (Join-Path $script:logsPath "$id.stdout.log") `
            -RedirectStandardError (Join-Path $script:logsPath "$id.stderr.log")
        $script:clients.Add($client)
        $Status.Text = "Client RDP ouvert pour $target."
        Write-AppLog "Client RDP lancé ; PID=$($client.Id)."
    } catch { Show-AppError $_ }
}

function Update-Scan {
    foreach ($client in @($script:clients.ToArray())) {
        $client.Refresh()
        if ($client.HasExited) {
            Write-AppLog "Client RDP terminé ; PID=$($client.Id), code=$($client.ExitCode)."
            [void]$script:clients.Remove($client)
            $client.Dispose()
        }
    }
    if ($null -eq $script:scanner) { return }
    $hit = $null
    $changed = $false
    while ($script:scanner.Results.TryDequeue([ref]$hit)) {
        $key = "$($hit.Address):$($hit.Port)"
        if ($script:index.ContainsKey($key)) {
            $row = $script:index[$key]
            $row.Status = 'Port TCP ouvert'
            $row.Name = $hit.Name
        } else {
            $row = New-HostRow $hit.Address $hit.Port $hit.Name $false 'Port TCP ouvert'
            $script:rows.Add($row)
            $script:index[$key] = $row
        }
        $changed = $true
        Write-AppLog "Port ouvert : $key ; nom=$($hit.Name)"
    }
    $Progress.Value = $script:scanner.Completed
    $Status.Text = "Scan : $($script:scanner.Completed) / $($script:scanner.Total) adresses — $(@($script:rows | Where-Object Status -eq 'Port TCP ouvert').Count) port(s) ouvert(s)."
    if ($script:scanner.Completion.IsCompleted) {
        if ($script:scanner.Completion.IsFaulted) {
            Show-AppError $script:scanner.Completion.Exception.GetBaseException().Message
            $Status.Text = 'Échec du scan. Consultez le journal.'
        } elseif ($script:scanner.IsCancelled) {
            $Status.Text = "Scan arrêté : $($script:scanner.Completed) / $($script:scanner.Total) adresses."
        } else {
            foreach ($row in $script:rows) {
                if ($row.Status -eq 'Non testé' -and $row.Port -eq $script:scanPort -and $script:scanAddresses.Contains($row.Address)) {
                    $row.Status = 'Non détecté'
                }
            }
            $Status.Text = "Scan terminé — $(@($script:rows | Where-Object Status -eq 'Port TCP ouvert').Count) port(s) ouvert(s). Double-cliquez pour vous connecter."
        }
        Write-AppLog $Status.Text
        $script:scanner = $null
        $Scan.IsEnabled = $true
        $Stop.IsEnabled = $false
        $Network.IsEnabled = $true
        $Port.IsEnabled = $true
        $changed = $true
    }
    if ($changed) { $script:view.Refresh() }
}

try {
    if (-not $IsWindows -or $PSVersionTable.PSVersion.Major -lt 7) { throw 'Windows et PowerShell 7 sont requis.' }
    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
        throw 'Lancez le raccourci RDP Radar, ou utilisez pwsh -NoProfile -STA -File RdpRadar.ps1.'
    }
    foreach ($file in @('Scanner.cs','MainWindow.xaml')) {
        if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $file) -PathType Leaf)) { throw "Fichier requis absent : $file" }
    }
    $script:mstsc = (Get-Command mstsc.exe -CommandType Application -ErrorAction Stop).Source
    New-Item -ItemType Directory -Path 'C:\TMP\Codex\RdpRadar\runtime' -Force | Out-Null
    $env:TEMP = 'C:\TMP\Codex\RdpRadar\runtime'
    $env:TMP = $env:TEMP
    $script:dataPath = if ([string]::IsNullOrWhiteSpace($DataDirectory)) { Join-Path $PSScriptRoot 'data' } else { [System.IO.Path]::GetFullPath($DataDirectory) }
    $script:logsPath = Join-Path $script:dataPath 'logs'
    New-Item -ItemType Directory -Path $script:logsPath -Force | Out-Null
    $script:logPath = Join-Path $script:logsPath "radar-$(Get-Date -Format yyyy-MM-dd).log"
    $script:settingsPath = Join-Path $script:dataPath 'settings.json'
    if (-not $ValidateUi) {
        $hash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($PSScriptRoot.ToLowerInvariant())))
        $script:mutex = [System.Threading.Mutex]::new($false,"Local\RdpRadar-$hash")
        try { $script:ownsMutex = $script:mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $script:ownsMutex = $true }
        if (-not $script:ownsMutex) { throw 'RDP Radar est déjà ouvert pour ce dossier.' }
    }
    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
    if (-not ('RdpRadar.Scanner' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'Scanner.cs') }
    $reader = [System.Xml.XmlReader]::Create((Join-Path $PSScriptRoot 'MainWindow.xaml'))
    try { $script:window = [System.Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Dispose() }
    foreach ($name in @('Network','Port','Scan','Stop','Search','OnlyFavorites','Hosts','Connect','Favorite','Manual','Progress','Status')) {
        Set-Variable -Name $name -Value $script:window.FindName($name) -Scope Script
    }
    $script:rows = [System.Collections.ObjectModel.ObservableCollection[object]]::new()
    $script:index = @{}
    $script:view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:rows)
    $Hosts.ItemsSource = $script:view
    $script:view.Filter = [System.Predicate[object]] {
        param($row)
        $query = $Search.Text.Trim()
        (-not $OnlyFavorites.IsChecked -or $row.Favorite) -and
        ([string]::IsNullOrEmpty($query) -or $row.Name.Contains($query,[StringComparison]::OrdinalIgnoreCase) -or $row.Address.Contains($query,[StringComparison]::OrdinalIgnoreCase))
    }
    $Network.Text = '192.168.1.0/24'
    try {
        $adapter = Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $null -ne $_.IPv4DefaultGateway } | Select-Object -First 1
        if ($null -ne $adapter) {
            $address = @($adapter.IPv4Address | Where-Object { $_.IPAddress -notlike '169.254.*' }) | Select-Object -First 1
            if ($null -ne $address) {
                $prefix = [Math]::Max(20,[int]$address.PrefixLength)
                $Network.Text = "$($address.IPAddress)/$prefix"
            }
        }
    } catch { Write-AppLog "Détection réseau indisponible : $_" }
    if (Test-Path -LiteralPath $script:settingsPath) {
        $settings = Get-Content -LiteralPath $script:settingsPath -Raw | ConvertFrom-Json
        if ($settings.Version -ne 1) { throw 'Version de configuration non prise en charge.' }
        $Network.Text = [string]$settings.Network
        $Port.Text = [string]$settings.Port
        foreach ($entry in @($settings.Favorites)) {
            $key = Get-RdpTarget ([string]$entry.Address) ([int]$entry.Port)
            if (-not $script:index.ContainsKey($key)) {
                $row = New-HostRow $entry.Address $entry.Port $entry.Name $true
                $script:rows.Add($row)
                $script:index[$key] = $row
            }
        }
    }
    $Search.Add_TextChanged({ $script:view.Refresh() })
    $OnlyFavorites.Add_Checked({ $script:view.Refresh() })
    $OnlyFavorites.Add_Unchecked({ $script:view.Refresh() })
    $Connect.Add_Click({ Connect-SelectedHost })
    $Hosts.Add_MouseDoubleClick({
        param($sender,$eventArgs)
        $element = $eventArgs.OriginalSource
        while ($null -ne $element -and $element -isnot [System.Windows.Controls.DataGridRow]) {
            if ($element -is [System.Windows.Media.Visual] -or $element -is [System.Windows.Media.Media3D.Visual3D]) {
                $element = [System.Windows.Media.VisualTreeHelper]::GetParent($element)
            } else { $element = $null }
        }
        if ($null -ne $element) { Connect-SelectedHost }
    })
    $Favorite.Add_Click({
        try {
            $row = $Hosts.SelectedItem
            if ($null -eq $row) { $Status.Text = 'Sélectionnez un poste pour modifier ses favoris.'; return }
            $old = $row.Favorite
            $row.Favorite = -not $old
            $row.Star = $(if ($row.Favorite) {'★'} else {''})
            try { Save-Settings } catch { $row.Favorite=$old; $row.Star=$(if ($old) {'★'} else {''}); throw }
            $script:view.Refresh()
            $Status.Text = 'Favoris enregistrés.'
        } catch { Show-AppError $_ }
    })
    $Manual.Add_Click({
        try {
            $dialog = [System.Windows.Window]::new()
            $dialog.Title='Ajouter un poste'; $dialog.Width=400; $dialog.Height=210
            $dialog.Owner=$script:window; $dialog.WindowStartupLocation='CenterOwner'; $dialog.ResizeMode='NoResize'
            $panel = [System.Windows.Controls.StackPanel]::new(); $panel.Margin=20
            $label = [System.Windows.Controls.TextBlock]::new(); $label.Text='Adresse IPv4 (le port est celui de la fenêtre principale)'
            $input = [System.Windows.Controls.TextBox]::new(); $input.Margin='0,12,0,12'
            $ok = [System.Windows.Controls.Button]::new(); $ok.Content='Ajouter aux favoris'; $ok.IsDefault=$true
            $ok.Add_Click({ $dialog.DialogResult=$true }.GetNewClosure())
            [void]$panel.Children.Add($label); [void]$panel.Children.Add($input); [void]$panel.Children.Add($ok)
            $dialog.Content=$panel
            if ($dialog.ShowDialog()) {
                $target = Get-RdpTarget $input.Text.Trim() ([int]$Port.Text)
                $ip = $target.Split(':')[0]
                if ($script:index.ContainsKey($target)) { $row=$script:index[$target] } else {
                    $row=New-HostRow $ip ([int]$Port.Text) $ip
                    $script:rows.Add($row); $script:index[$target]=$row
                }
                $old=$row.Favorite; $row.Favorite=$true; $row.Star='★'
                try { Save-Settings } catch { $row.Favorite=$old; $row.Star=$(if ($old) {'★'} else {''}); throw }
                $script:view.Refresh()
            }
        } catch { Show-AppError $_ }
    })
    $Scan.Add_Click({
        try {
            $candidate = [RdpRadar.Scanner]::new()
            $scanPort = 0
            if (-not [int]::TryParse($Port.Text,[ref]$scanPort) -or $scanPort -lt 1 -or $scanPort -gt 65535) { throw 'Port invalide (1 à 65535).' }
            $addresses = [RdpRadar.Scanner]::Expand($Network.Text)
            Save-Settings
            foreach ($row in @($script:rows)) {
                if (-not $row.Favorite) { $script:rows.Remove($row); $script:index.Remove("$($row.Address):$($row.Port)") }
                else { $row.Status = 'Non testé' }
            }
            $script:scanAddresses = [System.Collections.Generic.HashSet[string]]::new([string[]]$addresses)
            $script:scanPort = $scanPort
            Write-AppLog "Scan TCP : réseau=$($Network.Text) ; port=$scanPort ; timeout=600 ms ; parallélisme=64"
            $candidate.Start($Network.Text,$scanPort,600,64)
            $script:scanner=$candidate
            $Progress.Maximum=$candidate.Total; $Progress.Value=0
            $Scan.IsEnabled=$false; $Stop.IsEnabled=$true; $Network.IsEnabled=$false; $Port.IsEnabled=$false
            $script:view.Refresh()
            $Status.Text = 'Scan en cours…'
        } catch { Show-AppError $_ }
    })
    $Stop.Add_Click({ if ($null -ne $script:scanner) { $script:scanner.Cancel(); $Stop.IsEnabled=$false } })
    $script:timer = [System.Windows.Threading.DispatcherTimer]::new()
    $script:timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $script:timer.Add_Tick({ try { Update-Scan } catch { Show-AppError $_; $script:timer.Stop() } })
    $script:window.Add_Closing({ if ($null -ne $script:scanner) { $script:scanner.Cancel() }; $script:timer.Stop() })
    Write-AppLog 'Interface chargée.'
    if ($ValidateUi) { 'PASS : interface WPF chargée et événements raccordés.' }
    else { $script:timer.Start(); [void]$script:window.ShowDialog() }
} catch {
    if ($null -ne (Get-Variable logPath -Scope Script -ErrorAction SilentlyContinue)) { Write-AppLog "ERREUR FATALE : $_" }
    if (-not $ValidateUi -and ('System.Windows.MessageBox' -as [type])) { [void][System.Windows.MessageBox]::Show([string]$_,'RDP Radar','OK','Error') }
    throw
} finally {
    if ($null -ne $script:scanner) { $script:scanner.Cancel() }
    if ($null -ne $script:timer) { $script:timer.Stop() }
    foreach ($client in $script:clients) { $client.Dispose() }
    if ($script:ownsMutex) { $script:mutex.ReleaseMutex() }
    if ($null -ne $script:mutex) { $script:mutex.Dispose() }
    $env:TEMP=$originalTemp; $env:TMP=$originalTmp
}
