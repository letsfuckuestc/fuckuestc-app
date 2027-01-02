import 'package:meta/meta.dart';

/// Maximum accepted Qingshuihepan thread ID (aligned with backend
/// `MAX_REASONABLE_THREAD_ID`).
const int kMaxReasonableThreadId = 50000000;

const Set<String> _kAllowedJumpHosts = <String>{
  'bbs.uestc.edu.cn',
  'www.bbs.uestc.edu.cn',
  'bbs.fuckuestc.com',
};

final RegExp _kControlCharRe = RegExp(r'[\x00-\x1f\x7f]');
final RegExp _kUnsafeSchemeRe = RegExp(
  r'(?:javascript|vbscript|data|file)\s*:',
  caseSensitive: false,
);
final RegExp _kHttpUrlRe = RegExp(
  r'(?:https?://)?(?:(?:www\.)?bbs\.uestc\.edu\.cn|bbs\.fuckuestc\.com)(?::(?:80|443))?[^\s<>"\x27\u3000-\u303f\uff00-\uffef]*',
  caseSensitive: false,
);
final RegExp _kSeoThreadRe = RegExp(
  r'^/(?:[^/]+/)?thread-([1-9]\d*)-(\d+)-\d+\.html$',
  caseSensitive: false,
);
final RegExp _kPathThreadGotoRe = RegExp(
  r'^/(?:(?:new|m)/)?(?:thread|thread_id)/([1-9]\d*)/goto/([1-9]\d{0,17})/?$',
  caseSensitive: false,
);
final RegExp _kPathGotoPairRe = RegExp(
  r'^/(?:(?:new|m)/)?goto/([1-9]\d*)/([1-9]\d{0,17})/?$',
  caseSensitive: false,
);
final RegExp _kPathGotoPidRe = RegExp(
  r'^/(?:(?:new|m)/)?goto/([1-9]\d{0,17})/?$',
  caseSensitive: false,
);
final RegExp _kPathPidRe = RegExp(
  r'^/pid/([1-9]\d{0,17})/?$',
  caseSensitive: false,
);
final RegExp _kPathThreadRe = RegExp(
  r'^/(?:(?:new|m)/)?(?:thread|thread_id|tid)/([1-9]\d*)/?$',
  caseSensitive: false,
);
final RegExp _kRelJumpPrefixRe = RegExp(
  r'^/?(?:(?:new/|m/)?(?:thread|thread_id)/\d|(?:new/|m/)?goto/\d|tid/\d|pid/\d|thread-\d+-\d+-\d+\.html|forum\.php\?)',
  caseSensitive: false,
);
final RegExp _kTidPrefixRe = RegExp(
  r'^(?:tid\s*(?:[=:：]|\s)\s*|#)\s*([1-9]\d*)$',
  caseSensitive: false,
);
final RegExp _kPidPrefixRe = RegExp(
  r'^pid\s*(?:[=:：/]|\s)\s*([1-9]\d{0,17})$',
  caseSensitive: false,
);
final RegExp _kBareDigitsRe = RegExp(r'^([1-9]\d*)$');
final RegExp _kPidDigitsRe = RegExp(r'^[1-9]\d{0,17}$');
final RegExp _kHashPidRe = RegExp(
  r'^(?:pid|post)[-_]?([1-9]\d{0,17})$',
  caseSensitive: false,
);
final RegExp _kHashFloorRe = RegExp(
  r'^floor[-_]?([1-9]\d{0,8})$',
  caseSensitive: false,
);
final RegExp _kTrailingPunctRe = RegExp(
  r'''[.,;:!?'"`~\)\）\]\}】」』》>，。；：！？、…]+$''',
);

/// Parsed target for "Direct Jump to Archived Thread" (直达归档帖) or post-only
/// `/goto/<pid>` resolution (按帖子编号定位楼层).
@immutable
class ThreadJumpTarget {
  const ThreadJumpTarget({
    this.threadId,
    this.page,
    this.pid,
    this.floor,
    this.explicit = true,
  }) : assert(
          threadId != null || (pid != null && pid != ''),
          'ThreadJumpTarget requires either threadId or pid',
        );

  final int? threadId;
  final int? page;
  final String? pid;
  final int? floor;

