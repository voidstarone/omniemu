#!/usr/bin/env python3
"""Prints a core's display name when OmniEmu fetches it, and fails otherwise.

  core_names.py <LibretroCoreID.swift> <core>

Not fetched are cores only the user can bring, and those of private builds,
whose licenses do not let us publish them.
"""
import re
import sys


def downloadable(source):
    source = re.sub(r"(?ms)^\s*#if OMNIEMU_PRIVATE$.*?^\s*#endif$", "", source)
    cores = {}
    for block in re.findall(r"(?ms)^    static let \w+ = LibretroCoreID\(\n(.*?)^    \)$", source):
        name = re.search(r'\bname: "([^"]+)", displayName: "([^"]+)"', block)
        if name and not re.search(r"(?m)^\s*source: nil\b", block):
            cores[name[1]] = name[2]
    return cores


if __name__ == "__main__":
    path, core = sys.argv[1:]
    with open(path) as file:
        cores = downloadable(file.read())
    if core not in cores:
        sys.exit("error: OmniEmu fetches no core named %s. It fetches: %s" % (core, ", ".join(sorted(cores))))
    print(cores[core])
