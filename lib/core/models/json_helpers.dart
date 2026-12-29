/// Safe, strict JSON parsing helpers shared across all `lib/core/models/*`.
library;

int? jsonInt(Object? raw) {
  if (raw == null || raw is bool) return null;
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return int.tryParse(trimmed) ?? double.tryParse(trimmed)?.toInt();
  }
  return null;
}

int jsonIntOr(Object? raw, int fallback) => jsonInt(raw) ?? fallback;

double? jsonDouble(Object? raw) {
  if (raw == null || raw is bool) return null;
  if (raw is double) return raw;
  if (raw is num) return raw.toDouble();
  if (raw is String) return double.tryParse(raw.trim());
  return null;
}

String? jsonString(Object? raw) {
  if (raw == null) return null;
  if (raw is String) return raw;
  if (raw is num || raw is bool) return raw.toString();
  return null;
}

String jsonStringOr(Object? raw, [String fallback = '']) =>
    jsonString(raw) ?? fallback;

bool jsonBool(Object? raw, {bool fallback = false}) {
  if (raw == null) return fallback;
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  if (raw is String) {
    final lower = raw.trim().toLowerCase();
    if (lower == '1' || lower == 'true' || lower == 'yes' || lower == 'on') {
      return true;
    }
    if (lower == '0' || lower == 'false' || lower == 'no' || lower == 'off') {
      return false;
    }
  }
  return fallback;
}

Map<String, dynamic>? jsonMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return raw.map((key, value) => MapEntry(key.toString(), value));
  }
  return null;
}

List<dynamic> jsonList(Object? raw) {
  if (raw is List<dynamic>) return raw;
  if (raw is List) return List<dynamic>.from(raw);
  return const <dynamic>[];
}

List<String> jsonStringList(Object? raw) {
  return jsonList(raw)
      .map(jsonString)
      .whereType<String>()
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

DateTime? jsonDateTime(Object? raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw.toUtc();
  final asEpoch = jsonInt(raw);
  if (asEpoch != null && asEpoch > 0) {
    // Detect milliseconds vs seconds.
    final ms = asEpoch > 10000000000 ? asEpoch : asEpoch * 1000;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }
  if (raw is String && raw.trim().isNotEmpty) {
    return DateTime.tryParse(raw.trim())?.toUtc();
  }
  return null;
}
