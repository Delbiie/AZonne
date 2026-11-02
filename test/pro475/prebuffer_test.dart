import 'package:flixquest/torrent/prebuffer.dart';
import 'package:flutter_test/flutter_test.dart';

const mb = 1024 * 1024;
void main() {
  test('RateMeter takes the median of real byte deltas', () {
    final m = RateMeter();
    final t0 = DateTime(2026);
    var b = 0;
    final per = <int>[1, 1, 50, 1, 1]; // one burst
    m.add(0, t0);
    for (var i = 0; i < per.length; i++) {
      b += per[i] * mb;
      m.add(b, t0.add(Duration(seconds: i + 1)));
    }
    expect(m.median, closeTo(mb, 1));
    expect(m.received, 54 * mb);
  });

  test('rate above bitrate: only the minimum buffer', () {
    // 4.7.6: the full 12 s up to 1.3 x the bitrate (shrinks above).
    final p = planPrebuffer(
        fileSize: 3600 * mb,
        duration: const Duration(hours: 1),
        rate: 1.3 * mb);
    expect(p.requiredSeconds, closeTo(12, .01));
    expect(p.keepsUp, isTrue);
  });

  test('formula: max(min, remaining × (1 − rate/bitrate) × safety)', () {
    // 1 MB/s file, 0.8 MB/s swarm, 100 min: 6000 × 0.2 × 1.3 = 1560 s.
    final p = planPrebuffer(
        fileSize: 6000 * mb,
        duration: const Duration(minutes: 100),
        rate: 0.8 * mb);
    expect(p.requiredSeconds, closeTo(1560, 1));
    expect(p.requiredBytes, closeTo(1560 * mb, mb));
    expect(p.etaSeconds(0), closeTo(1950, 2));
    // After a resume at 80 min, only the last 20 min count.
    final r = planPrebuffer(
        fileSize: 6000 * mb,
        duration: const Duration(minutes: 100),
        remaining: const Duration(minutes: 20),
        rate: 0.8 * mb);
    expect(r.requiredSeconds, closeTo(312, 1));
    // Rate 0: the whole file, forever.
    final z = planPrebuffer(
        fileSize: 100 * mb, duration: const Duration(minutes: 10), rate: 0);
    expect(z.requiredBytes, 100 * mb);
    expect(z.etaSeconds(0), double.infinity);
  });

  test('playing after the planned prebuffer never stalls at a steady rate', () {
    for (final ratio in <double>[.3, .6, .9, 1.0, 1.5]) {
      const size = 1200 * mb;
      const dur = Duration(minutes: 20);
      final bitrate = size / dur.inSeconds;
      final rate = bitrate * ratio;
      final p = planPrebuffer(fileSize: size, duration: dur, rate: rate);
      final sim = simulatePlayback(
          fileSize: size,
          duration: dur,
          prebuffer: p.requiredBytes,
          rateAt: (_) => rate);
      expect(sim.stalls, 0, reason: 'ratio $ratio');
    }
  });

  test('a 25 % rate dip mid-film is absorbed by the 1.3 safety factor', () {
    const size = 1200 * mb;
    const dur = Duration(minutes: 20);
    final bitrate = size / dur.inSeconds;
    final rate = bitrate * .7;
    final p = planPrebuffer(fileSize: size, duration: dur, rate: rate);
    final sim = simulatePlayback(
        fileSize: size,
        duration: dur,
        prebuffer: p.requiredBytes,
        rateAt: (t) => t > 600 && t < 900 ? rate * .75 : rate);
    expect(sim.stalls, 0);
    // Without the prebuffer it would stall.
    expect(
        simulatePlayback(
            fileSize: size,
            duration: dur,
            prebuffer: 4 * mb,
            rateAt: (_) => rate).stalls,
        greaterThan(0));
  });
}
