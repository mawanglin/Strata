"""Reuse identical files in the fnOS engine store through Strata Control."""

from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "control"))

from strata_control import engine_component, updater

folder, components = map(Path, sys.argv[1:])
component = engine_component.read_manifest_any(folder)
saved = updater.dedupe_engine_files(component, components)
if saved:
    print(f"reused {saved:,} bytes in {folder.name}")
