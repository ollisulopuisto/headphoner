#!/usr/bin/env python3
"""Measure captured jack output timing and local CPU time. No network or audio routing."""
import argparse
import array
import json
import math
from pathlib import Path
import statistics
import subprocess
import sys
import time
import wave


def percentile(values, fraction):
    ordered = sorted(values)
    return ordered[math.ceil(fraction * len(ordered)) - 1]


def summary(values):
    if not values:
        raise ValueError('No valid samples')
    median = statistics.median(values)
    return {'count': len(values), 'median': round(median, 4),
            'p95': round(percentile(values, 0.95), 4),
            'mad': round(statistics.median(abs(v - median) for v in values), 4),
            'min': round(min(values), 4), 'max': round(max(values), 4)}


def pcm16(path):
    with wave.open(str(path), 'rb') as wav:
        rate = wav.getframerate()
        frames = wav.getnframes()
        if wav.getnchannels() != 2 or wav.getsampwidth() != 2 or wav.getcomptype() != 'NONE':
            raise ValueError(f'{path.name}: export a two-channel 16-bit PCM WAV')
        if not 8000 <= rate <= 384000 or not 0 < frames * 4 <= 128 * 1024 * 1024:
            raise ValueError(f'{path.name}: unsupported sampling rate or recording size')
        data = wav.readframes(frames)
    if len(data) != 4 * frames:
        raise ValueError(f'{path.name}: truncated WAV')
    samples = array.array('h')
    samples.frombytes(data)
    if sys.byteorder != 'little':
        samples.byteswap()
    if any(abs(x) >= 32760 for x in samples):
        raise ValueError(f'{path.name}: recording clips; capture again at a lower level')
    return samples, rate


def onsets(samples, threshold, separation):
    cutoff = round(threshold * 32768)
    edge = False
    last = -separation
    result = []
    for i, sample in enumerate(samples):
        value = abs(sample)
        if value >= cutoff and not edge and i - last >= separation:
            result.append(i)
            last = i
            edge = True
        elif value < cutoff // 2:
            edge = False
    return result


def pulse_delays(ref, target, rate, lo_ms, hi_ms, minimum):
    if len(ref) < minimum:
        raise ValueError(f'Only {len(ref)} reference pulses found; need at least {minimum}')
    lo, hi = lo_ms * rate / 1000, hi_ms * rate / 1000
    if any(b - a <= hi - lo for a, b in zip(ref, ref[1:])):
        raise ValueError('Reference pulses too close for the chosen delay window')
    j = 0
    delays = []
    for pulse in ref:
        if j < len(target) and target[j] < pulse + lo:
            # Do not silently ignore unrelated hits during the recording.
            raise ValueError('Unexpected return onset before a reference window')
        if j >= len(target) or target[j] > pulse + hi:
            raise ValueError('Missing return onset; check level, threshold and delay bounds')
        delays.append(1000 * (target[j] - pulse) / rate)
        j += 1
        if j < len(target) and target[j] <= pulse + hi:
            raise ValueError('Multiple return onsets in a reference window')
    if j != len(target):
        raise ValueError('Unexpected return onset after the last reference window')
    return delays


def analyze(path, args):
    samples, rate = pcm16(path)
    # Minimum separation is shorter than the quiet gap between pulses but longer than a click.
    separation = round(args.debounce_ms * rate / 1000)
    reference = onsets(samples[0::2], args.reference_threshold, separation)
    target = onsets(samples[1::2], args.output_threshold, separation)
    delays = pulse_delays(reference, target, rate, args.min_ms, args.max_ms, args.min_pulses)
    return {'sample_rate_hz': rate, 'offset_ms': summary(delays)}


def latency(args):
    if not (0.001 <= args.reference_threshold < 1 and 0.001 <= args.output_threshold < 1 and
            1 <= args.debounce_ms <= 500 and -1000 <= args.min_ms < args.max_ms <= 2000 and args.min_pulses >= 2):
        raise ValueError('Invalid thresholds, delay bounds, debounce, or minimum pulse count')
    dry = analyze(args.bypass, args)
    wet = analyze(args.neutral, args)
    if dry['sample_rate_hz'] != wet['sample_rate_hz']:
        raise ValueError('Both recordings must have the same recorder sample rate')
    return {'metric': 'relative added latency from external two-channel capture', 'bypass': dry, 'neutral_eq': wet,
            'median_added_latency_ms': round(wet['offset_ms']['median'] - dry['offset_ms']['median'], 4)}


