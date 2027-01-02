import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Pure-Dart ISO/IEC 18004 Byte-Mode QR Code Matrix encoder (Versions 1..10,
/// Error Correction Level M), ported from `bbs_archive_pkg/wave_assets/js_share.py`
/// so share cards render genuinely scannable QR codes with zero extra packages.
@immutable
class QrMatrix {
  const QrMatrix({
    required this.size,
    required this.version,
    required this.modules,
  });

  final int size;
  final int version;
  final List<List<bool>> modules;

  static final List<int> _gfExp = _initGfExp();
  static final List<int> _gfLog = _initGfLog(_gfExp);

  static List<int> _initGfExp() {
    final exp = List<int>.filled(512, 0);
    var x = 1;
    for (var i = 0; i < 255; i++) {
      exp[i] = x;
      x <<= 1;
      if ((x & 0x100) != 0) x ^= 0x11d;
    }
    for (var j = 255; j < 512; j++) {
      exp[j] = exp[j - 255];
    }
    return exp;
  }

  static List<int> _initGfLog(List<int> exp) {
    final log = List<int>.filled(256, 0);
    for (var i = 0; i < 255; i++) {
      log[exp[i]] = i;
    }
    return log;
  }

  static int _gfMul(int a, int b) =>
      (a == 0 || b == 0) ? 0 : _gfExp[_gfLog[a] + _gfLog[b]];

  static List<int> _rsCompute(List<int> data, int ecCount) {
    var gen = <int>[1];
    for (var i = 0; i < ecCount; i++) {
      final next = List<int>.filled(gen.length + 1, 0);
      final factor = _gfExp[i];
      for (var j = 0; j < gen.length; j++) {
        next[j] ^= gen[j];
        next[j + 1] ^= _gfMul(gen[j], factor);
      }
      gen = next;
    }
    final rem = List<int>.filled(ecCount, 0);
    for (final d in data) {
      final factor = d ^ rem[0];
      for (var j = 0; j < ecCount - 1; j++) {
        rem[j] = rem[j + 1] ^ _gfMul(gen[j + 1], factor);
      }
      rem[ecCount - 1] = _gfMul(gen[ecCount], factor);
    }
    return rem;
  }

  static const List<List<Object>> _mSpecs = <List<Object>>[
    <Object>[1, 16, 10, 1, 16, 0, 0, <int>[]],
    <Object>[2, 28, 16, 1, 28, 0, 0, <int>[6, 18]],
    <Object>[3, 44, 26, 1, 44, 0, 0, <int>[6, 22]],
    <Object>[4, 64, 18, 2, 32, 0, 0, <int>[6, 26]],
    <Object>[5, 86, 24, 2, 43, 0, 0, <int>[6, 30]],
    <Object>[6, 108, 16, 4, 27, 0, 0, <int>[6, 34]],
    <Object>[7, 124, 18, 4, 31, 0, 0, <int>[6, 22, 38]],
    <Object>[8, 154, 22, 2, 38, 2, 39, <int>[6, 24, 42]],
    <Object>[9, 182, 22, 3, 36, 2, 37, <int>[6, 26, 46]],
    <Object>[10, 216, 26, 4, 43, 1, 44, <int>[6, 28, 50]],
  ];

  static int _bchFormat(int maskId) {
    final data = maskId & 7; // EC Level M = 0b00
    var rem = data << 10;
    for (var i = 4; i >= 0; i--) {
      if ((rem & (1 << (i + 10))) != 0) rem ^= 0x537 << i;
    }
    return ((data << 10) | rem) ^ 0x5412;
  }

  static int _bchVersion(int version) {
    var rem = version << 12;
    for (var i = 5; i >= 0; i--) {
      if ((rem & (1 << (i + 12))) != 0) rem ^= 0x1f25 << i;
    }
    return (version << 12) | rem;
  }

  static bool _maskBit(int maskId, int r, int c) {
    return switch (maskId) {
      0 => ((r + c) & 1) == 0,
      1 => (r & 1) == 0,
      2 => c % 3 == 0,
      3 => (r + c) % 3 == 0,
      4 => (((r ~/ 2) + (c ~/ 3)) & 1) == 0,
      5 => (((r * c) & 1) + ((r * c) % 3)) == 0,
      6 => ((((r * c) & 1) + ((r * c) % 3)) & 1) == 0,
      _ => ((((r + c) & 1) + ((r * c) % 3)) & 1) == 0,
    };
  }

  static int _penalty(List<List<bool>> mat, int size) {
    var pen = 0;
    var dark = 0;
    for (var r = 0; r < size; r++) {
      var run = 1;
      for (var c = 0; c < size; c++) {
        if (mat[r][c]) dark++;
        if (c > 0) {
          if (mat[r][c] == mat[r][c - 1]) {
            run++;
          } else {
            if (run >= 5) pen += 3 + (run - 5);
            run = 1;
          }
        }
      }
      if (run >= 5) pen += 3 + (run - 5);
    }
    for (var c = 0; c < size; c++) {
      var run = 1;
      for (var r = 1; r < size; r++) {
        if (mat[r][c] == mat[r - 1][c]) {
          run++;
        } else {
          if (run >= 5) pen += 3 + (run - 5);
          run = 1;
        }
      }
      if (run >= 5) pen += 3 + (run - 5);
    }
    for (var r = 0; r < size - 1; r++) {
      for (var c = 0; c < size - 1; c++) {
        final v = mat[r][c];
        if (v == mat[r][c + 1] && v == mat[r + 1][c] && v == mat[r + 1][c + 1]) {
          pen += 3;
        }
      }
    }
    final ratio = ((dark * 100) / (size * size) - 50).abs();
    pen += (ratio ~/ 5) * 10;
    return pen;
  }

  static QrMatrix encode(String text) {
    var bytes = utf8.encode(text);
    List<Object>? spec;
    for (final cand in _mSpecs) {
      final ver = cand[0] as int;
      final totalData = cand[1] as int;
      final countBits = ver >= 10 ? 16 : 8;
      final capBytes = (totalData * 8 - 4 - countBits) ~/ 8;
      if (bytes.length <= capBytes) {
        spec = cand;
        break;
      }
    }
    if (spec == null) {
      spec = _mSpecs.last;
      bytes = bytes.sublist(0, math.min(bytes.length, 213));
    }

    final version = spec[0] as int;
    final totalDataCw = spec[1] as int;
    final ecPerBlock = spec[2] as int;
    final g1Blocks = spec[3] as int;
    final g1Data = spec[4] as int;
    final g2Blocks = spec[5] as int;
    final g2Data = spec[6] as int;
    final alignCenters = spec[7] as List<int>;

    final bits = <int>[];
    void pushBits(int val, int len) {
      for (var i = len - 1; i >= 0; i--) {
        bits.add((val >> i) & 1);
      }
    }

    pushBits(0x4, 4);
    pushBits(bytes.length, version >= 10 ? 16 : 8);
    for (final b in bytes) {
      pushBits(b, 8);
    }
    final maxBits = totalDataCw * 8;
    final termLen = math.min(4, maxBits - bits.length);
    for (var t = 0; t < termLen; t++) {
      bits.add(0);
    }
    while (bits.length % 8 != 0) {
      bits.add(0);
    }
    final dataCw = <int>[];
    for (var idx = 0; idx < bits.length; idx += 8) {
      var bval = 0;
      for (var k = 0; k < 8; k++) {
        bval = (bval << 1) | bits[idx + k];
      }
      dataCw.add(bval);
    }
    var padIdx = 0;
    while (dataCw.length < totalDataCw) {
      dataCw.add(padIdx.isEven ? 0xec : 0x11);
      padIdx++;
    }

    final dataBlocks = <List<int>>[];
    final ecBlocks = <List<int>>[];
    var offset = 0;
    for (var i = 0; i < g1Blocks; i++) {
      final blk = dataCw.sublist(offset, offset + g1Data);
      offset += g1Data;
      dataBlocks.add(blk);
      ecBlocks.add(_rsCompute(blk, ecPerBlock));
    }
    for (var i = 0; i < g2Blocks; i++) {
      final blk = dataCw.sublist(offset, offset + g2Data);
      offset += g2Data;
      dataBlocks.add(blk);
      ecBlocks.add(_rsCompute(blk, ecPerBlock));
    }

    final finalCw = <int>[];
    final maxBlockData = math.max(g1Data, g2Data);
    for (var dIdx = 0; dIdx < maxBlockData; dIdx++) {
      for (final db in dataBlocks) {
        if (dIdx < db.length) finalCw.add(db[dIdx]);
      }
    }
    for (var eIdx = 0; eIdx < ecPerBlock; eIdx++) {
      for (final eb in ecBlocks) {
        finalCw.add(eb[eIdx]);
      }
    }

    final finalBits = <int>[];
    for (final cw in finalCw) {
      for (var bit = 7; bit >= 0; bit--) {
        finalBits.add((cw >> bit) & 1);
      }
    }

    final size = 17 + version * 4;
    final base = List<List<bool>>.generate(
      size,
      (_) => List<bool>.filled(size, false),
    );
    final isFunc = List<List<bool>>.generate(
      size,
      (_) => List<bool>.filled(size, false),
    );

    void setFunc(int row, int col, bool val) {
      if (row < 0 || row >= size || col < 0 || col >= size) return;
      base[row][col] = val;
      isFunc[row][col] = true;
    }

    void drawFinder(int top, int left) {
      for (var dr = -1; dr <= 7; dr++) {
        for (var dc = -1; dc <= 7; dc++) {
          final rr = top + dr;
          final cc = left + dc;
          if (rr < 0 || rr >= size || cc < 0 || cc >= size) continue;
          final dark = (dr >= 0 && dr <= 6 && (dc == 0 || dc == 6)) ||
              (dc >= 0 && dc <= 6 && (dr == 0 || dr == 6)) ||
              (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4);
          setFunc(rr, cc, dark);
        }
      }
    }

    drawFinder(0, 0);
    drawFinder(0, size - 7);
    drawFinder(size - 7, 0);

    for (final ar in alignCenters) {
      for (final ac in alignCenters) {
        if ((ar <= 8 && ac <= 8) ||
            (ar <= 8 && ac >= size - 9) ||
            (ar >= size - 9 && ac <= 8)) {
          continue;
        }
        for (var dr = -2; dr <= 2; dr++) {
          for (var dc = -2; dc <= 2; dc++) {
            setFunc(ar + dr, ac + dc, math.max(dr.abs(), dc.abs()) != 1);
          }
        }
      }
    }

    for (var ti = 8; ti < size - 8; ti++) {
      if (!isFunc[6][ti]) setFunc(6, ti, ti.isEven);
      if (!isFunc[ti][6]) setFunc(ti, 6, ti.isEven);
    }

    for (var fi = 0; fi <= 8; fi++) {
      if (!isFunc[8][fi]) setFunc(8, fi, false);
      if (!isFunc[fi][8]) setFunc(fi, 8, false);
    }
    for (var fj = 0; fj < 8; fj++) {
      setFunc(8, size - 1 - fj, false);
      setFunc(size - 1 - fj, 8, false);
    }
    setFunc(4 * version + 9, 8, true);

    if (version >= 7) {
      final vbits = _bchVersion(version);
      for (var vi = 0; vi < 18; vi++) {
        final vbit = ((vbits >> vi) & 1) == 1;
        final vr = vi ~/ 3;
        final vc = size - 11 + (vi % 3);
        setFunc(vr, vc, vbit);
        setFunc(vc, vr, vbit);
      }
    }

    var bitPos = 0;
    var upward = true;
    for (var col = size - 1; col >= 1; col -= 2) {
      if (col == 6) col = 5;
      for (var step = 0; step < size; step++) {
        final row = upward ? (size - 1 - step) : step;
        for (var dx = 0; dx < 2; dx++) {
          final cc = col - dx;
          if (!isFunc[row][cc]) {
            base[row][cc] = bitPos < finalBits.length && finalBits[bitPos] == 1;
            bitPos++;
          }
        }
      }
      upward = !upward;
    }

    void applyFormat(List<List<bool>> mat, int maskId) {
      final fbits = _bchFormat(maskId);
      for (var i = 0; i < 6; i++) {
        final bTop = ((fbits >> (14 - i)) & 1) == 1;
        mat[8][i] = bTop;
        mat[size - 1 - i][8] = bTop;
      }
      mat[8][7] = ((fbits >> 8) & 1) == 1;
      mat[size - 7][8] = ((fbits >> 8) & 1) == 1;
      mat[8][8] = ((fbits >> 7) & 1) == 1;
      mat[8][size - 8] = ((fbits >> 7) & 1) == 1;
      mat[7][8] = ((fbits >> 6) & 1) == 1;
      mat[8][size - 7] = ((fbits >> 6) & 1) == 1;
      for (var j = 5; j >= 0; j--) {
        final bLow = ((fbits >> j) & 1) == 1;
        mat[j][8] = bLow;
        mat[8][size - 1 - j] = bLow;
      }
      mat[4 * version + 9][8] = true;
    }

    List<List<bool>>? bestMat;
    var bestPen = 1 << 30;
    for (var mask = 0; mask < 8; mask++) {
      final cand = List<List<bool>>.generate(size, (r) {
        return List<bool>.generate(size, (c) {
          final v = base[r][c];
          return (!isFunc[r][c] && _maskBit(mask, r, c)) ? !v : v;
        });
      });
      applyFormat(cand, mask);
      final pen = _penalty(cand, size);
      if (pen < bestPen) {
        bestPen = pen;
        bestMat = cand;
      }
    }

    return QrMatrix(
      size: size,
      version: version,
      modules: bestMat!,
    );
  }
}

class ShareQrCodePainter extends CustomPainter {
  const ShareQrCodePainter(this.matrix);

  final QrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF0F1419)
      ..style = PaintingStyle.fill;
    final cell = size.width / matrix.size;
    for (var r = 0; r < matrix.size; r++) {
      for (var c = 0; c < matrix.size; c++) {
        if (matrix.modules[r][c]) {
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell + 0.25, cell + 0.25),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant ShareQrCodePainter oldDelegate) =>
      oldDelegate.matrix != matrix;
}
