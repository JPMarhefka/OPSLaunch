# Diagnostics regression excerpts

These small fixtures are hand-transcribed from the supplied monitor evidence
for host-analyzer tests only. They are not firmware outputs or a replacement
for the read-only real logs. Corruption bytes are explicit in the tests where
needed so the fixtures remain portable and do not depend on mounted volumes.

- `crash-hardening-a.txt` is a synthetic portable case with two damaged reset
  fragments, two valid boots, a completed capture followed by stack
  overflow/reboot, and a second EOF-incomplete attempt with partial brownout
  text. Its timestamps and sequences are intentionally synthetic.
- `crash-hardening-real-a.txt` is a line-faithful portable excerpt from the
  supplied `test-logs/uart-recovery/xmc-processing-perf-20260902-144756.txt`;
  it retains the valid reset boundaries, watchdog, stack overflow, and
  corrupted BOD tail. The binary-damaged reset lines are exercised separately
  by the synthetic fixture.
- `crash-hardening-b.txt` models a complete brownout detector report and a
  watchdog report followed by successful rearm; it must not mark the attempt
  fatal. This is a synthetic portable case.
- `crash-hardening-real-b.txt` is a selected, line-faithful excerpt from the
  supplied reference monitor evidence (source lines 6, 78, 83-84, 113-114,
  154, 159, 166-167, 207, 212, 219-220, 260, 265-266, 293-294, 334). It
  preserves the old first-rx/complete sequence lag, four successful rearms,
  two watchdog reports, and the fifth attempt ending at EOF. The source
  attachment identifier is intentionally not reproduced in this public
  provenance note.
