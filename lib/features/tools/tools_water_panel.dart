part of 'hepan_tools_screen.dart';

(int, int, String) _splitIntervalRange(int minSec, int maxSec) {
  final lo = minSec.clamp(30, 86400);
  final hi = maxSec.clamp(lo, 86400);
  if (lo % 3600 == 0 && hi % 3600 == 0 && lo >= 3600) {
    return (lo ~/ 3600, hi ~/ 3600, 'h');
  }
  if (lo % 60 == 0 && hi % 60 == 0 && lo >= 60) {
    return (lo ~/ 60, hi ~/ 60, 'm');
  }
  return (lo, hi, 's');
}

bool _allowedChanged(
  List<WaterAllowedThread> a,
  List<WaterAllowedThread> b,
) {
  if (a.length != b.length) return true;
  for (var i = 0; i < a.length; i++) {
    if (a[i].threadId != b[i].threadId || a[i].label != b[i].label) {
      return true;
    }
  }
  return false;
}

class _WaterTabPanel extends StatefulWidget {
  const _WaterTabPanel({
    super.key,
    required this.status,
    required this.loading,
    this.loadError,
    this.onRetry,
    required this.busy,
    required this.onOpenConnect,
    required this.onDisable,
    required this.onSave,
    required this.onRunOnce,
  });

  final CloudWaterStatus? status;
  final bool loading;
  final String? loadError;
  final VoidCallback? onRetry;
  final bool busy;
  final VoidCallback onOpenConnect;
  final Future<void> Function() onDisable;
  final Future<void> Function({
    required bool enabled,
    required int threadId,
    required int burstCountMin,
    required int burstCountMax,
    required int intervalMinSeconds,
    required int intervalMaxSeconds,
    required int dailyLimitMin,
    required int dailyLimitMax,
    required String messageTemplate,
    required bool randomizeMessage,
  }) onSave;
  final Future<void> Function(int threadId) onRunOnce;

  @override
  State<_WaterTabPanel> createState() => _WaterTabPanelState();
}

abstract class _WaterTabPanelStateBase extends State<_WaterTabPanel> {
  int _selectedTid = 0;
  String _unit = 'm';
  bool _randomize = true;
  int _lastPositiveDailyMin = 50;
  int _lastPositiveDailyMax = 50;
  late final TextEditingController _burstMinCtrl;
  late final TextEditingController _burstMaxCtrl;
  late final TextEditingController _intvMinCtrl;
  late final TextEditingController _intvMaxCtrl;
  late final TextEditingController _dailyMinCtrl;
  late final TextEditingController _dailyMaxCtrl;
  late final TextEditingController _msgCtrl;
  String? _validationError;

  int _resolveEffectiveTid(CloudWaterStatus st) {
    if (st.allowedThreads.any((e) => e.threadId == _selectedTid)) {
      return _selectedTid;
    }
    if (st.allowedThreads.isNotEmpty) {
      return st.allowedThreads.first.threadId;
    }
    return _selectedTid;
  }

  void _syncFromStatus(CloudWaterStatus st) {
    final allowedIds = st.allowedThreads.map((e) => e.threadId).toSet();
    if (allowedIds.contains(st.threadId)) {
      _selectedTid = st.threadId;
    } else if (st.allowedThreads.isNotEmpty) {
      _selectedTid = st.allowedThreads.first.threadId;
    } else {
      _selectedTid = st.threadId;
    }
    final bMin = st.burstCountMin.clamp(1, st.maxBurstCount);
    final bMax = st.burstCountMax.clamp(bMin, st.maxBurstCount);
    final (ivMin, ivMax, u) =
        _splitIntervalRange(st.intervalMinSeconds, st.intervalMaxSeconds);
    _unit = u;
    _randomize = st.randomizeMessage;
    if (st.dailyLimitMax > 0) {
      _lastPositiveDailyMin = st.dailyLimitMin > 0 ? st.dailyLimitMin : st.dailyLimitMax;
      _lastPositiveDailyMax = st.dailyLimitMax;
    }
    _burstMinCtrl.text = '$bMin';
    _burstMaxCtrl.text = '$bMax';
    _intvMinCtrl.text = '$ivMin';
    _intvMaxCtrl.text = '$ivMax';
    _dailyMinCtrl.text = '${st.dailyLimitMin}';
    _dailyMaxCtrl.text = '${st.dailyLimitMax}';
    _msgCtrl.text = st.messageTemplate;
    _validationError = null;
  }

  @override
  void initState() {
    super.initState();
    _burstMinCtrl = TextEditingController();
    _burstMaxCtrl = TextEditingController();
    _intvMinCtrl = TextEditingController();
    _intvMaxCtrl = TextEditingController();
    _dailyMinCtrl = TextEditingController();
    _dailyMaxCtrl = TextEditingController();
    _msgCtrl = TextEditingController();
    if (widget.status != null) {
      _syncFromStatus(widget.status!);
    }
  }

