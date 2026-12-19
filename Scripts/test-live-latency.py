#!/usr/bin/env python3
"""Measure a late edit and compare its page with a fresh TeXpresso session."""
import argparse
import base64
import json
import os
from pathlib import Path
import queue
import re
import shutil
import subprocess
import tempfile
import threading
import time


class Preview:
    def __init__(self, binary, source_path, source, engine, log_path, cache):
        self.log_path = log_path
        self.log = log_path.open("w")
        self.pages = queue.Queue()
        env = dict(os.environ, XDG_CACHE_HOME=str(cache))
        self.process = subprocess.Popen(
            [str(binary), "-json", "-lines", "-stream", "-instantex-preview", f"-{engine}", str(source_path)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log, text=True, env=env,
        )
        self.reader = threading.Thread(target=self.read_pages, daemon=True)
        self.reader.start()
        self.send(["open", str(source_path), source], ["resume"])

    def read_pages(self):
        for line in self.process.stdout:
            if line.startswith('["preview-page",'):
                _, page, png = json.loads(line)
                self.pages.put((page, base64.b64decode(png)))
        self.pages.put((None, None))

    def send(self, *commands):
        self.process.stdin.write("".join(json.dumps(command) + "\n" for command in commands))
        self.process.stdin.flush()

    def page(self, number):
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            try:
                found, png = self.pages.get(timeout=max(0.001, deadline - time.monotonic()))
            except queue.Empty:
                break
            if found == number:
                return png
            if found is None:
                break
        tail = "\n".join(self.log_path.read_text(errors="replace").splitlines()[-20:])
        raise RuntimeError(f"Live preview did not render page {number}.\n{tail}")

    def visit_last_page(self, page_count):
        self.send(*(["next-page"] for _ in range(page_count - 1)))
        return self.page(page_count)

    def close(self):
        try:
            self.process.stdin.close()
            self.process.wait(timeout=4)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            self.process.wait(timeout=4)
        finally:
            self.log.close()


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=root / ".build/texpresso/texpresso")
    parser.add_argument("--pages", type=int, default=64)
    parser.add_argument("--check-follow", action="store_true",
                        help="Check that passive SyncTeX following does not render uncached pages")
    parser.add_argument("--engine", choices=["texlive", "tectonic"],
                        default="texlive" if shutil.which("kpsewhich") else "tectonic")
    args = parser.parse_args()
    if args.pages < 2:
        parser.error("--pages must be at least 2")
    binary = args.binary.resolve(strict=True)
    build = root / ".build"
    build.mkdir(exist_ok=True)
    lines = [r"\documentclass[11pt]{article}", r"\nofiles", r"\newcommand{\revision}{original}", r"\begin{document}"]
    edited_page = max(2, args.pages * 3 // 4)
    for page in range(1, args.pages + 1):
        if page == edited_page:
            line = len(lines)
            lines.append(r"\renewcommand{\revision}{alpha}")
        lines += [rf"Revision \revision{{}} on page {page}.", r"\newpage"]
    lines += [r"\end{document}"]
    original = "\n".join(lines) + "\n"
    start_column = lines[line].index("alpha")
    lines[line] = lines[line].replace("alpha", "beta")
    updated = "\n".join(lines) + "\n"

    with tempfile.TemporaryDirectory(prefix="live-latency.", dir=build) as folder:
        directory = Path(folder)
        source_path = directory / "main.tex"
        cache = build / "live-parity-cache"
        start = time.monotonic()
        warm = Preview(binary, source_path, original, args.engine, directory / "warm.log", cache)
        try:
            warm.page(1)
            first_ms = (time.monotonic() - start) * 1000
            if args.check_follow:
                warm.send(["synctex-forward", str(source_path), len(lines) - 2, False])
                try:
                    _, _ = warm.pages.get(timeout=0.35)
                except queue.Empty:
                    pass
                else:
                    raise AssertionError("Passive following produced a frame for an uncached source location")
                warm.send(["go-to-page", args.pages])
                before = warm.page(args.pages)
            else:
                before = warm.visit_last_page(args.pages)
            start = time.monotonic()
            warm.send(["change-range", str(source_path), line, start_column, line, start_column + 5, "beta"])
            after = warm.page(args.pages)
            edit_ms = (time.monotonic() - start) * 1000
        finally:
            warm.close()
        start = time.monotonic()
        cold = Preview(binary, source_path, updated, args.engine, directory / "cold.log", cache)
        try:
            cold.page(1)
            clean = cold.visit_last_page(args.pages)
            cold_ms = (time.monotonic() - start) * 1000
        finally:
            cold.close()
        assert before != after == clean, "The edited page must change and match the cold rendering"
        assert not source_path.exists() and not list(directory.glob("*.pdf"))
        retained = re.findall(r"after\s+rollback: (\d+) pages", warm.log_path.read_text(errors="replace"))
        print(f"First page {first_ms:.0f} ms, page {edited_page} edit {edit_ms:.0f} ms, fresh last page {cold_ms:.0f} ms.")
        if retained:
            print(f"Rollback retained {retained[-1]} of {args.pages} pages.")
        print("The late edit matched the cold rendering byte for byte.")


if __name__ == "__main__":
    main()
