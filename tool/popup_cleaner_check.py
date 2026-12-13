"""개발용: 팝업 레이어 치우기 스크립트를 실제 Chrome에서 시험.

사용: dart run tool/dump_js.dart /tmp/cleaner.js /tmp/page.js
      dart run tool/dump_js.dart /tmp/cleaner_aggr.js /tmp/page.js --aggr
      python3 tool/popup_cleaner_check.py /tmp/cleaner.js /tmp/cleaner_aggr.js /tmp/page.js /tmp/guard.js
(dump_js.dart 인자: cleaner.js page.js cleaner_aggr.js guard.js)
"""
import sys
from playwright.sync_api import sync_playwright

HTML = """<!doctype html><html><head><meta name=viewport content="width=device-width">
<style>body{margin:0;overflow:hidden;font:14px sans-serif} .c{height:3000px}</style></head><body>
<header id="site-header" style="position:fixed;top:0;left:0;right:0;height:56px;background:#333;color:#fff;z-index:50">
  툰허브 테스트 <a href="https://other.com/">바깥 링크</a></header>
<div class="c">본문</div>
<div id="login" style="position:fixed;left:50%;top:50%;width:300px;height:200px;margin:-100px 0 0 -150px;background:#fff;z-index:9000">
  로그인 <input name=id><button>확인</button></div>
<div id="notice" style="position:fixed;left:50%;top:50%;width:260px;height:120px;margin:-60px 0 0 -130px;background:#eee;z-index:8000">
  서비스 점검 안내입니다. 오늘 밤 2시에 점검해요.</div>
<div id="backdrop" style="position:fixed;inset:0;background:rgba(0,0,0,.6);z-index:9998"></div>
<div id="admodal" style="position:fixed;left:50%;top:50%;width:320px;height:260px;margin:-130px 0 0 -160px;background:#fff;z-index:9999">
  <img src="https://ads.badcdn.net/banner.png" width=300 height=180>
  <button>OK</button><button>Cancel</button>
  <a href="https://ads.badcdn.net/go">자세히</a></div>
<script>
  setTimeout(function(){
    var d = document.createElement('div');
    d.id = 'late';
    d.setAttribute('style','position:fixed;left:50%;top:50%;width:300px;height:250px;margin:-125px 0 0 -150px;z-index:10000;background:#fff');
    d.innerHTML = '<iframe src="https://ads.badcdn.net/frame" width=300 height=250></iframe>';
    document.body.appendChild(d);
  }, 1200);
</script>
</body></html>"""

def run(js_watch, js_aggr, page_js):
    ok = True
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path="/usr/bin/google-chrome",
                              args=["--no-sandbox"])
        pg = b.new_page(viewport={"width": 800, "height": 1000})
        pg.route("https://comic.example.com/**",
                 lambda r: r.fulfill(status=200, content_type="text/html", body=HTML))
        pg.route("https://ads.badcdn.net/**", lambda r: r.abort())
        pg.goto("https://comic.example.com/webtoon/1")
        pg.wait_for_timeout(300)

        def vis(i):
            return pg.evaluate(f"(function(){{var e=document.getElementById('{i}');"
                               f"return !!e && getComputedStyle(e).display!=='none';}})()")

        def check(name, cond):
            nonlocal ok
            print(("PASS " if cond else "FAIL ") + name)
            ok = ok and cond

        n = pg.evaluate(open(js_watch, encoding="utf-8").read())
        print("hidden:", n)
        check("광고 팝업(깨진 이미지 + OK/Cancel) 숨김", not vis("admodal"))
        check("뒤 어두운 막 숨김", not vis("backdrop"))
        check("로그인 창(입력칸) 유지", vis("login"))
        check("광고 신호 없는 안내 유지", vis("notice"))
        check("위쪽 사이트 메뉴 막대 유지", vis("site-header"))
        check("스크롤 되살림",
              pg.evaluate("getComputedStyle(document.body).overflowY") != "hidden")

        # 전체 페이지 스크립트(강화)를 넣고, 늦게 뜨는 광고 iframe 레이어도 잡는지
        pg.evaluate(open(page_js, encoding="utf-8").read())
        pg.wait_for_timeout(2500)
        check("늦게 뜬 광고 iframe 레이어 숨김(지켜보기)", not vis("late"))
        check("강화 스크립트 후에도 로그인 창 유지", vis("login"))

        # 메뉴의 '지금 팝업 치우기'(적극): 신호 없는 가운데 안내도 숨김, 입력칸 창은 유지
        n2 = pg.evaluate(open(js_aggr, encoding="utf-8").read())
        print("aggressive hidden:", n2)
        check("적극 모드: 가운데 안내 숨김", not vis("notice"))
        check("적극 모드: 로그인 창은 계속 유지", vis("login"))
        check("적극 모드: 메뉴 막대 유지", vis("site-header"))
        b.close()
    return ok

