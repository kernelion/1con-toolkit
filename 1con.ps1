<#
    1con Toolkit v1.1.1
    Changelog: https://github.com/kernelion/1con-toolkit/blob/main/CHANGELOG.md
    Run (PowerShell):   irm https://get.1con.eu | iex

    To add a new tool: write a function and add an entry to the $Tools
    array (see the "TOOL LIST" section below).
#>

& {

$ScriptUrl  = 'https://get.1con.eu'
$AppTitle   = '1con Toolkit'
$AppVersion = '1.1.1'   # bump on every change and add an entry to CHANGELOG.md
$HomeUrl    = 'https://1con.eu'
$UserAgent  = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) 1conToolkit'
$Deg        = [char]0x00B0

# Branding (taken from 1con.eu: --oc-red, site logo and favicon)
$LogoUrl   = 'https://1con.eu/wp-content/uploads/2021/12/1con_2019_red_320x132.png'
$IconUrl    = 'https://1con.eu/wp-content/uploads/2021/12/1con_favicon_red_white.png'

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
$BrandRed = [System.Drawing.Color]::FromArgb(0xE8, 0x00, 0x00)   # 1con.eu red (#e80000)
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# Win32 calls used to hide the PowerShell window while the toolkit is open
if (-not ('OneCon.Win32' -as [type])) {
    Add-Type -Namespace OneCon -Name Win32 -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")]   public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")]   public static extern bool IsWindowVisible(IntPtr hWnd);
[DllImport("user32.dll")]   public static extern IntPtr GetAncestor(IntPtr hWnd, uint gaFlags);
'@
}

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
        Start-Sleep -Milliseconds 150
        [System.Windows.Forms.Application]::DoEvents()
    }
    return $true
}

function Invoke-Process {
    param([string]$FilePath, [string]$Arguments, [int]$TimeoutSec = 120, [switch]$Visible)
    $startArgs = @{ FilePath = $FilePath; PassThru = $true; WindowStyle = 'Hidden' }
    if ($Visible) { $startArgs.WindowStyle = 'Normal' }
    if ($Arguments) { $startArgs.ArgumentList = $Arguments }
    $p = Start-Process @startArgs
    $null = Wait-Until -Condition { $p.HasExited } -TimeoutSec $TimeoutSec
    if ($p.HasExited) { return $p.ExitCode }
    return $null
}

function New-WebClient {
    param([string]$Agent = $UserAgent)
    $wc = New-Object System.Net.WebClient
    $wc.Headers['User-Agent'] = $Agent
    $wc.Encoding = [Text.Encoding]::UTF8
    return $wc
}

# Downloads a text page without freezing the window.
function Get-WebString {
    param([string]$Url, [int]$TimeoutSec = 20)
    $wc = New-WebClient
    try {
        $task = $wc.DownloadStringTaskAsync([Uri]$Url)
        if (-not (Wait-Until -Condition { $task.IsCompleted } -TimeoutSec $TimeoutSec)) {
            $wc.CancelAsync()
            throw "Timed out while contacting $Url"
        }
        if ($task.IsFaulted) { throw $task.Exception.InnerException }
        return $task.Result
    } finally { $wc.Dispose() }
}

# Downloads raw bytes (e.g. an image) without freezing the window.
function Get-WebBytes {
    param([string]$Url, [int]$TimeoutSec = 8)
    $wc = New-WebClient
    try {
        $task = $wc.DownloadDataTaskAsync([Uri]$Url)
        if (-not (Wait-Until -Condition { $task.IsCompleted } -TimeoutSec $TimeoutSec)) {
            $wc.CancelAsync()
            throw "Timed out while contacting $Url"
        }
        if ($task.IsFaulted) { throw $task.Exception.InnerException }
        return ,$task.Result
    } finally { $wc.Dispose() }
}

# Returns an image from the web, cached in %TEMP% so it still shows when offline.
function Get-BrandImage {
    param([string]$Url, [string]$CacheName)
    $cache = Join-Path $env:TEMP $CacheName
    $bytes = $null
    try {
        $bytes = Get-WebBytes -Url $Url
        [IO.File]::WriteAllBytes($cache, $bytes)
    } catch {
        if (Test-Path -LiteralPath $cache) { $bytes = [IO.File]::ReadAllBytes($cache) }
    }
    if (-not $bytes -or $bytes.Length -eq 0) { return $null }
    try {
        # The stream must stay open for the lifetime of a GDI+ image
        $ms = New-Object System.IO.MemoryStream(, $bytes)
        return [System.Drawing.Image]::FromStream($ms)
    } catch { return $null }
}

# Downloads a file without freezing the window.
function Invoke-Download {
    param([string]$Url, [string]$OutFile, [int]$TimeoutSec = 1800)
    # SourceForge sends browsers to a "your download will start" page; a download
    # tool's User-Agent gets redirected straight to the file on a mirror.
    $agent = $UserAgent
    if ($Url -match 'sourceforge\.net') { $agent = 'Wget/1.21.4' }
    $wc = New-WebClient -Agent $agent
    try {
        $task = $wc.DownloadFileTaskAsync([Uri]$Url, $OutFile)
        if (-not (Wait-Until -Condition { $task.IsCompleted } -TimeoutSec $TimeoutSec)) {
            $wc.CancelAsync()
            throw 'Download timed out'
        }
        if ($task.IsFaulted) { throw $task.Exception.InnerException }
    } finally { $wc.Dispose() }
    $mb = [math]::Round((Get-Item -LiteralPath $OutFile).Length / 1MB, 1)
    Write-Log "Downloaded $mb MB"
}

# True if the file looks like an installer: EXE (starts with MZ) or MSI (starts with D0 CF).
function Test-InstallerFile {
    param([string]$Path)
    $head = New-Object byte[] 2
    $fs = [IO.File]::OpenRead($Path)
    try { [void]$fs.Read($head, 0, 2) } finally { $fs.Close() }
    $isExe = ($head[0] -eq 0x4D) -and ($head[1] -eq 0x5A)
    $isMsi = ($head[0] -eq 0xD0) -and ($head[1] -eq 0xCF)
    return ($isExe -or $isMsi)
}

# Checks the Authenticode signature of a downloaded file and returns its status
# ('Valid', 'NotSigned', 'HashMismatch', 'UnknownError', ...).
function Test-FileSignature {
    param([string]$Path)
    $sig = Get-AuthenticodeSignature -FilePath $Path
    if ($sig.Status -eq 'Valid') {
        $signer = (($sig.SignerCertificate.Subject -split ',')[0]) -replace '^CN=', ''
        Write-Log "Valid digital signature: $signer" OK
    } else {
        Write-Log "Digital signature status: $($sig.Status)" Warn
    }
    return "$($sig.Status)"
}

# Opens a web page in the default browser as the normal (non-admin) user.
function Open-Url {
    param([string]$Url)
    try { Start-Process -FilePath 'explorer.exe' -ArgumentList $Url }
    catch { Start-Process $Url }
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
    try {
        Invoke-Download -Url $url -OutFile $dest
    } catch {
        Write-Log "Download failed: $($_.Exception.Message)" Error
        return
    }
    [void](Test-FileSignature $dest)
    $ver =(Get-Item -LiteralPath $dest).VersionInfo.ProductVersion
    Write-Log "AnyDesk $ver saved to $dest" OK
}

# Downloads a program to the signed-in user's Desktop (no installation).
function Save-ToDesktop {
    param([string]$Name, [scriptblock]$Resolve)
    $user = Get-TargetUser
    $folder = $user.Desktop
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    try {
        $info = & $Resolve
        $ver = ''
        if ($info.Version) { $ver = " $($info.Version)" }
        $dest = Join-Path $folder $info.File
        Write-Log "Downloading $Name$ver ..."
        Invoke-Download -Url $info.Url -OutFile $dest
        if (-not (Test-InstallerFile $dest)) {
            Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
            throw 'The download is not a program file (the site returned a web page)'
        }
        [void](Test-FileSignature $dest)
        Write-Log "$Name$ver saved to $dest" OK
    } catch {
        Write-Log "$Name : $($_.Exception.Message)" Error
    }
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
#  SYSTEM INFO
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
            $ip = (Get-WebString -Url $url -TimeoutSec 5).Trim()
            if ($ip -match '^[0-9a-fA-F\.:]+$') { return $ip }
        } catch {}
    }
    return $null
}

function Update-PublicIPLabel {
    param([string]$Ip)
    if ($PublicIpLabel -and -not $PublicIpLabel.IsDisposed) {
        $PublicIpLabel.Text = if ($Ip) { "Public IP: $Ip" } else { 'Public IP: not available' }
    }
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
    Update-PublicIPLabel $public

    $ad = Get-AnyDeskInstallations | Select-Object -First 1
    if ($ad) { Write-Log "AnyDesk: $($ad.DisplayVersion) installed" } else { Write-Log 'AnyDesk: not installed' }
}

# ============================================================================
#  DISK HEALTH
# ============================================================================

