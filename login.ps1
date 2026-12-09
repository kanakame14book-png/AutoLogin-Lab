param(
    [string]$BaseDir = ""
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# TLS 1.2 / 1.3 を有効化（Windows PowerShell 5.1 対策）
try {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType](3072 -bor 12288)
} catch {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
}

$BASE_DIR = if (-not [string]::IsNullOrEmpty($BaseDir)) { $BaseDir } elseif ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$TARGET_SSIDS = @(
    "Buffalo-5G-6810",
    "Buffalo-2G-6810",
    "Buffalo-6810-WPA3"
)
$LOGIN_URL = "https://nwauth.yamanashi.ac.jp:8443/www/AuthLogin.html"
$LOG_FILE = Join-Path $BASE_DIR "last_run.json"
$ENV_FILE = Join-Path $BASE_DIR ".env"
$MAX_RETRIES = 3  # 最大やり直し回数


function Load-EnvFile([string]$EnvPath) {
    $envMap = @{}
    if (-not (Test-Path $EnvPath)) {
        return $envMap
    }

    $lines = [System.IO.File]::ReadAllLines($EnvPath, [System.Text.Encoding]::UTF8)
    foreach ($rawLine in $lines) {
        $line = $rawLine.Trim()
        if ([string]::IsNullOrEmpty($line) -or $line.StartsWith("#") -or (-not $line.Contains("="))) {
            continue
        }

        $idx = $line.IndexOf("=")
        $key = $line.Substring(0, $idx).Trim()
        $val = $line.Substring($idx + 1).Trim()

        if ($val.Length -ge 2 -and $val[0] -eq $val[$val.Length - 1] -and ($val[0] -eq '"' -or $val[0] -eq "'")) {
            $quote = $val[0]
            $val = $val.Substring(1, $val.Length - 2)
            if ($quote -eq '"') {
                $val = [System.Text.RegularExpressions.Regex]::Replace($val, '\\(["\\])', '$1')
            }
        }

        if (-not [string]::IsNullOrEmpty($key)) {
            $envMap[$key] = $val
        }
    }
    return $envMap
}


function Get-CurrentSsid {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "netsh.exe"
        $psi.Arguments = "wlan show interfaces"
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $oemCodePage = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage
        $psi.StandardOutputEncoding = [System.Text.Encoding]::GetEncoding($oemCodePage)

        $proc = [System.Diagnostics.Process]::Start($psi)
        $output = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit(5000) | Out-Null

        foreach ($line in ($output -split "`r?`n")) {
            if ($line.Contains(" SSID") -and (-not $line.Contains("BSSID"))) {
                $idx = $line.IndexOf(":")
                if ($idx -ge 0) {
                    $ssid = $line.Substring($idx + 1).Trim()
                    if (-not [string]::IsNullOrEmpty($ssid)) {
                        return $ssid
                    }
                }
            }
        }
    } catch {
        Write-Host "Wi-Fi取得エラー: $_"
        return $null
    }
    return $null
}


function Test-InternetConnected([int]$TimeoutMs = 3000) {
    try {
        $req = [System.Net.HttpWebRequest]::Create("http://www.gstatic.com/generate_204")
        $req.Method = "GET"
        $req.AllowAutoRedirect = $false
        $req.Timeout = $TimeoutMs
        $req.ReadWriteTimeout = $TimeoutMs
        $resp = $req.GetResponse()
        try {
            return ([int]$resp.StatusCode -eq 204)
        } finally {
            $resp.Close()
        }
    } catch {
        return $false
    }
}


function Test-ShouldRunToday([string]$Ssid) {
    if (-not (Test-Path $LOG_FILE)) {
        return $true
    }

    $now = Get-Date
    if ($now.Hour -lt 4) {
        $borderTime = $now.AddDays(-1).Date.AddHours(4)
    } else {
        $borderTime = $now.Date.AddHours(4)
    }

    try {
        $raw = [System.IO.File]::ReadAllText($LOG_FILE, [System.Text.Encoding]::UTF8)
        $logData = $raw | ConvertFrom-Json
        $prop = $logData.PSObject.Properties[$Ssid]
        if (-not $prop) {
            return $true
        }
        $lastRunTime = [datetime]::Parse($prop.Value)
        if ($lastRunTime -ge $borderTime) {
            return $false
        }
    } catch {
        # パース失敗時は実行許可
    }

    return $true
}


