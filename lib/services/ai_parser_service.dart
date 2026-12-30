import 'dart:convert';
import 'dart:io';
import 'package:supabase_flutter/supabase_flutter.dart';

class AiParsedResult {
  final String intent; // transaction | query
  final String action; // auto_save | confirm | clarify
  final String status; // confirmed | pending_review | needs_clarification
  final String type; // income | expense | transfer
  final int amount;
  final String accountCode;
  final String accountName;
  final String? toAccountCode;
  final String? toAccountName;
  final String? categoryCode;
  final String? categoryName;
  final String? merchant;
  final DateTime date;
  final String note;
  final double confidence;
  final String inputMethod; // chat | receipt
  final String? clarificationMessage;

  const AiParsedResult({
    this.intent = 'transaction',
    required this.action,
    required this.status,
    required this.type,
    required this.amount,
    required this.accountCode,
    required this.accountName,
    this.toAccountCode,
    this.toAccountName,
    this.categoryCode,
    this.categoryName,
    this.merchant,
    required this.date,
    required this.note,
    required this.confidence,
    required this.inputMethod,
    this.clarificationMessage,
  });

  factory AiParsedResult.fromJson(Map<String, dynamic> json) {
    final data = (json['data'] as Map<String, dynamic>?) ?? {};
    final parsedDate = DateTime.tryParse(data['date']?.toString() ?? '');
    final rawConf = (data['confidence'] as num?)?.toDouble() ?? 0.0;

    return AiParsedResult(
      intent: data['intent']?.toString() ?? 'transaction',
      action: json['action']?.toString() ?? 'clarify',
      status: json['status']?.toString() ?? 'needs_clarification',
      type: data['type']?.toString() ?? 'expense',
      amount: (data['amount'] as num?)?.round() ?? 0,
      accountCode: data['account_code']?.toString() ?? '1001',
      accountName: data['account_name']?.toString() ?? 'Kas Tunai',
      toAccountCode: data['to_account_code']?.toString(),
      toAccountName: data['to_account_name']?.toString(),
      categoryCode: data['category_code']?.toString(),
      categoryName: data['category_name']?.toString(),
      merchant: data['merchant']?.toString(),
      date: parsedDate ?? DateTime.now(),
      note: data['note']?.toString() ?? '',
      confidence: rawConf.clamp(0.0, 1.0),
      inputMethod: data['input_method']?.toString() ?? 'chat',
      clarificationMessage: data['clarification_message']?.toString(),
    );
  }
}

class AiParserService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<AiParsedResult> parseTransaction({
    String? text,
    File? imageFile,
  }) async {
    final body = <String, dynamic>{
      'today': DateTime.now().toIso8601String().substring(0, 10),
    };

    if (text != null && text.trim().isNotEmpty) {
      body['text'] = text.trim();
    }

    if (imageFile != null) {
      final bytes = await imageFile.readAsBytes();
      body['image_base64'] = base64Encode(bytes);
      body['image_mime_type'] = _detectMimeType(imageFile.path);
    }

    final response = await _client.functions.invoke(
      'parse-transaction',
      body: body,
    );

    if (response.status != 200) {
      throw Exception(
        'Edge Function error (${response.status}): ${response.data}',
      );
    }

    final raw = response.data;
    final Map<String, dynamic> decoded = raw is String
        ? jsonDecode(raw) as Map<String, dynamic>
        : Map<String, dynamic>.from(raw as Map);

    if (decoded['success'] != true) {
      throw Exception(decoded['error'] ?? 'Gagal mem-parsing transaksi.');
    }

    return AiParsedResult.fromJson(decoded);
  }

  String _detectMimeType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }
}
