import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/models.dart';

void main() {
  group('Note.pdfSha256 contract', () {
    test('normalizes whitespace and uppercase hex from /api/notes metadata', () {
      final n = Note({
        'id': 7,
        'title': 'Atomic Structure',
        'has_pdf': true,
        'pdf_sha256': '  AABBCCDD11223344  ',
      });
      expect(n.hasPdf, isTrue);
      expect(n.pdfSha256, 'aabbccdd11223344');
    });

    test('returns empty string when pdf_sha256 is absent or null', () {
      expect(Note({'id': 1, 'has_pdf': true}).pdfSha256, '');
      expect(Note({'id': 2, 'has_pdf': true, 'pdf_sha256': null}).pdfSha256, '');
    });

    test('matches SHA-256 digest of PDF bytes and detects stale bytes', () {
      final v1 = utf8.encode('%PDF-1.4\nold content\n%%EOF');
      final v2 = utf8.encode('%PDF-1.4\nnew content\n%%EOF');
      final shaV2 = sha256.convert(v2).toString();
      final note = Note({'id': 9, 'has_pdf': true, 'pdf_sha256': shaV2});

      expect(sha256.convert(v1).toString() == note.pdfSha256, isFalse);
      expect(sha256.convert(v2).toString() == note.pdfSha256, isTrue);
    });
  });
}
