param([switch]$Once, [switch]$Test)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$dir = Join-Path $env:LOCALAPPDATA 'EndfieldPreviewReminder'
[IO.Directory]::CreateDirectory($dir) | Out-Null
$statePath = Join-Path $dir 'v2-state.json'
$historyPath = Join-Path $dir '消息紀錄.txt'
$logPath = Join-Path $dir 'v2-monitor.log'
function Write-Log($message) {
    Add-Content -LiteralPath $logPath -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $message) -Encoding UTF8
}
$mutex = New-Object System.Threading.Mutex($false, 'Local\EndfieldPreviewReminder')
if (-not $mutex.WaitOne(0)) { exit }
$seen = @{}
$events = @()
if (Test-Path -LiteralPath $statePath) {
    try {
        $state = Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json
        foreach ($entry in $state.seen) { $seen[[string]$entry] = $true }
        $events = @($state.events | Where-Object { $_.start })
    } catch { Write-Log '無法讀取舊紀錄' }
}
function Save-State {
    @{ seen=@($seen.Keys); events=@($events) } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $statePath -Encoding UTF8
}
$icon = New-Object System.Windows.Forms.NotifyIcon
$icon.Icon = [System.Drawing.SystemIcons]::Information
$icon.Text = '明日方舟雙遊戲提醒'
$icon.Visible = $true
$script:target = 'https://live.bilibili.com/5555734'
$icon.add_BalloonTipClicked({ Start-Process $script:target })
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$item = $menu.Items.Add('本傳 B 站直播間')
$item.add_Click({ Start-Process 'https://live.bilibili.com/5555734' })
$item = $menu.Items.Add('終末地 B 站直播間')
$item.add_Click({ Start-Process 'https://live.bilibili.com/1921300321' })
$item = $menu.Items.Add('開啟消息紀錄')
$item.add_Click({
    if (Test-Path -LiteralPath $historyPath) { Start-Process notepad.exe -ArgumentList ('"' + $historyPath + '"') }
})
$item = $menu.Items.Add('立即檢查')
$script:checkNow = $true
$item.add_Click({ $script:checkNow = $true })
$item = $menu.Items.Add('結束提醒')
$script:running = $true
$item.add_Click({ $script:running = $false })
$icon.ContextMenuStrip = $menu
function Notify($title, $body, $url) {
    $script:target = $url
    if (-not $Once) {
        $icon.BalloonTipTitle = $title
        $icon.BalloonTipText = $body
        $icon.ShowBalloonTip(10000)
    }
}
function Record-News($key, $label, $title, $url) {
    if ($seen.ContainsKey($key)) { return }
    $seen[$key] = $true
    Add-Content -LiteralPath $historyPath -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm') + ' [' + $label + '] ' + $title + [Environment]::NewLine + $url + [Environment]::NewLine) -Encoding UTF8
    $script:found += [pscustomobject]@{ label=$label; title=$title; url=$url }
}
function Read-PreviewFeed($appId, $game, $liveUrl) {
    $url = 'https://www.taptap.cn/app/' + $appId + '/topic?type=official'
    $page = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 35
    $cards = [regex]::Split($page.Content, '(?=data-scroll-restore-anchor="moment:\d+")')
    if ($cards.Count -lt 2) { throw 'TapTap 公告格式已變更' }
    foreach ($cardPart in $cards) {
        $idMatch = [regex]::Match($cardPart, '^data-scroll-restore-anchor="moment:(\d+)"')
        if (-not $idMatch.Success) { continue }
        $card = ($cardPart -split 'moment-hot-comment|<script', 2)[0]
        $authorMatch = [regex]::Match($card, 'class="[^"]*user-name__text[^"]*"[^>]*>(.*?)</div>', 'Singleline')
        if (-not $authorMatch.Success) { continue }
        $author = [Net.WebUtility]::HtmlDecode(([regex]::Replace($authorMatch.Groups[1].Value, '<[^>]+>', ''))).Trim()
        $expectedAuthor = if ($appId -eq '232326') { '明日方舟：终末地' } else { '明日方舟' }
        if ($author -ne $expectedAuthor) { continue }
        $text = [Net.WebUtility]::HtmlDecode(([regex]::Replace($card, '<[^>]+>', ' ')))
        if ($text -notmatch '前瞻' -or $text -notmatch '即将|预告|定档|播出|开播') { continue }
        $time = [regex]::Match($text, '(?:(?<year>\d{4})年)?(?<month>\d{1,2})月(?<day>\d{1,2})日[^\d]{0,8}(?<hour>\d{1,2})[:：](?<minute>\d{2})')
        if (-not $time.Success) { continue }
        try {
            $now = [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(8))
            $year = $now.Year
            if ($time.Groups['year'].Success) { $year = [int]$time.Groups['year'].Value }
            $date = [DateTimeOffset]::new($year, [int]$time.Groups['month'].Value, [int]$time.Groups['day'].Value, [int]$time.Groups['hour'].Value, [int]$time.Groups['minute'].Value, 0, [TimeSpan]::FromHours(8))
            if ($date -lt $now.AddDays(-180) -and -not $time.Groups['year'].Success) { $date = $date.AddYears(1) }
            if ($date -lt $now.AddDays(-2) -or $date -gt $now.AddDays(90)) { continue }
        } catch { continue }
        $eventKey = $game + '|' + $date.ToString('o')
        if ($seen.ContainsKey($eventKey)) { continue }
        $title = $game + ' 前瞻 ' + $date.ToString('MM/dd HH:mm') + '（UTC+8）'
        Record-News $eventKey ($game + ' 陸服') $title ('https://www.taptap.cn/moment/' + $idMatch.Groups[1].Value)
        $script:events += [pscustomobject]@{ start=$date.ToString('o'); game=$game; url=$liveUrl; reminded=$false }
    }
}
function Read-ArknightsChina {
    $page = Invoke-WebRequest -Uri 'https://ak.hypergryph.com/' -UseBasicParsing -TimeoutSec 35
    $articles = @()
    foreach ($scriptBlock in [regex]::Matches($page.Content, '<script>self\.__next_f\.push\((.*?)\)</script>')) {
        try {
            $payload = ConvertFrom-Json $scriptBlock.Groups[1].Value
            if ($payload.Count -lt 2) { continue }
            $line = [string]$payload[1]
            foreach ($match in [regex]::Matches($line, '\{"cid":"\d+","tab":"2".*?\}')) {
                $articles += (ConvertFrom-Json $match.Value)
            }
        } catch { }
    }
    if ($articles.Count -eq 0) { throw '本傳陸服官網格式已變更' }
    foreach ($article in $articles) {
        if ($article.title -notmatch '制作组通讯|前瞻') { continue }
        $url = 'https://ak.hypergryph.com/news/' + $article.cid
        $scanKey = 'scan-ak-cn-' + $article.cid
        if ($seen.ContainsKey($scanKey)) { continue }
        $detail = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 35
        $plain = [Net.WebUtility]::HtmlDecode(([regex]::Replace($detail.Content, '<[^>]+>', ' ')))
        $match = [regex]::Match($plain, '前瞻[^。◆\n]{0,35}?(?:(?<year>\d{4})年)?(?<month>\d{1,2})月(?<day>\d{1,2})日[^\d]{0,8}(?<hour>\d{1,2})[:：](?<minute>\d{2})')
        if ($match.Success) {
            try {
                $now = [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(8))
                $year = $now.Year
                if ($match.Groups['year'].Success) { $year = [int]$match.Groups['year'].Value }
                $date = [DateTimeOffset]::new($year, [int]$match.Groups['month'].Value, [int]$match.Groups['day'].Value, [int]$match.Groups['hour'].Value, [int]$match.Groups['minute'].Value, 0, [TimeSpan]::FromHours(8))
                if ($date -lt $now.AddDays(-180) -and -not $match.Groups['year'].Success) { $date = $date.AddYears(1) }
                if ($date -ge $now.AddDays(-2) -and $date -le $now.AddDays(90)) {
                    $key = '明日方舟|' + $date.ToString('o')
                    if (-not $seen.ContainsKey($key)) {
                        Record-News $key '明日方舟 陸服' ('明日方舟 前瞻 ' + $date.ToString('MM/dd HH:mm') + '（UTC+8）') $url
                        $script:events += [pscustomobject]@{ start=$date.ToString('o'); game='明日方舟'; url='https://live.bilibili.com/5555734'; reminded=$false }
                    }
                }
            } catch { Write-Log ('時間解析失敗：' + $url) }
        }
        $seen[$scanKey] = $true
    }
}
function Read-ArknightsOfficial {
    $page = Invoke-WebRequest -Uri 'https://ak.gryphline.com/' -UseBasicParsing -TimeoutSec 35
    $links = [regex]::Matches($page.Content, '<a[^>]*href="/news/(\d+)"[^>]*>(.*?)</a>', 'Singleline')
    if ($links.Count -eq 0) { throw '本傳官網格式已變更' }
    foreach ($link in $links) {
        $title = [Net.WebUtility]::HtmlDecode(([regex]::Replace($link.Groups[2].Value, '<[^>]+>', ' '))).Trim()
        if ($title -notmatch '聯動|聯名|合作|跨界|聯乘|快閃|×') { continue }
        $id = $link.Groups[1].Value
        Record-News ('ak-tw-' + $id) '本傳 台服官網' $title ('https://ak.gryphline.com/news/' + $id)
    }
}
function Read-CollabNews($game) {
    $query = '"' + $game + '" (聯名 OR 聯動 OR 合作 OR 跨界 OR 快閃 OR 布丁)'
    $url = 'https://news.google.com/rss/search?q=' + [uri]::EscapeDataString($query) + '&hl=zh-TW&gl=TW&ceid=TW:zh-Hant'
    $page = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 35
    $doc = New-Object System.Xml.XmlDocument
    $doc.XmlResolver = $null
    $doc.LoadXml($page.Content)
    foreach ($news in $doc.SelectNodes('/rss/channel/item')) {
        $title = [string]$news.title
        if ($game -eq '明日方舟' -and $title -match '終末地|终末地') { continue }
        if ($title -notmatch [regex]::Escape($game) -or $title -notmatch '聯名|聯動|合作|跨界|快閃|布丁|联动|联名') { continue }
        try {
            $published = [DateTimeOffset]::Parse([string]$news.pubDate)
            if ($published -lt [DateTimeOffset]::Now.AddDays(-21)) { continue }
        } catch { continue }
        $link = [string]$news.link
        if ($link -notmatch '^https://news\.google\.com/') { continue }
        Record-News ('news-' + $title) ($game + ' 台灣連動新聞') $title $link
    }
}
try {
    if ($Test) {
        Notify '提醒測試' '點擊開啟本傳 B 站直播間' 'https://live.bilibili.com/5555734'
        Start-Sleep -Seconds 10
        exit
    }
    $next = [DateTime]::MinValue
    while ($script:running) {
        [System.Windows.Forms.Application]::DoEvents()
        if ($script:checkNow -or (Get-Date) -ge $next) {
            $script:checkNow = $false
            $script:found = @()
            try { Read-PreviewFeed '70253' '明日方舟' 'https://live.bilibili.com/5555734' } catch { Write-Log ('本傳陸服：' + $_.Exception.Message) }
            try { Read-ArknightsChina } catch { Write-Log ('本傳陸服官網：' + $_.Exception.Message) }
            try { Read-PreviewFeed '232326' '終末地' 'https://live.bilibili.com/1921300321' } catch { Write-Log ('終末地陸服：' + $_.Exception.Message) }
            try { Read-ArknightsOfficial } catch { Write-Log ('本傳台服：' + $_.Exception.Message) }
            foreach ($game in @('明日方舟', '終末地')) {
                try { Read-CollabNews $game } catch { Write-Log ($game + '新聞：' + $_.Exception.Message) }
            }
            if ($script:found.Count -gt 0) {
                $latest = $script:found[0]
                $body = $latest.title
                if ($script:found.Count -gt 1) { $body += [Environment]::NewLine + '另有消息，請查看系統匣的消息紀錄。' }
                Notify $latest.label $body $latest.url
            }
            Save-State
            if ($Once) { break }
            $next = (Get-Date).AddMinutes(30)
        }
        $changed = $false
        foreach ($event in $events) {
            if ($event.reminded) { continue }
            $start = [DateTimeOffset]::Parse($event.start)
            $remaining = $start - [DateTimeOffset]::Now
            if ($remaining.TotalMinutes -le 10 -and $remaining.TotalMinutes -gt -15) {
                Notify ($event.game + ' 前瞻即將開播') ($start.ToString('MM/dd HH:mm') + '（UTC+8）' + [Environment]::NewLine + '點擊開啟 B 站直播間') $event.url
                $event.reminded = $true
                $changed = $true
            }
        }
        if ($changed) { Save-State }
        Start-Sleep -Milliseconds 500
    }
} finally {
    $icon.Visible = $false
    $icon.Dispose()
    $menu.Dispose()
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