function Update-LastRun([string]$Ssid) {
    $logMap = [ordered]@{}

    if (Test-Path $LOG_FILE) {
        try {
            $raw = [System.IO.File]::ReadAllText($LOG_FILE, [System.Text.Encoding]::UTF8)
            $existing = $raw | ConvertFrom-Json
            if ($existing) {
                foreach ($p in $existing.PSObject.Properties) {
                    $logMap[$p.Name] = $p.Value
                }
            }
        } catch {
            # 破損時は作り直す
        }
    }

    $logMap[$Ssid] = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss.ffffff")

    try {
        $json = $logMap | ConvertTo-Json -Depth 3
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($LOG_FILE, $json + "`r`n", $utf8NoBom)
    } catch {
        Write-Host "ログ記録エラー: $_"
    }
}


function Wait-ForInternet([double]$TimeoutSeconds = 10.0, [int]$IntervalMs = 500) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $limitMs = [int]($TimeoutSeconds * 1000)

    while ($true) {
        $remaining = $limitMs - $sw.ElapsedMilliseconds
        if ($remaining -le 0) {
            return $false
        }

        $checkTimeout = [Math]::Min(2000, [int]$remaining)
        if (Test-InternetConnected -TimeoutMs $checkTimeout) {
            return $true
        }

        $remaining = $limitMs - $sw.ElapsedMilliseconds
        if ($remaining -le 0) {
            return $false
        }
        Start-Sleep -Milliseconds ([Math]::Min($IntervalMs, [int]$remaining))
    }
}


function Parse-HtmlAttributes([string]$TagText) {
    $attrs = @{}
    $pattern = '([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|''([^'']*)''|([^\s>]+))'
    $matches = [System.Text.RegularExpressions.Regex]::Matches($TagText, $pattern)
    foreach ($m in $matches) {
        $name = $m.Groups[1].Value.ToLowerInvariant()
        $val = if ($m.Groups[2].Success) { $m.Groups[2].Value }
               elseif ($m.Groups[3].Success) { $m.Groups[3].Value }
               else { $m.Groups[4].Value }
        $attrs[$name] = [System.Net.WebUtility]::HtmlDecode($val)
    }
    return $attrs
}


function Parse-LoginForm([string]$Html) {
    $result = @{
        FormFound = $false
        FormAction = ""
        Inputs = New-Object System.Collections.ArrayList
    }

    $regexOpts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Singleline
    $formMatch = [System.Text.RegularExpressions.Regex]::Match($Html, '<form\b([^>]*)>(.*?)</form>', $regexOpts)

    $searchScope = $Html
    if ($formMatch.Success) {
        $result.FormFound = $true
        $formAttrs = Parse-HtmlAttributes $formMatch.Groups[1].Value
        if ($formAttrs.ContainsKey("action")) {
            $result.FormAction = $formAttrs["action"]
        }
        $searchScope = $formMatch.Groups[2].Value
    }

    $inputMatches = [System.Text.RegularExpressions.Regex]::Matches($searchScope, '<(?:input|button)\b([^>]*)>', $regexOpts)
    foreach ($im in $inputMatches) {
        [void]$result.Inputs.Add((Parse-HtmlAttributes $im.Groups[1].Value))
    }

    return $result
}


function Build-FormUrlEncoded([System.Collections.IDictionary]$Payload) {
    $pairs = New-Object System.Collections.ArrayList
    foreach ($key in $Payload.Keys) {
        $ek = [System.Uri]::EscapeDataString([string]$key)
        $ev = [System.Uri]::EscapeDataString([string]$Payload[$key])
        [void]$pairs.Add("$ek=$ev")
    }
    return ($pairs -join "&")
}


