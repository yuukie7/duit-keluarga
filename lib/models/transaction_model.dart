class TransactionModel {
  final String id;
  final String userId;
  final String type; // 'income' | 'expense' | 'transfer'
  final int amount;
  final String accountId;
  final String? toAccountId;
  final String? categoryId;
  final String? merchant;
  final String? note;
  final String? attachmentUrl;
  final DateTime transactionDate;
  final String inputMethod; // 'manual' | 'chat' | 'receipt'
  final double? confidence;
  final String status; // 'confirmed' | 'pending_review' | 'needs_clarification'
  final String? receiptPath;
  final DateTime? createdAt;

  // Relasi join opsional untuk tampilan UI
  final String? accountName;
  final String? toAccountName;
  final String? categoryName;

  const TransactionModel({
    required this.id,
    required this.userId,
    required this.type,
    required this.amount,
    required this.accountId,
    this.toAccountId,
    this.categoryId,
    this.merchant,
    this.note,
    this.attachmentUrl,
    required this.transactionDate,
    this.inputMethod = 'manual',
    this.confidence,
    this.status = 'confirmed',
    this.receiptPath,
    this.createdAt,
    this.accountName,
    this.toAccountName,
    this.categoryName,
  });

  factory TransactionModel.fromMap(Map<String, dynamic> map) {
    final accountJoin = map['account'] as Map<String, dynamic>?;
    final toAccountJoin = map['to_account'] as Map<String, dynamic>?;
    final categoryJoin = map['category'] as Map<String, dynamic>?;

    final rawAttachment = map['attachment_url']?.toString().trim();
    final rawReceiptPath = map['receipt_path']?.toString().trim();
    final resolvedReceipt = (rawAttachment != null && rawAttachment.isNotEmpty)
        ? rawAttachment
        : ((rawReceiptPath != null && rawReceiptPath.isNotEmpty)
            ? rawReceiptPath
            : null);

    return TransactionModel(
      id: map['id'].toString(),
      userId: map['user_id']?.toString() ?? '',
      type: map['type']?.toString() ?? 'expense',
      amount: (map['amount'] as num?)?.round() ?? 0,
      accountId: map['account_id'].toString(),
      toAccountId: map['to_account_id']?.toString(),
      categoryId: map['category_id']?.toString(),
      merchant: map['merchant']?.toString(),
      note: map['note']?.toString(),
      attachmentUrl: resolvedReceipt,
      transactionDate:
          DateTime.tryParse(map['transaction_date']?.toString() ?? '') ??
              DateTime.now(),
      inputMethod: map['input_method']?.toString() ?? 'manual',
      confidence: (map['confidence'] as num?)?.toDouble(),
      status: map['status']?.toString() ?? 'confirmed',
      receiptPath: resolvedReceipt,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
      accountName: accountJoin?['name']?.toString(),
      toAccountName: toAccountJoin?['name']?.toString(),
      categoryName: categoryJoin?['name']?.toString(),
    );
  }

  Map<String, dynamic> toInsertMap() {
    return {
      'type': type,
      'amount': amount,
      'account_id': accountId,
      'to_account_id': toAccountId,
      'category_id': categoryId,
      'merchant': merchant,
      'note': note,
      'transaction_date': transactionDate.toIso8601String().substring(0, 10),
      'input_method': inputMethod,
      'confidence': confidence,
      'status': status,
      'receipt_path': receiptPath,
    };
  }
}
