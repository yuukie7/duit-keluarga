class FamilyModel {
  final String id;
  final String name;
  final String inviteCode;
  final DateTime createdAt;

  const FamilyModel({
    required this.id,
    required this.name,
    required this.inviteCode,
    required this.createdAt,
  });

  factory FamilyModel.fromMap(Map<String, dynamic> map) {
    return FamilyModel(
      id: map['id'] as String,
      name: (map['name'] as String?) ?? 'Keluarga',
      inviteCode: (map['invite_code'] as String?) ?? '',
      createdAt: DateTime.tryParse((map['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

class FamilyMemberModel {
  final String id;
  final String familyId;
  final String userId;
  final String displayName;
  final String email;
  final String role; // 'admin' | 'member'
  final DateTime joinedAt;

  const FamilyMemberModel({
    required this.id,
    required this.familyId,
    required this.userId,
    required this.displayName,
    required this.email,
    required this.role,
    required this.joinedAt,
  });

  bool get isAdmin => role == 'admin';

  factory FamilyMemberModel.fromMap(Map<String, dynamic> map) {
    final email = (map['email'] as String?) ?? '';
    final rawName = (map['display_name'] as String?)?.trim() ?? '';
    return FamilyMemberModel(
      id: map['id'] as String,
      familyId: map['family_id'] as String,
      userId: map['user_id'] as String,
      displayName: rawName.isNotEmpty
          ? rawName
          : (email.contains('@') ? email.split('@').first : 'Anggota'),
      email: email,
      role: (map['role'] as String?) ?? 'member',
      joinedAt: DateTime.tryParse((map['joined_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
