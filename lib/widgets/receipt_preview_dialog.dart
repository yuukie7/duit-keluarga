import 'package:flutter/material.dart';
import '../services/receipt_storage_service.dart';
import '../theme/app_theme.dart';

Future<void> showReceiptPreviewDialog(
  BuildContext context, {
  required String attachmentUrl,
  String title = 'Bukti Struk',
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ReceiptPreviewDialog(
      attachmentUrl: attachmentUrl,
      title: title,
    ),
  );
}

class _ReceiptPreviewDialog extends StatefulWidget {
  final String attachmentUrl;
  final String title;

  const _ReceiptPreviewDialog({
    required this.attachmentUrl,
    required this.title,
  });

  @override
  State<_ReceiptPreviewDialog> createState() => _ReceiptPreviewDialogState();
}

class _ReceiptPreviewDialogState extends State<_ReceiptPreviewDialog> {
  final ReceiptStorageService _storage = ReceiptStorageService();
  late final Future<String?> _signedUrlFuture;

  @override
  void initState() {
    super.initState();
    _signedUrlFuture = _storage.getSignedUrl(widget.attachmentUrl);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: AppTheme.surfaceDark,
            child: Row(
              children: [
                const Icon(
                  Icons.receipt_long_rounded,
                  color: Colors.white,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  tooltip: 'Tutup',
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.72,
              minHeight: 220,
            ),
            child: Container(
              width: double.infinity,
              color: const Color(0xFFF1F5F9),
              child: FutureBuilder<String?>(
                future: _signedUrlFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: CircularProgressIndicator(color: AppTheme.primary),
                    );
                  }
                  if (snapshot.hasError || snapshot.data == null) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.broken_image_outlined,
                            size: 40,
                            color: AppTheme.expenseColor,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Gagal memuat foto struk: ${snapshot.error ?? "File tidak ditemukan"}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  return InteractiveViewer(
                    minScale: 1,
                    maxScale: 4,
                    child: Image.network(
                      snapshot.data!,
                      fit: BoxFit.contain,
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return const Center(
                          child: CircularProgressIndicator(
                            color: AppTheme.primary,
                          ),
                        );
                      },
                      errorBuilder: (_, _, _) => const Center(
                        child: Text(
                          'Gambar struk tidak dapat ditampilkan.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