$SmartNames = @{
    1 = 'Read Error Rate'; 2 = 'Throughput Performance'; 3 = 'Spin-Up Time'; 4 = 'Start/Stop Count'
    5 = 'Reallocated Sectors Count'; 7 = 'Seek Error Rate'; 8 = 'Seek Time Performance'; 9 = 'Power-On Hours'
    10 = 'Spin Retry Count'; 11 = 'Recalibration Retries'; 12 = 'Power Cycle Count'
    170 = 'Available Reserved Space'; 171 = 'Program Fail Count'; 172 = 'Erase Fail Count'
    173 = 'Wear Leveling Count'; 174 = 'Unexpected Power Loss Count'; 175 = 'Power Loss Protection Failure'
    177 = 'Wear Range Delta'; 179 = 'Used Reserved Block Count'; 180 = 'Unused Reserved Block Count'
    181 = 'Program Fail Count'; 182 = 'Erase Fail Count'; 183 = 'Runtime Bad Block'; 184 = 'End-to-End Error'
    187 = 'Reported Uncorrectable Errors'; 188 = 'Command Timeout'; 189 = 'High Fly Writes'
    190 = 'Airflow Temperature'; 191 = 'G-Sense Error Rate'; 192 = 'Power-off Retract Count'
    193 = 'Load/Unload Cycle Count'; 194 = 'Temperature'; 195 = 'Hardware ECC Recovered'
    196 = 'Reallocation Event Count'; 197 = 'Current Pending Sector Count'; 198 = 'Uncorrectable Sector Count'
    199 = 'UltraDMA CRC Error Count'; 200 = 'Write Error Rate'; 202 = 'Percentage Lifetime Used'
    206 = 'Flying Height'; 220 = 'Disk Shift'; 222 = 'Loaded Hours'; 223 = 'Load/Unload Retry Count'
    224 = 'Load Friction'; 225 = 'Load/Unload Cycle Count'; 226 = 'Load-in Time'; 230 = 'GMR Head Amplitude'
    231 = 'SSD Life Left'; 232 = 'Endurance Remaining'; 233 = 'Media Wearout Indicator'
    234 = 'Average/Maximum Erase Count'; 235 = 'Good Block Count'; 240 = 'Head Flying Hours'
    241 = 'Total LBAs Written'; 242 = 'Total LBAs Read'; 249 = 'NAND Writes (1GiB)'; 254 = 'Free Fall Protection'
}

# Reads raw SMART attributes (works for most SATA/IDE disks; not for NVMe, USB or RAID).
# Returns a hashtable: InstanceName -> @{ Attributes = <array of hashtables>; PredictFailure = <bool> }
# Note: written without break/continue and without try/catch inside loops, because those
# combinations trigger "Argument types do not match" in Windows PowerShell 5.1.
function Get-SmartData {
    $map    = @{}
    $data   = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictData -ErrorAction SilentlyContinue)
    $thr    = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictThresholds -ErrorAction SilentlyContinue)
    $status = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction SilentlyContinue)

    foreach ($d in $data) {
        $bytes = [byte[]]$d.VendorSpecific

        # Thresholds by attribute id
        $thresholds = @{}
        $tEntry = @($thr | Where-Object { $_.InstanceName -eq $d.InstanceName }) | Select-Object -First 1
        if ($tEntry) {
            $tBytes = [byte[]]$tEntry.VendorSpecific
            for ($j = 0; ($j -lt 30) -and ((2 + $j * 12 + 1) -lt $tBytes.Length); $j++) {
                $to = 2 + $j * 12
                $tid = [int]$tBytes[$to]
                if ($tid -ne 0 -and -not $thresholds.ContainsKey($tid)) { $thresholds[$tid] = [int]$tBytes[$to + 1] }
            }
        }

        # 30 entries of 12 bytes: id, flags(2), current, worst, raw(6), reserved
        $attrs = New-Object System.Collections.ArrayList
        for ($i = 0; ($i -lt 30) -and ((2 + $i * 12 + 11) -lt $bytes.Length); $i++) {
            $o  = 2 + $i * 12
            $id = [int]$bytes[$o]
            if ($id -ne 0) {
                $raw = [double]0
                for ($b = 10; $b -ge 5; $b--) { $raw = ($raw * 256.0) + [double]$bytes[$o + $b] }
                $name = 'Vendor Specific'
                if ($SmartNames.ContainsKey($id)) { $name = $SmartNames[$id] }
                $threshold = $null
                if ($thresholds.ContainsKey($id)) { $threshold = $thresholds[$id] }
                [void]$attrs.Add(@{
                    Id = $id; Name = $name; Current = [int]$bytes[$o + 3]; Worst = [int]$bytes[$o + 4]
                    Threshold = $threshold; Raw = $raw; RawLow = [int]$bytes[$o + 5]
                })
            }
        }

        $predict = $false
        $st = @($status | Where-Object { $_.InstanceName -eq $d.InstanceName }) | Select-Object -First 1
        if ($st -and $st.PredictFailure) { $predict = $true }
        $map[$d.InstanceName] = @{ Attributes = $attrs.ToArray(); PredictFailure = $predict }
    }
    return $map
}

