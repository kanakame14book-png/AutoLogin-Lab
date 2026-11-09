import os
import sys
import ssl
import subprocess
import json
import http.cookiejar
import urllib.parse
import urllib.request
from html.parser import HTMLParser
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


class LoginFormParser(HTMLParser):
    """AuthLogin.html 内の <form> と <input> を自動解析するパーサー"""
    def __init__(self):
        super().__init__()
        self.in_form = False
        self.form_found = False
        self.form_action = ""
        self.form_method = "POST"
        self.inputs = []

    def handle_starttag(self, tag, attrs):
        attr_dict = dict(attrs)
        tag_lower = tag.lower()

        if tag_lower == "form" and not self.form_found:
            self.in_form = True
            self.form_found = True
            self.form_action = attr_dict.get("action", "")
            self.form_method = attr_dict.get("method", "POST").upper()
        elif tag_lower in ("input", "button") and (self.in_form or not self.form_found):
            self.inputs.append(attr_dict)

    def handle_endtag(self, tag):
        if tag.lower() == "form" and self.in_form:
            self.in_form = False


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

def login_via_http(user_id, password):
    """ブラウザを使わず、HTTPリクエスト(POST)で直接ログインを試みる"""
    ssl_context = ssl._create_unverified_context()
    cookie_jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(
        urllib.request.HTTPSHandler(context=ssl_context),
        urllib.request.HTTPCookieProcessor(cookie_jar)
    )
    headers = {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
        "Referer": login_url,
    }

    try:
        req = urllib.request.Request(login_url, headers=headers)
        with opener.open(req, timeout=10) as resp:
            page_url = resp.geturl()
            html = resp.read().decode("utf-8", errors="replace")

        parser = LoginFormParser()
        parser.feed(html)

        payload = {}
        user_key = "name"
        pass_key = "pass"

        for inp in parser.inputs:
            inp_type = inp.get("type", "text").lower()
            inp_name = inp.get("name")
            inp_id = inp.get("id", "")
            inp_val = inp.get("value", "")

            if inp_type in ("reset", "button", "image"):
                continue

            if inp_id == "name" or inp_name == "name":
                user_key = inp_name or "name"
            elif inp_id == "pass" or inp_name == "pass" or inp_type == "password":
                pass_key = inp_name or "pass"
            elif inp_name and inp_name not in payload:
                payload[inp_name] = inp_val

        payload[user_key] = user_id
        payload[pass_key] = password

        # フォームのactionから送信先URLを決定（見つからない場合はAPRESIA標準CGI等も候補にする）
        candidate_urls = []
        if parser.form_found and parser.form_action:
            candidate_urls.append(urllib.parse.urljoin(page_url, parser.form_action))
        default_cgi = urllib.parse.urljoin(login_url, "/cgi-bin/adeflogin.cgi")
        if default_cgi not in candidate_urls:
            candidate_urls.append(default_cgi)
        if page_url not in candidate_urls:
            candidate_urls.append(page_url)

        for post_url in candidate_urls:
            try:
                post_Payload = dict(payload)
                if "adeflogin.cgi" in post_url and "action" not in post_Payload:
                    post_Payload["action"] = "login"

                data = urllib.parse.urlencode(post_Payload).encode("utf-8")
                post_headers = {
                    **headers,
                    "Content-Type": "application/x-www-form-urlencoded",
                }
                post_req = urllib.request.Request(post_url, data=data, headers=post_headers, method="POST")
                with opener.open(post_req, timeout=10) as _:
                    pass

                if wait_for_internet(timeout_seconds=5):
                    return True
            except Exception as e:
                print(f"HTTP POST送信エラー ({post_url}): {e}")

    except Exception as e:
        print(f"HTTP直接ログイン中にエラーが発生しました: {e}")

    return False

def login_via_selenium(user_id, password):
    """フォールバック用: Selenium (Edge) を使用してログインを試みる"""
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
        username_field.send_keys(user_id)

        password_field = wait.until(EC.element_to_be_clickable((By.ID, "pass")))
        password_field.clear()
        password_field.send_keys(password)
        password_field.send_keys(Keys.RETURN)

        if wait_for_internet(timeout_seconds=10):
            return True
    except Exception as e:
        print(f"Selenium処理中にエラーが発生しました: {e}")
    finally:
        if driver:
            driver.quit()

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

        print("[1/2] 直接通信 (HTTP POST) でログインを試みます...")
        if login_via_http(my_id, my_password):
            print("インターネット接続を確認しました！ログイン成功です。(HTTP POST)")
            update_last_run(current_ssid)
            break

        print("直接通信では接続を確認できなかったため、[2/2] ブラウザ (Selenium) でログインを試みます...")
        if login_via_selenium(my_id, my_password):
            print("インターネット接続を確認しました！ログイン成功です。(Selenium)")
            update_last_run(current_ssid)
            break

        print("ログイン処理は完了しましたが、インターネットに繋がっていません。")

        if attempt < MAX_RETRIES:
            print("10秒後に再試行します...")
            time.sleep(10)
    else:
        print("\n規定の回数リトライしましたが、インターネットに接続できませんでした。")
        sys.exit(1)

if __name__ == "__main__":
    main()