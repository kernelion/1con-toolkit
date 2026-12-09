<#
    1con Toolkit
    Εκτέλεση (PowerShell):   irm https://get.1con.eu | iex

    Για να προσθέσεις νέα λειτουργία: γράψε μια function και πρόσθεσέ τη
    στον πίνακα $Tools (πιο κάτω, στην ενότητα "ΛΙΣΤΑ ΛΕΙΤΟΥΡΓΙΩΝ").
#>

& {

$ScriptUrl = 'https://get.1con.eu'
$AppTitle  = '1con Toolkit'

# ============================================================================
#  ΕΛΕΓΧΟΙ ΕΚΚΙΝΗΣΗΣ
# ============================================================================

if ($env:OS -ne 'Windows_NT') {
    Write-Host 'Το 1con Toolkit τρέχει μόνο σε Windows.' -ForegroundColor Red
    return
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Χρειάζονται δικαιώματα διαχειριστή. Ανοίγει νέο παράθυρο ως Administrator...' -ForegroundColor Yellow
    $hostExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
    try {
        Start-Process -FilePath $hostExe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm '$ScriptUrl' | iex`""
    } catch {
        Write-Host 'Η εκτέλεση ως διαχειριστής ακυρώθηκε.' -ForegroundColor Red
    }
    return
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# ============================================================================
#  ΒΟΗΘΗΤΙΚΕΣ ΣΥΝΑΡΤΗΣΕΙΣ
# ============================================================================

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('Info', 'OK', 'Warn', 'Error')][string]$Level = 'Info'
    )
    $prefix = @{ Info = '[*]'; OK = '[+]'; Warn = '[!]'; Error = '[x]' }[$Level]
    $color  = @{ Info = 'Gray'; OK = 'Green'; Warn = 'Yellow'; Error = 'Red' }[$Level]
    $line   = '{0} {1} {2}' -f (Get-Date -Format 'HH:mm:ss'), $prefix, $Message
    Write-Host $line -ForegroundColor $color
    if ($LogBox) {
        $LogBox.AppendText($line + [Environment]::NewLine)
        [System.Windows.Forms.Application]::DoEvents()
    }
}

# Περιμένει μέχρι να ισχύσει μια συνθήκη, χωρίς να "παγώνει" το παράθυρο.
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

# Βρίσκει τον χρήστη που είναι συνδεδεμένος στον υπολογιστή (όχι απαραίτητα
# αυτόν που έδωσε τον κωδικό διαχειριστή) και τους φακέλους του.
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
        # Π.χ. σε σύνδεση RDP το Win32_ComputerSystem δεν δίνει χρήστη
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

    # Διαβάζουμε τους φακέλους του χρήστη από το δικό του registry (καλύπτει και OneDrive\Desktop)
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

# Διαγραφή φακέλου με προστασία: σβήνει μόνο φακέλους που λέγονται AnyDesk*
function Remove-AnyDeskFolder {
    param([string]$Path)
    if (-not $Path) { return }
    if ((Split-Path $Path -Leaf) -notlike 'AnyDesk*') {
        Write-Log "Παράλειψη (δεν είναι φάκελος AnyDesk): $Path" Warn
        return
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Log "Δεν υπάρχει: $Path"
        return
    }
    for ($i = 1; $i -le 3; $i++) {
        try {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
            Write-Log "Διαγράφηκε: $Path" OK
            return
        } catch {
            Get-Process -Name 'AnyDesk*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
        }
    }
    Write-Log "Δεν ήταν δυνατή η διαγραφή: $Path" Error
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
    if ($services.Count -eq 0) { Write-Log 'Δεν βρέθηκε service του AnyDesk.' }
    foreach ($s in $services) {
        if ($s.Status -ne 'Stopped') {
            Write-Log "Διακοπή service '$($s.Name)'..."
            try {
                Stop-Service -Name $s.Name -Force -ErrorAction Stop
                Write-Log "Το service '$($s.Name)' σταμάτησε." OK
            } catch {
                Write-Log "Αποτυχία διακοπής '$($s.Name)': $($_.Exception.Message)" Warn
            }
        } else {
            Write-Log "Το service '$($s.Name)' ήταν ήδη σταματημένο."
        }
    }

    $procs = @(Get-Process -Name 'AnyDesk*' -ErrorAction SilentlyContinue)
    if ($procs.Count -gt 0) {
        Write-Log "Τερματισμός $($procs.Count) διεργασιών AnyDesk..."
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
        Write-Log 'Το AnyDesk δεν είναι εγκατεστημένο.'
        return
    }

    $installDirs = New-Object System.Collections.Generic.List[string]
    $exesUsed    = New-Object System.Collections.Generic.List[string]
    foreach ($e in $knownExes) { $installDirs.Add((Split-Path $e -Parent)) }

    foreach ($app in $installs) {
        Write-Log "Βρέθηκε εγκατεστημένο: $($app.DisplayName) $($app.DisplayVersion)"
        if ($app.InstallLocation) { $installDirs.Add($app.InstallLocation.TrimEnd('\')) }

        $cmd = "$($app.UninstallString)"
        if ($app.WindowsInstaller -eq 1 -or $cmd -match 'msiexec') {
            $code = $app.PSChildName
            if ($code -notmatch '^\{.+\}$' -and $cmd -match '(\{[0-9A-Fa-f\-]+\})') { $code = $Matches[1] }
            Write-Log "Απεγκατάσταση MSI $code ..."
            $rc = Invoke-Process -FilePath 'msiexec.exe' -Arguments "/x $code /qn /norestart"
            Write-Log "msiexec τελείωσε με κωδικό $rc"
        } else {
            $exe = Get-ExeFromCommand $cmd
            if (-not $exe -or -not (Test-Path -LiteralPath $exe)) {
                Write-Log "Δεν βρέθηκε το πρόγραμμα απεγκατάστασης ($cmd)." Warn
                continue
            }
            $installDirs.Add((Split-Path $exe -Parent))
            $exesUsed.Add($exe)
            Write-Log 'Σιωπηλή απεγκατάσταση...'
            $null = Invoke-Process -FilePath $exe -Arguments '--remove'
        }
    }

    # Εγκατάσταση χωρίς εγγραφή στο registry: χρησιμοποιούμε απευθείας το exe
    if ($installs.Count -eq 0) {
        foreach ($e in $knownExes) {
            Write-Log "Σιωπηλή απεγκατάσταση από $e ..."
            $exesUsed.Add($e)
            $null = Invoke-Process -FilePath $e -Arguments '--remove'
        }
    }

    # Το AnyDesk μπορεί να συνεχίσει την απεγκατάσταση σε άλλη διεργασία, οπότε περιμένουμε
    $gone = Wait-Until -Condition { (Get-AnyDeskInstallations).Count -eq 0 } -TimeoutSec 60
    if (-not $gone) {
        Write-Log 'Το AnyDesk εμφανίζεται ακόμα εγκατεστημένο, δοκιμή εναλλακτικής εντολής...' Warn
        foreach ($e in ($exesUsed | Select-Object -Unique)) {
            if (Test-Path -LiteralPath $e) { $null = Invoke-Process -FilePath $e -Arguments '--uninstall --silent' }
        }
        $gone = Wait-Until -Condition { (Get-AnyDeskInstallations).Count -eq 0 } -TimeoutSec 60
    }

    # Καθαρισμός υπολειμμάτων
    Get-Process -Name 'AnyDesk*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    foreach ($s in @(Get-Service -Name 'AnyDesk*' -ErrorAction SilentlyContinue)) {
        Write-Log "Αφαίρεση service που έμεινε: $($s.Name)"
        & sc.exe delete $s.Name | Out-Null
    }
    foreach ($d in ($installDirs | Select-Object -Unique)) { Remove-AnyDeskFolder $d }

    if ($gone) { Write-Log 'Το AnyDesk απεγκαταστάθηκε.' OK }
    else       { Write-Log 'Η απεγκατάσταση ίσως δεν ολοκληρώθηκε πλήρως, έλεγξε στις Εφαρμογές.' Warn }
}

function Save-LatestAnyDesk {
    param([string]$DestinationFolder)
    if (-not (Test-Path -LiteralPath $DestinationFolder)) {
        New-Item -ItemType Directory -Path $DestinationFolder -Force | Out-Null
    }
    $url  = 'https://download.anydesk.com/AnyDesk.exe'
    $dest = Join-Path $DestinationFolder 'AnyDesk.exe'

    Write-Log "Λήψη από $url ..."
    $oldPref = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'   # πολύ πιο γρήγορη λήψη στο Windows PowerShell 5.1
    try {
        Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -ErrorAction Stop
    } catch {
        Write-Log "Αποτυχία λήψης: $($_.Exception.Message)" Error
        return
    } finally {
        $ProgressPreference = $oldPref
    }

    $sig = Get-AuthenticodeSignature -FilePath $dest
    if ($sig.Status -eq 'Valid') {
        Write-Log "Έγκυρη ψηφιακή υπογραφή: $($sig.SignerCertificate.Subject)" OK
    } else {
        Write-Log "Προσοχή: η ψηφιακή υπογραφή του αρχείου είναι '$($sig.Status)'." Warn
    }
    $ver = (Get-Item -LiteralPath $dest).VersionInfo.ProductVersion
    Write-Log "Το AnyDesk $ver αποθηκεύτηκε στο $dest" OK
}

function Invoke-AnyDeskReset {
    $user = Get-TargetUser
    Write-Log "Χρήστης: $($user.Name)"

    Write-Log '--- Βήμα 1/4: Διακοπή AnyDesk ---'
    Stop-AnyDesk

    Write-Log '--- Βήμα 2/4: Απεγκατάσταση ---'
    Uninstall-AnyDesk

    Write-Log '--- Βήμα 3/4: Διαγραφή φακέλων AnyDesk ---'
    Remove-AnyDeskFolder (Join-Path $user.AppData 'AnyDesk')
    Remove-AnyDeskFolder (Join-Path $env:ProgramData 'AnyDesk')   # ρυθμίσεις/ID της εγκατεστημένης έκδοσης

    Write-Log '--- Βήμα 4/4: Λήψη τελευταίας έκδοσης στην Επιφάνεια εργασίας ---'
    Save-LatestAnyDesk -DestinationFolder $user.Desktop
}

# ============================================================================
#  ΑΛΛΕΣ ΛΕΙΤΟΥΡΓΙΕΣ
# ============================================================================

function Show-SystemInfo {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    Write-Log "Υπολογιστής: $env:COMPUTERNAME"
    Write-Log "Windows: $($os.Caption) (έκδοση $($os.Version), build $($os.BuildNumber))"
    Write-Log "Συνδεδεμένος χρήστης: $($cs.UserName)"
    Write-Log ("Μνήμη RAM: {0} GB" -f [math]::Round($cs.TotalPhysicalMemory / 1GB, 1))
    $ad = Get-AnyDeskInstallations | Select-Object -First 1
    if ($ad) { Write-Log "AnyDesk: $($ad.DisplayVersion) εγκατεστημένο" } else { Write-Log 'AnyDesk: δεν είναι εγκατεστημένο' }
}

# ============================================================================
#  ΛΙΣΤΑ ΛΕΙΤΟΥΡΓΙΩΝ  (κάθε γραμμή = ένα κουμπί)
# ============================================================================

$Tools = @(
    @{
        Name    = 'AnyDesk Reset'
        Tip     = 'Σταματά το AnyDesk, το απεγκαθιστά, σβήνει τους φακέλους ρυθμίσεων και κατεβάζει την τελευταία έκδοση στην Επιφάνεια εργασίας.'
        Confirm = "Θα γίνουν τα εξής:`n`n1. Διακοπή του AnyDesk`n2. Απεγκατάσταση`n3. Διαγραφή του φακέλου AppData\Roaming\AnyDesk (και του ProgramData\AnyDesk)`n4. Λήψη της τελευταίας έκδοσης στην Επιφάνεια εργασίας`n`nΤο AnyDesk θα πάρει νέο ID και θα χαθούν οι ρυθμίσεις του. Συνέχεια;"
        Action  = { Invoke-AnyDeskReset }
    },
    @{
        Name    = 'Πληροφορίες συστήματος'
        Tip     = 'Εμφανίζει βασικές πληροφορίες για τον υπολογιστή.'
        Confirm = $null
        Action  = { Show-SystemInfo }
    }
)

# ============================================================================
#  ΠΑΡΑΘΥΡΟ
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

foreach ($tool in $Tools) {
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
            Write-Log "Ολοκληρώθηκε: $($t.Name)" OK
        } catch {
            Write-Log "Σφάλμα: $($_.Exception.Message)" Error
        } finally {
            $panel.Enabled = $true
            $form.UseWaitCursor = $false
        }
    })
    $panel.Controls.Add($btn)
}

# Η σειρά έχει σημασία: πρώτα το Fill, μετά το Left
$form.Controls.Add($LogBox)
$form.Controls.Add($panel)

$form.Add_Shown({
    $form.Activate()
    Write-Log "$AppTitle έτοιμο. Διάλεξε μια λειτουργία από αριστερά."
})

[void]$form.ShowDialog()
$form.Dispose()

}
