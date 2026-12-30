import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../../models/account_model.dart';
import '../../models/category_model.dart';
import '../../repositories/transaction_repository.dart';
import '../../services/ai_parser_service.dart';
import '../../theme/app_theme.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final AiParserService _aiService = AiParserService();
  final TransactionRepository _repo = TransactionRepository();
  final NumberFormat _currency = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  final List<_ChatMessage> _messages = [];
  List<AccountModel> _accounts = [];
  List<CategoryModel> _categories = [];
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    _messages.add(
      _ChatMessage(
        isUser: false,
        text:
            'Halo! Cukup ceritakan transaksimu atau foto struk belanja.\n\nContoh:\n• "beli kopi 25rb"\n• "bayar listrik 350rb"\n• "transfer 500rb BCA ke GoPay"',
        timestamp: DateTime.now(),
      ),
    );
    _loadReferenceData();
  }

  Future<void> _loadReferenceData() async {
    try {
      final results = await Future.wait([
        _repo.getAccountsWithBalances(),
        _repo.getCategories(),
      ]);
      if (!mounted) return;
      setState(() {
        _accounts = results[0] as List<AccountModel>;
        _categories = results[1] as List<CategoryModel>;
      });
    } catch (_) {
      // Tetap biarkan chat terbuka; data akan dicoba ulang saat menyimpan
    }
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 160,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        );
      }
    });
  }

  AccountModel? _findAccount({String? code, String? name}) {
    if (_accounts.isEmpty) return null;
    if (code != null && code.isNotEmpty) {
      for (final a in _accounts) {
        if (a.code == code) return a;
      }
    }
    if (name != null && name.isNotEmpty) {
      final lower = name.toLowerCase();
      for (final a in _accounts) {
        if (a.name.toLowerCase() == lower ||
            a.name.toLowerCase().contains(lower)) {
          return a;
        }
      }
    }
    return _accounts.first;
  }

  CategoryModel? _findCategory({
    required String type,
    String? code,
    String? name,
  }) {
    if (type == 'transfer' || _categories.isEmpty) return null;
    if (code != null && code.isNotEmpty) {
      for (final c in _categories) {
        if (c.code == code) return c;
      }
    }
    if (name != null && name.isNotEmpty) {
      final lower = name.toLowerCase();
      for (final c in _categories) {
        if (c.type == type &&
            (c.name.toLowerCase() == lower ||
                c.name.toLowerCase().contains(lower))) {
          return c;
        }
      }
    }
    for (final c in _categories) {
      if (c.type == type) return c;
    }
    return null;
  }

  Future<bool> _persistToSupabase(_ParsedTransaction parsed) async {
    if (_accounts.isEmpty || _categories.isEmpty) {
      await _loadReferenceData();
    }

    final fromAcc = _findAccount(code: parsed.accountCode, name: parsed.account);
    if (fromAcc == null) {
      throw Exception('Belum ada akun di database. Isi Saldo Awal dulu.');
    }

    String? toAccId;
    if (parsed.type == 'transfer') {
      final toAcc = _findAccount(
        code: parsed.toAccountCode,
        name: parsed.toAccount,
      );
      if (toAcc == null || toAcc.id == fromAcc.id) {
        throw Exception('Akun tujuan transfer harus berbeda dari akun asal.');
      }
      toAccId = toAcc.id;
    }

    final cat = _findCategory(
      type: parsed.type,
      code: parsed.categoryCode,
      name: parsed.category,
    );

    await _repo.addTransaction(
      type: parsed.type,
      amount: parsed.amount,
      accountId: fromAcc.id,
      toAccountId: toAccId,
      categoryId: cat?.id,
      merchant: parsed.merchant,
      note: parsed.note,
      transactionDate: parsed.date,
      inputMethod: parsed.inputMethod,
      confidence: parsed.confidence,
      status: 'confirmed',
    );
    return true;
  }

  Future<void> _sendTextMessage() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _isProcessing) return;

    _inputController.clear();
    setState(() {
      _messages.add(
        _ChatMessage(isUser: true, text: text, timestamp: DateTime.now()),
      );
      _isProcessing = true;
    });
    _scrollToBottom();

    await _callAiParser(text: text);
  }

  Future<void> _pickReceipt(ImageSource source) async {
    if (_isProcessing) return;

    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        imageQuality: 75,
        maxWidth: 1400,
      );
      if (file == null) return;

      final imageFile = File(file.path);
      setState(() {
        _messages.add(
          _ChatMessage(
            isUser: true,
            text: source == ImageSource.camera
                ? 'Foto struk dikirim'
                : 'Gambar struk dikirim',
            imageFile: imageFile,
            timestamp: DateTime.now(),
          ),
        );
        _isProcessing = true;
      });
      _scrollToBottom();

      await _callAiParser(imageFile: imageFile);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membuka kamera/galeri: $e')),
      );
    }
  }

  Future<void> _callAiParser({String? text, File? imageFile}) async {
    try {
      final result = await _aiService.parseTransaction(
        text: text,
        imageFile: imageFile,
      );

      if (!mounted) return;

      if (result.action == 'clarify') {
        setState(() {
          _isProcessing = false;
          _messages.add(
            _ChatMessage(
              isUser: false,
              text: result.clarificationMessage ??
                  'Bisa perjelas nominal atau jenis transaksinya? Contoh: "beli sayur 45rb".',
              timestamp: DateTime.now(),
            ),
          );
        });
        _scrollToBottom();
        return;
      }

      var parsed = _ParsedTransaction(
        type: result.type,
        amount: result.amount,
        categoryCode: result.categoryCode,
        category: result.categoryName ??
            (result.type == 'transfer' ? 'Transfer Antar Akun' : 'Lain-lain'),
        accountCode: result.accountCode,
        account: result.accountName,
        toAccountCode: result.toAccountCode,
        toAccount: result.toAccountName,
        merchant: result.merchant,
        note: result.note,
        date: result.date,
        confidence: result.confidence,
        inputMethod: result.inputMethod,
        isSaved: false,
      );

      bool saved = false;
      String? saveError;
      if (result.action == 'auto_save') {
        try {
          saved = await _persistToSupabase(parsed);
          parsed = parsed.copyWith(isSaved: saved);
        } catch (e) {
          saveError = e.toString();
        }
      }

      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _messages.add(
          _ChatMessage(
            isUser: false,
            text: saved
                ? 'Oke, transaksi langsung saya catat ke Supabase!'
                : (saveError != null
                    ? 'AI berhasil membaca transaksi, tapi gagal auto-save ($saveError). Silakan cek & tekan Simpan.'
                    : 'Cek dulu detail transaksi ini sebelum disimpan:'),
            parsed: parsed,
            timestamp: DateTime.now(),
          ),
        );
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _messages.add(
          _ChatMessage(
            isUser: false,
            text:
                'Maaf, gagal terhubung ke AI DuitKeluarga.\nPastikan koneksi internet aktif dan GEMINI_API_KEY di Supabase valid.\n\nDetail: $e',
            timestamp: DateTime.now(),
          ),
        );
      });
      _scrollToBottom();
    }
  }

  void _showImageSourceSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFE6F4EA),
                  child: Icon(Icons.camera_alt_rounded, color: AppTheme.primary),
                ),
                title: const Text('Foto Struk dengan Kamera'),
                subtitle: const Text('AI akan membaca merchant & total otomatis'),
                onTap: () {
                  Navigator.pop(context);
                  _pickReceipt(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFE8F0FE),
                  child: Icon(Icons.photo_library_rounded,
                      color: AppTheme.transferColor),
                ),
                title: const Text('Pilih dari Galeri'),
                subtitle: const Text('Upload foto struk atau bukti transfer'),
                onTap: () {
                  Navigator.pop(context);
                  _pickReceipt(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmTransaction(int index) async {
    final msg = _messages[index];
    if (msg.parsed == null || msg.parsed!.isSaving || msg.parsed!.isSaved) {
      return;
    }

    setState(() {
      _messages[index] = msg.copyWith(
        parsed: msg.parsed!.copyWith(isSaving: true),
      );
    });

    try {
      await _persistToSupabase(msg.parsed!);
      if (!mounted) return;
      setState(() {
        _messages[index] = msg.copyWith(
          parsed: msg.parsed!.copyWith(isSaved: true, isSaving: false),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Transaksi berhasil disimpan ke Supabase!'),
          backgroundColor: AppTheme.primary,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages[index] = msg.copyWith(
          parsed: msg.parsed!.copyWith(isSaving: false),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal menyimpan transaksi: $e'),
          backgroundColor: AppTheme.expenseColor,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Asisten DuitKeluarga'),
            Text(
              'Online • Powered by Gemini AI',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: AppTheme.primary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _showImageSourceSheet,
            icon: const Icon(Icons.document_scanner_rounded),
            tooltip: 'Scan Struk',
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              itemCount: _messages.length + (_isProcessing ? 1 : 0),
              itemBuilder: (context, index) {
                if (_isProcessing && index == _messages.length) {
                  return const _TypingBubble();
                }
                final msg = _messages[index];
                return _buildMessageItem(msg, index);
              },
            ),
          ),
          _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildMessageItem(_ChatMessage msg, int index) {
    final align = msg.isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final bubbleColor = msg.isUser ? AppTheme.primary : Colors.white;
    final textColor = msg.isUser ? Colors.white : AppTheme.textPrimary;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: align,
        children: [
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.80,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(16),
                topRight: const Radius.circular(16),
                bottomLeft: Radius.circular(msg.isUser ? 16 : 4),
                bottomRight: Radius.circular(msg.isUser ? 4 : 16),
              ),
              border: msg.isUser
                  ? null
                  : Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (msg.imageFile != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.file(
                      msg.imageFile!,
                      height: 180,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  msg.text,
                  style: TextStyle(color: textColor, fontSize: 14, height: 1.35),
                ),
              ],
            ),
          ),
          if (msg.parsed != null) ...[
            const SizedBox(height: 8),
            _ConfirmationCard(
              parsed: msg.parsed!,
              formattedAmount: _currency.format(msg.parsed!.amount),
              onSave: () => _confirmTransaction(index),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: _showImageSourceSheet,
              icon: const Icon(Icons.camera_alt_rounded,
                  color: AppTheme.primary),
              tooltip: 'Foto Struk',
            ),
            Expanded(
              child: TextField(
                controller: _inputController,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendTextMessage(),
                decoration: InputDecoration(
                  hintText: 'Ketik "beli kopi 25rb"...',
                  filled: true,
                  fillColor: AppTheme.background,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _sendTextMessage,
              style: IconButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.primary,
              ),
            ),
            SizedBox(width: 10),
            Text(
              'Gemini AI sedang menganalisis...',
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfirmationCard extends StatelessWidget {
  final _ParsedTransaction parsed;
  final String formattedAmount;
  final VoidCallback onSave;

  const _ConfirmationCard({
    required this.parsed,
    required this.formattedAmount,
    required this.onSave,
  });

  Color get _typeColor {
    if (parsed.type == 'income') return AppTheme.incomeColor;
    if (parsed.type == 'transfer') return AppTheme.transferColor;
    return AppTheme.expenseColor;
  }

  String get _typeLabel {
    if (parsed.type == 'income') return 'Pemasukan';
    if (parsed.type == 'transfer') return 'Transfer';
    return 'Pengeluaran';
  }

  @override
  Widget build(BuildContext context) {
    final accountText = parsed.type == 'transfer' && parsed.toAccount != null
        ? '${parsed.account} → ${parsed.toAccount}'
        : parsed.account;

    return Container(
      width: MediaQuery.of(context).size.width * 0.84,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: parsed.isSaved
              ? AppTheme.primary.withValues(alpha: 0.45)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _typeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _typeLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _typeColor,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                'AI ${(parsed.confidence * 100).round()}%',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            formattedAmount,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: _typeColor,
            ),
          ),
          const SizedBox(height: 8),
          _DetailRow(label: 'Kategori', value: parsed.category),
          _DetailRow(label: 'Akun', value: accountText),
          if (parsed.merchant != null && parsed.merchant!.isNotEmpty)
            _DetailRow(label: 'Merchant', value: parsed.merchant!),
          _DetailRow(
            label: 'Tanggal',
            value: DateFormat('d MMM yyyy', 'id_ID').format(parsed.date),
          ),
          const SizedBox(height: 12),
          if (parsed.isSaved)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle_rounded,
                      size: 18, color: AppTheme.primary),
                  SizedBox(width: 6),
                  Text(
                    'Tersimpan di Buku Kas Keluarga',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primary,
                    ),
                  ),
                ],
              ),
            )
          else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: parsed.isSaving ? null : onSave,
                icon: parsed.isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_rounded, size: 18),
                label: Text(parsed.isSaving ? 'Menyimpan...' : 'Simpan'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatMessage {
  final bool isUser;
  final String text;
  final File? imageFile;
  final _ParsedTransaction? parsed;
  final DateTime timestamp;

  const _ChatMessage({
    required this.isUser,
    required this.text,
    this.imageFile,
    this.parsed,
    required this.timestamp,
  });

  _ChatMessage copyWith({_ParsedTransaction? parsed}) {
    return _ChatMessage(
      isUser: isUser,
      text: text,
      imageFile: imageFile,
      parsed: parsed ?? this.parsed,
      timestamp: timestamp,
    );
  }
}

class _ParsedTransaction {
  final String type;
  final int amount;
  final String? categoryCode;
  final String category;
  final String accountCode;
  final String account;
  final String? toAccountCode;
  final String? toAccount;
  final String? merchant;
  final String note;
  final DateTime date;
  final double confidence;
  final String inputMethod;
  final bool isSaved;
  final bool isSaving;

  const _ParsedTransaction({
    required this.type,
    required this.amount,
    this.categoryCode,
    required this.category,
    required this.accountCode,
    required this.account,
    this.toAccountCode,
    this.toAccount,
    this.merchant,
    required this.note,
    required this.date,
    required this.confidence,
    required this.inputMethod,
    this.isSaved = false,
    this.isSaving = false,
  });

  _ParsedTransaction copyWith({bool? isSaved, bool? isSaving}) {
    return _ParsedTransaction(
      type: type,
      amount: amount,
      categoryCode: categoryCode,
      category: category,
      accountCode: accountCode,
      account: account,
      toAccountCode: toAccountCode,
      toAccount: toAccount,
      merchant: merchant,
      note: note,
      date: date,
      confidence: confidence,
      inputMethod: inputMethod,
      isSaved: isSaved ?? this.isSaved,
      isSaving: isSaving ?? this.isSaving,
    );
  }
}




