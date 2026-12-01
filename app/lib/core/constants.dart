/// 前后端严格对齐的全局固定常量种子（默认分类 ID、渠道与类型文案）。
class SeedCategory {
  final String id;
  final String kind; // 'expense' | 'income'
  final String name;
  final int sortOrder;

  const SeedCategory({
    required this.id,
    required this.kind,
    required this.name,
    required this.sortOrder,
  });
}

class WalletConstants {
  WalletConstants._();

  static const String defaultExpenseOtherId = 'exp_other';
  static const String defaultIncomeOtherId = 'inc_other';

  static const List<SeedCategory> defaultCategories = [
    // 支出默认分类（9 项）
    SeedCategory(id: 'exp_food', kind: 'expense', name: '餐饮', sortOrder: 10),
    SeedCategory(id: 'exp_transport', kind: 'expense', name: '交通', sortOrder: 20),
    SeedCategory(id: 'exp_housing', kind: 'expense', name: '住宿水电', sortOrder: 30),
    SeedCategory(id: 'exp_daily', kind: 'expense', name: '日用', sortOrder: 40),
    SeedCategory(id: 'exp_medical', kind: 'expense', name: '医疗', sortOrder: 50),
    SeedCategory(id: 'exp_study', kind: 'expense', name: '学习资料', sortOrder: 60),
    SeedCategory(id: 'exp_exam', kind: 'expense', name: '课程考试', sortOrder: 70),
    SeedCategory(id: 'exp_software', kind: 'expense', name: '软件订阅', sortOrder: 80),
    SeedCategory(id: 'exp_other', kind: 'expense', name: '其他', sortOrder: 90),
    // 收入默认分类（6 项）
    SeedCategory(id: 'inc_salary', kind: 'income', name: '工资/补助', sortOrder: 110),
    SeedCategory(id: 'inc_scholarship', kind: 'income', name: '奖学金', sortOrder: 120),
    SeedCategory(id: 'inc_bonus', kind: 'income', name: '奖金', sortOrder: 130),
    SeedCategory(id: 'inc_labor', kind: 'income', name: '劳务', sortOrder: 140),
    SeedCategory(id: 'inc_interest', kind: 'income', name: '利息', sortOrder: 150),
    SeedCategory(id: 'inc_other', kind: 'income', name: '其他', sortOrder: 160),
  ];

  static const Map<String, String> channelLabels = {
    'alipay': '支付宝',
    'wechat': '微信',
    'bank': '银行卡',
  };

  static const Map<String, String> entryTypeLabels = {
    'expense': '支出',
    'income': '收入',
    'refund': '退款',
  };

  static const Map<String, String> sourceLabels = {
    'manual': '手动',
    'agent': 'Agent',
    'recurring': '周期',
  };

  static String channelFieldLabel(String entryType) {
    switch (entryType) {
      case 'income':
        return '收入到';
      case 'refund':
        return '退回到';
      default:
        return '支付渠道';
    }
  }
}
