param(
    [switch]$Uninstall,
    [string]$BaseDir = ""
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$TaskName = "AutoLogin-for-Lab"
$ScriptDir = if (-not [string]::IsNullOrEmpty($BaseDir)) { $BaseDir } elseif ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$LoginScript = Join-Path $ScriptDir "login.ps1"
$HiddenLauncher = Join-Path $ScriptDir "run_hidden.vbs"
$EnvFile = Join-Path $ScriptDir ".env"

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
Write-Host "研究室Wi-Fiの自動ログインを設定し、タスクスケジューラへ登録します。"
Write-Host "（Windows標準機能のみで動作するため、Python等の追加インストールは不要です）"

# 1. .env の作成
Write-Host ""
Write-Host "[1/2] 認証情報 (.env) を設定しています..." -ForegroundColor White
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

# 2. タスクスケジューラへの登録
Write-Host ""
Write-Host "[2/2] タスクスケジューラに登録しています..." -ForegroundColor White
Write-Host "  トリガー1: Wi-Fi 接続時（接続完了5秒後）"
Write-Host "  トリガー2: 毎日 朝 4:05（電源OFF/スリープ中だった場合は次回起動時に自動実行）"

$wscriptPath = Join-Path $env:SystemRoot "System32\wscript.exe"
if ((Test-Path $wscriptPath) -and (Test-Path $HiddenLauncher)) {
    $actionCmd = $wscriptPath
    $actionArg = '//B //Nologo "' + $HiddenLauncher + '"'
} else {
    $actionCmd = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $actionArg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "& ([scriptblock]::Create([System.IO.File]::ReadAllText(''' + $LoginScript + ''',[System.Text.Encoding]::UTF8))) -BaseDir ''' + $ScriptDir + '''"'
}

$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$escUser = [System.Security.SecurityElement]::Escape($currentUser)
$escCmd = [System.Security.SecurityElement]::Escape($actionCmd)
$escArg = [System.Security.SecurityElement]::Escape($actionArg)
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
    $loginCode = [System.IO.File]::ReadAllText($LoginScript, [System.Text.Encoding]::UTF8)
    & ([scriptblock]::Create($loginCode)) -BaseDir $ScriptDir
    Write-Host "--- テスト実行終了 ---" -ForegroundColor Cyan
}

Write-Section "セットアップ完了"
Write-Host "今後はこのフォルダを移動・削除しないでください（移動した場合は再度 setup.bat を実行してください）。"
Write-Host "解除したい場合は uninstall.bat を実行してください。"
