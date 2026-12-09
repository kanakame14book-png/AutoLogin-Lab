param(
    [switch]$Uninstall
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$TaskName = "AutoLogin-for-Lab"
$ScriptDir = $PSScriptRoot
$VenvDir = Join-Path $ScriptDir ".venv"
$VenvPython = Join-Path $VenvDir "Scripts\python.exe"
$VenvPythonW = Join-Path $VenvDir "Scripts\pythonw.exe"
$LoginScript = Join-Path $ScriptDir "login.py"
$EnvFile = Join-Path $ScriptDir ".env"
$ReqFile = Join-Path $ScriptDir "requirements.txt"

function Write-Section($text) {
    Write-Host ""
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host " $text" -ForegroundColor Cyan
    Write-Host "========================================" -ForegroundColor Cyan
}

function Escape-DotEnvValue([string]$value) {
    $escaped = $value.Replace('\', '\\').Replace('"', '\"')
    return '"' + $escaped + '"'
}

function Find-Python {
    $candidates = @(
        @{ Cmd = "py"; Args = @("-3") },
        @{ Cmd = "python"; Args = @() }
    )
    foreach ($c in $candidates) {
        try {
            $out = & $c.Cmd @($c.Args + @("--version")) 2>&1
            if ($LASTEXITCODE -eq 0 -and ($out -join " ") -match "Python 3\.") {
                return $c
            }
        } catch {
            # ignore
        }
    }
    return $null
}

if ($Uninstall) {
    Write-Section "AutoLogin-for-Lab アンインストール"
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($existing) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "タスクスケジューラから '$TaskName' を削除しました。" -ForegroundColor Green
    } else {
        Write-Host "タスクスケジューラに '$TaskName' は登録されていませんでした。" -ForegroundColor Yellow
    }

    if (Test-Path $EnvFile) {
        $delEnv = Read-Host ".env ファイル（保存済みのID・パスワード）も削除しますか？ (y/N)"
        if ($delEnv -match "^[yY]$") {
            Remove-Item -Path $EnvFile -Force
            Write-Host ".env ファイルを削除しました。" -ForegroundColor Green
        }
    }

    Write-Host ""
    Write-Host "アンインストール処理が完了しました。不要であればこのフォルダごと削除してください。"
    exit 0
}

Write-Section "AutoLogin-for-Lab セットアップ"
Write-Host "研究室Wi-Fiの自動ログイン環境を構築し、タスクスケジューラへ登録します。"

# 1. Python チェック
Write-Host ""
Write-Host "[1/4] Python を確認しています..." -ForegroundColor White
$python = Find-Python
if (-not $python) {
    Write-Host "エラー: Python 3 が見つかりませんでした。" -ForegroundColor Red
    Write-Host "以下の公式サイトから Python 3 をインストールしてから再実行してください。"
    Write-Host "  https://www.python.org/downloads/windows/"
    Write-Host "※インストール時に 'Add python.exe to PATH' にチェックを入れてください。"
    exit 1
}
$pyVer = & $python.Cmd @($python.Args + @("--version")) 2>&1
Write-Host "検出: $pyVer" -ForegroundColor Green

# 2. 仮想環境と依存パッケージのセットアップ
Write-Host ""
Write-Host "[2/4] 仮想環境 (.venv) と必要パッケージを準備しています..." -ForegroundColor White
$venvValid = $false
if (Test-Path $VenvPython) {
    try {
        & $VenvPython --version *> $null
        if ($LASTEXITCODE -eq 0) {
            $venvValid = $true
        }
    } catch {
        $venvValid = $false
    }
}

if (-not $venvValid) {
    if (Test-Path $VenvDir) {
        Write-Host "既存の仮想環境を作り直しています..." -ForegroundColor Yellow
        Remove-Item -Path $VenvDir -Recurse -Force
    }
    & $python.Cmd @($python.Args + @("-m", "venv", $VenvDir))
    if ($LASTEXITCODE -ne 0) {
        Write-Host "エラー: 仮想環境の作成に失敗しました。" -ForegroundColor Red
        exit 1
    }
}

& $VenvPython -m pip install -r $ReqFile
if ($LASTEXITCODE -ne 0) {
    Write-Host "エラー: パッケージのインストールに失敗しました。インターネットに接続されているか確認してください。" -ForegroundColor Red
    exit 1
}
Write-Host "パッケージの準備が完了しました。" -ForegroundColor Green

# 3. .env の作成
Write-Host ""
Write-Host "[3/4] 認証情報 (.env) を設定しています..." -ForegroundColor White
$writeEnv = $true
if (Test-Path $EnvFile) {
    $ans = Read-Host "すでに .env ファイルが存在します。ID・パスワードを再設定しますか？ (y/N)"
    if ($ans -notmatch "^[yY]$") {
        $writeEnv = $false
        Write-Host "既存の .env をそのまま使用します。" -ForegroundColor Green
    }
}

if ($writeEnv) {
    do {
        $wifiId = (Read-Host "大学ネットワーク認証の ID を入力してください").Trim()
    } while ([string]::IsNullOrWhiteSpace($wifiId))

    do {
        $secPass = Read-Host "パスワードを入力してください（画面には表示されません）" -AsSecureString
        $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass)
        try {
            $wifiPass = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
        } finally {
            [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
        }
    } while ([string]::IsNullOrEmpty($wifiPass))

    $envContent = @(
        "WIFI_ID=$(Escape-DotEnvValue $wifiId)"
        "WIFI_PASSWORD=$(Escape-DotEnvValue $wifiPass)"
    ) -join "`r`n"

    # UTF-8 (BOMなし) で保存
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($EnvFile, $envContent + "`r`n", $utf8NoBom)
    Write-Host ".env を保存しました。" -ForegroundColor Green
}

# 4. タスクスケジューラへの登録
Write-Host ""
Write-Host "[4/4] タスクスケジューラに登録しています..." -ForegroundColor White
Write-Host "  トリガー1: Wi-Fi 接続時（接続完了5秒後）"
Write-Host "  トリガー2: 毎日 朝 4:05（電源OFF/スリープ中だった場合は次回起動時に自動実行）"

$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$escUser = [System.Security.SecurityElement]::Escape($currentUser)
$escCmd = [System.Security.SecurityElement]::Escape($VenvPythonW)
$escArg = [System.Security.SecurityElement]::Escape('"' + $LoginScript + '"')
$escDir = [System.Security.SecurityElement]::Escape($ScriptDir)

$taskXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>研究室Wi-Fiの自動認証スクリプト (AutoLogin-for-Lab)</Description>
  </RegistrationInfo>
  <Triggers>
    <EventTrigger>
      <Enabled>true</Enabled>
      <Delay>PT5S</Delay>
      <Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="Microsoft-Windows-WLAN-AutoConfig/Operational"&gt;&lt;Select Path="Microsoft-Windows-WLAN-AutoConfig/Operational"&gt;*[System[Provider[@Name='Microsoft-Windows-WLAN-AutoConfig'] and EventID=8001]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription>
    </EventTrigger>
    <CalendarTrigger>
      <StartBoundary>2026-01-01T04:05:00</StartBoundary>
      <Enabled>true</Enabled>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$escUser</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$escCmd</Command>
      <Arguments>$escArg</Arguments>
      <WorkingDirectory>$escDir</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@

Register-ScheduledTask -TaskName $TaskName -Xml $taskXml -Force | Out-Null
Write-Host "タスクスケジューラ '$TaskName' の登録が完了しました！" -ForegroundColor Green

# 任意の動作確認テスト
Write-Host ""
$runTest = Read-Host "今すぐ動作確認テストを実行しますか？ (Y/n)"
if ($runTest -notmatch "^[nN]$") {
    Write-Host ""
    Write-Host "--- テスト実行開始 ---" -ForegroundColor Cyan
    & $VenvPython $LoginScript
    Write-Host "--- テスト実行終了 ---" -ForegroundColor Cyan
}

Write-Section "セットアップ完了"
Write-Host "今後はこのフォルダを移動・削除しないでください（移動した場合は再度 setup.bat を実行してください）。"
Write-Host "解除したい場合は uninstall.bat を実行してください。"
