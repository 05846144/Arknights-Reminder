$ErrorActionPreference = 'Stop'
$shortcut = Join-Path ([Environment]::GetFolderPath('Startup')) 'Endfield Bilibili Reminder.lnk'
if (Test-Path -LiteralPath $shortcut) { Remove-Item -LiteralPath $shortcut }
Write-Host '已移除開機啟動。請在系統匣右鍵提醒圖示，選擇結束提醒。'
