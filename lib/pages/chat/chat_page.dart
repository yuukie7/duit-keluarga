import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../models/account_model.dart';
import '../../models/category_model.dart';
import '../../models/transaction_model.dart';
import '../../repositories/transaction_repository.dart';
import '../../services/ai_parser_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/edit_transaction_sheet.dart';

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
        text: 'Halo! Cukup ceritakan transaksimu atau foto struk belanja.\n\nContoh:\n• "beli kopi 25rb"\n• "bayar listrik 350rb"\n• "transfer 500rb BCA ke GoPay"',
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
      // Tetap biarkan chat terbuka; data akan dicoba ulang saat menyimpan/ubah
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

  AccountModel? _findAccount({
    String? id,
    String? code,
    String? name,
    bool fallbackToFirst = true,
  }) {
    if (_accounts.isEmpty) return null;
    if (id != null && id.isNotEmpty) {
      for (final a in _accounts) {
        if (a.id == id) return a;
      }
    }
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
    return fallbackToFirst ? _accounts.first : null;
  }

  CategoryModel? _findCategory({
    required String type,
    String? id,
    String? code,
    String? name,
  }) {
    if (type == 'transfer' || _categories.isEmpty) return null;
    if (id != null && id.isNotEmpty) {
      for (final c in _categories) {
        if (c.id == id && c.type == type) return c;
      }
    }
    if (code != null && code.isNotEmpty) {
      for (final c in _categories) {
        if (c.code == code && c.type == type) return c;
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

  Future<_PersistResult> _persistToSupabase(_ParsedTransaction parsed) async {
    if (_accounts.isEmpty || _categories.isEmpty) {
      await _loadReferenceData();
    }

    final fromAcc = _findAccount(
      id: parsed.accountId,
      code: parsed.accountCode,
      name: parsed.account,
    );
    if (fromAcc == null) {
      throw Exception('Belum ada akun di database. Isi Saldo Awal dulu.');
    }

    String? toAccId;
    if (parsed.type == 'transfer') {
      final toAcc = _findAccount(
        id: parsed.toAccountId,
        code: parsed.toAccountCode,
        name: parsed.toAccount,
        fallbackToFirst: false,
      );
      if (toAcc == null || toAcc.id == fromAcc.id) {
        throw Exception(
          'Pilih akun tujuan transfer yang valid dan berbeda lewat tombol Ubah.',
        );
      }
      toAccId = toAcc.id;
    }

    final cat = _findCategory(
      type: parsed.type,
      id: parsed.categoryId,
      code: parsed.categoryCode,
      name: parsed.category,
    );

    final savedTx = await _repo.addTransaction(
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

    String? attachedPath;
    String? receiptError;
    if (parsed.receiptFile != null) {
      try {
        final bytes = await parsed.receiptFile!.readAsBytes();
        final fileName = parsed.receiptFile!.path
            .split(Platform.pathSeparator)
            .last;
        attachedPath = await _repo.uploadReceiptAndAttach(
          transactionId: savedTx.id,
          bytes: bytes,
          fileName: fileName,
        );
      } catch (e) {
        receiptError = e.toString();
      }
    }

    return _PersistResult(
      transaction: savedTx,
      attachmentUrl: attachedPath,
      receiptError: receiptError,
    );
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

      if (result.intent == 'query' || result.action == 'clarify') {
        setState(() {
          _isProcessing = false;
          _messages.add(
            _ChatMessage(
              isUser: false,
              text: result.clarificationMessage ?? 'Bisa perjelas nominal atau jenis transaksinya? Contoh: "beli sayur 45rb".',
              timestamp: DateTime.now(),
            ),
          );
        });
        _scrollToBottom();
        return;
      }

      final fromAcc = _findAccount(
        code: result.accountCode,
        name: result.accountName,
      );
      final toAcc = result.type == 'transfer'
          ? _findAccount(
              code: result.toAccountCode,
              name: result.toAccountName,
              fallbackToFirst: false,
            )
          : null;
      final cat = _findCategory(
        type: result.type,
        code: result.categoryCode,
        name: result.categoryName,
      );

      var parsed = _ParsedTransaction(
        type: result.type,
        amount: result.amount,
        accountId: fromAcc?.id,
        accountCode: fromAcc?.code ?? result.accountCode,
        account: fromAcc?.name ?? result.accountName,
        toAccountId: toAcc?.id,
        toAccountCode: toAcc?.code ?? result.toAccountCode,
        toAccount: toAcc?.name ?? result.toAccountName,
        categoryId: cat?.id,
        categoryCode: cat?.code ?? result.categoryCode,
        category: result.type == 'transfer'
            ? 'Transfer Antar Akun'
            : (cat?.name ?? result.categoryName ?? 'Lain-lain'),
        merchant: result.merchant,
        note: result.note,
        date: result.date,
        confidence: result.confidence,
        inputMethod: result.inputMethod,
        receiptFile: imageFile,
      );

      bool saved = false;
      String? saveError;
      String? receiptWarning;
      if (result.action == 'auto_save') {
        try {
          final persisted = await _persistToSupabase(parsed);
          saved = true;
          receiptWarning = persisted.receiptError;
          parsed = parsed.copyWith(
            isSaved: true,
            savedTransactionId: persisted.transaction.id,
            attachmentUrl: persisted.attachmentUrl,
            receiptUploadError: persisted.receiptError,
            clearReceiptError: persisted.receiptError == null,
          );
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
                ? (receiptWarning == null
                      ? (parsed.attachmentUrl != null
                            ? 'Oke, transaksi dan foto struk langsung saya simpan ke Buku Kas Keluarga!'
                            : 'Oke, transaksi langsung saya catat ke Buku Kas Keluarga!')
                      : 'Transaksi sudah dicatat, tapi foto struk gagal diunggah. Tekan "Coba Upload Struk" pada kartu di bawah.')
                : (saveError != null
                      ? 'AI berhasil membaca transaksi, tapi gagal auto-save ($saveError). Silakan klik Ubah atau Simpan.'
                      : (result.clarificationMessage ??
                            'Cek dulu detail transaksi ini sebelum disimpan:')),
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
                'Maaf, gagal terhubung ke AI Duit Keluarga.\nPastikan koneksi internet aktif dan GEMINI_API_KEY di Supabase valid.\n\nDetail: $e',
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
                  child: Icon(
                    Icons.camera_alt_rounded,
                    color: AppTheme.primary,
                  ),
                ),
                title: const Text('Foto Struk dengan Kamera'),
                subtitle: const Text(
                  'AI akan membaca merchant & total otomatis',
                ),
                onTap: () {
                  Navigator.pop(context);
                  _pickReceipt(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFE8F0FE),
                  child: Icon(
                    Icons.photo_library_rounded,
                    color: AppTheme.transferColor,
                  ),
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

  Future<void> _editTransaction(int index) async {
    final current = _messages[index].parsed;
    if (current == null || current.isSaving || current.isCancelled) {
      return;
    }

    if (_accounts.isEmpty || _categories.isEmpty) {
      await _loadReferenceData();
    }
    if (!mounted) return;
    if (_accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Belum ada akun di database. Isi Saldo Awal dulu.'),
        ),
      );
      return;
    }

    final initialFrom = _findAccount(
      id: current.accountId,
      code: current.accountCode,
      name: current.account,
    );
    final initialTo = current.type == 'transfer'
        ? _findAccount(
            id: current.toAccountId,
            code: current.toAccountCode,
            name: current.toAccount,
            fallbackToFirst: false,
          )
        : null;
    final initialCat = _findCategory(
      type: current.type,
      id: current.categoryId,
      code: current.categoryCode,
      name: current.category,
    );

    final isEditingSaved =
        current.isSaved && (current.savedTransactionId?.isNotEmpty ?? false);

    final edited = await showEditTransactionSheet(
      context,
      initial: EditableTransactionDraft(
        type: current.type,
        amount: current.amount,
        accountId: initialFrom?.id,
        toAccountId: initialTo?.id,
        categoryId: initialCat?.id,
        date: current.date,
        merchant: current.merchant,
        note: current.note,
      ),
      accounts: _accounts,
      categories: _categories,
      title: isEditingSaved ? 'Ubah Transaksi' : 'Ubah Draft Transaksi',
      submitLabel: isEditingSaved ? 'Simpan Perubahan' : 'Terapkan Perubahan',
    );

    if (edited == null || !mounted) return;

    final newFrom = _findAccount(id: edited.accountId);
    final newTo = edited.type == 'transfer'
        ? _findAccount(id: edited.toAccountId, fallbackToFirst: false)
        : null;
    final newCat = edited.type == 'transfer'
        ? null
        : _findCategory(type: edited.type, id: edited.categoryId);

    if (newFrom == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Akun sumber tidak valid.'),
        ),
      );
      return;
    }
    if (edited.type == 'transfer' &&
        (newTo == null || newTo.id == newFrom.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Pilih akun tujuan yang berbeda untuk transfer.'),
        ),
      );
      return;
    }

    if (isEditingSaved) {
      setState(() {
        _messages[index] = _messages[index].copyWith(
          parsed: (_messages[index].parsed ?? current).copyWith(isSaving: true),
        );
      });

      try {
        await _repo.updateTransaction(
          id: current.savedTransactionId!,
          type: edited.type,
          amount: edited.amount,
          accountId: newFrom.id,
          toAccountId: edited.type == 'transfer' ? newTo?.id : null,
          categoryId: edited.type == 'transfer' ? null : newCat?.id,
          transactionDate: edited.date,
          merchant: edited.merchant,
          note: edited.note,
        );
        if (!mounted) return;
        setState(() {
          _messages[index] = _messages[index].copyWith(
            parsed: _ParsedTransaction(
              type: edited.type,
              amount: edited.amount,
              accountId: newFrom.id,
              accountCode: newFrom.code,
              account: newFrom.name,
              toAccountId: edited.type == 'transfer' ? newTo?.id : null,
              toAccountCode: edited.type == 'transfer' ? newTo?.code : null,
              toAccount: edited.type == 'transfer' ? newTo?.name : null,
              categoryId: edited.type == 'transfer' ? null : newCat?.id,
              categoryCode: edited.type == 'transfer' ? null : newCat?.code,
              category: edited.type == 'transfer'
                  ? 'Transfer Antar Akun'
                  : (newCat?.name ?? 'Lain-lain'),
              merchant: edited.merchant,
              note: edited.note ?? '',
              date: edited.date,
              confidence: current.confidence,
              inputMethod: current.inputMethod,
              receiptFile: current.receiptFile,
              savedTransactionId: current.savedTransactionId,
              attachmentUrl: current.attachmentUrl,
              receiptUploadError: current.receiptUploadError,
              isSaved: true,
              isSaving: false,
            ),
          );
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppTheme.primary,
            content: Text('Perubahan transaksi berhasil disimpan!'),
          ),
        );
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _messages[index] = _messages[index].copyWith(
            parsed: (_messages[index].parsed ?? current).copyWith(
              isSaving: false,
            ),
          );
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.expenseColor,
            content: Text('Gagal memperbarui transaksi: $e'),
          ),
        );
      }
      return;
    }

    setState(() {
      _messages[index] = _messages[index].copyWith(
        parsed: _ParsedTransaction(
          type: edited.type,
          amount: edited.amount,
          accountId: newFrom.id,
          accountCode: newFrom.code,
          account: newFrom.name,
          toAccountId: edited.type == 'transfer' ? newTo?.id : null,
          toAccountCode: edited.type == 'transfer' ? newTo?.code : null,
          toAccount: edited.type == 'transfer' ? newTo?.name : null,
          categoryId: edited.type == 'transfer' ? null : newCat?.id,
          categoryCode: edited.type == 'transfer' ? null : newCat?.code,
          category: edited.type == 'transfer'
              ? 'Transfer Antar Akun'
              : (newCat?.name ?? 'Lain-lain'),
          merchant: edited.merchant,
          note: edited.note ?? '',
          date: edited.date,
          confidence: current.confidence,
          inputMethod: current.inputMethod,
          receiptFile: current.receiptFile,
        ),
      );
    });
  }

  Future<void> _retryUploadReceipt(int index) async {
    final current = _messages[index].parsed;
    if (current == null ||
        !current.isSaved ||
        current.savedTransactionId == null ||
        current.receiptFile == null ||
        current.attachmentUrl != null ||
        current.isUploadingReceipt) {
      return;
    }

    setState(() {
      _messages[index] = _messages[index].copyWith(
        parsed: current.copyWith(isUploadingReceipt: true),
      );
    });

    try {
      final bytes = await current.receiptFile!.readAsBytes();
      final fileName = current.receiptFile!.path
          .split(Platform.pathSeparator)
          .last;
      final path = await _repo.uploadReceiptAndAttach(
        transactionId: current.savedTransactionId!,
        bytes: bytes,
        fileName: fileName,
      );
      if (!mounted) return;
      setState(() {
        final latest = _messages[index].parsed ?? current;
        _messages[index] = _messages[index].copyWith(
          parsed: latest.copyWith(
            attachmentUrl: path,
            isUploadingReceipt: false,
            clearReceiptError: true,
          ),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.primary,
          content: Text('Foto struk berhasil diunggah ke penyimpanan privat!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final latest = _messages[index].parsed ?? current;
        _messages[index] = _messages[index].copyWith(
          parsed: latest.copyWith(
            isUploadingReceipt: false,
            receiptUploadError: e.toString(),
          ),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Upload struk masih gagal: $e'),
        ),
      );
    }
  }

  void _cancelPendingTransaction(int index) {
    final current = _messages[index].parsed;
    if (current == null ||
        current.isSaved ||
        current.isSaving ||
        current.isCancelled) {
      return;
    }
    setState(() {
      _messages[index] = _messages[index].copyWith(
        parsed: current.copyWith(isCancelled: true),
      );
    });
  }

  Future<void> _confirmTransaction(int index) async {
    final current = _messages[index].parsed;
    if (current == null ||
        current.isSaving ||
        current.isSaved ||
        current.isCancelled) {
      return;
    }

    setState(() {
      _messages[index] = _messages[index].copyWith(
        parsed: current.copyWith(isSaving: true),
      );
    });

    try {
      final persisted = await _persistToSupabase(current);
      if (!mounted) return;
      setState(() {
        _messages[index] = _messages[index].copyWith(
          parsed: current.copyWith(
            isSaved: true,
            isSaving: false,
            savedTransactionId: persisted.transaction.id,
            attachmentUrl: persisted.attachmentUrl,
            receiptUploadError: persisted.receiptError,
            clearReceiptError: persisted.receiptError == null,
          ),
        );
      });

      if (persisted.receiptError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFD97706),
            content: Text(
              'Transaksi tersimpan, tapi foto struk gagal diunggah: ${persisted.receiptError}',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.primary,
            content: Text(
              persisted.attachmentUrl != null
                  ? 'Transaksi dan foto struk berhasil disimpan!'
                  : 'Transaksi berhasil disimpan ke Supabase!',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages[index] = _messages[index].copyWith(
          parsed: current.copyWith(isSaving: false),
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

  Future<void> _deleteSavedTransaction(int index) async {
    final current = _messages[index].parsed;
    final txId = current?.savedTransactionId;
    if (current == null || !current.isSaved || txId == null || txId.isEmpty) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Hapus transaksi?'),
        content: const Text(
          'Transaksi (dan lampiran struknya jika ada) akan dihapus dari Buku Kas Keluarga.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.expenseColor,
              foregroundColor: Colors.white,
            ),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await _repo.deleteTransaction(txId);
      if (current.attachmentUrl != null && current.attachmentUrl!.isNotEmpty) {
        try {
          await _repo.deleteReceiptFile(current.attachmentUrl);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        final latest = _messages[index].parsed ?? current;
        _messages[index] = _messages[index].copyWith(
          parsed: latest.copyWith(
            isSaved: false,
            isCancelled: true,
            clearSavedId: true,
            clearAttachmentUrl: true,
            clearReceiptError: true,
          ),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Transaksi berhasil dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Gagal menghapus transaksi: $e'),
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
            Text('Asisten Duit Keluarga'),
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
    final align = msg.isUser
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start;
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
                  style: TextStyle(
                    color: textColor,
                    fontSize: 14,
                    height: 1.35,
                  ),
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
              onEdit: () => _editTransaction(index),
              onRetryUpload: () => _retryUploadReceipt(index),
              onCancel: () => _cancelPendingTransaction(index),
              onDelete: () => _deleteSavedTransaction(index),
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
              icon: const Icon(
                Icons.camera_alt_rounded,
                color: AppTheme.primary,
              ),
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
  final VoidCallback onEdit;
  final VoidCallback onRetryUpload;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  const _ConfirmationCard({
    required this.parsed,
    required this.formattedAmount,
    required this.onSave,
    required this.onEdit,
    required this.onRetryUpload,
    required this.onCancel,
    required this.onDelete,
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

  Color get _confidenceColor {
    if (parsed.confidence >= 0.85) return AppTheme.primary;
    if (parsed.confidence >= 0.60) return const Color(0xFFD97706);
    return AppTheme.expenseColor;
  }

  String get _confidenceLabel {
    final pct = (parsed.confidence * 100).round();
    if (parsed.confidence >= 0.85) return 'AI $pct%';
    if (parsed.confidence >= 0.60) return 'Perlu Cek • $pct%';
    return 'Rendah • $pct%';
  }

  Widget? _buildReceiptStatus() {
    if (parsed.attachmentUrl != null && parsed.attachmentUrl!.isNotEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Row(
          children: [
            Icon(Icons.verified_rounded, size: 14, color: AppTheme.primary),
            SizedBox(width: 5),
            Expanded(
              child: Text(
                'Struk tersimpan di penyimpanan privat',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.primary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (parsed.isUploadingReceipt) {
      return const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Row(
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.primary,
              ),
            ),
            SizedBox(width: 6),
            Text(
              'Mengunggah foto struk...',
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }

    if (parsed.isSaved &&
        parsed.receiptFile != null &&
        parsed.receiptUploadError != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 14,
                  color: Color(0xFFD97706),
                ),
                SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'Foto struk belum terunggah',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFD97706),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: onRetryUpload,
              icon: const Icon(Icons.cloud_upload_outlined, size: 16),
              label: const Text('Coba Upload Struk'),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFD97706),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      );
    }

    if (!parsed.isSaved && !parsed.isCancelled && parsed.receiptFile != null) {
      return const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Row(
          children: [
            Icon(
              Icons.receipt_long_rounded,
              size: 14,
              color: AppTheme.textSecondary,
            ),
            SizedBox(width: 5),
            Expanded(
              child: Text(
                'Foto struk akan diunggah otomatis saat disimpan',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    return null;
  }

  @override
  Widget build(BuildContext context) {
    final accountText = parsed.type == 'transfer'
        ? '${parsed.account} → ${parsed.toAccount ?? '(pilih tujuan)'}'
        : parsed.account;
    final receiptStatus = _buildReceiptStatus();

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
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _confidenceColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _confidenceLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: _confidenceColor,
                  ),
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
              color: parsed.isCancelled ? AppTheme.textSecondary : _typeColor,
              decoration: parsed.isCancelled
                  ? TextDecoration.lineThrough
                  : TextDecoration.none,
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
          if (parsed.note.isNotEmpty)
            _DetailRow(label: 'Catatan', value: parsed.note),
          if (receiptStatus != null) receiptStatus,
          const SizedBox(height: 12),
          if (parsed.isCancelled)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Center(
                child: Text(
                  'Dibatalkan / Dihapus',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            )
          else if (parsed.isSaved)
            Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 17,
                        color: AppTheme.primary,
                      ),
                      SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Tersimpan di Buku Kas Keluarga',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (parsed.savedTransactionId != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: parsed.isSaving ? null : onEdit,
                          icon: const Icon(Icons.edit_rounded, size: 16),
                          label: const Text('Ubah'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: parsed.isSaving ? null : onDelete,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 16,
                          ),
                          label: const Text('Hapus'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.expenseColor,
                            side: const BorderSide(
                              color: AppTheme.expenseColor,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 9),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            )
          else
            Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: parsed.isSaving ? null : onEdit,
                        icon: const Icon(Icons.edit_rounded, size: 17),
                        label: const Text('Ubah'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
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
                        label: Text(
                          parsed.isSaving ? 'Menyimpan...' : 'Simpan',
                        ),
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                      ),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: parsed.isSaving ? null : onCancel,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.textSecondary,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Batalkan'),
                  ),
                ),
              ],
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
        crossAxisAlignment: CrossAxisAlignment.start,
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

class _PersistResult {
  final TransactionModel transaction;
  final String? attachmentUrl;
  final String? receiptError;

  const _PersistResult({
    required this.transaction,
    this.attachmentUrl,
    this.receiptError,
  });
}

class _ParsedTransaction {
  final String type;
  final int amount;
  final String? accountId;
  final String accountCode;
  final String account;
  final String? toAccountId;
  final String? toAccountCode;
  final String? toAccount;
  final String? categoryId;
  final String? categoryCode;
  final String category;
  final String? merchant;
  final String note;
  final DateTime date;
  final double confidence;
  final String inputMethod;
  final File? receiptFile;
  final String? savedTransactionId;
  final String? attachmentUrl;
  final String? receiptUploadError;
  final bool isUploadingReceipt;
  final bool isSaved;
  final bool isSaving;
  final bool isCancelled;

  const _ParsedTransaction({
    required this.type,
    required this.amount,
    this.accountId,
    required this.accountCode,
    required this.account,
    this.toAccountId,
    this.toAccountCode,
    this.toAccount,
    this.categoryId,
    this.categoryCode,
    required this.category,
    this.merchant,
    required this.note,
    required this.date,
    required this.confidence,
    required this.inputMethod,
    this.receiptFile,
    this.savedTransactionId,
    this.attachmentUrl,
    this.receiptUploadError,
    this.isUploadingReceipt = false,
    this.isSaved = false,
    this.isSaving = false,
    this.isCancelled = false,
  });

  _ParsedTransaction copyWith({
    String? savedTransactionId,
    bool clearSavedId = false,
    String? attachmentUrl,
    bool clearAttachmentUrl = false,
    String? receiptUploadError,
    bool clearReceiptError = false,
    bool? isUploadingReceipt,
    bool? isSaved,
    bool? isSaving,
    bool? isCancelled,
  }) {
    return _ParsedTransaction(
      type: type,
      amount: amount,
      accountId: accountId,
      accountCode: accountCode,
      account: account,
      toAccountId: toAccountId,
      toAccountCode: toAccountCode,
      toAccount: toAccount,
      categoryId: categoryId,
      categoryCode: categoryCode,
      category: category,
      merchant: merchant,
      note: note,
      date: date,
      confidence: confidence,
      inputMethod: inputMethod,
      receiptFile: receiptFile,
      savedTransactionId: clearSavedId
          ? null
          : (savedTransactionId ?? this.savedTransactionId),
      attachmentUrl: clearAttachmentUrl
          ? null
          : (attachmentUrl ?? this.attachmentUrl),
      receiptUploadError: clearReceiptError
          ? null
          : (receiptUploadError ?? this.receiptUploadError),
      isUploadingReceipt: isUploadingReceipt ?? this.isUploadingReceipt,
      isSaved: isSaved ?? this.isSaved,
      isSaving: isSaving ?? this.isSaving,
      isCancelled: isCancelled ?? this.isCancelled,
    );
  }
}
