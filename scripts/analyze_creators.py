"""Optional ingestion adapter.

This intentionally contains no credentials or warehouse assumptions. Supply an
executable loader command through CREATOR_LOADER_COMMAND, or use the dbt models
against tables populated by an existing ingestion service.
"""
from __future__ import annotations

import os
import shlex
import subprocess
import sys


def main() -> int:
    command = os.getenv("CREATOR_LOADER_COMMAND")
    if not command:
        print("CREATOR_LOADER_COMMAND is not set; skipping optional ingestion.")
        return 0
    result = subprocess.run(shlex.split(command), check=False)
    return result.returncode


if __name__ == "__main__":
    sys.exit(main())
