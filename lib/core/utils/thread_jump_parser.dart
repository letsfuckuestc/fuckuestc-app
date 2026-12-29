import 'package:meta/meta.dart';

/// Maximum accepted Qingshuihepan thread ID (aligned with backend
/// `MAX_REASONABLE_THREAD_ID`).
const int kMaxReasonableThreadId = 50000000;

const Set<String> _kAllowedJumpHosts = <String>{
  'bbs.uestc.edu.cn',
  'bbs.fuckuestc.com',
};

final RegExp _kControlCharRe = RegExp(r'[\x00-\x1f\x7f]');
final RegExp _kHttpUrlRe = RegExp(
  r'(?:https?://)?(?:bbs\.uestc\.edu\.cn|bbs\.fuckuestc\.com)[^\s<>"\x27\u3000-\u303f\uff00-\uffef]*',
  caseSensitive: false,
);
final RegExp _kSeoThreadRe = RegExp(
  r'^/thread-([1-9]\d*)-([1-9]\d*)-\d+\.html$',
  caseSensitive: false,
);
final RegExp _kPathThreadRe = RegExp(
  r'^/?(?:new/)?(?:thread|tid)/([1-9]\d*)(?:[/?#].*)?$',
  caseSensitive: false,
);
final RegExp _kTidPrefixRe = RegExp(
  r'^(?:tid\s*[=:/\s]\s*|#)([1-9]\d*)$',
  caseSensitive: false,
);
final RegExp _kBareDigitsRe = RegExp(r'^([1-9]\d*)$');
final RegExp _kHashPidRe = RegExp(r'^(?:pid|post-?)([1-9]\d*)$', caseSensitive: false);
final RegExp _kTrailingPunctRe = RegExp(r'[.,;:!?\)\]\}>，。；：！？】》」』]+$');

/// Parsed target for "Direct Jump to Archived Thread" (直达归档帖).
@immutable
class ThreadJumpTarget {
  const ThreadJumpTarget({
    required this.threadId,
    this.page,
    this.pid,
    this.floor,
    this.explicit = true,
  });

  final int threadId;
  final int? page;
  final String? pid;
  final int? floor;

  /// `true` for URLs, `/thread/xxx`, `tid/xxx`, `tid=xxx`, `thread-xxx-p-1.html`,
  /// `#xxx`; `false` for bare positive integer strings like `"2513226"`.
  final bool explicit;

  /// Builds the in-app GoRouter location `/thread/:tid` with optional query params.
  String toAppRoute() {
    final query = <String, String>{};
    if (floor != null && floor! > 0) {
      query['floor'] = '$floor';
    } else if (page != null && page! > 1) {
      query['page'] = '$page';
    }
    if (pid != null && pid!.isNotEmpty) {
      query['pid'] = pid!;
    }
    return Uri(
      path: '/thread/$threadId',
      queryParameters: query.isEmpty ? null : query,
    ).toString();
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ThreadJumpTarget &&
            other.threadId == threadId &&
            other.page == page &&
            other.pid == pid &&
            other.floor == floor &&
            other.explicit == explicit);
  }

  @override
  int get hashCode => Object.hash(threadId, page, pid, floor, explicit);

  @override
  String toString() =>
      'ThreadJumpTarget(threadId: $threadId, page: $page, pid: $pid, floor: $floor, explicit: $explicit)';
}

int? _parseValidTid(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || !_kBareDigitsRe.hasMatch(trimmed)) return null;
  final val = int.tryParse(trimmed);
  if (val == null || val <= 0 || val > kMaxReasonableThreadId) return null;
  return val;
}

int? _parsePositiveInt(String? raw, {int max = 1000000}) {
  if (raw == null) return null;
  final val = int.tryParse(raw.trim());
  if (val == null || val <= 0 || val > max) return null;
  return val;
}

String? _parsePid(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || !_kBareDigitsRe.hasMatch(trimmed)) return null;
  return trimmed;
}

String? _extractFragmentPid(String fragment) {
  final clean = fragment.trim();
  if (clean.isEmpty) return null;
  final match = _kHashPidRe.firstMatch(clean);
  return match?.group(1);
}

