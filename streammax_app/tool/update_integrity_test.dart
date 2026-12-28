// Plain-Dart checks for update_integrity_logic (finding 48).
// Run with: dart run tool/update_integrity_test.dart
import '../lib/services/update_integrity_logic.dart';

void check(bool actual, bool expected, String label) {
  if (actual != expected) {
    throw StateError('FAIL $label: got $actual, want $expected');
  }
}

void main() {
  // Status: only a full 200 is acceptable; 206 is partial content
  // and no Range header was ever sent.
  check(isAcceptableUpdateStatus(200), true, '200 ok');
  check(isAcceptableUpdateStatus(206), false, '206 rejected');
  check(isAcceptableUpdateStatus(404), false, '404 rejected');

  // Exact expected size wins over everything.
  check(
      updateSizeAcceptable(
          receivedBytes: 100, totalBytes: 0, expectedBytes: 100),
      true,
      'exact bytes match');
  check(
      updateSizeAcceptable(
          receivedBytes: 99, totalBytes: 99, expectedBytes: 100),
      false,
      'exact bytes mismatch');
  // Content-Length must match.
  check(updateSizeAcceptable(receivedBytes: 100, totalBytes: 100), true,
      'content-length match');
  check(updateSizeAcceptable(receivedBytes: 90, totalBytes: 100), false,
      'content-length short');
  // Chunked (no total): 90% of file_size_mb floor. 56.1 MB floor is
  // about 52.9 MB in bytes; a half download must fail, the real
  // 56.3 MB APK must pass.
  check(
      updateSizeAcceptable(
          receivedBytes: 30 * 1024 * 1024, totalBytes: 0, fileSizeMb: 56.1),
      false,
      'chunked truncated');
  check(
      updateSizeAcceptable(
          receivedBytes: 59000000, totalBytes: 0, fileSizeMb: 56.1),
      true,
      'chunked full');
  check(updateSizeAcceptable(receivedBytes: 0, totalBytes: 0), false,
      'empty rejected');
  check(updateSizeAcceptable(receivedBytes: 123, totalBytes: 0), true,
      'no size info passes size check');

  // ZIP structure: minimal fake APK = local header + EOCD record.
  final eocd = List<int>.filled(22, 0);
  eocd[0] = 0x50;
  eocd[1] = 0x4B;
  eocd[2] = 0x05;
  eocd[3] = 0x06;
  final whole = <int>[0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4, ...eocd];
  check(
      hasApkZipStructure(
          headBytes: whole.sublist(0, 4),
          tailBytes: whole,
          fileLength: whole.length),
      true,
      'zip ok');
  final truncated = whole.sublist(0, whole.length - 10);
  check(
      hasApkZipStructure(
          headBytes: truncated.sublist(0, 4),
          tailBytes: truncated,
          fileLength: truncated.length),
      false,
      'zip truncated');
  check(
      hasApkZipStructure(
          headBytes: const [0x3C, 0x68, 0x74, 0x6D], // "<htm" error page
          tailBytes: whole,
          fileLength: whole.length),
      false,
      'html error page rejected');

  // ignore: avoid_print
  print('update_integrity_test: all checks passed');
}
