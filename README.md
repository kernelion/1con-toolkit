# 1con Toolkit

Windows maintenance tools with a simple graphical interface.

Current version: **1.1.1** - see [CHANGELOG.md](CHANGELOG.md).

## Run

Open PowerShell and run:

```powershell
irm https://get.1con.eu | iex
```

If you are not running as Administrator, the script opens a new elevated window by itself.

## Tools

### Install-Download

- **Auto Install Apps**: downloads and silently installs the latest Google Chrome, Mozilla
  Firefox, Notepad++, 7-Zip, WinRAR and BleachBit (Ninite-style). You can untick the
  ones you don't want, and choose whether to create desktop shortcuts.
- **OCCT**: opens the OCCT download page (the free Personal edition is for personal use only).

Each of the following has an **Install** checkbox next to its button.
Unticked, the button only downloads the latest version to the Desktop. Ticked, it installs
it silently and creates a desktop shortcut.

- **CrystalDiskInfo**
- **GSmartControl**
- **Zenmap** (Nmap; the free version only installs through its setup wizard)
- **Adv. IP Scanner** (only if validly signed)
- **RustDesk** (download: portable EXE; install: MSI)
- **HopToDesk** (download: portable EXE; install: MSI)

Installers are checked for a valid digital signature before running.

### External tools

Each script opens in its own PowerShell window:

- **Chris Titus WinUtil**: `iwr -useb https://christitus.com/win | iex`
- **Win10Debloat**: `iwr -useb https://git.io/debloat | iex`
- **Win11Debloat**: `& ([scriptblock]::Create((irm "https://debloat.raphi.re/")))`
- **BentoPDF**: opens the BentoPDF tools (bentopdf.com) in the browser.
- **Ninite**: opens ninite.com in the browser.

### Tools

- **System Info**: shows basic information about the computer, including its internal
  and public IP address.
- **Disk Health**: opens a window with the health status, temperature, power-on hours,
  SSD life remaining and SMART attributes of every disk (similar to CrystalDiskInfo).
- **AnyDesk Reset**: stops AnyDesk, uninstalls it, deletes the `%AppData%\AnyDesk` and
  `%ProgramData%\AnyDesk` folders, and downloads the latest version to the signed-in
  user's Desktop.
- **PS History**: opens the PowerShell command history
  (`%APPDATA%\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt`) in Notepad.
- **Network Adapters**: opens Network Connections (`ncpa.cpl`).
- **Power Optimized**: creates and activates the "1con Optimized" power plan (never sleep,
  power button shuts down, sleep button and lid do nothing, maximum performance, hibernation off).

## Adding a tool

After every change, raise `$AppVersion` at the top of `1con.ps1` and add an entry to
`CHANGELOG.md`.

Write a function in `1con.ps1` and add an entry (Group, Name, Tip, Confirm, Action) to the
`$Tools` array. A button for it appears automatically, in the order of the array.

## Local testing

```powershell
Get-Content .\1con.ps1 -Raw | iex
```
