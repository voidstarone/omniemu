#!/usr/bin/env python3
"""The list of core builds that copies of OmniEmu read, and its signed file.

  core_list.py add <list> <name> <build> <sha256> <size>
                   [--needs-app <version>] [--needs-macos <version>] [--libraries]
      Adds a build to the list in the file, which may be missing.
  core_list.py seal <list> <signature> <signed file>
  core_list.py open <signed file> <list>
      Writes the list and prints its signature.
"""
import argparse
import base64
import json
import os
import re
import sys


def add(cores, name, build, sha256, size, needs_app=None, needs_macos=None, has_libraries=False):
    entry = {"name": name, "build": build, "sha256": sha256, "size": size}
    if needs_app:
        entry["needsApp"] = needs_app
    if needs_macos:
        entry["needsMacOS"] = needs_macos
    if has_libraries:
        entry["hasLibraries"] = True
    if build < 1 or size < 1 or not re.fullmatch(r"[0-9a-f]{64}", sha256):
        raise ValueError("not a build: %s" % entry)
    for version in filter(None, (needs_app, needs_macos)):
        if not re.fullmatch(r"\d+(\.\d+)*", version):
            raise ValueError("not a version: %s" % version)
    builds = [core for core in cores if core["name"] == name]
    if entry in builds:
        return cores
    newest = max((core["build"] for core in builds), default=0)
    if build <= newest:
        raise ValueError("%s has build %d already; a new one needs a higher number" % (name, newest))
    # Older builds stay, for copies of OmniEmu too old for this one.
    return sorted(cores + [entry], key=lambda core: (core["name"], core["build"]))


def seal(content, signature):
    base64.b64decode(signature, validate=True)
    return json.dumps({"list": base64.b64encode(content).decode(), "signature": signature}, indent=1) + "\n"


def unseal(text):
    envelope = json.loads(text)
    return base64.b64decode(envelope["list"], validate=True), envelope["signature"]


def main(arguments):
    command, *rest = arguments
    if command == "add":
        path, name, build, sha256, size = rest[:5]
        parser = argparse.ArgumentParser()
        parser.add_argument("--needs-app")
        parser.add_argument("--needs-macos")
        parser.add_argument("--libraries", action="store_true")
        options = parser.parse_args(rest[5:])
        cores = []
        if os.path.exists(path):
            with open(path) as file:
                cores = json.load(file)["cores"]
        cores = add(cores, name, int(build), sha256, int(size), options.needs_app, options.needs_macos, options.libraries)
        with open(path, "w") as file:
            json.dump({"cores": cores}, file, indent=1)
    elif command == "seal":
        path, signature, signed = rest
        with open(path, "rb") as file:
            text = seal(file.read(), signature)
        with open(signed, "w") as file:
            file.write(text)
    elif command == "open":
        signed, path = rest
        with open(signed) as file:
            content, signature = unseal(file.read())
        with open(path, "wb") as file:
            file.write(content)
        print(signature)
    else:
        raise ValueError(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (ValueError, KeyError) as error:
        sys.exit("error: %s" % error)
