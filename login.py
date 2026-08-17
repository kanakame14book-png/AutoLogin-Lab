import os
import subprocess
import json
import urllib.request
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

TARGET_SSIDS = [
    "Buffalo-5G-6810",
    "Buffalo-2G-6810",
    "Buffalo-6810-WPA3"
]  
login_url = "https://nwauth.yamanashi.ac.jp:8443/www/AuthLogin.html"
LOG_FILE = "last_run.json"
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
                return line.split(':')[1].strip()
    except Exception as e:
        print(f"Wi-Fi取得エラー: {e}")
        return None
    return None

def is_internet_connected():
    """インターネットに実際に繋がっているかを確認する関数"""
    try:
        # ログイン前だとこの通信が遮断されたりログイン画面に転送されたりする
        response = urllib.request.urlopen('http://www.gstatic.com/generate_204', timeout=5)
        # 204というステータスが返ってくれば、無事にネットに出られている証拠
        if response.getcode() == 204:
            return True
    except Exception:
        pass
    return False

def should_run_today(ssid):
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
    
    if os.path.exists(LOG_FILE):
        try:
            with open(LOG_FILE, "r") as f:
                log_data = json.load(f)
        except Exception:
            pass
            
    log_data[ssid] = datetime.now().isoformat()
    
    try:
        with open(LOG_FILE, "w") as f:
            json.dump(log_data, f, indent=4)
    except Exception as e:
        print(f"ログ記録エラー: {e}")

# --- メイン処理 ---
current_ssid = get_current_ssid()

if current_ssid in TARGET_SSIDS:
    
    # 記録上は今日ログイン済みになっているかのチェック
    if not should_run_today(current_ssid):
        # 記録上はOKでも、何かの拍子でネットが切れていたら再度ログインを回す
        if is_internet_connected():
            print(f"対象のWi-Fi ({current_ssid}) ですが、本日はすでにログイン済みのためスキップします。")
            exit()
        else:
            print("本日はログイン済みと記録されていますが、インターネットに繋がっていません。再度ログインを試みます。")

    print(f"対象のWi-Fi ({current_ssid}) です。ログイン処理を開始します。")
    
    for attempt in range(1, MAX_RETRIES + 1):
        print(f"\n--- ログイン試行 {attempt} 回目 ---")
        
        options = webdriver.EdgeOptions()
        options.add_argument('--headless')
        driver = None

        try:
            driver = webdriver.Edge(options=options)
            driver.get(login_url)

            wait = WebDriverWait(driver, 10)
            
            username_field = wait.until(EC.presence_of_element_located((By.ID, "name")))
            username_field.send_keys(my_id)

            password_field = driver.find_element(By.ID, "pass")
            password_field.send_keys(my_password)
            password_field.send_keys(Keys.RETURN)

            # ログイン処理が完了してから、通信が安定するまで少し待つ
            time.sleep(5)
            
            # ここで本当にインターネットに出られるようになったか最終確認
            if is_internet_connected():
                print("インターネット接続を確認しました！ログイン成功です。")
                update_last_run(current_ssid)
                break  # 成功したのでループを抜け出して終了する
            else:
                print("ログイン処理は完了しましたが、インターネットに繋がっていません。")

        except Exception as e:
            # ソケットエラーなどが出た場合はここでキャッチされる
            print(f"処理中にエラーが発生しました: {e}")

        finally:
            if driver:
                driver.quit()

        # 失敗した場合、最後の試行でなければ10秒待ってからリトライする
        if attempt < MAX_RETRIES:
            print("10秒後に再試行します...")
            time.sleep(10)
    else:
        print("\n規定の回数リトライしましたが、インターネットに接続できませんでした。")

else:
    print(f"対象外のネットワーク ({current_ssid}) のため、処理を終了します。")