  /// `true` for URLs, `/thread/xxx`, `/goto/xxx`, `tid/xxx`, `tid=xxx`,
  /// `pid=xxx`, `thread-xxx-p-1.html`, `#xxx`; `false` for bare positive
  /// integer strings like `"2513226"`.
  final bool explicit;

  /// `true` when this target carries only a post ID (`pid`) and must be
  /// resolved via `/goto/<pid>` to discover its parent thread.
  bool get isPostOnly => threadId == null && pid != null && pid!.isNotEmpty;

  /// Builds the in-app GoRouter location:
  /// - `/goto/:pid` when [isPostOnly]
  /// - `/thread/:tid` with optional `floor` / `page` / `pid` query params
  String toAppRoute() {
    if (isPostOnly) {
      return '/goto/${pid!}';
    }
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
  final trimmed = raw.trim();
  if (trimmed.isEmpty || !_kBareDigitsRe.hasMatch(trimmed)) return null;
  final val = int.tryParse(trimmed);
  if (val == null || val <= 0 || val > max) return null;
  return val;
}

String? _parsePid(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || !_kPidDigitsRe.hasMatch(trimmed)) return null;
  return trimmed;
}

String? _extractFragmentPid(String fragment) {
  final clean = fragment.trim();
  if (clean.isEmpty) return null;
  final match = _kHashPidRe.firstMatch(clean);
  return match?.group(1);
}

int? _extractFragmentFloor(String fragment) {
  final clean = fragment.trim();
  if (clean.isEmpty) return null;
  final match = _kHashFloorRe.firstMatch(clean);
  return _parsePositiveInt(match?.group(1), max: 10000000);
}

ThreadJumpTarget? _parseAllowedUrl(String candidate) {
  final cleaned =
      candidate.replaceFirst(_kTrailingPunctRe, '').replaceAll('&amp;', '&').trim();
  if (cleaned.isEmpty || cleaned.startsWith('//')) return null;
  if (RegExp(r'\s').hasMatch(cleaned)) return null;
  final normalized = cleaned.toLowerCase().startsWith('http://') ||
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
  if (uri.hasPort && uri.port != 80 && uri.port != 443) return null;

  final path = uri.path.isEmpty ? '/' : uri.path;
  final lowerPath = path.toLowerCase();
  final query = <String, String>{
    for (final e in uri.queryParameters.entries) e.key.toLowerCase(): e.value,
  };
  final fragPid = _extractFragmentPid(uri.fragment);
  final fragFloor = _extractFragmentFloor(uri.fragment);

  int? tid;
  int? page;
  String? pid;
  int? floor;

  // 1) /thread/<tid>/goto/<pid>
  final threadGotoMatch = _kPathThreadGotoRe.firstMatch(path);
  if (threadGotoMatch != null) {
    tid = _parseValidTid(threadGotoMatch.group(1));
    pid = _parsePid(threadGotoMatch.group(2));
    if (tid == null || pid == null) return null;
  } else if (_kPathGotoPairRe.firstMatch(path) case final gotoPairMatch?) {
    // 2) /goto/<tid>/<pid>
    tid = _parseValidTid(gotoPairMatch.group(1));
    pid = _parsePid(gotoPairMatch.group(2));
    if (tid == null || pid == null) return null;
  } else if (_kPathGotoPidRe.firstMatch(path) case final gotoPidMatch?) {
    // 3) /goto/<pid>
    pid = _parsePid(gotoPidMatch.group(1));
    if (pid == null) return null;
  } else if (_kPathPidRe.firstMatch(path) case final pidPathMatch?) {
    // 4) /pid/<pid>
    pid = _parsePid(pidPathMatch.group(1));
    if (pid == null) return null;
  } else if (_kPathThreadRe.firstMatch(path) case final pathMatch?) {
    // 5) /thread/<tid>, /new/thread/<tid>, /tid/<tid>
    tid = _parseValidTid(pathMatch.group(1));
    if (tid == null) return null;
  } else if (_kSeoThreadRe.firstMatch(path) case final seoMatch?) {
    // 6) Discuz SEO: /thread-<tid>-<page>-1.html
    tid = _parseValidTid(seoMatch.group(1));
    if (tid == null) return null;
    page = _parsePositiveInt(seoMatch.group(2));
  } else if (lowerPath == '/forum.php' || lowerPath.endsWith('/forum.php')) {
    // 7) Discuz forum.php?mod=viewthread&tid=... or
    //    mod=redirect&goto=findpost&[ptid=...]&pid=...
    final mod = (query['mod'] ?? '').trim().toLowerCase();
    if (mod.isNotEmpty && mod != 'viewthread' && mod != 'redirect') {
      return null;
    }
    tid = _parseValidTid(query['tid'] ?? query['ptid'] ?? query['thread_id']);
    if (tid == null) {
      pid = _parsePid(query['pid']);
    }
    if (tid == null && pid == null) return null;
  } else {
    return null;
  }

  final qPage = _parsePositiveInt(query['page']);
  if (qPage != null) {
    page = qPage;
  }
  floor = _parsePositiveInt(query['floor'], max: 10000000) ?? fragFloor;
  pid ??= _parsePid(query['pid']) ?? fragPid;

  return ThreadJumpTarget(
    threadId: tid,
    page: page,
    pid: pid,
    floor: floor,
  );
}

