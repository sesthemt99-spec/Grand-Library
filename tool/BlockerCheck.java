// 개발용: 차단 규칙을 안드로이드 flutter_inappwebview와 똑같이(Java Pattern, 대소문자 무시,
// matcher(url).matches()) 시험해요.
// 사용: dart run tool/dump_blockers.dart /tmp/blockers.txt
//       java tool/BlockerCheck.java /tmp/blockers.txt
import java.nio.file.*;
import java.util.*;
import java.util.regex.*;

public class BlockerCheck {
  static List<Pattern> ps = new ArrayList<>();
  static boolean blocked(String url) {
    for (Pattern p : ps) if (p.matcher(url).matches()) return true;
    return false;
  }
  public static void main(String[] a) throws Exception {
    for (String l : Files.readAllLines(Paths.get(a[0])))
      if (!l.isEmpty()) ps.add(Pattern.compile(l, Pattern.CASE_INSENSITIVE));
    String[] mustPass = {
      "https://challenges.cloudflare.com/turnstile/v0/api.js?onload=x",
      "https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b/turnstile/if/ov2/av0/rcv/abc",
      "https://comic.example.com/cdn-cgi/challenge-platform/h/g/orchestrate/chl_page/v1?ray=8f",
      "https://comic.example.com/cdn-cgi/challenge-platform/scripts/jsd/main.js",
      "https://comic.example.com/list?__cf_chl_tk=abc&page=2",
      "https://comic.example.com/?__cf_chl_rt_tk=xyz",
      "https://www.google.com/recaptcha/api2/anchor?k=1",
      "https://www.gstatic.com/recaptcha/releases/abc/recaptcha__ko.js",
      "https://js.hcaptcha.com/1/api.js",
      "https://newassets.hcaptcha.com/captcha/v1/abc/static/hcaptcha.html",
      "https://www.recaptcha.net/recaptcha/api.js",
      "https://comic.example.com/webtoon/1",
    };
    String[] mustBlock = {
      "https://doubleclick.net/",
      "https://ad.doubleclick.net/ddm/adj/x;sz=300x250",
      "https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js?client=ca-pub-1",
      "https://www.googletagservices.com.example.cloudflare.com/x", // 키워드 cloudflare
      "https://tracker.example.com/challenge-banner.js",            // 키워드 challenge
      "https://cdn.taboola.com/libtrc/loader.js",
      "https://www.google.com/ads/measurement",                    // 도메인 google.com (보안 경로 아님)
    };
    int bad = 0;
    for (String u : mustPass) if (blocked(u)) { System.out.println("FAIL (막힘) " + u); bad++; } else System.out.println("PASS 통과 " + u);
    for (String u : mustBlock) if (!blocked(u)) { System.out.println("FAIL (안 막힘) " + u); bad++; } else System.out.println("PASS 막힘 " + u);
    System.out.println(bad == 0 ? "ALL PASS (" + ps.size() + " rules)" : "FAILED " + bad);
    System.exit(bad == 0 ? 0 : 1);
  }
}
