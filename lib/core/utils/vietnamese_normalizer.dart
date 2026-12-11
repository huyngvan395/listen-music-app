/// Tiện ích chuẩn hóa chuỗi tiếng Việt (bỏ dấu, xử lý đ/Đ, khoảng trắng)
/// và tính điểm khớp thông minh (hỗ trợ gõ không dấu & sai chính tả nhẹ).
class VietnameseNormalizer {
  static const Map<String, String> _vietnameseCharMap = {
    'à': 'a', 'á': 'a', 'ạ': 'a', 'ả': 'a', 'ã': 'a',
    'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ậ': 'a', 'ẩ': 'a', 'ẫ': 'a',
    'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ặ': 'a', 'ẳ': 'a', 'ẵ': 'a',
    'À': 'a', 'Á': 'a', 'Ạ': 'a', 'Ả': 'a', 'Ã': 'a',
    'Â': 'a', 'Ầ': 'a', 'Ấ': 'a', 'Ậ': 'a', 'Ẩ': 'a', 'Ẫ': 'a',
    'Ă': 'a', 'Ằ': 'a', 'Ắ': 'a', 'Ặ': 'a', 'Ẳ': 'a', 'Ẵ': 'a',
    'è': 'e', 'é': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
    'ê': 'e', 'ề': 'e', 'ế': 'e', 'ệ': 'e', 'ể': 'e', 'ễ': 'e',
    'È': 'e', 'É': 'e', 'Ẹ': 'e', 'Ẻ': 'e', 'Ẽ': 'e',
    'Ê': 'e', 'Ề': 'e', 'Ế': 'e', 'Ệ': 'e', 'Ể': 'e', 'Ễ': 'e',
    'ì': 'i', 'í': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
    'Ì': 'i', 'Í': 'i', 'Ị': 'i', 'Ỉ': 'i', 'Ĩ': 'i',
    'ò': 'o', 'ó': 'o', 'ọ': 'o', 'ỏ': 'o', 'õ': 'o',
    'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ộ': 'o', 'ổ': 'o', 'ỗ': 'o',
    'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ợ': 'o', 'ở': 'o', 'ỡ': 'o',
    'Ò': 'o', 'Ó': 'o', 'Ọ': 'o', 'Ỏ': 'o', 'Õ': 'o',
    'Ô': 'o', 'Ồ': 'o', 'Ố': 'o', 'Ộ': 'o', 'Ổ': 'o', 'Ỗ': 'o',
    'Ơ': 'o', 'Ờ': 'o', 'Ớ': 'o', 'Ợ': 'o', 'Ở': 'o', 'Ỡ': 'o',
    'ù': 'u', 'ú': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u',
    'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ự': 'u', 'ử': 'u', 'ữ': 'u',
    'Ù': 'u', 'Ú': 'u', 'Ụ': 'u', 'Ủ': 'u', 'Ũ': 'u',
    'Ư': 'u', 'Ừ': 'u', 'Ứ': 'u', 'Ự': 'u', 'Ử': 'u', 'Ữ': 'u',
    'ỳ': 'y', 'ý': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
    'Ỳ': 'y', 'Ý': 'y', 'Ỵ': 'y', 'Ỷ': 'y', 'Ỹ': 'y',
    'đ': 'd', 'Đ': 'd',
  };

  /// Chuyển chuỗi bất kỳ về chữ thường, bỏ dấu tiếng Việt và gộp khoảng trắng.
  static String normalize(String input) {
    if (input.isEmpty) return '';
    final buffer = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final ch = input[i];
      buffer.write(_vietnameseCharMap[ch] ?? ch.toLowerCase());
    }
    return buffer
        .toString()
        .replaceAll(RegExp(r'\p{M}', unicode: true), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Trả về điểm khớp từ 0.0 đến 1.0 giữa [query] và [target].
  /// Hỗ trợ khớp chính xác không dấu, khớp tiền tố, khớp từng từ và chịu lỗi gõ (Levenshtein).
  static double matchScore(String query, String target) {
    final q = normalize(query);
    final t = normalize(target);
    if (q.isEmpty || t.isEmpty) return 0.0;

    if (t == q) return 1.0;
    if (t.startsWith(q)) return 0.95;
    if (t.contains(q)) return 0.88;

    final queryTokens = q.split(' ');
    final targetTokens = t.split(' ');

    int matchedTokens = 0;
    double tokenScoreSum = 0.0;

    for (final qt in queryTokens) {
      if (qt.isEmpty) continue;
      double bestTokenScore = 0.0;

      for (final tt in targetTokens) {
        if (tt == qt) {
          bestTokenScore = 1.0;
          break;
        } else if (tt.startsWith(qt) || tt.contains(qt)) {
          bestTokenScore = bestTokenScore < 0.85 ? 0.85 : bestTokenScore;
        } else if (qt.length >= 3 && tt.length >= 3) {
          final dist = _levenshtein(qt, tt);
          final maxLen = qt.length > tt.length ? qt.length : tt.length;
          final sim = 1.0 - (dist / maxLen);
          // Chịu lỗi gõ tối đa 1-2 ký tự tùy độ dài từ
          if (sim >= 0.65 && sim > bestTokenScore) {
            bestTokenScore = sim * 0.8;
          }
        }
      }

      if (bestTokenScore > 0) {
        matchedTokens++;
        tokenScoreSum += bestTokenScore;
      }
    }

    if (matchedTokens == 0) return 0.0;
    final coverage = matchedTokens / queryTokens.length;
    if (coverage < 0.5 && queryTokens.length > 1) return 0.0;

    return (tokenScoreSum / queryTokens.length) * coverage;
  }

  static int _levenshtein(String a, String b) {
    final m = a.length;
    final n = b.length;
    if (m == 0) return n;
    if (n == 0) return m;

    var prev = List<int>.generate(n + 1, (j) => j);
    var curr = List<int>.filled(n + 1, 0);

    for (int i = 1; i <= m; i++) {
      curr[0] = i;
      for (int j = 1; j <= n; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }
}