/// Parses pasted Qingshuihepan/FuckUESTC URLs, share snippets, shorthand paths
/// (`/thread/2513226`, `tid/2513226`, `tid=2513226`, `tid:2513226`, `#2513226`,
/// `/goto/42058027`, `/goto/2234791/42058027`, `goto/42058027`, `pid=42058027`,
/// `pid:42058027`, `pid/42058027`), or bare numeric thread IDs (`2513226`) into
/// a safe [ThreadJumpTarget].
///
/// Rejects non-Hepan external URLs, embedded credentials, control chars, and
/// out-of-range thread IDs.
ThreadJumpTarget? parseThreadJumpTarget(String? raw) {
  if (raw == null || raw.length > 2048) return null;
  if (_kControlCharRe.hasMatch(raw)) return null;
  if (_kUnsafeSchemeRe.hasMatch(raw)) return null;

  var trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  // Strip surrounding matching quotes or brackets.
  while (trimmed.length >= 2) {
    final first = trimmed[0];
    final last = trimmed[trimmed.length - 1];
    final paired = (first == '"' && last == '"') ||
        (first == "'" && last == "'") ||
        (first == '“' && last == '”') ||
        (first == '‘' && last == '’') ||
        (first == '<' && last == '>') ||
        (first == '(' && last == ')') ||
        (first == '（' && last == '）') ||
        (first == '[' && last == ']') ||
        (first == '「' && last == '」') ||
        (first == '『' && last == '』') ||
        (first == '《' && last == '》') ||
        (first == '【' && last == '】');
    if (!paired) break;
    trimmed = trimmed.substring(1, trimmed.length - 1).trim();
  }
  if (trimmed.isEmpty) return null;
  if (trimmed.contains('<') || trimmed.contains('>') || trimmed.contains('`')) {
    return null;
  }

  // Reject protocol-relative URLs.
  if (trimmed.startsWith('//')) return null;

  // Reject any explicit external URL whose host is not allowlisted.
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed)) {
    return _parseAllowedUrl(trimmed);
  }

  // Relative Hepan/archive paths (no whitespace):
  // `/thread/...`, `thread/...`, `tid/...`, `/goto/...`, `goto/...`,
  // `pid/...`, `thread-2513226-2-1.html`, `forum.php?...`
  if (!RegExp(r'\s').hasMatch(trimmed) && _kRelJumpPrefixRe.hasMatch(trimmed)) {
    final rel = trimmed.replaceFirst(RegExp(r'^/+'), '');
    return _parseAllowedUrl('https://bbs.uestc.edu.cn/$rel');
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

  // Shorthand `tid=2513226`, `tid:2513226`, `tid：2513226`, `tid 2513226`, `#2513226`
  final tidPrefixMatch = _kTidPrefixRe.firstMatch(trimmed);
  if (tidPrefixMatch != null) {
    final tid = _parseValidTid(tidPrefixMatch.group(1));
    if (tid != null) {
      return ThreadJumpTarget(threadId: tid);
    }
    return null;
  }

  // Shorthand `pid=42058027`, `pid:42058027`, `pid：42058027`, `pid/42058027`, `pid 42058027`
  final pidPrefixMatch = _kPidPrefixRe.firstMatch(trimmed);
  if (pidPrefixMatch != null) {
    final pid = _parsePid(pidPrefixMatch.group(1));
    if (pid != null) {
      return ThreadJumpTarget(pid: pid);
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
