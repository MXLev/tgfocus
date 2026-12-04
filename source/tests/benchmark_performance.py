"""Compare checkouts using the same offline worker, tray and Linux idle workloads."""
import argparse
import asyncio
from contextlib import contextmanager, redirect_stdout
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import sys
import tempfile
import time
from types import SimpleNamespace


STARTER = ["urgent", "call me", "call back", "need help", "emergency"]
TEXT = "The weekly project update is available. Please review the meeting notes and schedule."


def settings(count):
    return dict(enabled=True, keywords=STARTER + [f"project{i}" for i in range(len(STARTER), count)],
                people=[{"id": str(i + 1000), "name": f"Contact {i}"} for i in range(count)],
                chats=[{"id": str(-i - 1000), "name": f"Group {i}", "keywordsOnly": True}
                       for i in range(count)])


class Event:
    """Local equivalents of an incoming Telethon event and already-resolved entities."""
    sender_id = 42
    out = voice = video_note = is_reply = False
    message = SimpleNamespace(mentioned=False, action=None)
    sender = SimpleNamespace(first_name="Test", last_name="Sender")
    chat = SimpleNamespace(title="Test group", username="test_chat")

    def __init__(self, number, scenario, count, paragraphs=1):
        self.id = number
        self.date = datetime.now(timezone.utc)
        self.is_private = scenario == "direct" or (scenario == "mixed" and number % 4 < 2)
        self.is_group = not self.is_private
        self.chat_id = 42 if self.is_private else -42
        if scenario == "mixed" and number % 4 == 2:
            self.chat_id = -1000
        self.raw_text = (TEXT + " ") * paragraphs + str(number)
        if (scenario == "mixed" and number % 4 in (1, 2)) or (scenario == "direct" and number % 4 == 1):
            keyword = f"project{count - 1}" if count > 5 else "call back"
            self.raw_text += " " + keyword

    async def get_chat(self):
        return self.chat

    async def get_sender(self):
        return self.sender

    async def get_input_chat(self):
        return self.chat


async def local_telegram(request):
    return SimpleNamespace(mute_until=None)


def sample(start, cpu, count):
    return ((time.perf_counter_ns() - start) / count / 1000,
            (time.process_time_ns() - cpu) / count / 1000)


def result(samples):
    return dict(wall_us=round(median(x[0] for x in samples), 3),
                cpu_us=round(median(x[1] for x in samples), 3),
                wall_samples_us=[round(x[0], 3) for x in samples])


class TrayPipe:
    """Deliver the worker's real UTF-8 JSON lines to the tray without network or OS toasts."""
    def __init__(self, controller):
        from protocol import LineDecoder
        self.decoder = LineDecoder()
        self.controller = controller

    def write(self, text):
        for event in self.decoder.consume(text.encode("utf-8")):
            self.controller.bridge.event.emit(event)
        return len(text)

    def flush(self):
        pass


async def worker_case(scenario, count, repeats, batch, tray=None, paragraphs=1):
    from worker import Worker
    worker = Worker()
    worker.client = local_telegram
    config = settings(count)
    if scenario == "paused":
        config["processingEnabled"] = False
    with open(os.devnull, "w", encoding="utf-8") as sink, redirect_stdout(TrayPipe(tray[1]) if tray else sink):
        await worker.command({"command": "config", "config": config})
        # Check actual JSON, in both languages, independently of timing.
        check = io.StringIO()
        with redirect_stdout(check):
            for n in range(32):
                await worker.on_message(Event(n, scenario, count, paragraphs))
        lines = check.getvalue().splitlines()
        assert len(lines) == (0 if scenario == "paused" else 32)
        for line in lines:
            event = json.loads(line)
            assert event["type"] == "message" and "reason" in event["localizations"]["ru"]
            if not event["allowed"]:
                assert event["text"] == ""
        digest = hashlib.sha256(check.getvalue().encode()).hexdigest()[:16]
        samples = []
        number = 32
        for run in range(repeats + 1):
            # Fixture construction and configuration are outside timed delivery.
            events = [Event(n, scenario, count, paragraphs) for n in range(number, number + batch)]
            number += batch
            start, cpu = time.perf_counter_ns(), time.process_time_ns()
            for idx, event in enumerate(events, 1):
                await worker.on_message(event)
                if tray and idx % 20 == 0:
                    tray[0].processEvents()
            if tray:
                tray[0].processEvents()
            timing = sample(start, cpu, batch)
            if run:
                samples.append(timing)
    return dict(result(samples), ipc_digest=digest)


@contextmanager
def tray_window(count):
    from PySide6.QtWidgets import QApplication
    from controller import Controller
    from window import SettingsWindow
    app = QApplication.instance() or QApplication([])
    with tempfile.TemporaryDirectory() as directory:
        controller = Controller(Path(directory), smoke=True)
        controller.notifications = SimpleNamespace(show=lambda *args, **kwargs: True,
                                                   status_text="Enabled", error="", close=lambda: None)
        controller.update_config(settings(count))
        window = SettingsWindow(controller)
        try:
            yield app, controller, window
        finally:
            window.close()
            window.deleteLater()
            controller.shutdown()


