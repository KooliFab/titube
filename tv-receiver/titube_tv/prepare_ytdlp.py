#!/usr/bin/env python3
"""Install an unpacked launcher for the official yt-dlp zipapp executable."""

from hashlib import sha256
import os
from pathlib import Path
import shlex
import subprocess
import sys
from tempfile import NamedTemporaryFile, TemporaryDirectory
from zipfile import ZipFile, is_zipfile


def prepare(executable: Path, releases: Path) -> None:
    if not is_zipfile(executable):
        return

    release = releases / sha256(executable.read_bytes()).hexdigest()
    releases.mkdir(parents=True, exist_ok=True)
    if not release.exists():
        with TemporaryDirectory(dir=releases) as staging:
            candidate = Path(staging)
            with ZipFile(executable) as archive:
                archive.extractall(candidate)
            subprocess.run([sys.executable, str(candidate), "--version"], check=True, stdout=subprocess.DEVNULL)
            candidate.rename(release)

    program = f"#!/bin/sh\nexec {shlex.quote(sys.executable)} {shlex.quote(str(release))} \"$@\"\n"
    with NamedTemporaryFile(mode="w", dir=executable.parent, prefix=".titube-ytdlp-", delete=False) as handle:
        launcher = Path(handle.name)
        try:
            handle.write(program)
            handle.close()
            launcher.chmod(0o755)
            os.replace(launcher, executable)
        finally:
            launcher.unlink(missing_ok=True)


if __name__ == "__main__":
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))
