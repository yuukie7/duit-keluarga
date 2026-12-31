import 'dart:typed_data';

import '../services/receipt_storage_service.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/account_model.dart';
import '../models/category_model.dart';
import '../models/transaction_model.dart';

class MonthlySummary {
  final int totalIncome;
  final int totalExpense;
  final int totalBalance;
  final int totalLiability;

  const MonthlySummary({
    required this.totalIncome,
    required this.totalExpense,
    required this.totalBalance,
    this.totalLiability = 0,
  });

  int get netCashflow => totalIncome - totalExpense;
  int get netWorth => totalBalance - totalLiability;
}

class TransactionRepository {
  Future<void> updateTransaction({
    required String id,
    required String type,
    required int amount,
    required String accountId,
    String? toAccountId,
    String? categoryId,
    required DateTime transactionDate,
    String? merchant,
    String? note,
  }) async {
    final dateStr =
        '${transactionDate.year}-${transactionDate.month.toString().padLeft(2, '0')}-${transactionDate.day.toString().padLeft(2, '0')}';
    await _client
        .from('transactions')
        .update({
          'type': type,
          'amount': amount,
          'account_id': accountId,
          'to_account_id': type == 'transfer' ? toAccountId : null,
          'category_id': type == 'transfer' ? null : categoryId,
          'transaction_date': dateStr,
          'merchant': merchant,
          'note': note,
        })
        .eq('id', id);
  }

  final ReceiptStorageService _receiptStorage = ReceiptStorageService();

  Future<String> uploadReceiptAndAttach({
    required String transactionId,
    required Uint8List bytes,
    String fileName = 'struk.jpg',
  }) async {
    final path = await _receiptStorage.uploadReceiptBytes(
      bytes: bytes,
      fileName: fileName,
    );
    try {
      await _client
          .from('transactions')
          .update({'attachment_url': path})
          .eq('id', transactionId);
      return path;
    } catch (_) {
      try {
        await _receiptStorage.deleteReceipt(path);
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> deleteReceiptFile(String? attachmentUrl) {
    return _receiptStorage.deleteReceipt(attachmentUrl);
  }

  final SupabaseClient _client = Supabase.instance.client;

  String? get _currentUserId => _client.auth.currentUser?.id;

  // ---------------------------------------------------------------------------
  // ACCOUNTS (Menggunakan view account_balances agar saldo akhir otomatis)
  // ---------------------------------------------------------------------------
  Future<List<AccountModel>> getAccountsWithBalances() async {
    final response = await _client
        .from('account_balances')
        .select()
        .order('code', ascending: true);

    return (response as List)
        .map((row) => AccountModel.fromMap(row as Map<String, dynamic>))
        .toList();
  }

  Future<void> updateInitialBalance({
    required String accountId,
    required int initialBalance,
  }) async {
    await _client
        .from('accounts')
        .update({'initial_balance': initialBalance})
        .eq('id', accountId);
  }

  Future<void> createAccount({
    required String code,
    required String name,
    required String accountGroup,
    required String subGroup,
    int initialBalance = 0,
  }) async {
    await _client.from('accounts').insert({
      'code': code,
      'name': name,
      'account_group': accountGroup,
      'sub_group': subGroup,
      'initial_balance': initialBalance,
      'is_active': true,
    });
  }

  // ---------------------------------------------------------------------------
  // CATEGORIES
  // ---------------------------------------------------------------------------
  Future<List<CategoryModel>> getCategories({String? type}) async {
    var query = _client.from('categories').select().eq('is_active', true);

    if (type != null) {
      query = query.eq('type', type);
    }

    final response = await query.order('code', ascending: true);
    return (response as List)
        .map((row) => CategoryModel.fromMap(row as Map<String, dynamic>))
        .toList();
  }

  // ---------------------------------------------------------------------------
  // TRANSACTIONS
  // ---------------------------------------------------------------------------
  Future<List<TransactionModel>> getTransactions({
    DateTime? startDate,
    DateTime? endDate,
    String? type,
    String? accountId,
    String? categoryId,
    int limit = 100,
  }) async {
    var query = _client.from('transactions').select('''
      *,
      account:accounts!transactions_account_id_fkey(name),
      to_account:accounts!transactions_to_account_id_fkey(name),
      category:categories(name)
    ''');

    if (startDate != null) {
      query = query.gte(
        'transaction_date',
        startDate.toIso8601String().substring(0, 10),
      );
    }
    if (endDate != null) {
      query = query.lte(
        'transaction_date',
        endDate.toIso8601String().substring(0, 10),
      );
    }
    if (type != null && type.isNotEmpty) {
      query = query.eq('type', type);
    }
    if (accountId != null && accountId.isNotEmpty) {
      query = query.or('account_id.eq.$accountId,to_account_id.eq.$accountId');
    }
    if (categoryId != null && categoryId.isNotEmpty) {
      query = query.eq('category_id', categoryId);
    }

    final response = await query
        .order('transaction_date', ascending: false)
        .order('created_at', ascending: false)
        .limit(limit);

    return (response as List)
        .map((row) => TransactionModel.fromMap(row as Map<String, dynamic>))
        .toList();
  }

  Future<TransactionModel> addTransaction({
    required String type,
    required int amount,
    required String accountId,
    String? toAccountId,
    String? categoryId,
    String? merchant,
    String? note,
    DateTime? transactionDate,
    String inputMethod = 'manual',
    double? confidence,
    String status = 'confirmed',
    String? receiptPath,
  }) async {
    final payload = {
      if (_currentUserId != null) 'user_id': _currentUserId,
      'type': type,
      'amount': amount,
      'account_id': accountId,
      'to_account_id': toAccountId,
      'category_id': categoryId,
      'merchant': merchant,
      'note': note,
      'transaction_date': (transactionDate ?? DateTime.now())
          .toIso8601String()
          .substring(0, 10),
      'input_method': inputMethod,
      'confidence': confidence,
      'status': status,
      'receipt_path': receiptPath,
    };

    final response = await _client.from('transactions').insert(payload).select(
      '''
          *,
          account:accounts!transactions_account_id_fkey(name),
          to_account:accounts!transactions_to_account_id_fkey(name),
          category:categories(name)
        ''',
    ).single();

    return TransactionModel.fromMap(response);
  }

  Future<void> deleteTransaction(String id) async {
    await _client.from('transactions').delete().eq('id', id);
  }

  // ---------------------------------------------------------------------------
  // RINGKASAN DASHBOARD BULANAN
  // ---------------------------------------------------------------------------
  Future<MonthlySummary> getMonthlySummary(int year, int month) async {
    final start = DateTime(year, month, 1);
    final end = DateTime(year, month + 1, 0);

    final accounts = await getAccountsWithBalances();
    final totalBalance = accounts
        .where((a) => a.accountGroup == 'asset')
        .fold<int>(0, (sum, a) => sum + a.currentBalance);
    final totalLiability = accounts
        .where((a) => a.accountGroup == 'liability')
        .fold<int>(0, (sum, a) => sum + a.currentBalance);

    final transactions = await getTransactions(
      startDate: start,
      endDate: end,
      limit: 500,
    );

    int income = 0;
    int expense = 0;

    for (final tx in transactions) {
      if (tx.status != 'confirmed') continue;
      if (tx.type == 'income') {
        income += tx.amount;
      } else if (tx.type == 'expense') {
        expense += tx.amount;
      }
    }

    return MonthlySummary(
      totalIncome: income,
      totalExpense: expense,
      totalBalance: totalBalance,
      totalLiability: totalLiability,
    );
  }
}
