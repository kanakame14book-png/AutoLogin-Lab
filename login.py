import os
import sys
import subprocess
import json
import urllib.request
from pathlib import Path
from datetime import datetime, timedelta
from dotenv import load_dotenv
from selenium import webdriver
from selenium.webdriver.common.by import By
from selenium.webdriver.common.keys import Keys
from selenium.webdriver.support.ui import WebDriverWait
from selenium.webdriver.support import expected_conditions as EC
import time

BASE_DIR = Path(__file__).resolve().parent
load_dotenv(BASE_DIR / ".env")

my_id = os.getenv("WIFI_ID")
my_password = os.getenv("WIFI_PASSWORD")

TARGET_SSIDS = [
    "Buffalo-5G-6810",
    "Buffalo-2G-6810",
    "Buffalo-6810-WPA3"
]  
login_url = "https://nwauth.yamanashi.ac.jp:8443/www/AuthLogin.html"
LOG_FILE = BASE_DIR / "last_run.json"
MAX_RETRIES = 3  # 最大やり直し回数

def get_current_ssid():
    try:
        result = subprocess.check_output(
            ['netsh', 'wlan', 'show', 'interfaces'], 
            encoding='cp932',
            errors='ignore'
        )
        for line in result.split('\n'):
            if " SSID" in line and "BSSID" not in line:
                parts = line.split(':', 1)
                if len(parts) > 1:
                    return parts[1].strip()
    except Exception as e:
        print(f"Wi-Fi取得エラー: {e}")
        return None
    return None

def is_internet_connected():
    """インターネットに実際に繋がっているかを確認する関数"""
    try:
        # ログイン前だとこの通信が遮断されたりログイン画面に転送されたりする
        with urllib.request.urlopen('http://www.gstatic.com/generate_204', timeout=5) as response:
            # 204というステータスが返ってくれば、無事にネットに出られている証拠
            if response.getcode() == 204:
                return True
    except Exception:
        pass
    return False

def should_run_today(ssid):
    if not LOG_FILE.exists():
        return True
        
    now = datetime.now()
    
    if now.hour < 4:
        border_time = (now - timedelta(days=1)).replace(hour=4, minute=0, second=0, microsecond=0)
    else:
        border_time = now.replace(hour=4, minute=0, second=0, microsecond=0)
        
    try:
        with open(LOG_FILE, "r", encoding="utf-8") as f:
            log_data = json.load(f)
            
        if ssid not in log_data:
            return True
            
        last_run_time = datetime.fromisoformat(log_data[ssid])
        if last_run_time >= border_time:
            return False
    except Exception:
        pass
        
    return True

def update_last_run(ssid):
    log_data = {}
    
    if LOG_FILE.exists():
        try:
            with open(LOG_FILE, "r", encoding="utf-8") as f:
                log_data = json.load(f)
        except Exception:
            pass
            
    log_data[ssid] = datetime.now().isoformat()
    
    try:
        with open(LOG_FILE, "w", encoding="utf-8") as f:
            json.dump(log_data, f, indent=4)
    except Exception as e:
        print(f"ログ記録エラー: {e}")

def wait_for_internet(timeout_seconds=10):
    """ログイン送信後、インターネット接続が確立されるまで最大timeout_seconds秒ポーリングする"""
    for _ in range(timeout_seconds):
        time.sleep(1)
        if is_internet_connected():
            return True
    return False

def main():
    # --- メイン処理 ---
    current_ssid = get_current_ssid()

    if current_ssid not in TARGET_SSIDS:
        print(f"対象外のネットワーク ({current_ssid}) のため、処理を終了します。")
        return

    # 1. 一番最初に、現在インターネットにすでにつながっているかを確認する
    if is_internet_connected():
        print(f"対象のWi-Fi ({current_ssid}) ですが、すでにインターネットに接続されています。処理を終了します。")
        update_last_run(current_ssid)  # 念のため記録だけ今日の時間で更新しておく
        return

    if not my_id or not my_password:
        print("エラー: .env ファイルに WIFI_ID または WIFI_PASSWORD が設定されていません。")
        sys.exit(1)

    # 2. ネットにつながっていない場合、記録上は今日ログイン済みになっているかをチェックする
    if not should_run_today(current_ssid):
        print("本日はログイン済みと記録されていますが、インターネットに繋がっていません。再度ログインを試みます。")

    # 3. ログイン処理を開始する
    print(f"対象のWi-Fi ({current_ssid}) です。ログイン処理を開始します。")
    
    for attempt in range(1, MAX_RETRIES + 1):
        print(f"\n--- ログイン試行 {attempt} 回目 ---")
        
        options = webdriver.EdgeOptions()
        options.add_argument('--headless=new')
        options.add_argument('--ignore-certificate-errors')
        driver = None

        try:
            driver = webdriver.Edge(options=options)
            driver.set_page_load_timeout(15)
            driver.get(login_url)

            wait = WebDriverWait(driver, 10)
            
            username_field = wait.until(EC.element_to_be_clickable((By.ID, "name")))
            username_field.clear()
            username_field.send_keys(my_id)

            password_field = wait.until(EC.element_to_be_clickable((By.ID, "pass")))
            password_field.clear()
            password_field.send_keys(my_password)
            password_field.send_keys(Keys.RETURN)

            if wait_for_internet(timeout_seconds=10):
                print("インターネット接続を確認しました！ログイン成功です。")
                update_last_run(current_ssid)
                break
            else:
                print("ログイン処理は完了しましたが、インターネットに繋がっていません。")

        except Exception as e:
            print(f"処理中にエラーが発生しました: {e}")

        finally:
            if driver:
                driver.quit()

        if attempt < MAX_RETRIES:
            print("10秒後に再試行します...")
            time.sleep(10)
    else:
        print("\n規定の回数リトライしましたが、インターネットに接続できませんでした。")
        sys.exit(1)

if __name__ == "__main__":
    main()