# --- NVMe SMART / Health Information log (log page 0x02) ---
# Read through IOCTL_STORAGE_QUERY_PROPERTY (works with the Windows NVMe driver, stornvme;
# some vendor or RAID drivers do not support it, and then only Windows data is shown).
$NvmeSource = @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace OneCon {
    public static class Nvme {
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool DeviceIoControl(SafeFileHandle device, uint code, byte[] inBuffer, int inSize, byte[] outBuffer, int outSize, out int returned, IntPtr overlapped);

        public static byte[] GetHealthLog(int diskNumber) {
            using (SafeFileHandle h = CreateFile(@"\\.\PhysicalDrive" + diskNumber, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
                if (h.IsInvalid) { return null; }
                // STORAGE_PROPERTY_QUERY (8 bytes) + STORAGE_PROTOCOL_SPECIFIC_DATA (40 bytes) + log page (512 bytes)
                byte[] buf = new byte[8 + 40 + 512];
                BitConverter.GetBytes(50).CopyTo(buf, 0);   // StorageDeviceProtocolSpecificProperty
                BitConverter.GetBytes(0).CopyTo(buf, 4);    // PropertyStandardQuery
                BitConverter.GetBytes(3).CopyTo(buf, 8);    // ProtocolTypeNvme
                BitConverter.GetBytes(2).CopyTo(buf, 12);   // NVMeDataTypeLogPage
                BitConverter.GetBytes(2).CopyTo(buf, 16);   // NVME_LOG_PAGE_HEALTH_INFO
                BitConverter.GetBytes(0).CopyTo(buf, 20);   // sub value
                BitConverter.GetBytes(40).CopyTo(buf, 24);  // ProtocolDataOffset
                BitConverter.GetBytes(512).CopyTo(buf, 28); // ProtocolDataLength
                int returned;
                if (!DeviceIoControl(h, 0x002D1400, buf, buf.Length, buf, buf.Length, out returned, IntPtr.Zero)) { return null; }
                // Reply: STORAGE_PROTOCOL_DATA_DESCRIPTOR (Version, Size, then the protocol data header at offset 8)
                int offset = BitConverter.ToInt32(buf, 8 + 16);
                int length = BitConverter.ToInt32(buf, 8 + 20);
                if (length < 512 || offset < 0 || 8 + offset + 512 > buf.Length) { return null; }
                byte[] log = new byte[512];
                Array.Copy(buf, 8 + offset, log, 0, 512);
                return log;
            }
        }
    }
}
'@

# Little-endian 128-bit counter as a double (NVMe counters are 16 bytes)
function Get-Le128 {
    param([byte[]]$Bytes, [int]$Offset)
    $low  = [double][BitConverter]::ToUInt64($Bytes, $Offset)
    $high = [double][BitConverter]::ToUInt64($Bytes, $Offset + 8)
    return ($low + $high * 18446744073709551616.0)
}

function Get-NvmeHealth {
    param([int]$DiskNumber)
    if (-not ('OneCon.Nvme' -as [type])) {
        try { Add-Type -TypeDefinition $NvmeSource -ErrorAction Stop } catch { return $null }
    }
    $log = $null
    try { $log = [OneCon.Nvme]::GetHealthLog($DiskNumber) } catch { $log = $null }
    if ($null -eq $log) { return $null }
    if ($log.Length -lt 512) { return $null }

    $cw          = [int]$log[0]
    $tempC       = [int][BitConverter]::ToUInt16($log, 1) - 273
    $spare       = [int]$log[3]
    $spareThr    = [int]$log[4]
    $used        = [int]$log[5]
    $unitsRead   = Get-Le128 $log 32
    $unitsWrite  = Get-Le128 $log 48
    $hostReads   = Get-Le128 $log 64
    $hostWrites  = Get-Le128 $log 80
    $busyMin     = Get-Le128 $log 96
    $cycles      = Get-Le128 $log 112
    $hours       = Get-Le128 $log 128
    $unsafe      = Get-Le128 $log 144
    $mediaErr    = Get-Le128 $log 160
    $errEntries  = Get-Le128 $log 176
    $warnTempMin = [double][BitConverter]::ToUInt32($log, 192)
    $critTempMin = [double][BitConverter]::ToUInt32($log, 196)
    $bytesRead   = $unitsRead * 512000.0
    $bytesWrite  = $unitsWrite * 512000.0

    # Rows for the table: ID, attribute, value, highlight
    $rows = New-Object System.Collections.ArrayList
    [void]$rows.Add(@('01', 'Critical Warning', ('0x{0:X2}' -f $cw), ($cw -ne 0)))
    [void]$rows.Add(@('02', 'Composite Temperature', "$tempC $($Deg)C", ($tempC -ge 70)))
    [void]$rows.Add(@('03', 'Available Spare', "$spare %", ($spare -le $spareThr)))
    [void]$rows.Add(@('04', 'Available Spare Threshold', "$spareThr %", $false))
    [void]$rows.Add(@('05', 'Percentage Used', "$used %", ($used -ge 90)))
    [void]$rows.Add(@('06', 'Data Units Read', ('{0:N0}  ({1})' -f $unitsRead, (Format-Size $bytesRead)), $false))
    [void]$rows.Add(@('07', 'Data Units Written', ('{0:N0}  ({1})' -f $unitsWrite, (Format-Size $bytesWrite)), $false))
    [void]$rows.Add(@('08', 'Host Read Commands', ('{0:N0}' -f $hostReads), $false))
    [void]$rows.Add(@('09', 'Host Write Commands', ('{0:N0}' -f $hostWrites), $false))
    [void]$rows.Add(@('0A', 'Controller Busy Time (minutes)', ('{0:N0}' -f $busyMin), $false))
    [void]$rows.Add(@('0B', 'Power Cycles', ('{0:N0}' -f $cycles), $false))
    [void]$rows.Add(@('0C', 'Power On Hours', ('{0:N0}' -f $hours), $false))
    [void]$rows.Add(@('0D', 'Unsafe Shutdowns', ('{0:N0}' -f $unsafe), $false))
    [void]$rows.Add(@('0E', 'Media and Data Integrity Errors', ('{0:N0}' -f $mediaErr), ($mediaErr -gt 0)))
    [void]$rows.Add(@('0F', 'Number of Error Information Log Entries', ('{0:N0}' -f $errEntries), $false))
    [void]$rows.Add(@('10', 'Warning Temperature Time (minutes)', ('{0:N0}' -f $warnTempMin), ($warnTempMin -gt 0)))
    [void]$rows.Add(@('11', 'Critical Temperature Time (minutes)', ('{0:N0}' -f $critTempMin), ($critTempMin -gt 0)))

    return @{
        CriticalWarning = $cw;  TemperatureC = $tempC; AvailableSpare = $spare; SpareThreshold = $spareThr
        PercentUsed = $used;    PowerCycles = $cycles; PowerOnHours = $hours;  UnsafeShutdowns = $unsafe
        MediaErrors = $mediaErr; BytesRead = $bytesRead; BytesWritten = $bytesWrite
        Rows = $rows.ToArray()
    }
}

# Builds the health information of one physical disk.
function Get-OneDiskHealth {
    param($Disk, $Smart, $Drives)
    $p   = $Disk
    $num = "$($p.DeviceId)"
    $rel = $p | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue | Select-Object -First 1

    # Match the disk to its SMART data through the PNP device id
    $smartEntry = $null
    $wd = @($Drives | Where-Object { "$($_.Index)" -eq $num }) | Select-Object -First 1
    if ($wd -and $wd.PNPDeviceID) {
        $pnp = "$($wd.PNPDeviceID)".ToUpperInvariant()
        $key = @($Smart.Keys | Where-Object { "$_".ToUpperInvariant().StartsWith($pnp) }) | Select-Object -First 1
        if ($key) { $smartEntry = $Smart[$key] }
    }
    $hasSmart = $null -ne $smartEntry
    $attrs = New-Object System.Collections.ArrayList
    $attr  = @{}
    $predictFailure = $false
    if ($hasSmart) {
        $predictFailure = [bool]$smartEntry['PredictFailure']
        foreach ($a in $smartEntry['Attributes']) {
            [void]$attrs.Add($a)
            if (-not $attr.ContainsKey($a.Id)) { $attr[$a.Id] = $a }
        }
    }

    $letters = ''
    if ($num -ne '') {
        $letters = @(Get-Partition -DiskNumber $num -ErrorAction SilentlyContinue |
            Where-Object { "$($_.DriveLetter)" -match '^[A-Za-z]$' } |
            ForEach-Object { "$($_.DriveLetter):" }) -join ' '
    }

    $isSsd = ("$($p.MediaType)" -eq 'SSD') -or ("$($p.BusType)" -eq 'NVMe')

    $nvme = $null
    if ("$($p.BusType)" -eq 'NVMe' -and $num -match '^\d+$') { $nvme = Get-NvmeHealth -DiskNumber ([int]$num) }

    $temp = $null
    if ($rel -and $rel.Temperature) { $temp = [int]$rel.Temperature }
    elseif ($attr.ContainsKey(194)) { $temp = $attr[194].RawLow }
    elseif ($attr.ContainsKey(190)) { $temp = $attr[190].RawLow }

    $hours = $null
    if ($rel -and $rel.PowerOnHours) { $hours = [double]$rel.PowerOnHours }
    elseif ($attr.ContainsKey(9)) { $hours = [double]$attr[9].Raw }

    $cycles = $null
    if ($attr.ContainsKey(12)) { $cycles = [double]$attr[12].Raw }
    elseif ($rel -and $rel.StartStopCycleCount) { $cycles = [double]$rel.StartStopCycleCount }

    $life = $null
    if ($isSsd) {
        if ($rel -and $null -ne $rel.Wear) { $life = 100 - [int]$rel.Wear }
        elseif ($attr.ContainsKey(231)) { $life = [int]$attr[231].Current }
        elseif ($attr.ContainsKey(202)) { $life = 100 - [int]$attr[202].Raw }
        elseif ($attr.ContainsKey(233)) { $life = [int]$attr[233].Current }
        elseif ($attr.ContainsKey(177)) { $life = [int]$attr[177].Current }
        elseif ($attr.ContainsKey(173)) { $life = [int]$attr[173].Current }
        if ($null -ne $life) {
            if ($life -lt 0) { $life = 0 }
            if ($life -gt 100) { $life = 100 }
        }
    }

    # NVMe health log values are the most accurate for NVMe disks
    if ($nvme) {
        if ($nvme.TemperatureC -gt 0) { $temp = $nvme.TemperatureC }
        $hours  = $nvme.PowerOnHours
        $cycles = $nvme.PowerCycles
        $life   = 100 - $nvme.PercentUsed
        if ($life -lt 0) { $life = 0 }
    }

    # Health assessment: 0 = Good, 1 = Caution, 2 = Bad
    $level   = 0
    $reasons = New-Object System.Collections.ArrayList
    $hs = "$($p.HealthStatus)"
    if ($hs -eq 'Unhealthy') { $level = 2; [void]$reasons.Add('Windows reports the disk as Unhealthy') }
    if ($hs -eq 'Warning') { if ($level -lt 1) { $level = 1 }; [void]$reasons.Add('Windows reports a warning for this disk') }
    if ($predictFailure) { $level = 2; [void]$reasons.Add('SMART predicts a failure') }
    foreach ($a in $attrs) {
        if ($null -ne $a.Threshold -and $a.Threshold -gt 0 -and $a.Current -le $a.Threshold) {
            $level = 2; [void]$reasons.Add("$($a.Name) is at or below its threshold")
        }
    }
    foreach ($id in @(5, 197, 198)) {
        if ($attr.ContainsKey($id) -and $attr[$id].Raw -gt 0) {
            if ($level -lt 1) { $level = 1 }
            [void]$reasons.Add("$($attr[$id].Raw) x $($attr[$id].Name)")
        }
    }
    if ($null -ne $life -and $life -le 10) { if ($level -lt 1) { $level = 1 }; [void]$reasons.Add("Only $life% life remaining") }
    if ($nvme) {
        $cw = $nvme.CriticalWarning
        if ($cw -band 1)  { $level = 2; [void]$reasons.Add('Available spare is below its threshold') }
        if ($cw -band 2)  { if ($level -lt 1) { $level = 1 }; [void]$reasons.Add('Temperature is outside the safe range') }
        if ($cw -band 4)  { $level = 2; [void]$reasons.Add('NVMe reliability is degraded') }
        if ($cw -band 8)  { $level = 2; [void]$reasons.Add('The drive has switched to read-only mode') }
        if ($cw -band 16) { if ($level -lt 1) { $level = 1 }; [void]$reasons.Add('Volatile memory backup has failed') }
        if ($nvme.MediaErrors -gt 0) { if ($level -lt 1) { $level = 1 }; [void]$reasons.Add("$($nvme.MediaErrors) media and data integrity errors") }
    }

    $readErrors  = $null
    $writeErrors = $null
    if ($rel) { $readErrors = $rel.ReadErrorsUncorrected; $writeErrors = $rel.WriteErrorsUncorrected }
    if ($readErrors -gt 0) { if ($level -lt 1) { $level = 1 }; [void]$reasons.Add("$readErrors uncorrected read errors") }

    $status = 'Good'
    if ($level -eq 1) { $status = 'Caution' }
    if ($level -eq 2) { $status = 'Bad' }
    if ($hs -eq '' -and -not $hasSmart -and -not $rel -and -not $nvme) { $status = 'Unknown' }

    return [pscustomobject]@{
        Number       = $num
        Model        = "$($p.FriendlyName)".Trim()
        Serial       = "$($p.SerialNumber)".Trim()
        Firmware     = "$($p.FirmwareVersion)".Trim()
        Bus          = "$($p.BusType)"
        MediaType    = "$($p.MediaType)"
        Size         = [double]$p.Size
        Letters      = $letters
        Temperature  = $temp
        PowerOnHours = $hours
        PowerCycles  = $cycles
        Life         = $life
        ReadErrors   = $readErrors
        WriteErrors  = $writeErrors
        WindowsState = $hs
        Status       = $status
        Reasons      = $reasons.ToArray()
        Attributes   = $attrs.ToArray()
        Nvme         = $nvme
    }
}

function Get-DiskHealth {
    $smart  = Get-SmartData
    $drives = @(Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue)
    $phys   = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Sort-Object { [int]('0' + ($_.DeviceId -replace '\D', '')) })
    $disks  = New-Object System.Collections.ArrayList
    foreach ($p in $phys) {
        [void]$disks.Add((Get-OneDiskHealth -Disk $p -Smart $smart -Drives $drives))
    }
    # Callers wrap the result in @(), so return the items one by one (not as a single array)
    return $disks.ToArray()
}

function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { return '{0:N2} TB' -f ($Bytes / 1TB) }
    return '{0:N1} GB' -f ($Bytes / 1GB)
}

function Get-StatusColor {
    param([string]$Status)
    switch ($Status) {
        'Good'    { [System.Drawing.Color]::FromArgb(46, 139, 87) }
        'Caution' { [System.Drawing.Color]::FromArgb(214, 158, 20) }
        'Bad'     { [System.Drawing.Color]::FromArgb(178, 34, 34) }
        default   { [System.Drawing.Color]::Gray }
    }
}

