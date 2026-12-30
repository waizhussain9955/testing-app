/// Abdul 2026-12-31: Resume reopens on the server that was
/// actually playing last time (saved in watch history).
///
/// Timing rule he asked for:
/// - First resume attempt on that server: give it 20 seconds
///   to start playing before auto-changing server.
/// - If it still did not play and he backs out and comes in
///   again (second attempt): only 10 seconds, then the player
///   auto-changes to the next server.
/// - Any other (non-resume) server keeps the normal 9-second
///   watchdog.
///
/// Pure logic, no Flutter imports, so tool tests can pin the
/// numbers down.
class ResumeServerLogic {
  ResumeServerLogic._();

  static const int normalWatchdogSeconds = 9;
  static const int firstResumeWatchdogSeconds = 20;
  static const int secondResumeWatchdogSeconds = 10;

  /// Attempt number for the next resume open, from the saved
  /// consecutive-failure streak. 0 fails -> attempt 1.
  static int attemptFromFails(int fails) => fails < 0 ? 1 : fails + 1;

  /// Watchdog seconds for a load. [isResumeServer] is true only
  /// while the loading server is the saved last-played server
  /// for this title/episode; once fallback moves to another
  /// server the normal timing applies again.
  static int watchdogSeconds({
    required bool isResumeServer,
    required int resumeAttempt,
  }) {
    if (!isResumeServer) return normalWatchdogSeconds;
    return resumeAttempt <= 1
        ? firstResumeWatchdogSeconds
        : secondResumeWatchdogSeconds;
  }
}
