# Installs Bolo on Windows with Desktop + Start Menu shortcuts.
# Run in PowerShell from the bolo folder:   powershell -ExecutionPolicy Bypass -File scripts\install_windows.ps1
$ErrorActionPreference = "Stop"
$Src = Split-Path -Parent $PSScriptRoot
$HomeDir = Join-Path $env:USERPROFILE ".bolo"
$Venv = Join-Path $HomeDir "venv"
if (-not (Get-Command py -ErrorAction SilentlyContinue)) { throw "Install Python 3.12 from python.org first (tick 'Add to PATH')." }
New-Item -ItemType Directory -Force $HomeDir | Out-Null
py -3 -m venv $Venv
& "$Venv\Scripts\pip.exe" install -q --upgrade pip
& "$Venv\Scripts\pip.exe" install -q -r "$Src\requirements.txt"
$Shell = New-Object -ComObject WScript.Shell
foreach ($dir in @([Environment]::GetFolderPath("Desktop"), (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"))) {
  $lnk = $Shell.CreateShortcut((Join-Path $dir "Bolo.lnk"))
  $lnk.TargetPath = "$Venv\Scripts\pythonw.exe"
  $lnk.Arguments = "-m bolo"
  $lnk.WorkingDirectory = $Src
  $lnk.IconLocation = "$Src\assets\logo.ico"
  $lnk.Save()
}
Write-Host "Installed. Start Bolo from the Desktop icon (right-click it > Pin to taskbar)."