function Update-DiskTabs {
    param($Tabs, $Disks)
    $Tabs.SuspendLayout()
    $Tabs.TabPages.Clear()
    $na = 'n/a'

    foreach ($d in $Disks) {
        $title = "Disk $($d.Number)"
        if ($d.Letters) { $title += "  $($d.Letters)" }
        $page = New-Object System.Windows.Forms.TabPage
        $page.Text = $title
        $page.UseVisualStyleBackColor = $true

        # --- Summary area ---
        $top = New-Object System.Windows.Forms.Panel
        $top.Dock   = 'Top'
        $top.Height = 320

        $badge = New-Object System.Windows.Forms.Label
        $badge.Location  = New-Object System.Drawing.Point(12, 12)
        $badge.Size      = New-Object System.Drawing.Size(160, 120)
        $badge.TextAlign = 'MiddleCenter'
        $badge.Font      = New-Object System.Drawing.Font('Segoe UI', 18, [System.Drawing.FontStyle]::Bold)
        $badge.ForeColor = [System.Drawing.Color]::White
        $badge.BackColor = Get-StatusColor $d.Status
        $badge.Text      = "$($d.Status)"
        if ($null -ne $d.Life) { $badge.Text = "$($d.Status)`n$($d.Life) %" }
        $top.Controls.Add($badge)

        $tempBox = New-Object System.Windows.Forms.Label
        $tempBox.Location    = New-Object System.Drawing.Point(12, 142)
        $tempBox.Size        = New-Object System.Drawing.Size(160, 70)
        $tempBox.TextAlign   = 'MiddleCenter'
        $tempBox.BorderStyle = 'FixedSingle'
        $tempBox.Font        = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)
        $tempBox.Text        = "Temperature`n$na"
        if ($null -ne $d.Temperature) { $tempBox.Text = "Temperature`n$($d.Temperature) $($Deg)C" }
        if ($null -ne $d.Temperature) {
            $tempStatus = 'Good'
            if ($d.Temperature -ge 50) { $tempStatus = 'Caution' }
            if ($d.Temperature -ge 60) { $tempStatus = 'Bad' }
            $tempBox.ForeColor = Get-StatusColor $tempStatus
        }
        $top.Controls.Add($tempBox)

        $rows = @(
            @('Model',            $d.Model),
            @('Serial number',    $(if ($d.Serial) { $d.Serial } else { $na })),
            @('Firmware',         $(if ($d.Firmware) { $d.Firmware } else { $na })),
            @('Interface',        $d.Bus),
            @('Type',             $(if ($d.MediaType -and $d.MediaType -ne 'Unspecified') { $d.MediaType } elseif ($d.Bus -eq 'NVMe') { 'SSD' } else { $na })),
            @('Capacity',         (Format-Size $d.Size)),
            @('Drive letters',    $(if ($d.Letters) { $d.Letters } else { '-' })),
            @('Power-on hours',   $(if ($null -ne $d.PowerOnHours) { '{0:N0} hours ({1:N0} days)' -f $d.PowerOnHours, [math]::Floor($d.PowerOnHours / 24) } else { $na })),
            @('Power-on count',   $(if ($null -ne $d.PowerCycles) { '{0:N0}' -f $d.PowerCycles } else { $na })),
            @('Read / written',   $(if ($d.Nvme) { "$(Format-Size $d.Nvme.BytesRead) / $(Format-Size $d.Nvme.BytesWritten)" } else { $na })),
            @('Read errors',      $(if ($null -ne $d.ReadErrors) { "$($d.ReadErrors) uncorrected" } else { $na })),
            @('Write errors',     $(if ($null -ne $d.WriteErrors) { "$($d.WriteErrors) uncorrected" } else { $na })),
            @('Windows status',   $(if ($d.WindowsState) { $d.WindowsState } else { $na })),
            @('Notes',            $(if ($d.Reasons.Count) { $d.Reasons -join '; ' } else { 'No problems detected' }))
        )
        $y = 12
        foreach ($r in $rows) {
            $k = New-Object System.Windows.Forms.Label
            $k.Text      = $r[0]
            $k.Location  = New-Object System.Drawing.Point(195, $y)
            $k.AutoSize  = $true
            $k.ForeColor = [System.Drawing.Color]::DimGray
            $top.Controls.Add($k)

            $v = New-Object System.Windows.Forms.Label
            $v.Text        = "$($r[1])"
            $v.Location    = New-Object System.Drawing.Point(330, $y)
            $v.AutoSize    = $true
            $v.MaximumSize = New-Object System.Drawing.Size(430, 0)
            $v.Font        = New-Object System.Drawing.Font('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
            if ($r[0] -eq 'Notes' -and $d.Reasons.Count) { $v.ForeColor = Get-StatusColor $d.Status }
            $top.Controls.Add($v)
            $y += 21
        }

        # --- SMART attributes ---
        if ($d.Attributes.Count -gt 0) {
            $list = New-Object System.Windows.Forms.ListView
            $list.View          = 'Details'
            $list.FullRowSelect = $true
            $list.GridLines     = $true
            $list.Dock          = 'Fill'
            $list.Font          = New-Object System.Drawing.Font('Consolas', 9.5)
            [void]$list.Columns.Add('ID', 50)
            [void]$list.Columns.Add('Attribute', 260)
            [void]$list.Columns.Add('Current', 70)
            [void]$list.Columns.Add('Worst', 70)
            [void]$list.Columns.Add('Threshold', 80)
            [void]$list.Columns.Add('Raw value', 150)
            foreach ($a in $d.Attributes) {
                $item = New-Object System.Windows.Forms.ListViewItem(('{0:X2}' -f $a.Id))
                [void]$item.SubItems.Add($a.Name)
                [void]$item.SubItems.Add("$($a.Current)")
                [void]$item.SubItems.Add("$($a.Worst)")
                [void]$item.SubItems.Add($(if ($null -ne $a.Threshold) { "$($a.Threshold)" } else { '-' }))
                [void]$item.SubItems.Add('{0:N0}' -f $a.Raw)
                if ($a.Threshold -gt 0 -and $a.Current -le $a.Threshold) {
                    $item.BackColor = [System.Drawing.Color]::FromArgb(255, 205, 205)
                } elseif ((@(5, 197, 198) -contains $a.Id) -and $a.Raw -gt 0) {
                    $item.BackColor = [System.Drawing.Color]::FromArgb(255, 240, 190)
                }
                [void]$list.Items.Add($item)
            }
            $page.Controls.Add($list)
        } elseif ($d.Nvme) {
            $list = New-Object System.Windows.Forms.ListView
            $list.View          = 'Details'
            $list.FullRowSelect = $true
            $list.GridLines     = $true
            $list.Dock          = 'Fill'
            $list.Font          = New-Object System.Drawing.Font('Consolas', 9.5)
            [void]$list.Columns.Add('ID', 50)
            [void]$list.Columns.Add('Attribute (NVMe SMART / Health Information)', 380)
            [void]$list.Columns.Add('Raw value', 250)
            foreach ($r in $d.Nvme.Rows) {
                $item = New-Object System.Windows.Forms.ListViewItem($r[0])
                [void]$item.SubItems.Add($r[1])
                [void]$item.SubItems.Add($r[2])
                if ($r[3]) { $item.BackColor = [System.Drawing.Color]::FromArgb(255, 240, 190) }
                [void]$list.Items.Add($item)
            }
            $page.Controls.Add($list)
        } else {
            $note = New-Object System.Windows.Forms.Label
            $note.Dock      = 'Fill'
            $note.TextAlign = 'MiddleCenter'
            $note.ForeColor = [System.Drawing.Color]::DimGray
            $note.Text      = 'Detailed SMART attributes are not available for this disk (typical for NVMe, USB or RAID).' +
                              "`nThe summary above uses the health data that Windows reports."
            $page.Controls.Add($note)
        }
        # Order matters: Fill control first, then the Top panel
        $page.Controls.Add($top)
        $Tabs.TabPages.Add($page)
    }
    $Tabs.ResumeLayout()
}

function Show-DiskHealth {
    Write-Log 'Reading disk information...'
    $disks = @(Get-DiskHealth)
    if ($disks.Count -eq 0) { Write-Log 'No disks found.' Warn; return }
    foreach ($d in $disks) {
        $lvl = switch ($d.Status) { 'Good' { 'OK' } 'Caution' { 'Warn' } 'Bad' { 'Error' } default { 'Info' } }
        Write-Log "Disk $($d.Number) - $($d.Model): $($d.Status)" $lvl
    }

    $win = New-Object System.Windows.Forms.Form
    $win.Text          = "Disk Health - $AppTitle"
    $win.Size          = New-Object System.Drawing.Size(820, 680)
    $win.MinimumSize   = New-Object System.Drawing.Size(700, 520)
    $win.StartPosition = 'CenterScreen'
    $win.Font          = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $win.Icon          = $form.Icon

    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Dock = 'Fill'

    $bottom = New-Object System.Windows.Forms.Panel
    $bottom.Dock   = 'Bottom'
    $bottom.Height = 48

    $refresh = New-Object System.Windows.Forms.Button
    $refresh.Text     = 'Refresh'
    $refresh.Size     = New-Object System.Drawing.Size(110, 32)
    $refresh.Location = New-Object System.Drawing.Point(10, 8)
    $refresh.Tag      = $tabs
    $refresh.Add_Click({
        param($btnSender, $evt)
        $w = $btnSender.FindForm()
        $btnSender.Enabled = $false
        $w.UseWaitCursor = $true
        try { Update-DiskTabs -Tabs $btnSender.Tag -Disks @(Get-DiskHealth) }
        finally { $w.UseWaitCursor = $false; $btnSender.Enabled = $true }
    })
    $bottom.Controls.Add($refresh)

    $close = New-Object System.Windows.Forms.Button
    $close.Text     = 'Close'
    $close.Size     = New-Object System.Drawing.Size(110, 32)
    $close.Location = New-Object System.Drawing.Point(($win.ClientSize.Width - 120), 8)
    $close.Anchor   = 'Top, Right'
    $close.Add_Click({ param($btnSender, $evt) $btnSender.FindForm().Close() })
    $bottom.Controls.Add($close)

    $win.Controls.Add($tabs)
    $win.Controls.Add($bottom)
    Update-DiskTabs -Tabs $tabs -Disks $disks
    $win.Show($form)
}

