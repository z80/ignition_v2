"""Builds everything and runs all tests.

    uv run tools/check.py            core, extension, Godot tests, and an exported game
    uv run tools/check.py --core     only the simulation core (a few seconds)
"""
import os
import re
import shutil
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
                if re.match(r"\s*(SCRIPT ERROR|ERROR|USER ERROR|Parse Error)", line)
                and "still in use at exit" not in line] if forbid_errors else []  # Music that plays while the game closes.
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


def check_export(godot):
    """An exported game must start. It uses another build of the extension than the editor."""
    version = subprocess.run([godot, "--version"], capture_output=True, text=True).stdout.strip()
    templates = Path(os.environ.get("APPDATA", "")) / "Godot" / "export_templates" / ".".join(version.split(".")[:-2])
    if os.name != "nt" or not templates.exists():
        print("--- Export: skipped, no export templates found")
        return
    folder = ROOT / "build" / "export_check"
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    game = folder / "ignition.exe"
    run("Export the game", [godot, "--headless", "--path", str(GAME), "--export-release", "Windows Desktop", str(game)], forbid_errors=True)
    run("Start the exported game", [str(game), "--headless", "--quit-after", "600"], forbid_errors=True)
    shutil.rmtree(folder, ignore_errors=True)


def main():
    jobs = f"-j{os.cpu_count() or 4}"
    scons = [sys.executable, "-m", "SCons", jobs]
    run("Build the core", scons + ["tests"])
    run("Test the core", [str(ROOT / "build" / ("core_tests.exe" if os.name == "nt" else "core_tests"))])
    if "--core" in sys.argv:
        return
    run("Build the extension", scons)
    run("Build the extension for exported games", scons + ["target=template_release"])
    godot = godot_path()
    # Without this list, Godot crashes when it ends the first import of a project with an
    # extension: https://github.com/godotengine/godot/issues/111645
    known = GAME / ".godot" / "extension_list.cfg"
    if not known.exists():
        known.parent.mkdir(exist_ok=True)
        known.write_text("res://addons/ignition/ignition.gdextension\n", encoding="utf-8")
    run("Import the project", [godot, "--headless", "--path", str(GAME), "--import"], forbid_errors=True)
    run("Test in Godot", [godot, "--headless", "--path", str(GAME), "res://tests/run_tests.tscn"], forbid_errors=True)
    check_export(godot)
    print("Everything passed.")


if __name__ == "__main__":
    main()
