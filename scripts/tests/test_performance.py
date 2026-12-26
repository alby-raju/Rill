"""Reject invalid benchmark comparisons and distinguish noisy from stable regressions."""

import importlib.util
import unittest
from pathlib import Path

module = importlib.util.spec_from_file_location(
    "performance", Path(__file__).resolve().parents[1] / "performance.py"
)
performance = importlib.util.module_from_spec(module)
module.loader.exec_module(performance)


def record(timings):
    return {
        "schemaVersion": 1,
        "os": "sample",
        "hardware": {"architecture": "arm64"},
        "conditions": "loopback",
        "measurements": [
            {
                "operation": "list",
                "requests": 600,
                "repeatedSamples": [
                    {"seconds": seconds, "peakRSSBytes": 100} for seconds in timings
                ],
            }
        ],
    }


class PerformanceTests(unittest.TestCase):
    def test_distinguishes_stable_regression_from_noise_and_small_samples(self):
        baseline = record([1] * 5)
        changed = performance.compare(baseline, record([1.21] * 5))[0]
        self.assertTrue(changed["seconds"]["regression"])
        self.assertFalse(changed["peakRSSBytes"]["regression"])
        self.assertFalse(
            performance.compare(baseline, record([1.2] * 5))[0]["seconds"]["regression"]
        )
        noisy = performance.compare(baseline, record([1, 4, 2, 3, 2]))[0]
        self.assertFalse(noisy["seconds"]["stable"])
        self.assertFalse(noisy["seconds"]["regression"])
        small = performance.compare(record([1] * 3), record([2] * 3))[0]
        self.assertFalse(small["seconds"]["regression"])

    def test_rejects_different_workloads_or_hardware_and_invalid_measurements(self):
        baseline = record([1] * 5)
        for changed in (
            dict(baseline, hardware={"architecture": "x86_64"}),
            dict(baseline, measurements=[]),
            dict(baseline, measurements=baseline["measurements"] * 2),
            record([float("nan")] * 5),
            record([0] * 5),
            record([1] * 4),
        ):
            with self.assertRaises(ValueError):
                performance.compare(baseline, changed)

    def test_thresholds_use_nearest_rank_and_main_thread_cpu(self):
        row = {"seconds": 0.19, "peakRSSBytes": 100}
        outlier = dict(row, seconds=0.3)
        listing = performance.summarize(600, "list", row, [row] * 19 + [outlier])
        self.assertTrue(listing["target"]["met"])
        slow = performance.summarize(600, "list", row, [row] * 18 + [outlier])
        self.assertFalse(slow["target"]["met"])
        search = dict(row, mainThreadSeconds=0.09)
        self.assertTrue(
            performance.summarize(600, "search.warm", search, [search] * 5)["target"]["met"]
        )
