"""Builds everything and runs all tests.

    uv run tools/check.py            core, extension and Godot tests
    uv run tools/check.py --core     only the simulation core (a few seconds)
"""
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GAME = ROOT / "game"


def godot_path():
    """From the environment variable GODOT or the file godot.local."""
    local = ROOT / "godot.local"
    path = os.environ.get("GODOT") or (local.read_text(encoding="utf-8-sig").strip() if local.exists() else "")
    if not path or not Path(path).exists():
        sys.exit("Godot not found. Write the path of the console program into the file godot.local.")
    return path


def run(title, command, forbid_errors=False):
    print(f"--- {title}", flush=True)
    start = time.time()
    result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, encoding="utf-8", errors="replace", timeout=1800)
    problems = [line for line in result.stdout.splitlines()
                if re.match(r"\s*(SCRIPT ERROR|ERROR|USER ERROR|Parse Error)", line)] if forbid_errors else []
    if result.returncode != 0 or problems:
        for line in result.stdout.splitlines():
            if line.startswith(("FAILED", "        ")):
                print(line)
        print("\n".join(problems[:40]) if problems else result.stdout[-6000:])
        print(f"(exit code {result.returncode})")
        sys.exit(f"FAILED: {title}")
    for line in result.stdout.splitlines():
        if re.search(r"warning|Godot tests|test cases|FAILED", line, flags=re.I) and "thirdparty" not in line:
            print("   ", line.strip())
    print(f"    ok, {time.time() - start:.1f} s", flush=True)


def main():
    jobs = f"-j{os.cpu_count() or 4}"
    scons = [sys.executable, "-m", "SCons", jobs]
    run("Build the core", scons + ["tests"])
    run("Test the core", [str(ROOT / "build" / ("core_tests.exe" if os.name == "nt" else "core_tests"))])
    if "--core" in sys.argv:
        return
    run("Build the extension", scons)
    godot = godot_path()
    # Without this list, Godot crashes when it ends the first import of a project with an
    # extension: https://github.com/godotengine/godot/issues/111645
    known = GAME / ".godot" / "extension_list.cfg"
    if not known.exists():
        known.parent.mkdir(exist_ok=True)
        known.write_text("res://addons/ignition/ignition.gdextension\n", encoding="utf-8")
    run("Import the project", [godot, "--headless", "--path", str(GAME), "--import"], forbid_errors=True)
    run("Test in Godot", [godot, "--headless", "--path", str(GAME), "res://tests/run_tests.tscn"], forbid_errors=True)
    print("Everything passed.")


if __name__ == "__main__":
    main()
