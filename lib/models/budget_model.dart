class BudgetProgressModel {
  final String id;
  final String familyId;
  final String categoryId;
  final String categoryName;
  final String categoryCode;
  final DateTime month;
  final int budgetAmount;
  final int spentAmount;
  final int remainingAmount;
  final double percentageUsed;

  const BudgetProgressModel({
    required this.id,
    required this.familyId,
    required this.categoryId,
    required this.categoryName,
    required this.categoryCode,
    required this.month,
    required this.budgetAmount,
    required this.spentAmount,
    required this.remainingAmount,
    required this.percentageUsed,
  });

  factory BudgetProgressModel.fromMap(Map<String, dynamic> map) {
    return BudgetProgressModel(
      id: map['id'] as String,
      familyId: map['family_id'] as String,
      categoryId: map['category_id'] as String,
      categoryName: (map['category_name'] as String?) ?? 'Kategori',
      categoryCode: (map['category_code'] as String?) ?? '-',
      month: DateTime.parse(map['month'] as String),
      budgetAmount: (map['budget_amount'] as num?)?.toInt() ?? 0,
      spentAmount: (map['spent_amount'] as num?)?.toInt() ?? 0,
      remainingAmount: (map['remaining_amount'] as num?)?.toInt() ?? 0,
      percentageUsed: (map['percentage_used'] as num?)?.toDouble() ?? 0.0,
    );
  }

  bool get isExceeded => percentageUsed >= 100.0;
  bool get isWarning => percentageUsed >= 80.0 && percentageUsed < 100.0;
}
