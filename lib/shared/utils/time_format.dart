import 'package:flutter/material.dart';

/// Formats a Unix epoch timestamp (seconds) into X-style relative Chinese time.
String formatRelativeTime(int? epochSeconds, {DateTime? now}) {
  if (epochSeconds == null || epochSeconds <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(
    epochSeconds * 1000,
    isUtc: true,
  ).toLocal();
  final current = (now ?? DateTime.now()).toLocal();
  final diff = current.difference(dt);

  if (diff.isNegative) {
    return formatShortDate(dt);
  }
  if (diff.inSeconds < 60) {
    return '刚刚';
  }
  if (diff.inMinutes < 60) {
    return '${diff.inMinutes}分钟前';
  }
  if (diff.inHours < 24) {
    return '${diff.inHours}小时前';
  }
  if (diff.inDays < 7) {
    return '${diff.inDays}天前';
  }
  if (dt.year == current.year) {
    return '${dt.month}月${dt.day}日';
  }
  return formatShortDate(dt);
}

/// Formats a Unix epoch timestamp (seconds) into full X thread OP timestamp,
/// e.g. `2026年12月29日 17:41`.
String formatFullTimestamp(int? epochSeconds) {
  if (epochSeconds == null || epochSeconds <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(
    epochSeconds * 1000,
    isUtc: true,
  ).toLocal();
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '${dt.year}年${dt.month}月${dt.day}日 $hh:$mm';
}

String formatShortDate(DateTime dt) {
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '${dt.year}-$m-$d';
}

/// Compact counter formatter suitable for tabular figures.
String formatCompactCount(int count) {
  if (count <= 0) return '';
  if (count < 1000) return '$count';
  if (count < 10000) {
    final k = count / 1000.0;
    return '${k.toStringAsFixed(k >= 10 ? 0 : 1)}k';
  }
  final w = count / 10000.0;
  return '${w.toStringAsFixed(w >= 100 ? 0 : 1)}万';
}

/// Deterministic avatar backdrop color derived from username / uid.
Color deterministicAvatarColor(String seed) {
  const palette = <Color>[
    Color(0xFF1D9BF0),
    Color(0xFF00BA7C),
    Color(0xFF7856FF),
    Color(0xFFFF7A00),
    Color(0xFFF91880),
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    Color(0xFF6366F1),
  ];
  var hash = 0;
  for (final code in seed.codeUnits) {
    hash = (hash * 31 + code) & 0x7FFFFFFF;
  }
  return palette[hash % palette.length];
}

/// Extracts a clean 1-character initial for fallback avatars.
String extractAvatarInitial(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return '畔';
  final firstRune = trimmed.runes.first;
  return String.fromCharCode(firstRune).toUpperCase();
}
