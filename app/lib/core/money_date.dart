/// 人民币整数分换算与北京时间（UTC+8）纯字符串日期工具。
class MoneyDateUtils {
  MoneyDateUtils._();

  static const int maxCents = 10000000000; // 1 亿元人民币单笔保护上限

  /// 将用户输入的元字符串（如 "30"、"12.5"、"0.08"）无精度损失地解析为正整数分。
  /// 非法或 <= 0 时返回 null。
  static int? parseYuanToCents(String raw) {
    final text = raw.trim().replaceAll('¥', '').replaceAll(',', '');
    final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(text);
    if (match == null) return null;

    final yuanPart = int.tryParse(match.group(1)!);
    if (yuanPart == null) return null;
    final decStr = (match.group(2) ?? '').padRight(2, '0');
    final centsPart = int.parse(decStr);

    final total = yuanPart * 100 + centsPart;
    if (total <= 0 || total > maxCents) return null;
    return total;
  }

  /// 将正整数分还原为输入框可编辑字符串（如 3000 -> "30"，1250 -> "12.50"）。
  static String centsToInputYuan(int cents) {
    final absVal = cents.abs();
    final yuan = absVal ~/ 100;
    final rem = absVal % 100;
    if (rem == 0) return '$yuan';
    return '$yuan.${rem.toString().padLeft(2, '0')}';
  }

  /// 格式化分值为人民币展示字符串（如 3050 -> "¥30.50"，-35000 -> "-¥350.00"）。
  static String formatCents(int cents, {bool showPlus = false}) {
    final sign = cents < 0 ? '-' : (showPlus && cents > 0 ? '+' : '');
    final absVal = cents.abs();
    final yuanStr = _withThousandsSeparator(absVal ~/ 100);
    final remStr = (absVal % 100).toString().padLeft(2, '0');
    return '$sign¥$yuanStr.$remStr';
  }

  static String _withThousandsSeparator(int value) {
    final raw = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      if (i > 0 && (raw.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(raw[i]);
    }
    return buf.toString();
  }

  /// 当前北京时间（UTC+8）的 DateTime（仅使用年月日时分秒字段）。
  static DateTime nowBeijing() {
    return DateTime.now().toUtc().add(const Duration(hours: 8));
  }

  static String nowBeijingIso() {
    final bj = nowBeijing();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${bj.year}-${two(bj.month)}-${two(bj.day)}T'
        '${two(bj.hour)}:${two(bj.minute)}:${two(bj.second)}+08:00';
  }

  static String todayBeijingStr() {
    final bj = nowBeijing();
    return formatDate(bj.year, bj.month, bj.day);
  }

  static String currentMonthBeijingStr() {
    final bj = nowBeijing();
    return '${bj.year}-${bj.month.toString().padLeft(2, '0')}';
  }

  static String formatDate(int year, int month, int day) {
    return '${year.toString().padLeft(4, '0')}-'
        '${month.toString().padLeft(2, '0')}-'
        '${day.toString().padLeft(2, '0')}';
  }

  static DateTime parseDateStr(String ymd) {
    final parts = ymd.split('-');
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  static String shiftMonth(String ym, int deltaMonths) {
    final year = int.parse(ym.substring(0, 4));
    final month = int.parse(ym.substring(5, 7));
    final total = (year * 12 + (month - 1)) + deltaMonths;
    final newYear = total ~/ 12;
    final newMonth = (total % 12) + 1;
    return '${newYear.toString().padLeft(4, '0')}-${newMonth.toString().padLeft(2, '0')}';
  }

  static String formatMonthDisplay(String ym) {
    final year = ym.substring(0, 4);
    final month = int.parse(ym.substring(5, 7));
    return '$year年$month月';
  }

  static int daysInMonth(int year, int month) {
    return DateTime(year, month + 1, 0).day;
  }

  static String computeScheduledDate(int year, int month, int anchorDay) {
    final clampedAnchor = anchorDay.clamp(1, 31);
    final lastDay = daysInMonth(year, month);
    final actualDay = clampedAnchor <= lastDay ? clampedAnchor : lastDay;
    return formatDate(year, month, actualDay);
  }

  static String advanceMonthsAnchored(
    String currentYmd,
    int intervalMonths,
    int anchorDay,
  ) {
    final dt = parseDateStr(currentYmd);
    final total = (dt.year * 12 + (dt.month - 1)) + intervalMonths;
    final targetYear = total ~/ 12;
    final targetMonth = (total % 12) + 1;
    return computeScheduledDate(targetYear, targetMonth, anchorDay);
  }

  static String weekdayLabel(String ymd) {
    const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final parts = ymd.split('-');
    final dt = DateTime.utc(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
    return names[dt.weekday - 1];
  }

  static String advanceSchedule(
    String currentYmd, {
    required String frequencyUnit,
    required int intervalCount,
    required int anchorDay,
  }) {
    if (frequencyUnit == 'day') {
      final parts = currentYmd.split('-');
      final dt = DateTime.utc(
        int.parse(parts[0]),
        int.parse(parts[1]),
        int.parse(parts[2]),
      ).add(Duration(days: intervalCount));
      return formatDate(dt.year, dt.month, dt.day);
    }
    if (frequencyUnit == 'week') {
      final parts = currentYmd.split('-');
      final dt = DateTime.utc(
        int.parse(parts[0]),
        int.parse(parts[1]),
        int.parse(parts[2]),
      ).add(Duration(days: 7 * intervalCount));
      return formatDate(dt.year, dt.month, dt.day);
    }
    return advanceMonthsAnchored(currentYmd, intervalCount, anchorDay);
  }

  /// 保存周期模板前，本地实时预览首次/下次计划入账日（对齐服务端规则）。
  static String previewFirstRunDate({
    required String startDate,
    String frequencyUnit = 'month',
    required int anchorDay,
    int? intervalCount,
    int intervalMonths = 1,
  }) {
    if (frequencyUnit != 'month') {
      return startDate;
    }
    final step = intervalCount ?? intervalMonths;
    final startDt = parseDateStr(startDate);
    final candidate = computeScheduledDate(
      startDt.year,
      startDt.month,
      anchorDay,
    );
    if (candidate.compareTo(startDate) < 0) {
      return advanceMonthsAnchored(candidate, step, anchorDay);
    }
    return candidate;
  }
}