DEEP = """<!doctype html><html><body style="margin:0">
<div id="root"><div class="app"><div class="layout"><div class="main"><div class="portal">
  <div id="deep" style="position:fixed;left:50%;top:50%;width:320px;height:220px;margin:-110px 0 0 -160px;background:#fff;z-index:2000">
    <img src="https://ads.badcdn.net/x.png" width=200 height=120><br><button>OK</button><button>Cancel</button>
  </div></div></div></div></div></div>
<p style="height:2000px">본문</p></body></html>"""

DIALOG = """<!doctype html><html><body>
<p>본문</p>
<dialog id="dlg"><img src="https://ads.badcdn.net/d.png" width=200 height=120>
  <form method=dialog><button>OK</button><button>Cancel</button></form></dialog>
<dialog id="pw"><input type=password><button>확인</button></dialog>
<script>document.getElementById('dlg').showModal();</script></body></html>"""

IFRAME = """<!doctype html><html><body style="margin:0">
<p>본문</p>
<iframe id="ovl" src="https://ads.badcdn.net/full" style="position:fixed;inset:0;width:100%;height:100%;border:0;z-index:99999"></iframe>
</body></html>"""

CONFIRM = """<!doctype html><html><body><p>본문</p>
<button id="b" onclick="window.__r = confirm('OK를 누르면 이동합니다'); alert('x'); window.__p = prompt('?');">x</button>
</body></html>"""

def scenarios(cleaner, guard):
    ok = True
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        def page_with(html):
            pg = b.new_page(viewport={"width": 800, "height": 1000})
            pg.route("https://comic.example.com/**",
                     lambda r: r.fulfill(status=200, content_type="text/html", body=html))
            pg.route("https://ads.badcdn.net/**", lambda r: r.abort())
            pg.goto("https://comic.example.com/v")
            pg.wait_for_timeout(300)
            return pg
        def vis(pg, i):
            return pg.evaluate(f"(function(){{var e=document.getElementById('{i}');"
                               f"return !!e && getComputedStyle(e).display!=='none';}})()")
        def check(name, cond):
            nonlocal ok
            print(("PASS " if cond else "FAIL ") + name)
            ok = ok and cond
        js = open(cleaner, encoding="utf-8").read()

        pg = page_with(DEEP); pg.evaluate(js)
        check("깊게 중첩된 OK/Cancel 광고 레이어(6겹) 숨김", not vis(pg, "deep"))

        pg = page_with(DIALOG); pg.evaluate(js)
        check("<dialog> showModal 광고(깨진 이미지) 닫힘",
              not pg.evaluate("document.getElementById('dlg').open") and not vis(pg, "dlg"))
        pg.evaluate("document.getElementById('pw').showModal()"); pg.evaluate(js)
        check("<dialog> 비밀번호 창은 유지", pg.evaluate("document.getElementById('pw').open"))

        pg = page_with(IFRAME); pg.evaluate(js)
        check("화면 전체 덮는 다른 사이트 iframe 숨김", not vis(pg, "ovl"))

        pg = page_with(CONFIRM)
        shown = []
        pg.on("dialog", lambda d: (shown.append(d.message), d.dismiss()))
        pg.evaluate(open(guard, encoding="utf-8").read())
        pg.click("#b"); pg.wait_for_timeout(200)
        check("페이지 안 confirm/alert/prompt 차단 (대화상자 0개)", len(shown) == 0)
        check("confirm은 '취소'(false)로", pg.evaluate("window.__r") is False)
        check("prompt는 null로", pg.evaluate("window.__p") is None)
        b.close()
    return ok

if __name__ == "__main__":
    a = run(sys.argv[1], sys.argv[2], sys.argv[3])
    s = scenarios(sys.argv[1], sys.argv[4]) if len(sys.argv) > 4 else True
    sys.exit(0 if a and s else 1)
