"""개발용: 웹소설 리더 모드의 본문 추출 스크립트를 실제 Chrome에서 시험.

사용: dart run tool/dump_novel_js.dart /tmp/novel.js
      python3 tool/novel_extract_check.py /tmp/novel.js
"""
import json
import sys
from playwright.sync_api import sync_playwright

BODY = "".join(f"<p>{i}번째 문단입니다. 주인공은 천천히 걸어가며 생각에 잠겼다. 바람이 불었다.</p>"
               for i in range(1, 21))

# 1) p 문단 + 댓글 + 메뉴 + 광고 + 숨김 + 다음화/이전화 버튼
P_PAGE = f"""<!doctype html><html><head><title>달빛 검객 - 12화 | 노벨사이트</title>
<meta property="og:title" content="달빛 검객"></head><body>
<header><nav><a href="/">홈</a> <a href="/rank">랭킹</a> <a href="/new">신작</a></nav></header>
<div class="side-menu">{''.join(f'<a href="/n/{i}">추천작 {i}</a>' for i in range(30))}</div>
<div id="viewer-content" class="novel-content">
  <h2 class="ep-title">12화 - 달밤의 결투</h2>
  {BODY}
  <div class="ad-banner">광고 영역입니다 지금 클릭하세요 광고 광고</div>
  <p style="display:none">숨겨진 글자 (보이면 안 됨)</p>
  <div class="share-buttons"><a href="#">공유</a></div>
</div>
<div class="ep-nav">
  <a href="/novel/1/11">◀ 이전화</a>
  <a href="/novel/1">목록</a>
  <a href="/novel/1/13">다음화 ▶</a>
</div>
<div id="comment-list">{''.join(f'<div class="cmt">댓글 {i} 재밌어요 다음 화 빨리 주세요 정말 최고입니다</div>' for i in range(40))}</div>
</body></html>"""

# 2) br로 줄 나눔 + rel=next/prev
BR_LINES = "<br>\n".join(f"{i}줄째 이야기가 이어진다. 그녀는 문을 열고 밖으로 나섰다." for i in range(1, 31))
BR_PAGE = f"""<!doctype html><html><head><title>Chapter 5 - The Road</title>
<link rel="prev" href="https://novel.example.com/b/4"><link rel="next" href="https://novel.example.com/b/6">
</head><body><div id="menu"><a href="/">Home</a></div>
<div class="entry-content">{BR_LINES}</div>
<footer>copyright 2026 사이트 이용약관 개인정보처리방침</footer></body></html>"""

# 3) 소설이 아닌 목록 페이지
LIST_PAGE = f"""<!doctype html><html><head><title>작품 목록</title></head><body>
<ul>{''.join(f'<li><a href="/novel/{i}">{i}화 제목이 여기 있어요</a></li>' for i in range(60))}</ul>
</body></html>"""

# 4) 다음 링크가 자바스크립트 버튼뿐 + 첫 화(이전 없음)
JS_PAGE = f"""<!doctype html><html><head><title>1화</title></head><body>
<article>{BODY}</article>
<a href="javascript:void(0)" onclick="go(2)">다음화</a></body></html>"""

PAGES = {
    "https://novel.example.com/novel/1/12": P_PAGE,
    "https://novel.example.com/b/5": BR_PAGE,
    "https://novel.example.com/list": LIST_PAGE,
    "https://novel.example.com/js/1": JS_PAGE,
}


def run(js):
    ok = True
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        pg = b.new_page(viewport={"width": 420, "height": 900})
        pg.route("https://novel.example.com/**",
                 lambda r: r.fulfill(status=200, content_type="text/html; charset=utf-8",
                                     body=PAGES.get(r.request.url, "<html><body>404</body></html>")))

        def get(url):
            pg.goto(url)
            return json.loads(pg.evaluate(js))

        def check(name, cond, extra=""):
            nonlocal ok
            print(("PASS " if cond else "FAIL ") + name + (f"  ({extra})" if extra and not cond else ""))
            ok = ok and cond

        r = get("https://novel.example.com/novel/1/12")
        paras = r["paragraphs"]
        check("p 문단: 제목", r["title"] == "달빛 검객", r["title"])
        check("p 문단: 화 제목", r["chapterTitle"] == "12화 - 달밤의 결투", r["chapterTitle"])
        check("p 문단: 20문단 모두", sum(1 for x in paras if "번째 문단" in x) == 20, len(paras))
        check("p 문단: 댓글 · 메뉴 · 광고 · 숨김 빠짐",
              not any(("댓글" in x) or ("추천작" in x) or ("광고" in x) or ("숨겨진" in x) or ("공유" in x)
                      for x in paras), paras[-3:])
        check("p 문단: 다음화", r["next"] == "https://novel.example.com/novel/1/13", r["next"])
        check("p 문단: 이전화", r["prev"] == "https://novel.example.com/novel/1/11", r["prev"])
        check("p 문단: 소설로 인식", r["novel"] is True)

        r = get("https://novel.example.com/b/5")
        check("br 줄: 30줄로 나뉨", sum(1 for x in r["paragraphs"] if "줄째" in x) == 30, len(r["paragraphs"]))
        check("br 줄: 꼬리말 빠짐", not any("copyright" in x for x in r["paragraphs"]))
        check("br 줄: rel=next", r["next"] == "https://novel.example.com/b/6", r["next"])
        check("br 줄: rel=prev", r["prev"] == "https://novel.example.com/b/4", r["prev"])
        check("br 줄: 소설로 인식", r["novel"] is True)

        r = get("https://novel.example.com/list")
        check("목록 페이지는 소설 아님", r["novel"] is False, r["chars"])

        r = get("https://novel.example.com/js/1")
        check("자바스크립트 버튼은 다음 화로 안 씀", r["next"] == "", r["next"])
        check("이전 없음", r["prev"] == "")
        check("article 본문", sum(1 for x in r["paragraphs"] if "번째 문단" in x) == 20)
        b.close()
    print("ALL PASS" if ok else "SOME FAILED")
    return ok


if __name__ == "__main__":
    sys.exit(0 if run(open(sys.argv[1], encoding="utf-8").read()) else 1)