# ============================================================================
#  APP INSTALLER (Ninite-style)
# ============================================================================

function Get-GitHubLatestAsset {
    param([string]$Repo, [string]$Pattern)
    $release = (Get-WebString -Url "https://api.github.com/repos/$Repo/releases/latest") | ConvertFrom-Json
    $asset = $release.assets | Where-Object { $_.name -match $Pattern } | Select-Object -First 1
    if (-not $asset) { throw "No matching installer in the latest $Repo release" }
    return @{ Url = $asset.browser_download_url; File = $asset.name; Version = $release.tag_name }
}

function Get-WinRarLatest {
    $html = Get-WebString -Url 'https://www.rarlab.com/download.htm'
    # Stable English builds only: winrar-x64-723.exe (betas look like winrar-x64-730b2.exe)
    $found = [regex]::Matches($html, 'winrar-x64-(\d{3,4})\.exe') | ForEach-Object { [int]$_.Groups[1].Value }
    if (-not $found) { throw 'Could not find the WinRAR download on rarlab.com' }
    $num = "$(($found | Sort-Object -Descending | Select-Object -First 1))"
    return @{ Url = "https://www.rarlab.com/rar/winrar-x64-$num.exe"; File = "winrar-x64-$num.exe"; Version = $num.Insert($num.Length - 2, '.') }
}

function Get-BleachBitLatest {
    $html = Get-WebString -Url 'https://www.bleachbit.org/download/windows'
    # Main installer only (not the -English variant)
    $versions = @([regex]::Matches($html, 'BleachBit-(\d+\.\d+(?:\.\d+)?)-setup\.exe') |
        ForEach-Object { [version]$_.Groups[1].Value } | Sort-Object -Descending -Unique)
    if ($versions.Count -eq 0) { throw 'Could not find the BleachBit download on bleachbit.org' }
    $v = "$($versions[0])"
    return @{ Url = "https://download.bleachbit.org/BleachBit-$v-setup.exe"; File = "BleachBit-$v-setup.exe"; Version = $v }
}

function Get-CrystalDiskInfoLatest {
    # crystalmark.info points to the current installer on SourceForge
    $html = Get-WebString -Url 'https://crystalmark.info/redirect.php?product=CrystalDiskInfoInstaller'
    $m = [regex]::Match($html, 'sourceforge\.net/projects/crystaldiskinfo/files/([^/"]+)/(CrystalDiskInfo[\w\.]*\.exe)')
    if (-not $m.Success) { throw 'Could not find the CrystalDiskInfo installer on crystalmark.info' }
    $ver  = $m.Groups[1].Value
    $file = $m.Groups[2].Value
    # downloads.sourceforge.net redirects straight to a mirror (no "your download will start" page)
    return @{ Url = "https://downloads.sourceforge.net/project/crystaldiskinfo/$ver/$file"; File = $file; Version = $ver }
}

function Get-NmapLatest {
    $html = Get-WebString -Url 'https://nmap.org/download.html'
    # The first match on the page is the latest stable self-installer
    $m = [regex]::Match($html, 'nmap-(\d+\.\d+)-setup\.exe')
    if (-not $m.Success) { throw 'Could not find the Nmap installer on nmap.org' }
    $v = $m.Groups[1].Value
    return @{ Url = "https://nmap.org/dist/nmap-$v-setup.exe"; File = "nmap-$v-setup.exe"; Version = $v }
}

function Get-AdvancedIPScannerLatest {
    $html = Get-WebString -Url 'https://www.advanced-ip-scanner.com/download/'
    $m = [regex]::Match($html, 'https://download\.advanced-ip-scanner\.com/download/files/(Advanced_IP_Scanner_([\d\.]+)\.exe)')
    if (-not $m.Success) { throw 'Could not find the Advanced IP Scanner installer on advanced-ip-scanner.com' }
    return @{ Url = $m.Value; File = $m.Groups[1].Value; Version = $m.Groups[2].Value }
}

function Get-FirefoxLanguage {
    $culture = (Get-UICulture).Name
    if ($culture -eq 'en-GB') { return 'en-GB' }
    $map = @{ el = 'el'; de = 'de'; fr = 'fr'; it = 'it'; es = 'es-ES'; pt = 'pt-PT'; nl = 'nl'; ru = 'ru'; tr = 'tr'; bg = 'bg'; ro = 'ro'; pl = 'pl' }
    $two = $culture.Split('-')[0]
    if ($map.ContainsKey($two)) { return $map[$two] }
    return 'en-US'
}

