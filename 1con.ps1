<#
    1con Toolkit
    Run (PowerShell):   irm https://get.1con.eu | iex

    To add a new tool: write a function and add an entry to the $Tools
    array (see the "TOOL LIST" section below).
#>

& {

$ScriptUrl = 'https://get.1con.eu'
$AppTitle  = '1con Toolkit'

# ============================================================================
#  STARTUP CHECKS
# ============================================================================

if ($env:OS -ne 'Windows_NT') {
    Write-Host '1con Toolkit runs on Windows only.' -ForegroundColor Red
    return
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Administrator rights are required. Opening a new window as Administrator...' -ForegroundColor Yellow
    $hostExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
    try {
        Start-Process -FilePath $hostExe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm '$ScriptUrl' | iex`""
    } catch {
        Write-Host 'Elevation was cancelled.' -ForegroundColor Red
    }
    return
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Win32 calls used to hide the PowerShell window while the toolkit is open
if (-not ('OneCon.Win32' -as [type])) {
    Add-Type -Namespace OneCon -Name Win32 -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")]   public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")]   public static extern bool IsWindowVisible(IntPtr hWnd);
[DllImport("user32.dll")]   public static extern IntPtr GetAncestor(IntPtr hWnd, uint gaFlags);
'@
}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# ============================================================================
#  HELPERS
# ============================================================================

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('Info', 'OK', 'Warn', 'Error')][string]$Level = 'Info'
    )
    $prefix = @{ Info = '[*]'; OK = '[+]'; Warn = '[!]'; Error = '[x]' }[$Level]
    $color  = @{ Info = 'Gray'; OK = 'Green'; Warn = 'Yellow'; Error = 'Red' }[$Level]
    $line   = '{0} {1} {2}' -f (Get-Date -Format 'HH:mm:ss'), $prefix, $Message
    # Once the window is open, messages go only to its log box, not to the console
    if ($LogBox -and -not $LogBox.IsDisposed) {
        $LogBox.AppendText($line + [Environment]::NewLine)
        [System.Windows.Forms.Application]::DoEvents()
    } else {
        Write-Host $line -ForegroundColor $color
    }
}

# Waits until a condition is true without freezing the window.
function Wait-Until {
    param([scriptblock]$Condition, [int]$TimeoutSec = 60)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not (& $Condition)) {
        if ($sw.Elapsed.TotalSeconds -ge $TimeoutSec) { return $false }
        Start-Sleep -Milliseconds 250
        [System.Windows.Forms.Application]::DoEvents()
    }
    return $true
}

function Invoke-Process {
    param([string]$FilePath, [string]$Arguments, [int]$TimeoutSec = 120)
    $p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -PassThru -WindowStyle Hidden
    $null = Wait-Until -Condition { $p.HasExited } -TimeoutSec $TimeoutSec
    if ($p.HasExited) { return $p.ExitCode }
    return $null
}

# Finds the user signed in at the computer (not necessarily the account that
# entered the admin password) and that user's folders.
function Get-TargetUser {
    $current = [Security.Principal.WindowsIdentity]::GetCurrent()
    $target = [pscustomobject]@{
        Name    = $current.Name
        Sid     = $current.User.Value
        Profile = $env:USERPROFILE
        AppData = $env:APPDATA
        Desktop = [Environment]::GetFolderPath('Desktop')
    }

    $account = $null
    try { $account = (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).UserName } catch {}
    if (-not $account) {
        # e.g. over RDP, Win32_ComputerSystem reports no user
        try {
            $owner = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop |
                     Select-Object -First 1 | Invoke-CimMethod -MethodName GetOwner
            if ($owner.User) { $account = "$($owner.Domain)\$($owner.User)" }
        } catch {}
    }
    if (-not $account) { return $target }

    try {
        $sid = ([Security.Principal.NTAccount]$account).Translate([Security.Principal.SecurityIdentifier]).Value
    } catch { return $target }
    if ($sid -eq $target.Sid) { return $target }

    $profilePath = (Get-CimInstance Win32_UserProfile -Filter "SID='$sid'" -ErrorAction SilentlyContinue).LocalPath
    if (-not $profilePath) { return $target }

    # Read the user's folders from their own registry hive (also handles OneDrive\Desktop)
    $shellKey = Get-Item "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" -ErrorAction SilentlyContinue
    $resolve = {
        param($valueName, $default)
        $raw = $null
        if ($shellKey) { $raw = $shellKey.GetValue($valueName, $null, 'DoNotExpandEnvironmentNames') }
        if (-not $raw) { return $default }
        $raw = $raw -ireplace '%USERPROFILE%', $profilePath.Replace('$', '$$')
        return [Environment]::ExpandEnvironmentVariables($raw)
    }

    return [pscustomobject]@{
        Name    = $account
        Sid     = $sid
        Profile = $profilePath
        AppData = & $resolve 'AppData' (Join-Path $profilePath 'AppData\Roaming')
        Desktop = & $resolve 'Desktop' (Join-Path $profilePath 'Desktop')
    }
}

# Deletes a folder, with a safeguard: only folders named AnyDesk* are removed.
function Remove-AnyDeskFolder {
    param([string]$Path)
    if (-not $Path) { return }
    if ((Split-Path $Path -Leaf) -notlike 'AnyDesk*') {
        Write-Log "Skipped (not an AnyDesk folder): $Path" Warn
        return
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Log "Not found: $Path"
        return
    }
    for ($i = 1; $i -le 3; $i++) {
        try {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
            Write-Log "Deleted: $Path" OK
            return
        } catch {
            Get-Process -Name 'AnyDesk*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
        }
    }
    Write-Log "Could not delete: $Path" Error
}

# ============================================================================
#  ANYDESK
# ============================================================================

function Get-AnyDeskInstallations {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    @(Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'AnyDesk*' })
}

function Get-ExeFromCommand {
    param([string]$Command)
    if ($Command -match '^\s*"([^"]+)"')     { return $Matches[1] }
    if ($Command -match '^\s*(.+?\.exe)\b') { return $Matches[1] }
    return $null
}

function Stop-AnyDesk {
    $services = @(Get-Service -Name 'AnyDesk*' -ErrorAction SilentlyContinue)
    if ($services.Count -eq 0) { Write-Log 'No AnyDesk service found.' }
    foreach ($s in $services) {
        if ($s.Status -ne 'Stopped') {
            Write-Log "Stopping service '$($s.Name)'..."
            try {
                Stop-Service -Name $s.Name -Force -ErrorAction Stop
                Write-Log "Service '$($s.Name)' stopped." OK
            } catch {
                Write-Log "Failed to stop '$($s.Name)': $($_.Exception.Message)" Warn
            }
        } else {
            Write-Log "Service '$($s.Name)' was already stopped."
        }
    }

    $procs = @(Get-Process -Name 'AnyDesk*' -ErrorAction SilentlyContinue)
    if ($procs.Count -gt 0) {
        Write-Log "Ending $($procs.Count) AnyDesk process(es)..."
        $procs | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
    }
}

function Uninstall-AnyDesk {
    $installs = Get-AnyDeskInstallations
    $knownExes = @(
        (Join-Path ${env:ProgramFiles(x86)} 'AnyDesk\AnyDesk.exe'),
        (Join-Path $env:ProgramFiles 'AnyDesk\AnyDesk.exe')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique

    if ($installs.Count -eq 0 -and -not $knownExes) {
        Write-Log 'AnyDesk is not installed.'
        return
    }

    $installDirs = New-Object System.Collections.Generic.List[string]
    $exesUsed    = New-Object System.Collections.Generic.List[string]
    foreach ($e in $knownExes) { $installDirs.Add((Split-Path $e -Parent)) }

    foreach ($app in $installs) {
        Write-Log "Found installed: $($app.DisplayName) $($app.DisplayVersion)"
        if ($app.InstallLocation) { $installDirs.Add($app.InstallLocation.TrimEnd('\')) }

        $cmd = "$($app.UninstallString)"
        if ($app.WindowsInstaller -eq 1 -or $cmd -match 'msiexec') {
            $code = $app.PSChildName
            if ($code -notmatch '^\{.+\}$' -and $cmd -match '(\{[0-9A-Fa-f\-]+\})') { $code = $Matches[1] }
            Write-Log "Uninstalling MSI $code ..."
            $rc = Invoke-Process -FilePath 'msiexec.exe' -Arguments "/x $code /qn /norestart"
            Write-Log "msiexec finished with exit code $rc"
        } else {
            $exe = Get-ExeFromCommand $cmd
            if (-not $exe -or -not (Test-Path -LiteralPath $exe)) {
                Write-Log "Uninstaller not found ($cmd)." Warn
                continue
            }
            $installDirs.Add((Split-Path $exe -Parent))
            $exesUsed.Add($exe)
            Write-Log 'Running silent uninstall...'
            $null = Invoke-Process -FilePath $exe -Arguments '--remove'
        }
    }

    # Installation without a registry entry: use the exe directly
    if ($installs.Count -eq 0) {
        foreach ($e in $knownExes) {
            Write-Log "Running silent uninstall from $e ..."
            $exesUsed.Add($e)
            $null = Invoke-Process -FilePath $e -Arguments '--remove'
        }
    }

    # AnyDesk may hand the uninstall over to another process, so wait for it
    $gone = Wait-Until -Condition { (Get-AnyDeskInstallations).Count -eq 0 } -TimeoutSec 60
    if (-not $gone) {
        Write-Log 'AnyDesk still appears installed, trying an alternative command...' Warn
        foreach ($e in ($exesUsed | Select-Object -Unique)) {
            if (Test-Path -LiteralPath $e) { $null = Invoke-Process -FilePath $e -Arguments '--uninstall --silent' }
        }
        $gone = Wait-Until -Condition { (Get-AnyDeskInstallations).Count -eq 0 } -TimeoutSec 60
    }

    # Clean up leftovers
    Get-Process -Name 'AnyDesk*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    foreach ($s in @(Get-Service -Name 'AnyDesk*' -ErrorAction SilentlyContinue)) {
        Write-Log "Removing leftover service: $($s.Name)"
        & sc.exe delete $s.Name | Out-Null
    }
    foreach ($d in ($installDirs | Select-Object -Unique)) { Remove-AnyDeskFolder $d }

    if ($gone) { Write-Log 'AnyDesk was uninstalled.' OK }
    else       { Write-Log 'The uninstall may not have fully completed; check Installed apps.' Warn }
}

function Save-LatestAnyDesk {
    param([string]$DestinationFolder)
    if (-not (Test-Path -LiteralPath $DestinationFolder)) {
        New-Item -ItemType Directory -Path $DestinationFolder -Force | Out-Null
    }
    $url  = 'https://download.anydesk.com/AnyDesk.exe'
    $dest = Join-Path $DestinationFolder 'AnyDesk.exe'

    Write-Log "Downloading from $url ..."
    $oldPref = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'   # much faster downloads in Windows PowerShell 5.1
    try {
        Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -ErrorAction Stop
    } catch {
        Write-Log "Download failed: $($_.Exception.Message)" Error
        return
    } finally {
        $ProgressPreference = $oldPref
    }

    $sig = Get-AuthenticodeSignature -FilePath $dest
    if ($sig.Status -eq 'Valid') {
        Write-Log "Valid digital signature: $($sig.SignerCertificate.Subject)" OK
    } else {
        Write-Log "Warning: the file's digital signature status is '$($sig.Status)'." Warn
    }
    $ver = (Get-Item -LiteralPath $dest).VersionInfo.ProductVersion
    Write-Log "AnyDesk $ver saved to $dest" OK
}

function Invoke-AnyDeskReset {
    $user = Get-TargetUser
    Write-Log "User: $($user.Name)"

    Write-Log '--- Step 1/4: Stop AnyDesk ---'
    Stop-AnyDesk

    Write-Log '--- Step 2/4: Uninstall ---'
    Uninstall-AnyDesk

    Write-Log '--- Step 3/4: Delete AnyDesk folders ---'
    Remove-AnyDeskFolder (Join-Path $user.AppData 'AnyDesk')
    Remove-AnyDeskFolder (Join-Path $env:ProgramData 'AnyDesk')   # settings/ID of the installed version

    Write-Log '--- Step 4/4: Download latest version to the Desktop ---'
    Save-LatestAnyDesk -DestinationFolder $user.Desktop
}

# ============================================================================
#  OTHER TOOLS
# ============================================================================

function Get-LocalIPv4 {
    # Prefer adapters that are up and have a default gateway (the ones actually in use)
    $result = @()
    try {
        $result = @(Get-NetIPConfiguration -ErrorAction Stop |
            Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
            ForEach-Object {
                foreach ($ip in $_.IPv4Address) {
                    [pscustomobject]@{ Address = $ip.IPAddress; Adapter = $_.InterfaceAlias; Gateway = $_.IPv4DefaultGateway.NextHop }
                }
            })
    } catch {}
    if ($result.Count -eq 0) {
        $result = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
            ForEach-Object { [pscustomobject]@{ Address = $_.IPAddress; Adapter = $_.InterfaceAlias; Gateway = $null } })
    }
    return $result
}

function Get-PublicIP {
    $services = @('https://api.ipify.org', 'https://ifconfig.me/ip', 'https://icanhazip.com')
    foreach ($url in $services) {
        try {
            $ip = (Invoke-RestMethod -Uri $url -TimeoutSec 5 -UseBasicParsing -ErrorAction Stop).ToString().Trim()
            if ($ip -match '^[0-9a-fA-F\.:]+$') { return $ip }
        } catch {}
    }
    return $null
}

function Show-SystemInfo {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    Write-Log "Computer: $env:COMPUTERNAME"
    Write-Log "Windows: $($os.Caption) (version $($os.Version), build $($os.BuildNumber))"
    Write-Log "Signed-in user: $($cs.UserName)"
    Write-Log ("RAM: {0} GB" -f [math]::Round($cs.TotalPhysicalMemory / 1GB, 1))

    $local = @(Get-LocalIPv4)
    if ($local.Count -eq 0) {
        Write-Log 'Internal IP: not found' Warn
    } else {
        foreach ($l in $local) {
            $gw = if ($l.Gateway) { ", gateway $($l.Gateway)" } else { '' }
            Write-Log "Internal IP: $($l.Address) ($($l.Adapter)$gw)"
        }
    }

    Write-Log 'Public IP: checking...'
    $public = Get-PublicIP
    if ($public) { Write-Log "Public IP: $public" } else { Write-Log 'Public IP: could not be determined (no internet?)' Warn }

    $ad = Get-AnyDeskInstallations | Select-Object -First 1
    if ($ad) { Write-Log "AnyDesk: $($ad.DisplayVersion) installed" } else { Write-Log 'AnyDesk: not installed' }
}

# ============================================================================
#  EXTERNAL SCRIPTS
# ============================================================================

# Runs a third-party script in its own Windows PowerShell window, so the
# toolkit stays responsive. The new window inherits Administrator rights.
function Start-ExternalScript {
    param([string]$Name, [string]$Command)
    Write-Log "Launching $Name in a new window..."
    Write-Log "Command: $Command"
    try {
        # -EncodedCommand avoids any quoting problems with the command text
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Command))
        Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -NoExit -EncodedCommand $encoded" -ErrorAction Stop
        Write-Log "$Name started. Follow its own window." OK
    } catch {
        Write-Log "Could not start $Name : $($_.Exception.Message)" Error
    }
}

# ============================================================================
#  TOOL LIST  (each entry = one button)
# ============================================================================

$Tools = @(
    @{
        Group   = 'Tools'
        Name    = 'AnyDesk Reset'
        Tip     = 'Stops AnyDesk, uninstalls it, deletes its settings folders and downloads the latest version to the Desktop.'
        Confirm = "This will:`n`n1. Stop AnyDesk`n2. Uninstall it`n3. Delete the AppData\Roaming\AnyDesk folder (and ProgramData\AnyDesk)`n4. Download the latest version to the Desktop`n`nAnyDesk will get a new ID and its settings will be lost. Continue?"
        Action  = { Invoke-AnyDeskReset }
    },
    @{
        Group   = 'Tools'
        Name    = 'System Info'
        Tip     = 'Shows basic information about this computer, including internal and public IP.'
        Confirm = $null
        Action  = { Show-SystemInfo }
    },
    @{
        Group   = 'External tools'
        Name    = 'Chris Titus WinUtil'
        Tip     = 'Opens Chris Titus Tech''s Windows Utility in a new window (christitus.com/win).'
        Confirm = $null
        Action  = { Start-ExternalScript -Name 'Chris Titus WinUtil' -Command 'iwr -useb https://christitus.com/win | iex' }
    },
    @{
        Group   = 'External tools'
        Name    = 'Windows10Debloater'
        Tip     = 'Opens Sycnex''s Windows10Debloater GUI in a new window (git.io/debloat).'
        Confirm = $null
        Action  = { Start-ExternalScript -Name 'Windows10Debloater' -Command 'iwr -useb https://git.io/debloat | iex' }
    },
    @{
        Group   = 'External tools'
        Name    = 'Win11Debloat'
        Tip     = 'Opens Raphire''s Win11Debloat in a new window (debloat.raphi.re). Actively maintained, works on Windows 10 and 11.'
        Confirm = $null
        Action  = { Start-ExternalScript -Name 'Win11Debloat' -Command '& ([scriptblock]::Create((irm "https://debloat.raphi.re/")))' }
    }
)

# ============================================================================
#  WINDOW
# ============================================================================

[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text          = $AppTitle
$form.Size          = New-Object System.Drawing.Size(820, 520)
$form.MinimumSize   = New-Object System.Drawing.Size(640, 400)
$form.StartPosition = 'CenterScreen'
$form.Font          = New-Object System.Drawing.Font('Segoe UI', 10)

$LogBox = New-Object System.Windows.Forms.TextBox
$LogBox.Multiline  = $true
$LogBox.ReadOnly   = $true
$LogBox.ScrollBars = 'Vertical'
$LogBox.Dock       = 'Fill'
$LogBox.Font       = New-Object System.Drawing.Font('Consolas', 9.5)
$LogBox.BackColor  = [System.Drawing.Color]::FromArgb(24, 24, 24)
$LogBox.ForeColor  = [System.Drawing.Color]::Gainsboro

$panel = New-Object System.Windows.Forms.FlowLayoutPanel
$panel.Dock          = 'Left'
$panel.Width         = 270
$panel.FlowDirection = 'TopDown'
$panel.WrapContents  = $false
$panel.AutoScroll    = $true
$panel.Padding       = New-Object System.Windows.Forms.Padding(12)

$header = New-Object System.Windows.Forms.Label
$header.Text     = $AppTitle
$header.Font     = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
$header.AutoSize = $true
$header.Margin   = New-Object System.Windows.Forms.Padding(3, 0, 3, 14)
$panel.Controls.Add($header)

$toolTip = New-Object System.Windows.Forms.ToolTip
$lastGroup = $null

foreach ($tool in $Tools) {
    if ($tool.Group -and $tool.Group -ne $lastGroup) {
        $groupLabel = New-Object System.Windows.Forms.Label
        $groupLabel.Text      = $tool.Group.ToUpper()
        $groupLabel.Font      = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
        $groupLabel.ForeColor = [System.Drawing.Color]::DimGray
        $groupLabel.AutoSize  = $true
        $topMargin = if ($lastGroup) { 16 } else { 0 }
        $groupLabel.Margin    = New-Object System.Windows.Forms.Padding(3, $topMargin, 3, 4)
        $panel.Controls.Add($groupLabel)
        $lastGroup = $tool.Group
    }

    $btn = New-Object System.Windows.Forms.Button
    $btn.Text   = $tool.Name
    $btn.Width  = 236
    $btn.Height = 42
    $btn.Tag    = $tool
    $toolTip.SetToolTip($btn, $tool.Tip)

    $btn.Add_Click({
        param($btnSender, $evt)
        $t = $btnSender.Tag
        if ($t.Confirm) {
            $answer = [System.Windows.Forms.MessageBox]::Show(
                $t.Confirm, $AppTitle,
                [System.Windows.Forms.MessageBoxButtons]::YesNo,
                [System.Windows.Forms.MessageBoxIcon]::Warning)
            if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        }
        $panel.Enabled = $false
        $form.UseWaitCursor = $true
        Write-Log "===== $($t.Name) ====="
        try {
            & $t.Action
            Write-Log "Done: $($t.Name)" OK
        } catch {
            Write-Log "Error: $($_.Exception.Message)" Error
        } finally {
            $panel.Enabled = $true
            $form.UseWaitCursor = $false
        }
    })
    $panel.Controls.Add($btn)
}

# Order matters: add the Fill control first, then the Left one
$form.Controls.Add($LogBox)
$form.Controls.Add($panel)

# The PowerShell window behind the toolkit. In Windows Terminal, GetConsoleWindow
# returns a hidden helper window, so we take its owner (the real terminal window).
$ConsoleWindow = [OneCon.Win32]::GetConsoleWindow()
if ($ConsoleWindow -ne [IntPtr]::Zero) {
    $root = [OneCon.Win32]::GetAncestor($ConsoleWindow, 3)   # GA_ROOTOWNER
    if ($root -ne [IntPtr]::Zero) { $ConsoleWindow = $root }
}
$ConsoleState = @{ Hidden = $false }

$form.Add_Shown({
    if ($ConsoleWindow -ne [IntPtr]::Zero -and [OneCon.Win32]::IsWindowVisible($ConsoleWindow)) {
        [void][OneCon.Win32]::ShowWindow($ConsoleWindow, 0)   # SW_HIDE
        $ConsoleState.Hidden = $true
    }
    $form.Activate()
    Write-Log "$AppTitle ready. Pick a tool on the left."
})

try {
    [void]$form.ShowDialog()
} finally {
    # Always bring the PowerShell window back, even if something went wrong
    if ($ConsoleState.Hidden) { [void][OneCon.Win32]::ShowWindow($ConsoleWindow, 5) }   # SW_SHOW
    $form.Dispose()
}

}