ThreadJumpTarget? _parseAllowedUrl(String candidate) {
  final cleaned = candidate.replaceFirst(_kTrailingPunctRe, '').trim();
  if (cleaned.isEmpty) return null;
  final normalized =
      cleaned.toLowerCase().startsWith('http://') ||
              cleaned.toLowerCase().startsWith('https://')
          ? cleaned
          : 'https://$cleaned';

  final uri = Uri.tryParse(normalized);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.userInfo.isNotEmpty) return null;
  final host = uri.host.toLowerCase();
  if (!_kAllowedJumpHosts.contains(host)) return null;

  final path = uri.path;
  final query = uri.queryParameters;
  final fragPid = _extractFragmentPid(uri.fragment);

  // 1) Discuz forum.php?mod=viewthread&tid=... or mod=redirect&goto=findpost&ptid=...&pid=...
  if (path.toLowerCase().endsWith('/forum.php') || path.toLowerCase() == '/forum.php') {
    final tid = _parseValidTid(query['tid'] ?? query['ptid']);
    if (tid == null) return null;
    final page = _parsePositiveInt(query['page']);
    final floor = _parsePositiveInt(query['floor']);
    final pid = _parsePid(query['pid']) ?? fragPid;
    return ThreadJumpTarget(
      threadId: tid,
      page: page,
      pid: pid,
      floor: floor,
    );
  }

  // 2) Discuz SEO: /thread-<tid>-<page>-1.html
  final seoMatch = _kSeoThreadRe.firstMatch(path);
  if (seoMatch != null) {
    final tid = _parseValidTid(seoMatch.group(1));
    if (tid == null) return null;
    final page = _parsePositiveInt(seoMatch.group(2));
    return ThreadJumpTarget(
      threadId: tid,
      page: page,
      pid: _parsePid(query['pid']) ?? fragPid,
      floor: _parsePositiveInt(query['floor']),
    );
  }

  // 3) NewBBS / Archive paths: /thread/<tid>, /new/thread/<tid>, /tid/<tid>
  final pathMatch = _kPathThreadRe.firstMatch(path);
  if (pathMatch != null) {
    final tid = _parseValidTid(pathMatch.group(1));
    if (tid == null) return null;
    return ThreadJumpTarget(
      threadId: tid,
      page: _parsePositiveInt(query['page']),
      pid: _parsePid(query['pid']) ?? fragPid,
      floor: _parsePositiveInt(query['floor']),
    );
  }

  return null;
}

/// Parses pasted Qingshuihepan/FuckUESTC URLs, share snippets, shorthand paths
/// (`/thread/2513226`, `tid/2513226`, `tid=2513226`, `tid:2513226`, `#2513226`),
/// or bare numeric thread IDs (`2513226`) into a safe [ThreadJumpTarget].
///
/// Rejects non-Hepan external URLs, embedded credentials, control chars, and
/// out-of-range thread IDs.
ThreadJumpTarget? parseThreadJumpTarget(String? raw) {
  if (raw == null) return null;
  if (_kControlCharRe.hasMatch(raw)) return null;

  var trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  // Strip surrounding matching quotes or angle brackets.
  while (trimmed.length >= 2) {
    final first = trimmed[0];
    final last = trimmed[trimmed.length - 1];
    final paired = (first == '"' && last == '"') ||
        (first == "'" && last == "'") ||
        (first == '<' && last == '>') ||
        (first == '「' && last == '」') ||
        (first == '【' && last == '】');
    if (!paired) break;
    trimmed = trimmed.substring(1, trimmed.length - 1).trim();
  }
  if (trimmed.isEmpty) return null;

  // Reject any explicit external URL whose host is not allowlisted.
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed)) {
    return _parseAllowedUrl(trimmed);
  }

  // Extract an embedded Hepan/FuckUESTC URL inside pasted share text.
  final embeddedUrl = _kHttpUrlRe.firstMatch(trimmed);
  if (embeddedUrl != null) {
    final parsed = _parseAllowedUrl(embeddedUrl.group(0)!);
    if (parsed != null) return parsed;
  }

  // Reject other arbitrary URLs embedded in share text (avoid false positive on `?tid=`).
  if (RegExp(r'https?://', caseSensitive: false).hasMatch(trimmed)) {
    return null;
  }

  // Relative paths like `/thread/2513226?page=2#post-41912102`, `thread/2513226`, `tid/2513226`
  final relMatch = _kPathThreadRe.firstMatch(trimmed);
  if (relMatch != null) {
    final synthetic = trimmed.startsWith('/')
        ? 'https://bbs.fuckuestc.com$trimmed'
        : 'https://bbs.fuckuestc.com/$trimmed';
    return _parseAllowedUrl(synthetic);
  }

  // SEO filename without host: `thread-2513226-2-1.html`
  if (RegExp(r'^/?thread-\d+-\d+-\d+\.html', caseSensitive: false)
      .hasMatch(trimmed)) {
    final synthetic = trimmed.startsWith('/')
        ? 'https://bbs.uestc.edu.cn$trimmed'
        : 'https://bbs.uestc.edu.cn/$trimmed';
    return _parseAllowedUrl(synthetic);
  }

  // Shorthand `tid=2513226`, `tid:2513226`, `tid 2513226`, `#2513226`
  final prefixMatch = _kTidPrefixRe.firstMatch(trimmed);
  if (prefixMatch != null) {
    final tid = _parseValidTid(prefixMatch.group(1));
    if (tid != null) {
      return ThreadJumpTarget(threadId: tid);
    }
    return null;
  }

  // Bare positive numeric ID (`explicit: false`)
  final bareMatch = _kBareDigitsRe.firstMatch(trimmed);
  if (bareMatch != null) {
    final tid = _parseValidTid(bareMatch.group(1));
    if (tid != null) {
      return ThreadJumpTarget(threadId: tid, explicit: false);
    }
  }

  return null;
}
