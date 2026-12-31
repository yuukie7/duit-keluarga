import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/budget_model.dart';
import '../models/goal_model.dart';

class SimpleOption {
  final String id;
  final String code;
  final String name;
  final int balance;

  const SimpleOption({
    required this.id,
    required this.code,
    required this.name,
    this.balance = 0,
  });
}

class PlanningRepository {
  SupabaseClient get _client => Supabase.instance.client;

  String _formatMonth(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    return '$y-$m-01';
  }

  String _formatDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<String> _getMyFamilyId() async {
    final result = await _client.rpc('get_my_family_id');
    if (result == null) {
      throw Exception('Akun belum terhubung dengan keluarga.');
    }
    return result as String;
  }

  // ===== OPTIONS =====
  Future<List<SimpleOption>> fetchExpenseCategories() async {
    final res = await _client
        .from('categories')
        .select('id, code, name')
        .eq('type', 'expense')
        .order('code');
    return (res as List)
        .map(
          (e) => SimpleOption(
            id: e['id'] as String,
            code: (e['code'] as String?) ?? '-',
            name: (e['name'] as String?) ?? 'Kategori',
          ),
        )
        .toList();
  }

  Future<List<SimpleOption>> fetchAssetAccounts() async {
    final res = await _client
        .from('account_balances')
        .select('id, code, name, account_group, current_balance')
        .order('code');
    return (res as List)
        .where((e) => (e['account_group'] as String?) != 'liability')
        .map(
          (e) => SimpleOption(
            id: e['id'] as String,
            code: (e['code'] as String?) ?? '-',
            name: (e['name'] as String?) ?? 'Akun',
            balance: (e['current_balance'] as num?)?.toInt() ?? 0,
          ),
        )
        .toList();
  }

  // ===== BUDGETS =====
  Future<List<BudgetProgressModel>> fetchBudgetsForMonth(DateTime month) async {
    final monthStr = _formatMonth(month);
    final res = await _client
        .from('budget_progress')
        .select()
        .eq('month', monthStr)
        .order('category_code');
    return (res as List)
        .map((e) => BudgetProgressModel.fromMap(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> upsertBudget({
    required String categoryId,
    required DateTime month,
    required int amount,
  }) async {
    final familyId = await _getMyFamilyId();
    await _client.from('budgets').upsert({
      'family_id': familyId,
      'category_id': categoryId,
      'month': _formatMonth(month),
      'amount': amount,
    }, onConflict: 'family_id,category_id,month');
  }

  Future<void> deleteBudget(String id) async {
    await _client.from('budgets').delete().eq('id', id);
  }

  Future<int> copyBudgetsFromPreviousMonth(DateTime targetMonth) async {
    final familyId = await _getMyFamilyId();
    final prevMonth = DateTime(targetMonth.year, targetMonth.month - 1, 1);
    final prevStr = _formatMonth(prevMonth);
    final targetStr = _formatMonth(targetMonth);

    final prevRes = await _client
        .from('budgets')
        .select('category_id, amount')
        .eq('family_id', familyId)
        .eq('month', prevStr);

    final list = prevRes as List;
    if (list.isEmpty) return 0;

    final rows = list
        .map(
          (e) => {
            'family_id': familyId,
            'category_id': e['category_id'] as String,
            'month': targetStr,
            'amount': (e['amount'] as num).toInt(),
          },
        )
        .toList();

    await _client
        .from('budgets')
        .upsert(rows, onConflict: 'family_id,category_id,month');
    return rows.length;
  }

  // ===== GOALS =====
  Future<List<GoalProgressModel>> fetchGoals() async {
    final res = await _client
        .from('goal_progress')
        .select()
        .order('created_at', ascending: true);
    return (res as List)
        .map((e) => GoalProgressModel.fromMap(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> createGoal({
    required String name,
    required int targetAmount,
    int currentAmount = 0,
    String? linkedAccountId,
    DateTime? deadline,
  }) async {
    final familyId = await _getMyFamilyId();
    await _client.from('goals').insert({
      'family_id': familyId,
      'name': name.trim(),
      'target_amount': targetAmount,
      'current_amount': currentAmount,
      'linked_account_id': (linkedAccountId == null || linkedAccountId.isEmpty)
          ? null
          : linkedAccountId,
      'deadline': deadline != null ? _formatDate(deadline) : null,
    });
  }

  Future<void> updateGoal({
    required String id,
    required String name,
    required int targetAmount,
    required int currentAmount,
    String? linkedAccountId,
    DateTime? deadline,
  }) async {
    await _client
        .from('goals')
        .update({
          'name': name.trim(),
          'target_amount': targetAmount,
          'current_amount': currentAmount,
          'linked_account_id':
              (linkedAccountId == null || linkedAccountId.isEmpty)
              ? null
              : linkedAccountId,
          'deadline': deadline != null ? _formatDate(deadline) : null,
        })
        .eq('id', id);
  }

  Future<void> addManualDeposit({
    required String goalId,
    required int currentManualAmount,
    required int depositAmount,
  }) async {
    await _client
        .from('goals')
        .update({'current_amount': currentManualAmount + depositAmount})
        .eq('id', goalId);
  }

  Future<void> deleteGoal(String id) async {
    await _client.from('goals').delete().eq('id', id);
  }
}
