"""Hard-link byte-identical Linux engine libraries before writing app.tgz."""

import hashlib
import os
from pathlib import Path
import stat
import sys


def dedupe_libraries(app: Path) -> int:
    by_size_and_mode = {}
    components = sorted(app.glob("engine-bundle/*")) + sorted(app.glob("shape-bundle/*/*"))
    for component in components:
        for library in sorted(component.glob("*.so*")):
            info = library.lstat()
            if stat.S_ISREG(info.st_mode) and info.st_size:
                key = (info.st_size, stat.S_IMODE(info.st_mode))
                by_size_and_mode.setdefault(key, []).append(library)

    saved = 0
    for (size, _mode), libraries in by_size_and_mode.items():
        if len(libraries) < 2:
            continue
        by_hash = {}
        for library in libraries:
            with library.open("rb") as source:
                digest = hashlib.file_digest(source, "sha256").digest()
            original = by_hash.setdefault(digest, library)
            if original != library and not library.samefile(original):
                temporary = library.with_name(f".{library.name}.fpk-link")
                temporary.hardlink_to(original)
                temporary.replace(library)
                saved += size
    return saved


if __name__ == "__main__":
    saved = dedupe_libraries(Path(sys.argv[1]))
    print(f"==> engine libraries: {saved:,} duplicate bytes removed from the payload")
