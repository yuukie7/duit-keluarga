import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';

class ReceiptStorageService {
  static const String bucketName = 'receipts';
  static const int maxBytes = 5 * 1024 * 1024; // 5 MB

  final SupabaseClient _client = Supabase.instance.client;

  bool isStoragePath(String? value) {
    if (value == null || value.trim().isEmpty) return false;
    final trimmed = value.trim();
    return !trimmed.startsWith('http://') && !trimmed.startsWith('https://');
  }

  Future<String> uploadReceiptBytes({
    required Uint8List bytes,
    String fileName = 'struk.jpg',
  }) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw Exception('Belum login. Silakan login sebelum mengunggah struk.');
    }

    if (bytes.isEmpty) {
      throw Exception('File foto struk kosong.');
    }
    if (bytes.length > maxBytes) {
      throw Exception(
        'Ukuran foto struk melebihi 5 MB. Ambil ulang atau kompres gambar.',
      );
    }

    final familyIdRaw = await _client.rpc('get_my_family_id');
    final familyId = familyIdRaw?.toString() ?? '';
    if (familyId.isEmpty) {
      throw Exception('Data keluarga tidak ditemukan untuk akun ini.');
    }

    final meta = _detectFileMeta(fileName, bytes);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final objectPath =
        '$familyId/${user.id}/struk_$timestamp.${meta.extension}';

    await _client.storage.from(bucketName).uploadBinary(
          objectPath,
          bytes,
          fileOptions: FileOptions(
            contentType: meta.contentType,
            upsert: false,
          ),
        );

    return objectPath;
  }

  Future<String?> getSignedUrl(
    String? storedPathOrUrl, {
    int expiresInSeconds = 3600,
  }) async {
    if (storedPathOrUrl == null || storedPathOrUrl.trim().isEmpty) {
      return null;
    }
    final trimmed = storedPathOrUrl.trim();
    if (!isStoragePath(trimmed)) {
      return trimmed;
    }

    return _client.storage
        .from(bucketName)
        .createSignedUrl(trimmed, expiresInSeconds);
  }

  Future<void> deleteReceipt(String? storedPathOrUrl) async {
    if (!isStoragePath(storedPathOrUrl)) return;
    final path = storedPathOrUrl!.trim();
    await _client.storage.from(bucketName).remove([path]);
  }

  _ReceiptFileMeta _detectFileMeta(String fileName, Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return const _ReceiptFileMeta(
        extension: 'jpg',
        contentType: 'image/jpeg',
      );
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return const _ReceiptFileMeta(
        extension: 'png',
        contentType: 'image/png',
      );
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return const _ReceiptFileMeta(
        extension: 'webp',
        contentType: 'image/webp',
      );
    }

    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) {
      return const _ReceiptFileMeta(
        extension: 'png',
        contentType: 'image/png',
      );
    }
    if (lower.endsWith('.webp')) {
      return const _ReceiptFileMeta(
        extension: 'webp',
        contentType: 'image/webp',
      );
    }
    return const _ReceiptFileMeta(
      extension: 'jpg',
      contentType: 'image/jpeg',
    );
  }
}

class _ReceiptFileMeta {
  final String extension;
  final String contentType;

  const _ReceiptFileMeta({
    required this.extension,
    required this.contentType,
  });
}
