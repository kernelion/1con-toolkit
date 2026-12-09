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
