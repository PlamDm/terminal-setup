#!/usr/bin/env python3
"""Convert GHS compile database entries into clangd-compatible commands."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
from typing import Any, Sequence


_GHS_OPTIONS_WITH_VALUE = {
    "-additional_sda_reg",
    "-cpu",
    "-registermode",
    "-rh850_abi",
    "-sda",
}

_GHS_OPTIONS_TO_REMOVE = {
    "-Wa,-preprocess_assembly_files",
    "-delete",
    "-dual_debug",
    "-gsize",
    "-ignore_callt_state_in_interrupts",
    "-inline_prologue",
    "-large_sda",
    "-no_callt",
    "-passsource",
    "-prepare_dispose",
    "-preprocess_assembly_files",
    "-pragma_asm_inline",
    "-reserve_r2",
    "-shorten_loads",
    "-shorten_moves",
    "-Ogeneral",
    "--no_commons",
    "--prototype_errors",
}

_GHS_OPTION_PREFIXES_TO_REMOVE = tuple(
    f"{option}=" for option in _GHS_OPTIONS_WITH_VALUE
)

_OPTION_REPLACEMENTS = {
    "--short_enum": "-fshort-enums",
    "-c99": "-std=c99",
}


def convert_arguments(arguments: Sequence[str], compiler: str) -> list[str]:
    if not arguments:
        raise ValueError("compile command has no compiler argument")
    if not compiler:
        raise ValueError("compiler must not be empty")

    converted = [compiler]
    index = 1
    while index < len(arguments):
        argument = arguments[index]
        if argument in _GHS_OPTIONS_WITH_VALUE:
            if index + 1 >= len(arguments):
                raise ValueError(f"missing value after GHS option {argument!r}")
            index += 2
            continue
        if argument in _GHS_OPTIONS_TO_REMOVE or argument.startswith(
            _GHS_OPTION_PREFIXES_TO_REMOVE
        ):
            index += 1
            continue
        converted.append(_OPTION_REPLACEMENTS.get(argument, argument))
        index += 1
    return converted


def convert_database(entries: Any, compiler: str) -> list[dict[str, Any]]:
    if not isinstance(entries, list):
        raise ValueError("compile database must contain a JSON array")

    converted_entries = []
    for index, entry in enumerate(entries):
        if not isinstance(entry, dict):
            raise ValueError(f"compile database entry {index} must be an object")

        arguments = entry.get("arguments")
        if not isinstance(arguments, list) or not all(
            isinstance(argument, str) for argument in arguments
        ):
            raise ValueError(
                f"compile database entry {index} must contain an arguments array of strings"
            )

        converted_entry = {
            key: value for key, value in entry.items() if key != "command"
        }
        converted_entry["arguments"] = convert_arguments(arguments, compiler)
        converted_entries.append(converted_entry)
    return converted_entries


def write_database(path: Path, entries: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as output_file:
        json.dump(entries, output_file, indent=2)
        output_file.write("\n")


def create_argument_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Convert a GHS compile database for clangd."
    )
    parser.add_argument("database", type=Path, help="raw GHS compile database")
    parser.add_argument("--compiler", required=True, help="clang compiler executable")
    parser.add_argument(
        "--output", required=True, type=Path, help="converted database path"
    )
    parser.add_argument(
        "--clangd-directory",
        required=True,
        type=Path,
        help="directory where clangd expects compile_commands.json",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = create_argument_parser()
    arguments = parser.parse_args(argv)
    try:
        with arguments.database.open("r", encoding="utf-8") as database_file:
            entries = json.load(database_file)
        converted_entries = convert_database(entries, arguments.compiler)
        write_database(arguments.output, converted_entries)

        clangd_database = arguments.clangd_directory / "compile_commands.json"
        clangd_database.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(arguments.output, clangd_database)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
