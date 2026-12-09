# 1con Toolkit

Windows maintenance tools with a simple graphical interface.

## Run

Open PowerShell and run:

```powershell
irm https://get.1con.eu | iex
```

If you are not running as Administrator, the script opens a new elevated window by itself.

## Tools

- **AnyDesk Reset**: stops AnyDesk, uninstalls it, deletes the `%AppData%\AnyDesk` and
  `%ProgramData%\AnyDesk` folders, and downloads the latest version to the signed-in
  user's Desktop.
- **System Info**: shows basic information about the computer, including its internal
  and public IP address.
- **Disk Health**: opens a window with the health status, temperature, power-on hours,
  SSD life remaining and SMART attributes of every disk (similar to CrystalDiskInfo).

### Install

- **Install Apps**: downloads and silently installs the latest Google Chrome, Mozilla
  Firefox, Notepad++, 7-Zip, WinRAR and BleachBit (Ninite-style). You can untick the ones you
  don't want. Installers are checked for a valid digital signature before running.
- **Open Ninite**: opens ninite.com in the browser.

### Web tools

- **BentoPDF**: opens the BentoPDF tools (bentopdf.com) in the browser.

### Small buttons

- **PS History**: opens the PowerShell command history
  (`%APPDATA%\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt`) in Notepad.

### External tools

Each one opens in its own PowerShell window:

- **Chris Titus WinUtil**: `iwr -useb https://christitus.com/win | iex`
- **Windows10Debloater**: `iwr -useb https://git.io/debloat | iex`
- **Win11Debloat**: `& ([scriptblock]::Create((irm "https://debloat.raphi.re/")))`

## Adding a tool

Write a function in `1con.ps1` and add an entry (Name, Tip, Confirm, Action) to the
`$Tools` array. A button for it appears automatically.

## Local testing

```powershell
Get-Content .\1con.ps1 -Raw | iex
```