function Invoke-HttpLogin([string]$UserId, [string]$Password) {
    $prevCertCallback = [System.Net.ServicePointManager]::ServerCertificateValidationCallback
    try {
        # 認証サーバの自己署名証明書を許可する
        [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }

        $cookies = New-Object System.Net.CookieContainer
        $userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"

        # 1. ログインページを取得してフォーム構造を解析
        $getReq = [System.Net.HttpWebRequest]::Create($LOGIN_URL)
        $getReq.Method = "GET"
        $getReq.UserAgent = $userAgent
        $getReq.Referer = $LOGIN_URL
        $getReq.CookieContainer = $cookies
        $getReq.AllowAutoRedirect = $true
        $getReq.Timeout = 10000
        $getReq.ReadWriteTimeout = 10000

        $pageUrl = $LOGIN_URL
        $html = ""
        $getResp = $getReq.GetResponse()
        try {
            $pageUrl = $getResp.ResponseUri.AbsoluteUri
            $reader = New-Object System.IO.StreamReader($getResp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            try {
                $html = $reader.ReadToEnd()
            } finally {
                $reader.Close()
            }
        } finally {
            $getResp.Close()
        }

        # 取得時点で既に認証成功ページへ遷移していれば即確認して終了
        if ($pageUrl.Contains("login-success-page") -and (Test-InternetConnected)) {
            return $true
        }

        $parsed = Parse-LoginForm $html
        $payload = [ordered]@{}
        $userKey = "name"
        $passKey = "pass"

        foreach ($inp in $parsed.Inputs) {
            $inpType = if ($inp.ContainsKey("type")) { $inp["type"].ToLowerInvariant() } else { "text" }
            $inpName = if ($inp.ContainsKey("name")) { $inp["name"] } else { $null }
            $inpId = if ($inp.ContainsKey("id")) { $inp["id"] } else { "" }
            $inpVal = if ($inp.ContainsKey("value")) { $inp["value"] } else { "" }

            if ($inpType -in @("reset", "button", "image")) {
                continue
            }

            if ($inpId -eq "name" -or $inpName -eq "name") {
                $userKey = if ($inpName) { $inpName } else { "name" }
            } elseif ($inpId -eq "pass" -or $inpName -eq "pass" -or $inpType -eq "password") {
                $passKey = if ($inpName) { $inpName } else { "pass" }
            } elseif ($inpName -and (-not $payload.Contains($inpName))) {
                $payload[$inpName] = $inpVal
            }
        }

        $payload[$userKey] = $UserId
        $payload[$passKey] = $Password

        $defaultCgi = ([System.Uri]::new([System.Uri]$LOGIN_URL, "/cgi-bin/adeflogin.cgi")).AbsoluteUri
        $candidateUrls = New-Object System.Collections.ArrayList

        if ($parsed.FormFound -and (-not [string]::IsNullOrEmpty($parsed.FormAction))) {
            $actionUrl = ([System.Uri]::new([System.Uri]$pageUrl, $parsed.FormAction)).AbsoluteUri
            [void]$candidateUrls.Add($actionUrl)
            if ($actionUrl -eq $pageUrl -and $defaultCgi -ne $actionUrl) {
                [void]$candidateUrls.Add($defaultCgi)
            }
        } else {
            [void]$candidateUrls.Add($defaultCgi)
            if ($pageUrl -ne $defaultCgi) {
                [void]$candidateUrls.Add($pageUrl)
            }
        }

        foreach ($postUrl in $candidateUrls) {
            try {
                $postPayload = [ordered]@{}
                foreach ($k in $payload.Keys) {
                    $postPayload[$k] = $payload[$k]
                }
                if ($postUrl.Contains("adeflogin.cgi") -and (-not $postPayload.Contains("action"))) {
                    $postPayload["action"] = "login"
                }

                $bodyStr = Build-FormUrlEncoded $postPayload
                $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($bodyStr)

                $postReq = [System.Net.HttpWebRequest]::Create($postUrl)
                $postReq.Method = "POST"
                $postReq.UserAgent = $userAgent
                $postReq.Referer = $pageUrl
                $postReq.ContentType = "application/x-www-form-urlencoded"
                $postReq.ContentLength = $bodyBytes.Length
                $postReq.CookieContainer = $cookies
                $postReq.AllowAutoRedirect = $true
                $postReq.Timeout = 10000
                $postReq.ReadWriteTimeout = 10000

                $reqStream = $postReq.GetRequestStream()
                try {
                    $reqStream.Write($bodyBytes, 0, $bodyBytes.Length)
                } finally {
                    $reqStream.Close()
                }

                $postResp = $postReq.GetResponse()
                $postResp.Close()

                if (Wait-ForInternet -TimeoutSeconds 5.0) {
                    return $true
                }
            } catch {
                Write-Host "HTTP POST送信エラー ($postUrl): $_"
            }
        }
    } catch {
        Write-Host "HTTP直接ログイン中にエラーが発生しました: $_"
    } finally {
        [System.Net.ServicePointManager]::ServerCertificateValidationCallback = $prevCertCallback
    }

    return $false
}


function Main {
    $envMap = Load-EnvFile $ENV_FILE
    $myId = if ($env:WIFI_ID) { $env:WIFI_ID } elseif ($envMap.ContainsKey("WIFI_ID")) { $envMap["WIFI_ID"] } else { $null }
    $myPassword = if ($env:WIFI_PASSWORD) { $env:WIFI_PASSWORD } elseif ($envMap.ContainsKey("WIFI_PASSWORD")) { $envMap["WIFI_PASSWORD"] } else { $null }

    $currentSsid = Get-CurrentSsid

    if (-not $currentSsid -or ($TARGET_SSIDS -notcontains $currentSsid)) {
        $displaySsid = if ($currentSsid) { $currentSsid } else { "None" }
        Write-Host "対象外のネットワーク ($displaySsid) のため、処理を終了します。"
        return
    }

    # 1. 一番最初に、現在インターネットにすでにつながっているかを確認する
    if (Test-InternetConnected) {
        Write-Host "対象のWi-Fi ($currentSsid) ですが、すでにインターネットに接続されています。処理を終了します。"
        Update-LastRun $currentSsid
        return
    }

    if ([string]::IsNullOrEmpty($myId) -or [string]::IsNullOrEmpty($myPassword)) {
        Write-Host "エラー: .env ファイルに WIFI_ID または WIFI_PASSWORD が設定されていません。"
        exit 1
    }

    # 2. ネットにつながっていない場合、記録上は今日ログイン済みになっているかをチェックする
    if (-not (Test-ShouldRunToday $currentSsid)) {
        Write-Host "本日はログイン済みと記録されていますが、インターネットに繋がっていません。再度ログインを試みます。"
    }

    # 3. ログイン処理を開始する
    Write-Host "対象のWi-Fi ($currentSsid) です。ログイン処理を開始します。"

    $succeeded = $false
    for ($attempt = 1; $attempt -le $MAX_RETRIES; $attempt++) {
        Write-Host ""
        Write-Host "--- ログイン試行 $attempt 回目 ---"

        if (Invoke-HttpLogin -UserId $myId -Password $myPassword) {
            Write-Host "インターネット接続を確認しました！ログイン成功です。"
            Update-LastRun $currentSsid
            $succeeded = $true
            break
        }

        Write-Host "ログイン処理は完了しましたが、インターネットに繋がっていません。"

        if ($attempt -lt $MAX_RETRIES) {
            Write-Host "10秒後に再試行します..."
            Start-Sleep -Seconds 10
        }
    }

    if (-not $succeeded) {
        Write-Host ""
        Write-Host "規定の回数リトライしましたが、インターネットに接続できませんでした。"
        exit 1
    }
}

# 直接実行された場合のみ Main を実行する（テスト時のドットソース読み込み対応）
if ($MyInvocation.InvocationName -ne '.') {
    Main
}
