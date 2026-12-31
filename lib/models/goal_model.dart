class GoalProgressModel {
  final String id;
  final String familyId;
  final String? linkedAccountId;
  final String? linkedAccountName;
  final String name;
  final int targetAmount;
  final int effectiveAmount;
  final int manualAmount;
  final DateTime? deadline;
  final String? icon;
  final double percentageAchieved;

  const GoalProgressModel({
    required this.id,
    required this.familyId,
    this.linkedAccountId,
    this.linkedAccountName,
    required this.name,
    required this.targetAmount,
    required this.effectiveAmount,
    required this.manualAmount,
    this.deadline,
    this.icon,
    required this.percentageAchieved,
  });

  factory GoalProgressModel.fromMap(Map<String, dynamic> map) {
    return GoalProgressModel(
      id: map['id'] as String,
      familyId: map['family_id'] as String,
      linkedAccountId: map['linked_account_id'] as String?,
      linkedAccountName: map['linked_account_name'] as String?,
      name: (map['name'] as String?) ?? 'Target Tabungan',
      targetAmount: (map['target_amount'] as num?)?.toInt() ?? 0,
      effectiveAmount: (map['effective_amount'] as num?)?.toInt() ?? 0,
      manualAmount: (map['manual_amount'] as num?)?.toInt() ?? 0,
      deadline: map['deadline'] != null
          ? DateTime.tryParse(map['deadline'] as String)
          : null,
      icon: map['icon'] as String?,
      percentageAchieved:
          (map['percentage_achieved'] as num?)?.toDouble() ?? 0.0,
    );
  }

  bool get isLinkedToAccount =>
      linkedAccountId != null && linkedAccountId!.isNotEmpty;
  bool get isCompleted => effectiveAmount >= targetAmount && targetAmount > 0;
  int get remainingAmount => (targetAmount - effectiveAmount) > 0
      ? (targetAmount - effectiveAmount)
      : 0;
}
