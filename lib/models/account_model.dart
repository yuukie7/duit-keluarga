class AccountModel {
  final String id;
  final String userId;
  final String code;
  final String name;
  final String accountGroup; // 'asset' | 'liability'
  final String subGroup; // 'Tunai & Bank' | 'E-Wallet' | 'Tabungan' | 'Investasi' | 'Utang'
  final int initialBalance;
  final int netMovement;
  final int currentBalance;
  final bool isActive;

  const AccountModel({
    required this.id,
    required this.userId,
    required this.code,
    required this.name,
    required this.accountGroup,
    required this.subGroup,
    required this.initialBalance,
    this.netMovement = 0,
    int? currentBalance,
    this.isActive = true,
  }) : currentBalance = currentBalance ?? (initialBalance + netMovement);

  factory AccountModel.fromMap(Map<String, dynamic> map) {
    final initial = (map['initial_balance'] as num?)?.round() ?? 0;
    final movement = (map['net_movement'] as num?)?.round() ?? 0;
    final current = (map['current_balance'] as num?)?.round() ?? (initial + movement);

    return AccountModel(
      id: map['id'].toString(),
      userId: map['user_id']?.toString() ?? '',
      code: map['code']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      accountGroup: map['account_group']?.toString() ?? 'asset',
      subGroup: map['sub_group']?.toString() ?? 'Tunai & Bank',
      initialBalance: initial,
      netMovement: movement,
      currentBalance: current,
      isActive: map['is_active'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toInsertMap() {
    return {
      'code': code,
      'name': name,
      'account_group': accountGroup,
      'sub_group': subGroup,
      'initial_balance': initialBalance,
      'is_active': isActive,
    };
  }
}
