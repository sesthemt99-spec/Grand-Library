import 'dart:ui' show Color;

/// 화면 필터 계산 (이미지 뷰어 · 웹 뷰어 공통)
/// - 색온도(블루라이트 줄이기): 주황빛을 겹쳐서 파란빛을 줄여요 (0 = 끔 ~ 1 = 가장 따뜻하게)
/// - 반전: 흰 바탕 ↔ 검은 바탕 (색상은 최대한 유지)
/// - 대비: 0.5 ~ 1.5 (1 = 그대로)

/// 색온도 겹침 색 (켈빈 근사: 0 → 6500K, 1 → 약 2700K)
Color warmthOverlay(double warmth) {
  final w = warmth.clamp(0.0, 1.0);
  // 강할수록 더 붉은 주황, 더 진하게
  final g = (0x9A - 0x40 * w).round();
  final alpha = (w * 0.38 * 255).round();
  return Color.fromARGB(alpha, 0xFF, g, 0x00);
}

/// 반전 · 대비를 한 번에 적용하는 5x4 색 행렬 (Flutter ColorFilter.matrix용)
List<double> displayColorMatrix({bool invert = false, double contrast = 1.0}) {
  final c = contrast.clamp(0.5, 1.5);
  final t = 128 * (1 - c); // 가운데 회색을 기준으로 대비
  var m = <double>[
    c, 0, 0, 0, t, //
    0, c, 0, 0, t,
    0, 0, c, 0, t,
    0, 0, 0, 1, 0,
  ];
  if (invert) {
    // 밝기만 뒤집고 색상은 유지: 반전 후 색상 180도 회전과 같은 효과를
    // 간단히 근사 (흑백 반전 + 색 성분 보정)
    const inv = <double>[
      0.333, -0.667, -0.667, 0, 255, //
      -0.667, 0.333, -0.667, 0, 255,
      -0.667, -0.667, 0.333, 0, 255,
      0, 0, 0, 1, 0,
    ];
    m = multiplyColorMatrix(inv, m);
  }
  return m;
}

bool isIdentityFilter({bool invert = false, double contrast = 1.0}) =>
    !invert && (contrast - 1).abs() < 0.01;

/// 색 행렬 곱 (a 다음 b가 아니라, b를 먼저 적용한 뒤 a를 적용)
List<double> multiplyColorMatrix(List<double> a, List<double> b) {
  final out = List<double>.filled(20, 0);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 5; c++) {
      var v = 0.0;
      for (var k = 0; k < 4; k++) {
        v += a[r * 5 + k] * b[k * 5 + c];
      }
      if (c == 4) v += a[r * 5 + 4];
      out[r * 5 + c] = v;
    }
  }
  return out;
}

/// 웹 페이지에 같은 효과를 CSS filter로 (웹뷰는 Flutter 필터가 적용되지 않아요)
String webFilterCss({bool invert = false, double contrast = 1.0}) {
  final parts = <String>[
    if (invert) 'invert(1) hue-rotate(180deg)',
    if ((contrast - 1).abs() >= 0.01)
      'contrast(${contrast.toStringAsFixed(2)})',
  ];
  return parts.isEmpty ? 'none' : parts.join(' ');
}

/// 웹 페이지에 필터를 적용하는 스크립트. 반전 시 그림·영상은 다시 뒤집어 원래 색으로.
String webFilterJs({bool invert = false, double contrast = 1.0}) {
  final css = webFilterCss(invert: invert, contrast: contrast);
  final media = invert ? 'invert(1) hue-rotate(180deg)' : 'none';
  return '''
(function(){
  var id = '__toonhub_filter';
  var st = document.getElementById(id);
  if (!st) { st = document.createElement('style'); st.id = id;
    (document.head || document.documentElement).appendChild(st); }
  st.textContent = ${css == 'none' ? "''" : "'html { filter: $css !important; } "
          "img, video, picture, canvas, svg image, [style*=\"background-image\"] "
          "{ filter: $media !important; }'"};
})()
''';
}