def cpu_seconds(text):
    # BSD ps prints cumulative user+system time, e.g. 0:00.13 or 1:04:20.53.
    days = 0
    if '-' in text:
        d, text = text.split('-', 1)
        days = int(d)
    fields = text.split(':')
    if not 2 <= len(fields) <= 3 or not all(s.isdigit() for s in fields[:-1]):
        raise ValueError('Unrecognized process time')
    seconds = float(fields[-1])
    if not 0 <= seconds < 60:
        raise ValueError('Invalid process time')
    return days * 86400 + seconds + sum(int(value) * 60 ** i for i, value in enumerate(fields[-2::-1], 1))


def take_cpu_snapshot(pids):
    before = time.monotonic()
    output = subprocess.check_output(['/bin/ps', '-p', ','.join(map(str, pids)), '-o', 'pid=', '-o', 'time=', '-o', 'lstart='], text=True)
    after = time.monotonic()
    rows = {}
    for line in output.splitlines():
        pid, cpu_time, launch = line.split(maxsplit=2)
        rows[int(pid)] = (cpu_seconds(cpu_time), launch)
    if set(rows) != set(pids):
        raise ValueError('A selected process exited or could not be read')
    return (before + after) / 2, rows


def cpu(args):
    if not 15 <= args.seconds <= 1800 or not 0.5 <= args.interval <= args.seconds / 2:
        raise ValueError('Use 15–1800 seconds with at least two samples')
    pids = {}
    for item in args.process:
        label, sep, pid = item.partition('=')
        if not sep or not label or label in pids or not pid.isdigit() or int(pid) <= 0 or int(pid) in pids.values():
            raise ValueError('Specify each distinct process as label=positive-pid')
        pids[label] = int(pid)
    start, first = take_cpu_snapshot(pids.values())
    prev_t, prev = start, first
    values = {key: [] for key in pids}
    count = math.ceil(args.seconds / args.interval)
    for i in range(1, count+1):
        time.sleep(max(0, start + i * args.seconds / count - time.monotonic()))
        now, rows = take_cpu_snapshot(pids.values())
        for label, pid in pids.items():
            if rows[pid][1] != first[pid][1] or rows[pid][0] < prev[pid][0] or now <= prev_t:
                raise ValueError(f'{label}: process restarted or the CPU counter went backwards')
            values[label].append(100 * (rows[pid][0] - prev[pid][0]) / (now - prev_t))
        prev_t, prev = now, rows
    return {'metric': 'process CPU use; 100% equals one core', 'label': args.label, 'seconds': round(prev_t - start, 3),
            'processes': {label: {'interval_percent': summary(values[label]),
                                  'whole_run_percent': round(100 * (prev[pid][0] - first[pid][0]) / (prev_t - start), 4)}
                          for label, pid in pids.items()}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    delay = commands.add_parser('latency', help='compare external bypass and neutral-EQ recordings')
    delay.add_argument('--bypass', required=True, type=Path)
    delay.add_argument('--neutral', required=True, type=Path)
    delay.add_argument('--reference-threshold', type=float, default=0.08)
    delay.add_argument('--output-threshold', type=float, default=0.08)
    delay.add_argument('--debounce-ms', type=float, default=4)
    delay.add_argument('--min-ms', type=float, default=-40)
    delay.add_argument('--max-ms', type=float, default=300)
    delay.add_argument('--min-pulses', type=int, default=20)
    proc = commands.add_parser('cpu', help='sample cumulative CPU time by explicit PID')
    proc.add_argument('--process', action='append', required=True, metavar='NAME=PID')
    proc.add_argument('--label', required=True)
    proc.add_argument('--seconds', type=float, default=60)
    proc.add_argument('--interval', type=float, default=1)
    args = parser.parse_args()
    try:
        print(json.dumps(latency(args) if args.command == 'latency' else cpu(args), indent=2))
    except (ValueError, OSError, EOFError, wave.Error, subprocess.CalledProcessError) as error:
        parser.exit(1, f'Could not complete benchmark: {error}\n')


if __name__ == '__main__':
    main()
