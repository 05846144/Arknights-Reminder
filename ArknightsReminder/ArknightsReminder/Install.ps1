$ErrorActionPreference = 'Stop'
$startup = [Environment]::GetFolderPath('Startup')
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut((Join-Path $startup 'Endfield Bilibili Reminder.lnk'))
$shortcut.TargetPath = "$env:WINDIR\System32\wscript.exe"
$shortcut.Arguments = '"' + (Join-Path $PSScriptRoot 'Start.vbs') + '"'
$shortcut.WorkingDirectory = $PSScriptRoot
$shortcut.Save()
Start-Process wscript.exe -ArgumentList ('"' + (Join-Path $PSScriptRoot 'Start.vbs') + '"')
