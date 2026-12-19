#!/usr/bin/env python3
"""Recursively bundle non-system dylibs into Contents/Frameworks and rewrite install names."""
import os
import shutil
import subprocess
import sys
from collections import deque


def is_system_lib(path: str) -> bool:
    return path.startswith("/System/Library/") or path.startswith("/usr/lib/")


def otool_deps(binary: str) -> list[str]:
    out = subprocess.check_output(["otool", "-L", binary], text=True)
    lines = out.splitlines()[1:]
    deps = []
    for i, line in enumerate(lines):
        line = line.strip()
        if not line:
            continue
        dep = line.split(" (compatibility version", 1)[0].strip()
        # For dylibs, the first entry after the header is its own install name (LC_ID_DYLIB)
        if i == 0 and binary.endswith(".dylib") and os.path.basename(dep) == os.path.basename(binary):
            continue
        deps.append(dep)
    return deps


def rpaths(binary: str) -> list[str]:
    out = subprocess.check_output(["otool", "-l", binary], text=True)
    paths = []
    lines = out.splitlines()
    for i, line in enumerate(lines):
        if line.strip() == "cmd LC_RPATH":
            for j in range(i + 1, min(i + 6, len(lines))):
                s = lines[j].strip()
                if s.startswith("path "):
                    paths.append(s[5:].split(" (offset", 1)[0].strip())
                    break
    return paths


def resolve_dep(dep: str, source_real: str, exec_dir: str) -> str | None:
    if dep.startswith("@loader_path/"):
        rel = dep[len("@loader_path/"):]
        cand = os.path.join(os.path.dirname(source_real), rel)
        return cand if os.path.exists(cand) else None
    if dep.startswith("@executable_path/"):
        rel = dep[len("@executable_path/"):]
        cand = os.path.join(exec_dir, rel)
        return cand if os.path.exists(cand) else None
    if dep.startswith("@rpath/"):
        rel = dep[len("@rpath/"):]
        for rp in rpaths(source_real) + ["/opt/homebrew/lib", "/usr/local/lib"]:
            cand = os.path.join(rp, rel)
            if os.path.exists(cand):
                return cand
        return None
    return dep if os.path.exists(dep) else None


def main() -> int:
    if len(sys.argv) < 3:
        print("Usage: bundle-dylibs.py <FrameworksDir> <binary1> [<binary2> ...]", file=sys.stderr)
        return 1

    frameworks_dir = os.path.abspath(sys.argv[1])
    os.makedirs(frameworks_dir, exist_ok=True)
    binaries = [os.path.abspath(b) for b in sys.argv[2:]]

    copied: dict[str, str] = {}  # basename -> bundled_path
    queue: deque[tuple[str, str, bool]] = deque()
    for b in binaries:
        queue.append((b, os.path.realpath(b), True))
    processed: set[str] = set()

    while queue:
        target, source_real, is_exec = queue.popleft()
        if target in processed:
            continue
        processed.add(target)
        exec_dir = os.path.dirname(source_real)

        for dep in otool_deps(target):
            if is_system_lib(dep):
                continue

            resolved = resolve_dep(dep, source_real, exec_dir)
            if not resolved:
                print(f"warning: missing dependency {dep} for {target}", file=sys.stderr)
                continue

            real_dep = os.path.realpath(resolved)
            base = os.path.basename(dep)
            dest = os.path.join(frameworks_dir, base)
            if base not in copied:
                if not os.path.exists(dest):
                    shutil.copy2(real_dep, dest)
                    os.chmod(dest, 0o755)
                    subprocess.check_call(["install_name_tool", "-id", f"@loader_path/{base}", dest])
                copied[base] = dest
                queue.append((dest, real_dep, False))

            new_ref = f"@executable_path/../Frameworks/{base}" if is_exec else f"@loader_path/{base}"
            if dep != new_ref:
                subprocess.check_call(["install_name_tool", "-change", dep, new_ref, target])

    # sdl2-compat dynamically dlopen()s @loader_path/libSDL3.dylib at init time
    if any(name.startswith("libSDL2") for name in copied):
        sdl3_candidates = [
            "/opt/homebrew/opt/sdl3/lib/libSDL3.0.dylib",
            "/opt/homebrew/lib/libSDL3.dylib",
            "/usr/local/opt/sdl3/lib/libSDL3.0.dylib",
            "/usr/local/lib/libSDL3.dylib",
        ]
        for cand in sdl3_candidates:
            if os.path.exists(cand):
                dest = os.path.join(frameworks_dir, "libSDL3.dylib")
                if not os.path.exists(dest):
                    shutil.copy2(os.path.realpath(cand), dest)
                    os.chmod(dest, 0o755)
                    subprocess.check_call(["install_name_tool", "-id", "@loader_path/libSDL3.dylib", dest])
                    copied["libSDL3.dylib"] = dest
                break

    print(f"==> Bundled {len(copied)} dylib(s) into {frameworks_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
