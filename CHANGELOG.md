# Changelog

All notable changes to 1con Toolkit are listed here.
Versions follow [Semantic Versioning](https://semver.org): MAJOR.MINOR.PATCH.
New features raise MINOR, fixes and small visual changes raise PATCH.

## [1.1.1] - 2026-12-17

- Power Optimized: closing the lid on laptops does nothing (on power and on battery).

## [1.1.0] - 2026-12-16

- New **Power Optimized** button in Tools. It creates and activates the "1con Optimized" power plan
  (from Ultimate Performance, or High performance): never sleep or hibernate, display off after
  15 minutes, hard disk never off, power button shuts down, sleep button does nothing, wireless,
  USB selective suspend, PCI Express, processor (100%) and Intel graphics set for maximum
  performance, hibernation off, Sleep removed from the power menu (Lock kept).

## [1.0.1] - 2026-12-09

- Top of the menu shows only "1con Toolkit" and the version, in black.
- The 1con logo moved to the footer: "Powered by" followed by the logo, centered, with the public IP centered above it.

## [1.0.0] - 2026-12-09

First stable release.

- Version number shown in the window title, next to the logo and in the first log line.
- Logo, title and version on one line at the top of the menu (frees vertical space).
- CHANGELOG.md added and the release tagged as `v1.0.0` on GitHub.

## Development versions (0.x)

| Version | Changes |
|---|---|
| 0.10.3 | Menu order: Install-Download, External tools, Tools. |
| 0.10.2 | "Install" checkbox inside the buttons; compact two-column layout without a scrollbar. |
| 0.10.1 | Wider left panel; checkbox label "Install". |
| 0.10.0 | Per-tool "Install" checkbox: unticked downloads to the Desktop, ticked installs silently and creates a desktop shortcut. "Create desktop shortcuts" option in Auto Install Apps. |
| 0.9.1 | RustDesk and HopToDesk install silently (MSI). |
| 0.9.0 | RustDesk and HopToDesk. INSTALL renamed to INSTALL-DOWNLOAD, Install Apps to Auto Install Apps, Ninite moved to External tools. |
| 0.8.0 | Disk Health reads the NVMe SMART / Health Information log. |
| 0.7.3 | Disk Health: fixed nested list of disks. |
| 0.7.2 | Disk Health: rewritten to avoid a Windows PowerShell 5.1 bug; errors now show the failing statement. |
| 0.7.1 | SourceForge downloads (CrystalDiskInfo) fixed. |
| 0.7.0 | Zenmap (Nmap), Advanced IP Scanner and Network Adapters (ncpa.cpl). |
| 0.6.0 | CrystalDiskInfo, GSmartControl and OCCT. |
| 0.5.3 | Disk Health fix for Windows PowerShell 5.1. |
| 0.5.2 | Windows10Debloater button renamed to Win10Debloat. |
| 0.5.1 | Small buttons in two columns, new group order, Disk Health fix. |
| 0.5.0 | BleachBit in Install Apps, PS History and BentoPDF. |
| 0.4.1 | 1con logo and window icon; red "Powered by 1con" link without underline. |
| 0.4.0 | Disk Health window, Ninite-style app installer, Open Ninite, footer with public IP and "Powered by 1con". |
| 0.3.2 | PowerShell window hidden while the toolkit is open. |
| 0.3.1 | Log messages no longer repeated in the PowerShell window. |
| 0.3.0 | Win11Debloat; external tools started with -EncodedCommand. |
| 0.2.0 | Internal and public IP in System Info; Chris Titus WinUtil and Win10Debloat. |
| 0.1.1 | All texts in English. |
| 0.1.0 | First version: window with buttons, AnyDesk Reset, System Info. |
