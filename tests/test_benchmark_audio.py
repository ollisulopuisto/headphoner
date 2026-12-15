import array
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
import wave

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts' / 'benchmark_audio.py'
API = runpy.run_path(str(SCRIPT))


def capture(path, lag, omit=False):
    rate, pulses = 16000, 20
    samples = array.array('h', [0]) * (2 * rate * (pulses + 1))
    for i in range(1, pulses+1):
        pulse = rate * i
        samples[2 * pulse] = 6000
        if not (omit and i == pulses):
            samples[2 * (pulse + lag) + 1] = 5300
    if sys.byteorder != 'little':
        samples.byteswap()
    with wave.open(str(path), 'wb') as wav:
        wav.setparams((2, 2, rate, 0, 'NONE', 'not compressed'))
        wav.writeframes(samples.tobytes())


class BenchTest(unittest.TestCase):
    def test_two_captures_and_missing_pulse(self):
        with tempfile.TemporaryDirectory() as folder:
            dry, wet = [Path(folder) / file for file in ('dry.wav', 'wet.wav')]
            capture(dry, 40)
            capture(wet, 168)
            cmd = [sys.executable, '-I', str(SCRIPT), 'latency', '--bypass', str(dry), '--neutral', str(wet)]
            report = json.loads(subprocess.check_output(cmd))
            self.assertEqual(report['median_added_latency_ms'], 8)
            self.assertEqual(report['bypass']['offset_ms']['count'], 20)
            capture(wet, 168, omit=True)
            bad = subprocess.run(cmd, capture_output=True, text=True)
            self.assertNotEqual(bad.returncode, 0)
            self.assertIn('Missing return onset', bad.stderr)
            self.assertEqual(bad.stdout, '')

    def test_reject_ambiguous_and_overlapping_windows(self):
        compare = API['pulse_delays']
        self.assertEqual(compare([100, 900], [98, 899], 1000, -5, 100, 2), [-2, -1])
        with self.assertRaisesRegex(ValueError, 'Multiple'):
            compare([100, 900], [120, 130, 920], 1000, 0, 100, 2)
        with self.assertRaisesRegex(ValueError, 'too close'):
            compare([100, 150], [120, 170], 1000, 0, 100, 2)

    def test_cpu_time_and_summary(self):
        parse = API['cpu_seconds']
        self.assertAlmostEqual(parse('0:01.25'), 1.25)
        self.assertAlmostEqual(parse('1:02:03.40'), 3723.40)
        self.assertAlmostEqual(parse('1-00:00:00.00'), 86400)
        with self.assertRaises(ValueError):
            parse('0:60.0')
        self.assertEqual(API['summary']([1, 2, 5])['median'], 2)
        timepoint, rows = API['take_cpu_snapshot']([os.getpid()])
        self.assertGreater(timepoint, 0)
        self.assertGreaterEqual(rows[os.getpid()][0], 0)


if __name__ == '__main__':
    unittest.main()
