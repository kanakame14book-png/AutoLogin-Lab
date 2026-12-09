# AutoLogin-for-Lab

研究室のWi-Fi（山梨大学ネットワーク認証）に自動でログインするための Windows 用スクリプトです。  
Wi-Fi に接続したタイミングと、毎日朝 4 時を過ぎたタイミングで自動実行されます。

## 対象 SSID

- `Buffalo-5G-6810`
- `Buffalo-2G-6810`
- `Buffalo-6810-WPA3`

※対象外の Wi-Fi（自宅など）に繋がっているときは何もせず終了します。

## 動作環境

- Windows 10 / 11
- Python 3.10 以降（未導入の場合は [Python公式サイト](https://www.python.org/downloads/windows/) からインストールし、**「Add python.exe to PATH」** にチェックを入れてください）

## かんたんセットアップ（おすすめ）

1. このリポジトリをダウンロードします
   - Git を使う場合: `git clone https://github.com/kanakame14book-png/AutoLogin-Lab.git`
   - Git を使わない場合: 右上の **Code → Download ZIP** からダウンロードして、任意のフォルダ（例: `C:\Users\<ユーザー名>\AutoLogin-for-Lab`）に展開します
2. フォルダ内の **`setup.bat`** をダブルクリックします
3. 画面の指示に従って、大学ネットワーク認証の **ID** と **パスワード** を入力します
4. 自動で仮想環境の作成・必要パッケージの導入・タスクスケジューラへの登録が完了します

> [!IMPORTANT]
> セットアップ完了後、このフォルダを移動・削除すると自動実行されなくなります。移動した場合はもう一度 `setup.bat` を実行してください。

### 自動登録されるタスクスケジューラの内容

タスク名: `AutoLogin-for-Lab`

- **トリガー 1**: Wi-Fi 接続時（イベント `Microsoft-Windows-WLAN-AutoConfig/Operational` ID `8001`、5秒遅延）
- **トリガー 2**: 毎日 朝 4:05（電源オフ・スリープ中だった場合も、次に起動したタイミングで自動実行）
- バッテリー駆動中でも動作し、実行時に黒いウィンドウは表示されません（`pythonw.exe` 使用）

## 手動セットアップ（自分で設定したい場合）

```powershell
python -m venv .venv
.\.venv\Scripts\pip install -r requirements.txt
Copy-Item .env.example .env
```

`.env` を開いて `WIFI_ID` と `WIFI_PASSWORD` を自分のものに書き換えたあと、動作確認します。

```powershell
.\.venv\Scripts\python.exe login.py
```

## パスワード変更・アンインストール

- **ID / パスワードを変更したい場合**: `setup.bat` を再実行して「再設定しますか？」に `y` と答えるか、`.env` を直接編集してください。
- **自動ログインを解除したい場合**: **`uninstall.bat`** をダブルクリックするとタスクスケジューラから削除できます。

## トラブルシューティング

### 対象Wi-Fiに繋いでいるのに `対象外のネットワーク (None)` と表示される
Windows 11 では「位置情報サービス」がオフだと `netsh` で Wi-Fi の SSID を取得できない仕様があります。  
**設定 → プライバシーとセキュリティ → 位置情報** で「位置情報サービス」および「デスクトップ アプリに位置情報へのアクセスを許可する」をオンにしてください。

### ログインに失敗する
- まず手動で `.\.venv\Scripts\python.exe login.py` を実行してエラー内容を確認してください。
- 通常はブラウザを起動せず高速な HTTP POST で直接ログインしますが、失敗時は自動で Microsoft Edge（Selenium）にフォールバックします。

## セキュリティ上の注意

- 認証情報（ID・パスワード）はローカルの `.env` ファイルにのみ保存されます（`.gitignore` で除外済み）。
- **`.env` ファイルを他人に渡したり、GitHub 等にアップロードしたりしないでください。**
- 研究室の共用 PC では使用せず、個人管理の PC でのみ利用してください。
