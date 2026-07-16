import os
import subprocess
import json
from datetime import datetime, timedelta
from dotenv import load_dotenv
from selenium import webdriver
from selenium.webdriver.common.by import By
from selenium.webdriver.common.keys import Keys
from selenium.webdriver.support.ui import WebDriverWait
from selenium.webdriver.support import expected_conditions as EC
import time

load_dotenv()

my_id = os.getenv("WIFI_ID")
my_password = os.getenv("WIFI_PASSWORD")

# Wi-FiのSSIDリスト
TARGET_SSIDS = [
    "Buffalo-5G-6810",
    "Buffalo-2G-6810",
    "Buffalo-6810-WPA3"
]  
login_url = "https://nwauth.yamanashi.ac.jp:8443/www/AuthLogin.html"

# 記録ファイルをJSON形式に変更
LOG_FILE = "last_run.json"

def get_current_ssid():
    """現在接続しているWi-Fiの名前（SSID）を取得する関数"""
    try:
        result = subprocess.check_output(
            ['netsh', 'wlan', 'show', 'interfaces'], 
            encoding='cp932',
            errors='ignore'
        )
        for line in result.split('\n'):
            if " SSID" in line and "BSSID" not in line:
                return line.split(':')[1].strip()
    except Exception as e:
        print(f"Wi-Fi取得エラー: {e}")
        return None
    return None

def should_run_today(ssid):
    """毎日4時のリセット時間を基準に、指定したSSIDですでにログイン済みかを判定する関数"""
    if not os.path.exists(LOG_FILE):
        return True
        
    now = datetime.now()
    
    if now.hour < 4:
        border_time = (now - timedelta(days=1)).replace(hour=4, minute=0, second=0, microsecond=0)
    else:
        border_time = now.replace(hour=4, minute=0, second=0, microsecond=0)
        
    try:
        with open(LOG_FILE, "r") as f:
            log_data = json.load(f)
            
        # 記録の中に今のSSIDが存在しなければ実行する
        if ssid not in log_data:
            return True
            
        last_run_time = datetime.fromisoformat(log_data[ssid])
        if last_run_time >= border_time:
            return False
    except Exception:
        pass
        
    return True

def update_last_run(ssid):
    """指定したSSIDの実行日時をJSONファイルに記録する関数"""
    log_data = {}
    
    # 既存の記録があれば読み込む
    if os.path.exists(LOG_FILE):
        try:
            with open(LOG_FILE, "r") as f:
                log_data = json.load(f)
        except Exception:
            pass
            
    # 今のSSIDの時間を更新する
    log_data[ssid] = datetime.now().isoformat()
    
    try:
        # JSON形式で綺麗に書き込む
        with open(LOG_FILE, "w") as f:
            json.dump(log_data, f, indent=4)
    except Exception as e:
        print(f"ログ記録エラー: {e}")

# --- メイン処理 ---
current_ssid = get_current_ssid()

if current_ssid in TARGET_SSIDS:
    # 引数に今のSSIDを渡してチェックする
    if not should_run_today(current_ssid):
        print(f"対象のWi-Fi ({current_ssid}) ですが、本日はすでにログイン済みのためスキップします。")
        exit()

    print(f"対象のWi-Fi ({current_ssid}) です。ログイン処理を開始します。")
    
    options = webdriver.EdgeOptions()
    options.add_argument('--headless')

    try:
        driver = webdriver.Edge(options=options)
        driver.get(login_url)

        wait = WebDriverWait(driver, 10)
        
        username_field = wait.until(EC.presence_of_element_located((By.ID, "name")))
        username_field.send_keys(my_id)

        password_field = driver.find_element(By.ID, "pass")
        password_field.send_keys(my_password)
        password_field.send_keys(Keys.RETURN)

        time.sleep(3)
        print("自動ログイン処理が完了しました。")
        
        # 成功したら今のSSIDを指定して記録を更新する
        update_last_run(current_ssid)

    except Exception as e:
        print(f"エラーが発生しました: {e}")

    finally:
        driver.quit()

else:
    print(f"対象外のネットワーク ({current_ssid}) のため、処理を終了します。")