# Shortcut = name (wildcard) of the Start menu shortcut to copy to the Desktop when asked.
$AppCatalog = @(
    @{ Name = 'Google Chrome';   Args = '';   Shortcut = 'Google Chrome'; Resolve = { @{ Url = 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi'; File = 'googlechromestandaloneenterprise64.msi' } } },
    @{ Name = 'Mozilla Firefox'; Args = '/S'; Shortcut = 'Firefox'; Resolve = { @{ Url = "https://download.mozilla.org/?product=firefox-latest-ssl&os=win64&lang=$(Get-FirefoxLanguage)"; File = 'FirefoxSetup.exe' } } },
    @{ Name = 'Notepad++';       Args = '/S'; Shortcut = 'Notepad++'; AllowUnsigned = $true; Resolve = { Get-GitHubLatestAsset -Repo 'notepad-plus-plus/notepad-plus-plus' -Pattern '^npp\.[\d\.]+\.Installer\.x64\.exe$' } },
    @{ Name = '7-Zip';           Args = '/S'; Shortcut = '7-Zip File Manager'; AllowUnsigned = $true; Resolve = { Get-GitHubLatestAsset -Repo 'ip7z/7zip' -Pattern '^7z\d+-x64\.exe$' } },
    @{ Name = 'WinRAR';          Args = '/S'; Shortcut = 'WinRAR'; Resolve = { Get-WinRarLatest } },
    @{ Name = 'BleachBit';       Args = '/S /allusers'; Shortcut = 'BleachBit'; AllowUnsigned = $true; Resolve = { Get-BleachBitLatest } }
)

# Single tools with their own button in INSTALL-DOWNLOAD.
# DownloadResolve (optional) = file to save on the Desktop when "Install" is not ticked.
$ToolCatalog = @{
    CrystalDiskInfo = @{ Name = 'CrystalDiskInfo'; Args = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-'; Shortcut = 'CrystalDiskInfo*'; AllowUnsigned = $true; Resolve = { Get-CrystalDiskInfoLatest } }
    GSmartControl   = @{ Name = 'GSmartControl';   Args = '/S'; Shortcut = 'GSmartControl*'; AllowUnsigned = $true; Resolve = { Get-GitHubLatestAsset -Repo 'ashaduri/gsmartcontrol' -Pattern '^gsmartcontrol-[\d\.]+-win64\.exe$' } }
    # Nmap (includes Zenmap): silent install (/S) is only allowed for Nmap OEM, so the wizard is shown
    Zenmap          = @{ Name = 'Nmap + Zenmap';   Args = ''; Shortcut = '*Zenmap*'; Interactive = $true; Resolve = { Get-NmapLatest } }
    # Must be validly signed by Famatech: fake Advanced IP Scanner sites are a common malware trick
    AdvIPScanner    = @{ Name = 'Advanced IP Scanner'; Args = '/SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART'; Shortcut = 'Advanced IP Scanner*'; Resolve = { Get-AdvancedIPScannerLatest } }
    # Remote desktop tools: the MSI packages install silently; the EXE runs without installing
    RustDesk        = @{ Name = 'RustDesk';  Args = ''; Shortcut = 'RustDesk*'; AllowUnsigned = $true
                         Resolve = { Get-GitHubLatestAsset -Repo 'rustdesk/rustdesk' -Pattern '^rustdesk-[\d\.]+-x86_64\.msi$' }
                         DownloadResolve = { Get-GitHubLatestAsset -Repo 'rustdesk/rustdesk' -Pattern '^rustdesk-[\d\.]+-x86_64\.exe$' } }
    HopToDesk       = @{ Name = 'HopToDesk'; Args = ''; Shortcut = 'HopToDesk*'; AllowUnsigned = $true
                         Resolve = { @{ Url = 'https://dl.hoptodesk.com/hoptodesk.msi'; File = 'hoptodesk.msi' } }
                         DownloadResolve = { @{ Url = 'https://dl.hoptodesk.com/HopToDesk64.exe'; File = 'HopToDesk.exe' } } }
}

# Copies the program's Start menu shortcut to the signed-in user's Desktop.
function New-DesktopShortcut {
    param([string]$Name, [string]$Pattern)
    if (-not $Pattern) { return }
    $user = Get-TargetUser
    $publicDesktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
    $existing = @(Get-ChildItem -LiteralPath $user.Desktop, $publicDesktop -Filter '*.lnk' -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -like $Pattern })
    if ($existing.Count -gt 0) {
        Write-Log "Desktop shortcut for $Name already exists." OK
        return
    }
    $menus = @(
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
        (Join-Path $user.AppData 'Microsoft\Windows\Start Menu\Programs'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs')
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique
    $lnk = @(Get-ChildItem -LiteralPath $menus -Filter '*.lnk' -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -like $Pattern -and $_.BaseName -notlike 'Uninstall*' } |
        Sort-Object { $_.BaseName.Length }) | Select-Object -First 1
    if (-not $lnk) {
        Write-Log "No Start menu shortcut found for $Name, so no desktop shortcut was created." Warn
        return
    }
    Copy-Item -LiteralPath $lnk.FullName -Destination $user.Desktop -Force
    Write-Log "Desktop shortcut created: $($lnk.BaseName)" OK
}

# Button action for single tools: download to the Desktop, or install (+ desktop shortcut)
function Invoke-CatalogTool {
    param([string]$Key, [bool]$Install)
    $entry = $ToolCatalog[$Key]
    if ($Install) {
        Write-Log "Mode: install + desktop shortcut"
        Install-Apps -Apps @($entry) -Shortcut
    } else {
        Write-Log "Mode: download to the Desktop (tick 'Install' to install)"
        $resolve = $entry.Resolve
        if ($entry.DownloadResolve) { $resolve = $entry.DownloadResolve }
        Save-ToDesktop -Name $entry.Name -Resolve $resolve
    }
}

function Show-AppPicker {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text            = 'Install apps'
    $dlg.ClientSize      = New-Object System.Drawing.Size(330, 285)
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox     = $false
    $dlg.MinimizeBox     = $false
    $dlg.StartPosition   = 'CenterParent'
    $dlg.Font            = $form.Font

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text     = 'Latest versions will be downloaded and installed silently:'
    $lbl.Location = New-Object System.Drawing.Point(14, 12)
    $lbl.Size     = New-Object System.Drawing.Size(300, 40)
    $dlg.Controls.Add($lbl)

    $dlg.ClientSize = New-Object System.Drawing.Size(330, (140 + 26 * $AppCatalog.Count))
    $list = New-Object System.Windows.Forms.CheckedListBox
    $list.Location     = New-Object System.Drawing.Point(14, 56)
    $list.Size         = New-Object System.Drawing.Size(300, (10 + 26 * $AppCatalog.Count))
    $list.CheckOnClick = $true
    foreach ($app in $AppCatalog) { [void]$list.Items.Add($app.Name, $true) }
    $dlg.Controls.Add($list)

    $shortcutBox = New-Object System.Windows.Forms.CheckBox
    $shortcutBox.Text     = 'Create desktop shortcuts'
    $shortcutBox.AutoSize = $true
    $shortcutBox.Location = New-Object System.Drawing.Point(14, (66 + 26 * $AppCatalog.Count))
    $dlg.Controls.Add($shortcutBox)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text         = 'Install'
    $ok.Size         = New-Object System.Drawing.Size(95, 32)
    $ok.Location     = New-Object System.Drawing.Point(118, ($dlg.ClientSize.Height - 46))
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($ok)

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text         = 'Cancel'
    $cancel.Size         = New-Object System.Drawing.Size(95, 32)
    $cancel.Location     = New-Object System.Drawing.Point(219, ($dlg.ClientSize.Height - 46))
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)

    $dlg.AcceptButton = $ok
    $dlg.CancelButton = $cancel

    $result = @{ Apps = @(); Shortcut = $false }
    if ($dlg.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        $result.Apps     = @(foreach ($i in $list.CheckedIndices) { $AppCatalog[$i] })
        $result.Shortcut = $shortcutBox.Checked
    }
    $dlg.Dispose()
    return $result
}

# Downloads, checks and installs one app. Returns $true on success.
# (Kept separate from the loop below: try/catch and continue inside loops trigger
#  "Argument types do not match" in Windows PowerShell 5.1.)
function Install-OneApp {
    param($App, [string]$WorkDir, [bool]$Shortcut)
    Write-Log "--- $($App.Name) ---"
    try {
        $info = & $App.Resolve
        $file = Join-Path $WorkDir $info.File
        $ver  = ''
        if ($info.Version) { $ver = " $($info.Version)" }
        Write-Log "Downloading $($App.Name)$ver ..."
        Invoke-Download -Url $info.Url -OutFile $file

        # Make sure we got an installer and not a web page (EXE starts with MZ, MSI with D0 CF)
        if (-not (Test-InstallerFile $file)) {
            # A download page with a meta refresh: follow its link once
            $page = [IO.File]::ReadAllText($file)
            $m = [regex]::Match($page, 'http-equiv="refresh"[^>]*url=([^"''>]+)', 'IgnoreCase')
            if (-not $m.Success) { throw 'The download is not an installer (the site returned a web page)' }
            $next = [System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value.Trim())
            Write-Log 'The site returned a download page; following its link...'
            Invoke-Download -Url $next -OutFile $file
            if (-not (Test-InstallerFile $file)) { throw 'The download is not an installer (the site returned a web page)' }
        }

        $sigStatus = Test-FileSignature $file
        if ($sigStatus -eq 'HashMismatch') {
            throw 'The installer was modified after it was signed, so it was not run'
        }
        if ($sigStatus -ne 'Valid') {
            if (-not $App.AllowUnsigned) { throw 'The installer is not validly signed, so it was not run' }
            Write-Log "$($App.Name) is not signed with a trusted certificate; continuing because it was downloaded from its official source over HTTPS." Warn
        }

        if ($App.Interactive) {
            # Installers that cannot be installed silently: show the normal setup wizard
            Write-Log "Starting the $($App.Name) setup wizard. Complete it in its own window..." Warn
            $rc = Invoke-Process -FilePath $file -Arguments $App.Args -TimeoutSec 3600 -Visible
            if ($null -eq $rc) { throw 'The setup wizard was not finished within 1 hour' }
            if (@(0, 1641, 3010) -notcontains $rc) { throw "Setup was cancelled or failed (exit code $rc)" }
        } else {
            Write-Log "Installing $($App.Name) ..."
            if ($file -like '*.msi') {
                $rc = Invoke-Process -FilePath 'msiexec.exe' -Arguments "/i `"$file`" /qn /norestart" -TimeoutSec 900
            } else {
                $rc = Invoke-Process -FilePath $file -Arguments $App.Args -TimeoutSec 900
            }
            if ($null -eq $rc) { throw 'The installer did not finish within 15 minutes' }
            if (@(0, 1641, 3010) -notcontains $rc) { throw "The installer exited with code $rc" }
        }
        Write-Log "$($App.Name)$ver installed." OK
        if ($Shortcut) { New-DesktopShortcut -Name $App.Name -Pattern $App.Shortcut }
        return $true
    } catch {
        Write-Log "$($App.Name): $($_.Exception.Message)" Error
        return $false
    }
}

function Install-Apps {
    param([array]$Apps, [switch]$Shortcut)
    if (-not [Environment]::Is64BitOperatingSystem) {
        Write-Log 'This installer supports 64-bit Windows only.' Error
        return
    }
    $work = Join-Path $env:TEMP '1con-installers'
    New-Item -ItemType Directory -Path $work -Force | Out-Null

    $installed = New-Object System.Collections.ArrayList
    $failed    = New-Object System.Collections.ArrayList
    foreach ($app in $Apps) {
        $ok = Install-OneApp -App $app -WorkDir $work -Shortcut ([bool]$Shortcut)
        if ($ok) { [void]$installed.Add($app.Name) } else { [void]$failed.Add($app.Name) }
    }

    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    if ($installed.Count) { Write-Log "Installed: $($installed -join ', ')" OK }
    if ($failed.Count)    { Write-Log "Failed: $($failed -join ', ')" Error }
}

function Invoke-AppInstaller {
    $choice = Show-AppPicker
    if ($choice.Apps.Count -eq 0) { Write-Log 'Nothing selected.'; return }
    Install-Apps -Apps $choice.Apps -Shortcut:$choice.Shortcut
}

# ============================================================================
#  POWER SETTINGS
# ============================================================================

# Runs powercfg and returns $true if it succeeded (its output is localized, so only GUIDs are parsed).
function Invoke-PowerCfg {
    param([string[]]$Arguments)
    $null = & powercfg.exe @Arguments 2>&1
    return ($LASTEXITCODE -eq 0)
}

# Finds or creates the "1con Optimized" power plan and returns its GUID.
function Get-OptimizedPowerPlan {
    $planName = '1con Optimized'
    $guidRx   = '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})'
    $list     = @(& powercfg.exe /list 2>$null)

    $existing = $list | Where-Object { $_ -match "$guidRx\s+\($([regex]::Escape($planName))\)" } | Select-Object -First 1
    if ($existing) {
        $null = $existing -match $guidRx
        Write-Log "Using the existing '$planName' power plan."
        return $Matches[1]
    }

    # Start from Ultimate Performance, then High performance; on PCs that have neither
    # (e.g. Modern Standby laptops) the active plan is changed instead.
    $bases = @(
        @{ Name = 'Ultimate Performance'; Guid = 'e9a42b02-d5df-448d-aa00-03f14749eb61' },
        @{ Name = 'High performance';     Guid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' }
    )
    $newGuid = $null
    foreach ($base in $bases) {
        if (-not $newGuid) {
            $out = (& powercfg.exe /duplicatescheme $base.Guid 2>&1) -join ' '
            if ($LASTEXITCODE -eq 0 -and $out -match $guidRx) {
                $newGuid = $Matches[1]
                Write-Log "Created '$planName' from the $($base.Name) plan." OK
            }
        }
    }
    if ($newGuid) {
        [void](Invoke-PowerCfg @('/changename', $newGuid, $planName, 'Created by 1con Toolkit: no sleep, maximum performance'))
        return $newGuid
    }

    $active = (& powercfg.exe /getactivescheme 2>$null) -join ' '
    if ($active -match $guidRx) {
        Write-Log 'This PC has no Ultimate/High performance plan; changing the active plan instead.' Warn
        return $Matches[1]
    }
    return $null
}

function Set-OptimizedPower {
    $plan = Get-OptimizedPowerPlan
    if (-not $plan) { Write-Log 'Could not find or create a power plan.' Error; return }

    # Subgroup, setting, value (same on AC and battery), description.
    # Aliases are used where powercfg has them; GUIDs for the rest.
    $settings = @(
        @('SUB_VIDEO',      'VIDEOIDLE',      900, 'Turn off the display after 15 minutes'),
        @('SUB_SLEEP',      'STANDBYIDLE',    0,   'Sleep after: Never'),
        @('SUB_SLEEP',      'HIBERNATEIDLE',  0,   'Hibernate after: Never'),
        @('SUB_SLEEP',      'HYBRIDSLEEP',    0,   'Hybrid sleep: Off'),
        @('SUB_DISK',       'DISKIDLE',       0,   'Turn off hard disk after: Never'),
        @('19cbb8fa-5279-450e-9fac-8a3d5fedd0c1', '12bbebe6-58d6-4636-95bb-3217ef867c1a', 0, 'Wireless adapter: Maximum performance'),
        @('2a737441-1930-4402-8d77-b2bebba308a3', '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', 0, 'USB selective suspend: Disabled'),
        @('SUB_PCIEXPRESS', 'ASPM',           0,   'PCI Express link state power management: Off'),
        @('SUB_PROCESSOR',  'PROCTHROTTLEMIN', 100, 'Minimum processor state: 100%'),
        @('SUB_PROCESSOR',  'PROCTHROTTLEMAX', 100, 'Maximum processor state: 100%'),
        @('44f3beca-a7c0-460e-9df2-bb8b99e0cba6', '3619c3f2-afb2-4afc-b0e9-e7fef372de36', 2, 'Intel Graphics power plan: Maximum performance'),
        @('SUB_BUTTONS',    'PBUTTONACTION',  3,   'Power button: Shut down'),
        @('SUB_BUTTONS',    'SBUTTONACTION',  0,   'Sleep button: Do nothing'),
        @('SUB_BUTTONS',    'LIDACTION',      0,   'Closing the lid (laptops): Do nothing')
    )
    foreach ($st in $settings) {
        $okAc = Invoke-PowerCfg @('/setacvalueindex', $plan, $st[0], $st[1], "$($st[2])")
        $okDc = Invoke-PowerCfg @('/setdcvalueindex', $plan, $st[0], $st[1], "$($st[2])")
        if ($okAc -or $okDc) { Write-Log $st[3] OK }
        else { Write-Log "$($st[3]): not available on this computer (skipped)" }
    }

    if (Invoke-PowerCfg @('/setactive', $plan)) { Write-Log "'1con Optimized' is now the active power plan." OK }
    else { Write-Log 'Could not activate the power plan.' Error }

    # No sleep anywhere: turn hibernation off (also removes hiberfil.sys and Fast Startup)
    if (Invoke-PowerCfg @('/hibernate', 'off')) { Write-Log 'Hibernation: Off' OK }
    else { Write-Log 'Could not turn hibernation off.' Warn }

    # Shutdown settings in Control Panel: Sleep not shown in the power menu, Lock shown
    $flyout = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FlyoutMenuSettings'
    try {
        if (-not (Test-Path $flyout)) { New-Item -Path $flyout -Force | Out-Null }
        Set-ItemProperty -Path $flyout -Name 'ShowSleepOption'     -Value 0 -Type DWord
        Set-ItemProperty -Path $flyout -Name 'ShowHibernateOption' -Value 0 -Type DWord
        Set-ItemProperty -Path $flyout -Name 'ShowLockOption'      -Value 1 -Type DWord
        Write-Log 'Power menu: Sleep hidden, Lock shown' OK
    } catch {
        Write-Log "Could not change the power menu options: $($_.Exception.Message)" Warn
    }
}

# Opens the PowerShell command history (PSReadLine) of the signed-in user in Notepad.
function Open-PSHistory {
    $relative = 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt'
    $user = Get-TargetUser
    $candidates = @((Join-Path $user.AppData $relative), (Join-Path $env:APPDATA $relative)) | Select-Object -Unique
    $path = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $path) {
        Write-Log "No PowerShell history file found ($($candidates[0]))." Warn
        return
    }
    Write-Log "Opening $path"
    Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$path`""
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
        Group   = 'Install-Download'
        Name    = 'Auto Install Apps'
        Tip     = 'Downloads and silently installs the latest Chrome, Firefox, Notepad++, 7-Zip, WinRAR and BleachBit.'
        Confirm = $null
        Action  = { Invoke-AppInstaller }
    },
    @{
        Group   = 'Install-Download'
        Name    = 'OCCT'
        Tip     = 'Opens the OCCT download page. The free Personal edition may not be used in a business environment.'
        Confirm = $null
        Action  = {
            Write-Log 'Opening https://www.ocbase.com/download ...'
            Write-Log 'Note: OCCT Personal is free for personal use only; business use needs a Pro/Enterprise license.' Warn
            Open-Url 'https://www.ocbase.com/download'
        }
    },
    @{
        Group   = 'Install-Download'
        Name    = 'CrystalDiskInfo'
        Tip     = 'Downloads the latest CrystalDiskInfo to the Desktop. Tick Install to install it silently and add a desktop shortcut.'
        Option  = $true
        Confirm = $null
        Action  = { param($t) Invoke-CatalogTool -Key 'CrystalDiskInfo' -Install $t.CheckBox.Checked }
    },
    @{
        Group   = 'Install-Download'
        Name    = 'GSmartControl'
        Tip     = 'Downloads the latest GSmartControl to the Desktop. Tick Install to install it silently and add a desktop shortcut.'
        Option  = $true
        Confirm = $null
        Action  = { param($t) Invoke-CatalogTool -Key 'GSmartControl' -Install $t.CheckBox.Checked }
    },
    @{
        Group   = 'Install-Download'
        Name    = 'Zenmap'
        Tip     = 'Downloads the latest Nmap (includes Zenmap) to the Desktop. Tick the box to run its setup wizard (Nmap does not allow silent install) and add a desktop shortcut.'
        Option  = $true
        Confirm = $null
        Action  = { param($t) Invoke-CatalogTool -Key 'Zenmap' -Install $t.CheckBox.Checked }
    },
    @{
        Group   = 'Install-Download'
        Name    = 'Adv. IP Scanner'
        Tip     = 'Downloads the latest Advanced IP Scanner to the Desktop. Tick Install to install it silently and add a desktop shortcut.'
        Option  = $true
        Confirm = $null
        Action  = { param($t) Invoke-CatalogTool -Key 'AdvIPScanner' -Install $t.CheckBox.Checked }
    },
    @{
        Group   = 'Install-Download'
        Name    = 'RustDesk'
        Tip     = 'Downloads the latest RustDesk (64-bit, runs without installing) to the Desktop. Tick Install to install it silently (MSI) and add a desktop shortcut.'
        Option  = $true
        Confirm = $null
        Action  = { param($t) Invoke-CatalogTool -Key 'RustDesk' -Install $t.CheckBox.Checked }
    },
    @{
        Group   = 'Install-Download'
        Name    = 'HopToDesk'
        Tip     = 'Downloads the latest HopToDesk (64-bit, runs without installing) to the Desktop. Tick Install to install it silently (MSI) and add a desktop shortcut.'
        Option  = $true
        Confirm = $null
        Action  = { param($t) Invoke-CatalogTool -Key 'HopToDesk' -Install $t.CheckBox.Checked }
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
        Name    = 'Win10Debloat'
        Tip     = 'Opens Sycnex''s Windows10Debloater GUI in a new window (git.io/debloat).'
        Confirm = $null
        Action  = { Start-ExternalScript -Name 'Win10Debloat' -Command 'iwr -useb https://git.io/debloat | iex' }
    },
    @{
        Group   = 'External tools'
        Name    = 'Win11Debloat'
        Tip     = 'Opens Raphire''s Win11Debloat in a new window (debloat.raphi.re). Actively maintained, works on Windows 10 and 11.'
        Confirm = $null
        Action  = { Start-ExternalScript -Name 'Win11Debloat' -Command '& ([scriptblock]::Create((irm "https://debloat.raphi.re/")))' }
    },
    @{
        Group   = 'External tools'
        Name    = 'BentoPDF'
        Tip     = 'Opens the BentoPDF tools in your browser.'
        Confirm = $null
        Action  = { Write-Log 'Opening https://www.bentopdf.com/#tools-header ...'; Open-Url 'https://www.bentopdf.com/#tools-header' }
    },
    @{
        Group   = 'External tools'
        Name    = 'Ninite'
        Tip     = 'Opens ninite.com in your browser.'
        Confirm = $null
        Action  = { Write-Log 'Opening https://ninite.com/ ...'; Open-Url 'https://ninite.com/' }
    },
    @{
        Group   = 'Tools'
        Name    = 'System Info'
        Tip     = 'Shows basic information about this computer, including internal and public IP.'
        Confirm = $null
        Action  = { Show-SystemInfo }
    },
    @{
        Group   = 'Tools'
        Name    = 'Disk Health'
        Tip     = 'Opens a window with the health, temperature and SMART data of every disk.'
        Confirm = $null
        Action  = { Show-DiskHealth }
    },
    @{
        Group   = 'Tools'
        Name    = 'AnyDesk Reset'
        Tip     = 'Stops AnyDesk, uninstalls it, deletes its settings folders and downloads the latest version to the Desktop.'
        Confirm = "This will:`n`n1. Stop AnyDesk`n2. Uninstall it`n3. Delete the AppData\Roaming\AnyDesk folder (and ProgramData\AnyDesk)`n4. Download the latest version to the Desktop`n`nAnyDesk will get a new ID and its settings will be lost. Continue?"
        Action  = { Invoke-AnyDeskReset }
    },
    @{
        Group   = 'Tools'
        Name    = 'PS History'
        Tip     = 'Opens the PowerShell command history (ConsoleHost_history.txt) in Notepad.'
        Confirm = $null
        Action  = { Open-PSHistory }
    },
    @{
        Group   = 'Tools'
        Name    = 'Network Adapters'
        Tip     = 'Opens Network Connections (ncpa.cpl).'
        Confirm = $null
        Action  = { Write-Log 'Opening ncpa.cpl ...'; Start-Process -FilePath 'control.exe' -ArgumentList 'ncpa.cpl' }
    },
    @{
        Group   = 'Tools'
        Name    = 'Power Optimized'
        Tip     = 'Creates and activates the "1con Optimized" power plan: never sleep, power button shuts down, sleep button and lid do nothing, maximum performance.'
        Confirm = "This will create and activate the '1con Optimized' power plan:`n`n- Sleep, hibernate and hybrid sleep: Never / Off`n- Display off after 15 minutes, hard disk: Never`n- Power button: Shut down, Sleep button: Do nothing`n- Closing the lid (laptops): Do nothing`n- Wireless, USB, PCI Express, processor and Intel graphics: maximum performance`n- Hibernation off (also turns off Fast Startup)`n- Sleep removed from the power menu, Lock kept`n`nContinue?"
        Action  = { Set-OptimizedPower }
    }
)

# ============================================================================
#  WINDOW
# ============================================================================

[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text          = "$AppTitle v$AppVersion"
$form.Size          = New-Object System.Drawing.Size(960, 720)
$form.MinimumSize   = New-Object System.Drawing.Size(700, 480)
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

# Left side: buttons on top, footer (public IP + "Powered by 1Con") at the bottom
$leftSide = New-Object System.Windows.Forms.Panel
$leftSide.Dock  = 'Left'
$leftSide.Width = 320   # room for two buttons per row plus the scrollbar

$panel = New-Object System.Windows.Forms.FlowLayoutPanel
$panel.Dock          = 'Fill'
$panel.FlowDirection = 'LeftToRight'   # two small buttons per row
$panel.WrapContents  = $true
$panel.AutoScroll    = $true
$panel.Padding       = New-Object System.Windows.Forms.Padding(12)

$footer = New-Object System.Windows.Forms.Panel
$footer.Dock   = 'Bottom'
$footer.Height = 64

# Public IP, centered
$PublicIpLabel = New-Object System.Windows.Forms.Label
$PublicIpLabel.Text      = 'Public IP: checking...'
$PublicIpLabel.AutoSize  = $false
$PublicIpLabel.Dock      = 'Top'
$PublicIpLabel.Height    = 26
$PublicIpLabel.TextAlign = 'MiddleCenter'
$PublicIpLabel.ForeColor = [System.Drawing.Color]::DimGray

# "Powered by <1con logo>", centered; the red text "1con" shows until the logo has loaded
$poweredRow = New-Object System.Windows.Forms.FlowLayoutPanel
$poweredRow.AutoSize      = $true
$poweredRow.AutoSizeMode  = 'GrowAndShrink'
$poweredRow.WrapContents  = $false
$poweredRow.FlowDirection = 'LeftToRight'
$poweredRow.Cursor        = [System.Windows.Forms.Cursors]::Hand

$poweredText = New-Object System.Windows.Forms.Label
$poweredText.Text      = 'Powered by'
$poweredText.AutoSize  = $true
$poweredText.ForeColor = [System.Drawing.Color]::DimGray
$poweredText.Margin    = New-Object System.Windows.Forms.Padding(0, 5, 2, 0)
$poweredText.Cursor    = [System.Windows.Forms.Cursors]::Hand
$poweredRow.Controls.Add($poweredText)

$brandText = New-Object System.Windows.Forms.Label
$brandText.Text      = '1con'
$brandText.AutoSize  = $true
$brandText.Font      = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$brandText.ForeColor = $BrandRed
$brandText.Margin    = New-Object System.Windows.Forms.Padding(0, 3, 0, 0)
$brandText.Cursor    = [System.Windows.Forms.Cursors]::Hand
$poweredRow.Controls.Add($brandText)

$logo = New-Object System.Windows.Forms.PictureBox
$logo.Size     = New-Object System.Drawing.Size(58, 24)
$logo.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$logo.Margin   = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
$logo.Visible  = $false
$logo.Cursor   = [System.Windows.Forms.Cursors]::Hand
$poweredRow.Controls.Add($logo)

$toolTipBrand = New-Object System.Windows.Forms.ToolTip
foreach ($c in @($poweredRow, $poweredText, $brandText, $logo)) {
    $c.Add_Click({ Open-Url $HomeUrl })
    $toolTipBrand.SetToolTip($c, $HomeUrl)
}

$footer.Controls.Add($poweredRow)
$footer.Controls.Add($PublicIpLabel)
$footer.Tag = $poweredRow

# Keeps the "Powered by" row centered under the public IP
function Update-FooterLayout {
    $row = $footer.Tag
    $row.PerformLayout()
    $row.Left = [int][math]::Max(0, ($footer.ClientSize.Width - $row.Width) / 2)
    $row.Top  = 28
}
$footer.Add_Resize({ Update-FooterLayout })

# Header row: title and version on one line

$header = New-Object System.Windows.Forms.Label
$header.Text     = $AppTitle
$header.Font      = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$header.ForeColor = [System.Drawing.Color]::Black
$header.AutoSize  = $true
$header.Margin   = New-Object System.Windows.Forms.Padding(3, 0, 0, 10)
$panel.Controls.Add($header)

$versionLabel = New-Object System.Windows.Forms.Label
$versionLabel.Text      = "v$AppVersion"
$versionLabel.Font      = New-Object System.Drawing.Font('Segoe UI', 8.5)
$versionLabel.ForeColor = [System.Drawing.Color]::Black
$versionLabel.AutoSize  = $true
$versionLabel.Margin    = New-Object System.Windows.Forms.Padding(2, 3, 3, 10)
$panel.Controls.Add($versionLabel)
$panel.SetFlowBreak($versionLabel, $true)

$toolTip = New-Object System.Windows.Forms.ToolTip
$lastGroup = $null
$lastControl = $versionLabel

foreach ($tool in $Tools) {
    if ($tool.Group -and $tool.Group -ne $lastGroup) {
        $groupLabel = New-Object System.Windows.Forms.Label
        $groupLabel.Text      = $tool.Group.ToUpper()
        $groupLabel.Font      = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
        $groupLabel.ForeColor = [System.Drawing.Color]::DimGray
        $groupLabel.AutoSize  = $true
        $topMargin = if ($lastGroup) { 16 } else { 0 }
        $groupLabel.Margin    = New-Object System.Windows.Forms.Padding(3, $topMargin, 3, 4)
        $panel.SetFlowBreak($lastControl, $true)   # each group starts on a new row
        $panel.Controls.Add($groupLabel)
        $panel.SetFlowBreak($groupLabel, $true)
        $lastGroup = $tool.Group
    }

    $btn = New-Object System.Windows.Forms.Button
    $btn.Text   = $tool.Name
    $btn.Tag    = $tool
    $btn.Width  = 130
    $btn.Height = 28
    $btn.Font   = New-Object System.Drawing.Font('Segoe UI', 8.5)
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
            & $t.Action $t
            Write-Log "Done: $($t.Name)" OK
        } catch {
            Write-Log "Error: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber): $("$($_.InvocationInfo.Line)".Trim()))" Error
        } finally {
            $panel.Enabled = $true
            $form.UseWaitCursor = $false
        }
    })
    $panel.Controls.Add($btn)
    $lastControl = $btn

    # Tools with an option get a small "Install" checkbox inside the button (left side)
    if ($tool.Option) {
        $btn.Padding = New-Object System.Windows.Forms.Padding(14, 0, 0, 0)
        $chk = New-Object System.Windows.Forms.CheckBox
        $chk.AutoSize  = $false
        $chk.Size      = New-Object System.Drawing.Size(15, 15)
        $chk.Location  = New-Object System.Drawing.Point(6, [int](($btn.Height - 15) / 2))
        $chk.BackColor = [System.Drawing.Color]::Transparent
        $chk.Cursor    = [System.Windows.Forms.Cursors]::Hand
        $toolTip.SetToolTip($chk, 'Install: unticked = only download to the Desktop; ticked = install and create a desktop shortcut.')
        $btn.Controls.Add($chk)
        $tool.CheckBox = $chk
    }
}

# Order matters: add the Fill control first, then the docked edges
$leftSide.Controls.Add($panel)
$leftSide.Controls.Add($footer)
$form.Controls.Add($LogBox)
$form.Controls.Add($leftSide)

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
    Write-Log "$AppTitle v$AppVersion ready. Pick a tool on the left."

    # Branding: logo in the "Powered by" footer and the 1con icon on the window
    $img = Get-BrandImage -Url $LogoUrl -CacheName '1con-logo.png'
    if ($img) { $logo.Image = $img; $logo.Visible = $true; $brandText.Visible = $false }
    Update-FooterLayout
    $iconImg = Get-BrandImage -Url $IconUrl -CacheName '1con-icon.png'
    if ($iconImg) {
        try { $form.Icon = [System.Drawing.Icon]::FromHandle((New-Object System.Drawing.Bitmap($iconImg, 32, 32)).GetHicon()) } catch {}
    }

    Update-PublicIPLabel (Get-PublicIP)
})

try {
    [void]$form.ShowDialog()
} finally {
    # Always bring the PowerShell window back, even if something went wrong
    if ($ConsoleState.Hidden) { [void][OneCon.Win32]::ShowWindow($ConsoleWindow, 5) }   # SW_SHOW
    $form.Dispose()
}

}
