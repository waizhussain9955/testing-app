// Standalone test for per-title server failure memory logic.
// Run from streammax_app/:  dart tool/server_failure_memory_test.dart
import 'dart:io';

import '../lib/services/server_failure_memory_logic.dart';

int _checks = 0;

void check(bool condition, String name) {
  _checks++;
  if (!condition) {
    stderr.writeln('FAIL: $name');
    exit(1);
  }
  stdout.writeln('ok: $name');
}

void main() {
  const now = 1700000000000;
  final entries = <String, int>{};
  ServerFailureMemoryLogic.record(
    entries,
    mediaType: 'movie',
    tmdbId: 123,
    season: 1,
    episode: 1,
    configId: 'vidzee',
    nowMs: now,
  );
  check(
    ServerFailureMemoryLogic.isFailed(
      entries,
      mediaType: 'movie',
      tmdbId: 123,
      season: 1,
      episode: 1,
      configId: 'vidzee',
      nowMs: now + 1000,
    ),
    'failed server hidden for same title',
  );
  check(
    !ServerFailureMemoryLogic.isFailed(
      entries,
      mediaType: 'movie',
      tmdbId: 456,
      season: 1,
      episode: 1,
      configId: 'vidzee',
      nowMs: now + 1000,
    ),
    'other title unaffected',
  );
  check(
    !ServerFailureMemoryLogic.isFailed(
      entries,
      mediaType: 'tv',
      tmdbId: 123,
      season: 1,
      episode: 2,
      configId: 'vidzee',
      nowMs: now + 1000,
    ),
    'other episode unaffected',
  );
  check(
    !ServerFailureMemoryLogic.isFailed(
      entries,
      mediaType: 'movie',
      tmdbId: 123,
      season: 1,
      episode: 1,
      configId: 'vidzee',
      nowMs: now + 8 * 24 * 60 * 60 * 1000,
    ),
    'entry expires after 7 days',
  );
  final roundTrip = ServerFailureMemoryLogic.decode(
    ServerFailureMemoryLogic.encode(entries, now),
    now + 1000,
  );
  check(roundTrip.length == 1, 'encode/decode round trip');
  check(
    ServerFailureMemoryLogic.decode('not json', now).isEmpty,
    'malformed stored value ignored',
  );
  // Scope (Finding 41): Hindi-mode failure must not hide the
  // server in English mode or after a config version bump.
  ServerFailureMemoryLogic.record(
    entries,
    mediaType: 'movie',
    tmdbId: 789,
    season: 1,
    episode: 1,
    configId: 'vidlink',
    nowMs: now,
    days: 1,
    scope: 'hi|v3',
  );
  check(
    ServerFailureMemoryLogic.isFailed(
      entries,
      mediaType: 'movie',
      tmdbId: 789,
      season: 1,
      episode: 1,
      configId: 'vidlink',
      nowMs: now + 1000,
      scope: 'hi|v3',
    ),
    'scoped failure hidden in same language/config',
  );
  check(
    !ServerFailureMemoryLogic.isFailed(
      entries,
      mediaType: 'movie',
      tmdbId: 789,
      season: 1,
      episode: 1,
      configId: 'vidlink',
      nowMs: now + 1000,
      scope: 'en|v3',
    ),
    'hindi failure does not hide in english mode',
  );
  check(
    !ServerFailureMemoryLogic.isFailed(
      entries,
      mediaType: 'movie',
      tmdbId: 789,
      season: 1,
      episode: 1,
      configId: 'vidlink',
      nowMs: now + 1000,
      scope: 'hi|v4',
    ),
    'config version bump ends old ban',
  );
  ServerFailureMemoryLogic.clear(
    entries,
    mediaType: 'movie',
    tmdbId: 789,
    season: 1,
    episode: 1,
    configId: 'vidlink',
    scope: 'hi|v3',
  );
  ServerFailureMemoryLogic.clear(
    entries,
    mediaType: 'movie',
    tmdbId: 123,
    season: 1,
    episode: 1,
    configId: 'vidzee',
  );
  check(entries.isEmpty, 'success clears failure');
  stdout.writeln('$_checks checks passed');
}
