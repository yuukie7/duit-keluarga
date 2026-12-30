import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/family_model.dart';

typedef JsonMap = Map<String, dynamic>;

class FamilyRepository {
  final SupabaseClient _client = Supabase.instance.client;

  Future<FamilyModel?> getCurrentFamily() async {
    final familyId = await _client.rpc('get_my_family_id');
    if (familyId == null) return null;

    final row = await _client
        .from('families')
        .select('id, name, invite_code, created_at')
        .eq('id', familyId as String)
        .maybeSingle();

    if (row == null) return null;
    return FamilyModel.fromMap(row);
  }

  Future<FamilyMemberModel?> getMyMembership() async {
    final user = _client.auth.currentUser;
    if (user == null) return null;

    final row = await _client
        .from('family_members')
        .select('id, family_id, user_id, display_name, email, role, joined_at')
        .eq('user_id', user.id)
        .maybeSingle();

    if (row == null) return null;
    return FamilyMemberModel.fromMap(row);
  }

  Future<List<FamilyMemberModel>> getFamilyMembers() async {
    final rows = await _client
        .from('family_members')
        .select('id, family_id, user_id, display_name, email, role, joined_at')
        .order('role', ascending: true)
        .order('joined_at', ascending: true);

    return (rows as List<dynamic>)
        .map((e) => FamilyMemberModel.fromMap(e as JsonMap))
        .toList();
  }

  Future<void> updateFamilyName({
    required String familyId,
    required String name,
  }) async {
    await _client
        .from('families')
        .update({'name': name.trim()})
        .eq('id', familyId);
  }

  Future<void> updateMyDisplayName(String displayName) async {
    await _client.rpc(
      'update_my_display_name',
      params: {'p_display_name': displayName.trim()},
    );
  }

  Future<String> regenerateInviteCode() async {
    final code = await _client.rpc('regenerate_family_invite_code');
    return code as String;
  }

  Future<JsonMap> joinFamilyByCode(String code) async {
    final result = await _client.rpc(
      'join_family_by_code',
      params: {'p_code': code.trim().toUpperCase()},
    );
    return JsonMap.from(result as Map);
  }

  Future<void> updateMemberRole({
    required String memberId,
    required String role,
  }) async {
    await _client.rpc(
      'update_family_member_role',
      params: {
        'p_member_id': memberId,
        'p_role': role,
      },
    );
  }

  Future<void> removeMember(String memberId) async {
    await _client.rpc(
      'remove_family_member',
      params: {'p_member_id': memberId},
    );
  }

  Future<void> leaveFamily() async {
    await _client.rpc('leave_family');
  }
}
