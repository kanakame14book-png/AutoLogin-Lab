import os
import subprocess
from dotenv import load_dotenv
from selenium import webdriver
from selenium.webdriver.common.by import By
from selenium.webdriver.common.keys import Keys
from selenium.webdriver.support.ui import WebDriverWait
from selenium.webdriver.support import expected_conditions as EC
import time

# .env ファイルから環境変数を読み込む
load_dotenv()

# === 設定情報の読み込み ===
# os.getenv() を使って .env に書いた値を安全に取得するよ
my_id = os.getenv("WIFI_ID")
my_password = os.getenv("WIFI_PASSWORD")

TARGET_SSID = "Buffalo-5G-6810"  # Wi-Fiの名前（SSID）をここに入力
login_url = "https://nwauth.yamanashi.ac.jp:8443/www/AuthLogin.html"
# ==================================

def get_current_ssid():
    """現在接続しているWi-Fiの名前（SSID）を取得する関数"""
    try:
        result = subprocess.check_output(['netsh', 'wlan', 'show', 'interfaces'], encoding='cp932')
        for line in result.split('\n'):
            if " SSID" in line and "BSSID" not in line:
                return line.split(':')[1].strip()
    except Exception:
        return None
    return None

# --- メイン処理 ---
current_ssid = get_current_ssid()

if current_ssid == TARGET_SSID:
    print(f"対象のWi-Fi ({TARGET_SSID}) です。ログイン処理を開始します。")
    
    options = webdriver.EdgeOptions()
    options.add_argument('--headless')  # 裏側で動かす設定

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

    except Exception as e:
        print(f"エラーが発生しました: {e}")

    finally:
        driver.quit()

else:
    print(f"対象外のネットワーク ({current_ssid}) のため、処理を終了します。")