def gui_case(count, repeats, batch, visible):
    with tray_window(count) as (app, controller, window):
        if visible:
            window.show_page("overview")
        app.processEvents()
        samples = []
        for run in range(repeats + 1):
            start, cpu = time.perf_counter_ns(), time.process_time_ns()
            for number in range(batch):
                controller.receive(dict(type="message", allowed=False, title=f"Group {number % 53}",
                                        reason="Group or channel outside your TGFocus rules"))
                if number % 20 == 19:
                    app.processEvents()
            app.processEvents()
            timing = sample(start, cpu, batch)
            if run:
                samples.append(timing)
        assert controller.suppressed == (repeats + 1) * batch
        window.show_page("overview")
        app.processEvents()
        assert window.activities.count() == 50 and "Group" in window.activities.item(0).text()
    return result(samples)


def resident_mib(pid):
    status = Path(f"/proc/{pid}/status").read_text().splitlines()
    return int(next(line for line in status if line.startswith("VmRSS:")).split()[1]) / 1024


async def active_memory():
    from worker import Worker
    worker = Worker()
    worker.client = local_telegram
    samples = {}
    with open(os.devnull, "w") as sink, redirect_stdout(sink):
        await worker.command({"command": "config", "config": settings(500)})
        for n in range(1, 10001):
            await worker.on_message(Event(n, "mixed", 500))
            if n in (5000, 10000):
                samples[n] = dict(rss_mib=round(resident_mib(os.getpid()), 2), seen=len(worker.seen))
    return samples


async def first_decision(count, repeats):
    """Include config application and the first keyword lookup after each edit."""
    from worker import Worker
    worker = Worker()
    worker.client = local_telegram
    samples = []
    with open(os.devnull, "w") as sink, redirect_stdout(sink):
        for n in range(repeats + 1):
            config = settings(count)
            config["keywords"][-1] += str(n)
            event = Event(4 * n, "direct", count)
            start, cpu = time.perf_counter_ns(), time.process_time_ns()
            await worker.command({"command": "config", "config": config})
            await worker.on_message(event)
            timing = sample(start, cpu, 1)
            if n:
                samples.append(timing)
    return result(samples)


def idle_worker(source, repeats, seconds):
    """Measure resident pages and process CPU ticks of the child after its first config."""
    if not Path("/proc/self/stat").is_file():
        return {"skipped": "requires Linux /proc"}
    rss, cpu, startup = [], [], []
    def ticks(pid):
        fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        return int(fields[11]) + int(fields[12])
    for _ in range(repeats):
        with subprocess.Popen([sys.executable, "-u", str(source / "Helper/worker.py")],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as child:
            try:
                assert json.loads(child.stdout.readline())["type"] == "ready"
                start = time.perf_counter_ns()
                child.stdin.write(json.dumps({"command": "config", "config": {"enabled": False}}) + "\n")
                child.stdin.flush()
                assert json.loads(child.stdout.readline())["type"] == "configSaved"
                startup.append((time.perf_counter_ns() - start) / 1e6)
                initial = ticks(child.pid)
                time.sleep(seconds)
                cpu.append((ticks(child.pid) - initial) / os.sysconf("SC_CLK_TCK"))
                rss.append(resident_mib(child.pid))
            finally:
                child.stdin.close()
                child.wait(timeout=10)
    return dict(first_config_ms=round(median(startup), 3), rss_mib=round(median(rss), 2),
                cpu_seconds=cpu, seconds_per_sample=seconds)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parents[1],
                        help="source/ directory of the checkout being measured")
    parser.add_argument("--case", choices=["all", "worker", "gui", "tray", "idle", "memory", "first"], default="all")
    parser.add_argument("--repeat", type=int, default=7)
    parser.add_argument("--batch", type=int, default=200)
    parser.add_argument("--idle-seconds", type=float, default=5)
    args = parser.parse_args()
    if args.repeat < 1 or args.batch < 50 or args.idle_seconds <= 0:
        parser.error("use at least one sample, 50 events and a positive idle interval")
    source = args.source.resolve()
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    sys.path[:0] = [str(source / "Helper"), str(source / "Windows")]
    results = {}
    if args.case in ("all", "worker"):
        for scenario, count in [("mixed", 5), ("mixed", 100), ("mixed", 500),
                                ("direct", 500), ("outside", 500), ("paused", 5)]:
            results[f"worker_{scenario}_{count}"] = asyncio.run(worker_case(scenario, count, args.repeat, args.batch))
    if args.case in ("all", "gui"):
        for count, visible in [(5, False), (500, False), (500, True)]:
            results[f"qt_{'visible' if visible else 'tray'}_{count}"] = gui_case(count, args.repeat, args.batch, visible)
    if args.case in ("all", "tray"):
        for paragraphs in (1, 8):
            for count in (5, 100, 500):
                with tray_window(count) as (app, controller, window):
                    results[f"worker_to_tray_{count}_p{paragraphs}"] = asyncio.run(worker_case(
                        "mixed", count, args.repeat, args.batch, tray=(app, controller), paragraphs=paragraphs))
                    assert controller.passed + controller.suppressed == (args.repeat + 1) * args.batch
                    window.show_page("overview")
                    app.processEvents()
                    assert window.activities.count() == 50
    if args.case in ("all", "idle"):
        results["idle"] = idle_worker(source, args.repeat, args.idle_seconds)
    if args.case == "first":
        for count in (5, 100, 500):
            results[f"first_decision_{count}"] = asyncio.run(first_decision(count, args.repeat))
    if args.case == "memory" and Path("/proc/self/stat").is_file():
        results["active_memory"] = asyncio.run(active_memory())
    if args.case == "all":
        # Isolate rule edits and worker RSS from earlier workloads and Qt.
        for case in ("first", "memory"):
            results.update(json.loads(subprocess.check_output(
                [sys.executable, __file__, "--case", case, "--source", str(source), "--repeat", str(args.repeat)])))
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
