"""개발용: 보안 확인(Cloudflare Turnstile 등) 화면에서 우리 주입 스크립트가 끼어들지 않는지
실제 Chrome에서 시험해요.

사용: dart run tool/dump_security_js.dart /tmp/sec.json
      python3 tool/security_check_js_check.py /tmp/sec.json
"""
import json
import sys
from playwright.sync_api import sync_playwright

# 1) Cloudflare 'Just a moment...' 확인 화면 (가운데 고정 레이어 + 다른 사이트 iframe)
INTERSTITIAL = """<!doctype html><html><head><title>Just a moment...</title></head><body>
<div id="challenge-stage" style="position:fixed;left:50%;top:50%;width:320px;height:200px;margin:-100px 0 0 -160px;z-index:9999;background:#fff">
  <form id="challenge-form" action="/?__cf_chl_f_tk=abc" method="POST"></form>
  <iframe id="cf" src="https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b/turnstile/if/ov2/av0/rcv/x" width="300" height="65"></iframe>
</div>
<script>window._cf_chl_opt = {cRay: "8f"};</script>
</body></html>"""

# 2) 보통 페이지: 가운데 로그인 모달 안 Turnstile + 같은 자리에 광고 팝업, 광고 이름 상자 안 Turnstile
NORMAL = """<!doctype html><html><head><title>로그인</title></head><body style="height:3000px">
<div id="admodal" style="position:fixed;left:50%;top:50%;width:340px;height:260px;margin:-130px 0 0 -170px;z-index:9998;background:#fff">
  <iframe src="https://ads.badcdn.net/frame" width="300" height="200"></iframe></div>
<div id="tsmodal" class="layer-popup" style="position:fixed;left:50%;top:50%;width:320px;height:140px;margin:-70px 0 0 -160px;z-index:9999;background:#eee">
  확인을 눌러 주세요
  <div class="cf-turnstile" data-sitekey="x"><iframe id="ts" src="https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b/turnstile/if/ov2/av0/rcv/y" width="300" height="65"></iframe></div>
</div>
<div id="adwrap" class="ad-wrap"><div class="cf-turnstile"><iframe src="https://challenges.cloudflare.com/x" width="300" height="65"></iframe></div></div>
<div id="realad" class="ad-wrap">진짜 광고</div>
<div id="invisible" class="cf-turnstile" style="display:none">보이지 않는 모드(사이트가 숨김)</div>
</body></html>"""

FRAME = "<!doctype html><html><body><input type=checkbox id=cb> Verify you are human</body></html>"
PAGES = {
    "https://comic.example.com/webtoon/1": INTERSTITIAL,
    "https://comic.example.com/login": NORMAL,
}


def run(js):
    ok = True
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        pg = b.new_page(viewport={"width": 800, "height": 1000})

        def route(r):
            u = r.request.url
            if u.startswith("https://challenges.cloudflare.com/"):
                return r.fulfill(status=200, content_type="text/html", body=FRAME)
            if "ads.badcdn.net" in u:
                return r.fulfill(status=200, content_type="text/html", body="<body>AD</body>")
            return r.fulfill(status=200, content_type="text/html; charset=utf-8",
                             body=PAGES.get(u.split("#")[0], "<html><body>x</body></html>"))
        pg.route("**/*", route)

        def check(name, cond, extra=""):
            nonlocal ok
            print(("PASS " if cond else "FAIL ") + name + (f"  ({extra})" if extra and not cond else ""))
            ok = ok and cond

        def visible(sel, frame=None):
            f = frame or pg
            return f.evaluate("(s)=>{var e=document.querySelector(s); if(!e) return false;"
                              " for(;e;e=e.parentElement){var c=getComputedStyle(e);"
                              " if(c.display==='none'||c.visibility==='hidden') return false;} return true;}", sel)

        native = "(n)=>String(window[n]).indexOf('[native code]')>=0"

        # ---- 1) 확인 화면 ----
        pg.goto("https://comic.example.com/webtoon/1")
        pg.wait_for_timeout(200)
        check("확인 화면 감지 식 = true", pg.evaluate(js["probe"]) is True)
        pg.evaluate(js["guard"])
        pg.evaluate(js["page"])
        r = pg.evaluate(js["cleanerAggr"])
        check("확인 화면: 알림창 막기가 alert/confirm/prompt를 안 바꿈",
              all(pg.evaluate(native, n) for n in ["alert", "confirm", "prompt"]))
        check("확인 화면: window.open 그대로(네이티브)", pg.evaluate(native, "open"))
        check("확인 화면: 팝업 치우기가 아무것도 안 숨김", not r, r)
        check("확인 화면: 확인 레이어 · iframe 보임", visible("#challenge-stage") and visible("#cf"))
        check("확인 화면: 광고 차단 스타일 안 넣음",
              pg.evaluate("!document.getElementById('__toonhub_adblock')"))
        # iframe(challenges.cloudflare.com) 안에서 실행해도 아무것도 안 함
        fr = pg.frame_locator("#cf")
        frame = [f for f in pg.frames if "challenges.cloudflare.com" in f.url][0]
        check("Cloudflare iframe 안: 감지 식 = true", frame.evaluate(js["probe"]) is True)
        frame.evaluate(js["guard"])
        frame.evaluate(js["page"])
        check("Cloudflare iframe 안: alert/confirm 그대로",
              frame.evaluate(native, "alert") and frame.evaluate(native, "confirm"))

        # ---- 2) 보통 페이지 ----
        pg.goto("https://comic.example.com/login")
        pg.wait_for_timeout(200)
        check("보통 페이지: 감지 식 = false", pg.evaluate(js["probe"]) is False)
        pg.evaluate(js["guard"])
        check("보통 페이지: 알림창 막기는 그대로 동작", not pg.evaluate(native, "confirm"))
        pg.evaluate(js["page"])
        pg.wait_for_timeout(400)
        check("광고 이름 상자(.ad-wrap) 안 Turnstile은 보임 (우리 숨김 규칙이 비켜 감)",
              visible("#adwrap .cf-turnstile iframe"))
        check("Turnstile 없는 진짜 광고 상자는 숨김", not visible("#realad"))
        check("사이트가 숨긴 보이지 않는 모드 위젯은 그대로 숨김", not visible("#invisible"))
        n = pg.evaluate(js["cleaner"])
        check("가운데 Turnstile 로그인 모달은 유지", visible("#tsmodal") and visible("#ts"))
        check("같은 자리 광고 팝업은 숨김", not visible("#admodal"), n)
        # 늦게 그려지는 위젯도 지켜봄
        pg.evaluate("""()=>{var d=document.createElement('div'); d.id='late'; d.className='ad-wrap';
            d.innerHTML='<div class="cf-turnstile"><iframe src="https://challenges.cloudflare.com/z"></iframe></div>';
            document.body.appendChild(d);}""")
        pg.wait_for_timeout(500)
        check("늦게 생긴 광고 이름 상자 안 Turnstile도 보임", visible("#late iframe"))
        b.close()
    print("ALL PASS" if ok else "SOME FAILED")
    return ok


if __name__ == "__main__":
    sys.exit(0 if run(json.load(open(sys.argv[1], encoding="utf-8"))) else 1)
