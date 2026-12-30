class CategoryModel {
  final String id;
  final String userId;
  final String code;
  final String name;
  final String type; // 'income' | 'expense'
  final bool isActive;

  const CategoryModel({
    required this.id,
    required this.userId,
    required this.code,
    required this.name,
    required this.type,
    this.isActive = true,
  });

  factory CategoryModel.fromMap(Map<String, dynamic> map) {
    return CategoryModel(
      id: map['id'].toString(),
      userId: map['user_id']?.toString() ?? '',
      code: map['code']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      type: map['type']?.toString() ?? 'expense',
      isActive: map['is_active'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toInsertMap() {
    return {
      'code': code,
      'name': name,
      'type': type,
      'is_active': isActive,
    };
  }
}