  @override
  void didUpdateWidget(covariant _WaterTabPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final a = oldWidget.status;
    final b = widget.status;
    if (b == null) return;
    if (a == null) {
      _syncFromStatus(b);
      return;
    }
    final changed = a.threadId != b.threadId ||
        a.burstCountMin != b.burstCountMin ||
        a.burstCountMax != b.burstCountMax ||
        a.intervalMinSeconds != b.intervalMinSeconds ||
        a.intervalMaxSeconds != b.intervalMaxSeconds ||
        a.dailyLimitMin != b.dailyLimitMin ||
        a.dailyLimitMax != b.dailyLimitMax ||
        a.messageTemplate != b.messageTemplate ||
        a.randomizeMessage != b.randomizeMessage ||
        _allowedChanged(a.allowedThreads, b.allowedThreads);
    if (changed) {
      _syncFromStatus(b);
    }
  }

  @override
  void dispose() {
    _burstMinCtrl.dispose();
    _burstMaxCtrl.dispose();
    _intvMinCtrl.dispose();
    _intvMaxCtrl.dispose();
    _dailyMinCtrl.dispose();
    _dailyMaxCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  String _fmtNext(int ts) {
    if (ts <= 0) return '未排程';
    final dt =
        DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true).toLocal();
    String p2(int n) => n.toString().padLeft(2, '0');
    return '${p2(dt.month)}-${p2(dt.day)} ${p2(dt.hour)}:${p2(dt.minute)}:${p2(dt.second)}';
  }

  Widget _buildRangeInput({
    Key? fieldKey,
    required TextEditingController controller,
    required double width,
    required XPalette palette,
    ValueChanged<String>? onChanged,
  }) {
    return SizedBox(
      width: width,
      height: 34,
      child: TextField(
        key: fieldKey,
        controller: controller,
        enabled: !widget.busy,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        onChanged: onChanged,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: palette.inkPrimary,
          fontFeatures: XTheme.tabularFigures,
        ),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: palette.divider),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: palette.divider),
          ),
        ),
      ),
    );
  }

  void _submit({bool? enabledOverride}) {
    final st = widget.status;
    if (st == null) return;
    final effectiveTid = _resolveEffectiveTid(st);

    final bMin = int.tryParse(_burstMinCtrl.text.trim());
    final bMax = int.tryParse(_burstMaxCtrl.text.trim());
    if (bMin == null ||
        bMax == null ||
        bMin < 1 ||
        bMax > st.maxBurstCount ||
        bMin > bMax) {
      setState(
        () => _validationError =
            '受河畔 9 连硬规限制，每轮条数范围须满足 1 ≤ 最小 ≤ 最大 ≤ ${st.maxBurstCount}。',
      );
      return;
    }

    final rawIntvMin = int.tryParse(_intvMinCtrl.text.trim()) ?? 0;
    final rawIntvMax = int.tryParse(_intvMaxCtrl.text.trim()) ?? 0;
    final mult = _unit == 'h' ? 3600 : (_unit == 'm' ? 60 : 1);
    final intvMinSec = rawIntvMin * mult;
    final intvMaxSec = rawIntvMax * mult;
    if (rawIntvMin <= 0 ||
        rawIntvMax <= 0 ||
        intvMinSec < st.minIntervalSeconds ||
        intvMaxSec > st.maxIntervalSeconds ||
        intvMinSec > intvMaxSec) {
      setState(
        () => _validationError =
            '发帖周期范围须满足 ${st.minIntervalSeconds} 秒 ≤ 最小 ≤ 最大 ≤ 24 小时。',
      );
      return;
    }

    final rawDailyMinText = _dailyMinCtrl.text.trim();
    final rawDailyMaxText = _dailyMaxCtrl.text.trim();
    final dailyMin =
        rawDailyMinText.isEmpty ? null : int.tryParse(rawDailyMinText);
    final dailyMax =
        rawDailyMaxText.isEmpty ? null : int.tryParse(rawDailyMaxText);
    final maxDaily = st.maxDailyLimit;
    if (dailyMin == null ||
        dailyMax == null ||
        dailyMin < 0 ||
        dailyMax < 0 ||
        dailyMin > 9007199254740991 ||
        dailyMax > 9007199254740991) {
      setState(
        () => _validationError = '请输入有效的单日上限整数（显式填 0 表示不限）。',
      );
      return;
    }
    if ((dailyMin == 0) != (dailyMax == 0)) {
      setState(
        () => _validationError = '单日上限不限时请将最小值与最大值均设为 0，否则两者须均 ≥ 1。',
      );
      return;
    }
    if (dailyMin > dailyMax) {
      setState(
        () => _validationError = '单日上限最小值不能大于最大值。',
      );
      return;
    }
    if (maxDaily != null &&
        maxDaily > 0 &&
        (dailyMax == 0 || dailyMax > maxDaily)) {
      setState(
        () => _validationError = '单日上限须在 1–$maxDaily 之间。',
      );
      return;
    }

    final msg = _msgCtrl.text.trim().isEmpty ? '水水' : _msgCtrl.text.trim();
    setState(() => _validationError = null);
    unawaited(
      widget.onSave(
        enabled: enabledOverride ?? st.enabled,
        threadId: effectiveTid,
        burstCountMin: bMin,
        burstCountMax: bMax,
        intervalMinSeconds: intvMinSec,
        intervalMaxSeconds: intvMaxSec,
        dailyLimitMin: dailyMin,
        dailyLimitMax: dailyMax,
        messageTemplate: msg,
        randomizeMessage: _randomize,
      ),
    );
  }
}

class _WaterTabPanelState extends _WaterTabPanelStateBase
    with _WaterTabPanelViewMixin {
  @override
  Widget build(BuildContext context) => _buildWaterPanel(context);
}
