import '../lib/services/resume_server_logic.dart';

int _failures = 0;

void check(String name, Object? actual, Object? expected) {
  if (actual == expected) {
    print('PASS $name');
  } else {
    _failures++;
    print('FAIL $name: got $actual, want $expected');
  }
}

void main() {
  // Abdul 2026-12-31: last-played server resume timing.
  check('no fails is first attempt',
      ResumeServerLogic.attemptFromFails(0), 1);
  check('one fail is second attempt',
      ResumeServerLogic.attemptFromFails(1), 2);
  check('negative fails clamp to first',
      ResumeServerLogic.attemptFromFails(-3), 1);
  check(
      'first resume gets 20s',
      ResumeServerLogic.watchdogSeconds(
          isResumeServer: true, resumeAttempt: 1),
      20);
  check(
      'second resume gets 10s',
      ResumeServerLogic.watchdogSeconds(
          isResumeServer: true, resumeAttempt: 2),
      10);
  check(
      'third resume still 10s',
      ResumeServerLogic.watchdogSeconds(
          isResumeServer: true, resumeAttempt: 3),
      10);
  check(
      'normal server keeps 9s',
      ResumeServerLogic.watchdogSeconds(
          isResumeServer: false, resumeAttempt: 1),
      9);
  check(
      'fallback server keeps 9s',
      ResumeServerLogic.watchdogSeconds(
          isResumeServer: false, resumeAttempt: 2),
      9);

  if (_failures > 0) {
    throw StateError('$_failures resume-server checks failed');
  }
  print('All resume-server checks passed');
}
