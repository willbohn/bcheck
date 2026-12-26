#!/usr/bin/env python3
"""Deterministic multi-format corpus generator for bcheck benchmarks.

Writes a realistic repo tree under --out (default: bench/.corpus) with 40 files
each of JSON, TOML, YAML, Markdown, GitHub Actions workflows, and Dockerfiles.
Half of each format is clean; half contains known violations. The generated
directory is not meant to be committed.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
from pathlib import Path

SEED_NOTE = "bcheck-bench-corpus-v1"
CHECKOUT_SHA = "11d5960a326750d5838078e36cf38b85af677262"
FORMATS = ("json", "toml", "yaml", "markdown", "gha", "docker")
PER_FORMAT = 40
CLEAN_PER_FORMAT = 20


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


def pad_comment_lines(prefix: str, n: int, width: int = 72) -> str:
    lines = []
    for i in range(n):
        body = f"{prefix} filler {i:03d} " + ("x" * max(8, width - 24))
        lines.append(body[:width])
    return "\n".join(lines)


def json_clean(i: int) -> str:
    payload = {
        "name": f"svc-{i:02d}",
        "version": "1.4.0",
        "private": True,
        "description": f"Benchmark service package {i:02d} used to exercise JSON linting.",
        "license": "MIT",
        "scripts": {
            "build": "tsc -p tsconfig.json",
            "test": "node --test",
            "lint": "bcheck check .",
        },
        "dependencies": {
            f"lib-{j:02d}": f"^{1 + (j % 5)}.{j % 10}.0" for j in range(24)
        },
        "keywords": [f"svc-{i:02d}", "bench", "json", "config"],
        "engines": {"node": ">=22"},
        "repository": {"type": "git", "url": f"https://example.invalid/svc-{i:02d}.git"},
    }
    return json.dumps(payload, indent=2) + "\n"


def json_dirty(i: int) -> str:
    kind = i % 4
    if kind == 0:
        # Compact JSON: json.format
        payload = {
            "name": f"dirty-json-{i:02d}",
            "version": "0.0.1",
            "items": list(range(32)),
            "meta": {"owner": "bench", "env": "ci"},
        }
        return json.dumps(payload, separators=(",", ":")) + "\n"
    if kind == 1:
        return (
            "{\n"
            f'  "name": "dup-{i:02d}",\n'
            '  "id": 1,\n'
            '  "id": 2,\n'
            '  "ok": true\n'
            "}\n"
        )
    if kind == 2:
        return (
            "{\n"
            f'  "name": "comma-{i:02d}",\n'
            '  "values": [1, 2, 3,],\n'
            "}\n"
        )
    payload = {
        "name": f"mixed-json-{i:02d}",
        "enabled": True,
        "notes": "compact plus extra keys " + ("n" * 80),
        "list": [{"k": j, "v": f"item-{j}"} for j in range(20)],
    }
    return json.dumps(payload, separators=(",", ":"))


def toml_clean(i: int) -> str:
    deps = "\n".join(f'crate_{j:02d} = "{1 + (j % 4)}.{j % 9}.0"' for j in range(18))
    comments = "\n".join(f"# crate {i:02d} metadata line {n:02d}" for n in range(12))
    return (
        f"{comments}\n"
        "[package]\n"
        f'name = "crate-{i:02d}"\n'
        'version = "0.1.0"\n'
        'edition = "2021"\n'
        'license = "MIT"\n'
        f'description = "Benchmark crate {i:02d}"\n'
        "\n"
        "[dependencies]\n"
        f"{deps}\n"
        "\n"
        "[features]\n"
        "default = [\"std\"]\n"
        "std = []\n"
    )


def toml_dirty(i: int) -> str:
    kind = i % 4
    if kind == 0:
        return (
            f'name="dirty-{i:02d}"\n'
            'version="0.1.0"\n'
            "[dependencies]\n"
            'toml="0.8"\n'
        )
    if kind == 1:
        return (
            "[package]\n"
            f'name = "trail-{i:02d}"  \n'
            'version = "0.1.0"\t\n'
        )
    if kind == 2:
        return (
            "[package]\n"
            f'name = "broken-{i:02d}"\n'
            "version = \n"
        )
    return (
        f'name="mixed-{i:02d}"\n'
        'version = "0.1.0"  \n'
        "[lib]\n"
        'path="src/lib.rs"\n'
    )


def yaml_clean(i: int) -> str:
    ports = "\n".join(
        f"            - name: p{j}\n              containerPort: {8000 + j}" for j in range(8)
    )
    env = "\n".join(
        f"            - name: KEY_{j:02d}\n              value: value-{j:02d}" for j in range(10)
    )
    return (
        f"# Service manifest {i:02d}\n"
        "apiVersion: apps/v1\n"
        "kind: Deployment\n"
        "metadata:\n"
        f"  name: svc-{i:02d}\n"
        "  labels:\n"
        f"    app: svc-{i:02d}\n"
        "spec:\n"
        "  replicas: 2\n"
        "  selector:\n"
        "    matchLabels:\n"
        f"      app: svc-{i:02d}\n"
        "  template:\n"
        "    metadata:\n"
        "      labels:\n"
        f"        app: svc-{i:02d}\n"
        "    spec:\n"
        "      containers:\n"
        "        - name: app\n"
        f"          image: ghcr.io/example/svc-{i:02d}:1.4.0\n"
        "          ports:\n"
        f"{ports}\n"
        "          env:\n"
        f"{env}\n"
    )


def yaml_dirty(i: int) -> str:
    kind = i % 4
    if kind == 0:
        return (
            f"name: trail-{i:02d}  \n"
            "count: 2\n"
            "enabled: true\n"
        )
    if kind == 1:
        return (
            f"name: tabs-{i:02d}\n"
            "nested:\n"
            "\tvalue: 1\n"
        )
    if kind == 2:
        return (
            f"name: dup-{i:02d}\n"
            "id: 1\n"
            "id: 2\n"
        )
    return (
        f"name: truthy-{i:02d}\n"
        "enabled: yes\n"
        "legacy: no\n"
        "flag: on\n"
    )


def markdown_clean(i: int) -> str:
    paragraphs = "\n\n".join(
        f"Paragraph {n:02d} for guide {i:02d} describes the service contract, "
        f"expected inputs, and the lint rules that keep the docs tree consistent."
        for n in range(18)
    )
    return (
        f"# Guide {i:02d}\n"
        "\n"
        f"This document is a clean Markdown fixture for service {i:02d}.\n"
        "\n"
        "## Usage\n"
        "\n"
        f"See the [project README](https://example.invalid/bcheck) and "
        f"<https://example.invalid/docs/{i:02d}>.\n"
        "\n"
        f"{paragraphs}\n"
        "\n"
        "## Example\n"
        "\n"
        "```rust\n"
        "fn main() {\n"
        f'    println!("guide {i:02d}");\n'
        "}\n"
        "```\n"
        "\n"
        "A hard break is allowed.  \n"
        "Next line.\n"
    )


def markdown_dirty(i: int) -> str:
    kind = i % 6
    if kind == 0:
        return f"# Trail {i:02d}\n\nHello world  \nThis line has trailing spaces   \n"
    if kind == 1:
        return f"# Blanks {i:02d}\n\n\nToo many blank lines above.\n"
    if kind == 2:
        return f"# Jump {i:02d}\n\n### Skipped level\n\nBody text.\n"
    if kind == 3:
        return f"# Bare {i:02d}\n\nSee https://example.invalid/bare-{i:02d} for details.\n"
    if kind == 4:
        return f"# Fence {i:02d}\n\n```\ncode without a language\n```\n"
    return f"# First {i:02d}\n\nBody.\n\n# Second heading\n\nMore body.\n"


def gha_clean(i: int) -> str:
    extra = "\n".join(
        f"      - name: step-{n:02d}\n        run: echo step-{n:02d}" for n in range(8)
    )
    return (
        f"name: wf-{i:02d}\n"
        "\n"
        "on:\n"
        "  push:\n"
        "    branches: [main]\n"
        "  pull_request:\n"
        "\n"
        "permissions:\n"
        "  contents: read\n"
        "\n"
        "jobs:\n"
        "  test:\n"
        "    runs-on: ubuntu-24.04\n"
        "    steps:\n"
        f"      - uses: actions/checkout@{CHECKOUT_SHA} # v4.4.0\n"
        "      - run: echo ok\n"
        f"{extra}\n"
    )


def gha_dirty(i: int) -> str:
    kind = i % 4
    if kind == 0:
        return (
            f"name: unpinned-{i:02d}\n"
            "\n"
            "on: push\n"
            "\n"
            "permissions:\n"
            "  contents: read\n"
            "\n"
            "jobs:\n"
            "  test:\n"
            "    runs-on: ubuntu-24.04\n"
            "    steps:\n"
            "      - uses: actions/checkout@v4\n"
            "      - run: echo ok\n"
        )
    if kind == 1:
        return (
            f"name: noperms-{i:02d}\n"
            "\n"
            "on: push\n"
            "\n"
            "jobs:\n"
            "  test:\n"
            "    runs-on: ubuntu-24.04\n"
            "    steps:\n"
            f"      - uses: actions/checkout@{CHECKOUT_SHA}\n"
            "      - run: echo ok\n"
        )
    if kind == 2:
        return (
            f"name: inject-{i:02d}\n"
            "\n"
            "on: issues\n"
            "\n"
            "permissions:\n"
            "  contents: read\n"
            "\n"
            "jobs:\n"
            "  test:\n"
            "    runs-on: ubuntu-24.04\n"
            "    steps:\n"
            "      - run: echo ${{ github.event.issue.title }}\n"
        )
    return (
        f"name: deprecated-{i:02d}\n"
        "\n"
        "on: push\n"
        "\n"
        "permissions:\n"
        "  contents: read\n"
        "\n"
        "jobs:\n"
        "  test:\n"
        "    runs-on: ubuntu-24.04\n"
        "    steps:\n"
        "      - run: echo ::set-output name=foo::bar\n"
    )


def docker_clean(i: int) -> str:
    copies = "\n".join(f"COPY assets/file-{n:02d}.txt /opt/assets/file-{n:02d}.txt" for n in range(10))
    return (
        f"# syntax=docker/dockerfile:1\n"
        f"# service image {i:02d}\n"
        "FROM alpine:3.20\n"
        "WORKDIR /app\n"
        "RUN apk add --no-cache curl ca-certificates\n"
        "COPY README.md /README.md\n"
        f"{copies}\n"
        "USER 65532:65532\n"
        'CMD ["echo", "ok"]\n'
    )


def docker_dirty(i: int) -> str:
    kind = i % 6
    if kind == 0:
        return "FROM ubuntu:latest\nCOPY README.md /README.md\n"
    if kind == 1:
        return "FROM alpine:3.20\nADD app.conf /etc/app.conf\n"
    if kind == 2:
        return "FROM alpine:3.20\nRUN sudo apk add curl\n"
    if kind == 3:
        return "from alpine:3.20\nworkdir /app\ncopy README.md /README.md\n"
    if kind == 4:
        return "FROM alpine:3.20  \nCOPY README.md /README.md\n"
    return (
        "FROM debian:bookworm\n"
        "RUN apt-get update && apt-get install -y curl\n"
    )


CLEAN_WRITERS = {
    "json": json_clean,
    "toml": toml_clean,
    "yaml": yaml_clean,
    "markdown": markdown_clean,
    "gha": gha_clean,
    "docker": docker_clean,
}

DIRTY_WRITERS = {
    "json": json_dirty,
    "toml": toml_dirty,
    "yaml": yaml_dirty,
    "markdown": markdown_dirty,
    "gha": gha_dirty,
    "docker": docker_dirty,
}


def rel_path(fmt: str, i: int, dirty: bool) -> str:
    tag = "dirty" if dirty else "clean"
    if fmt == "json":
        return f"packages/{tag}-{i:02d}/package.json"
    if fmt == "toml":
        return f"crates/{tag}-{i:02d}/Cargo.toml"
    if fmt == "yaml":
        return f"deploy/{tag}-{i:02d}.yaml"
    if fmt == "markdown":
        return f"docs/{tag}-{i:02d}.md"
    if fmt == "gha":
        return f".github/workflows/{tag}-{i:02d}.yml"
    if fmt == "docker":
        return f"docker/{tag}-{i:02d}/Dockerfile"
    raise ValueError(fmt)


def emit_tree(root: Path, dirty_flags: dict[str, list[bool]]) -> list[dict]:
    records = []
    for fmt in FORMATS:
        for i, dirty in enumerate(dirty_flags[fmt]):
            rel = rel_path(fmt, i, dirty)
            text = DIRTY_WRITERS[fmt](i) if dirty else CLEAN_WRITERS[fmt](i)
            write(root / rel, text)
            records.append(
                {
                    "path": rel.replace("\\", "/"),
                    "format": fmt,
                    "dirty": dirty,
                    "bytes": len(text.encode("utf-8")),
                }
            )
    return records


def copy_subset(src_root: Path, dst_root: Path, records: list[dict], dirty: bool) -> None:
    for rec in records:
        if rec["dirty"] != dirty:
            continue
        src = src_root / rec["path"]
        dst = dst_root / rec["path"]
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)


def generate(out: Path) -> dict:
    if out.exists():
        shutil.rmtree(out)
    mixed = out / "mixed"
    clean = out / "clean"
    dirty = out / "dirty"
    flags = {}
    for fmt in FORMATS:
        flags[fmt] = [i >= CLEAN_PER_FORMAT for i in range(PER_FORMAT)]
    records = emit_tree(mixed, flags)
    copy_subset(mixed, clean, records, dirty=False)
    copy_subset(mixed, dirty, records, dirty=True)
    # Keep a README so the tree looks like a repo; it is not part of the 240.
    write(mixed / "README.md", "# bench corpus\n\nGenerated fixture tree.\n")
    write(clean / "README.md", "# bench corpus\n\nGenerated fixture tree.\n")
    write(dirty / "README.md", "# bench corpus\n\nGenerated fixture tree.\n")

    files = [p for p in mixed.rglob("*") if p.is_file() and p.name != "README.md"]
    manifest = {
        "generator": SEED_NOTE,
        "per_format": PER_FORMAT,
        "clean_per_format": CLEAN_PER_FORMAT,
        "file_count": len(records),
        "byte_count": sum(r["bytes"] for r in records),
        "formats": {
            fmt: {
                "files": PER_FORMAT,
                "clean": CLEAN_PER_FORMAT,
                "dirty": PER_FORMAT - CLEAN_PER_FORMAT,
            }
            for fmt in FORMATS
        },
        "records": records,
        "mixed_file_count_including_readme": len(list(p for p in mixed.rglob("*") if p.is_file())),
        "mixed_walk_files": len(files),
    }
    (out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--out",
        default=str(Path(__file__).resolve().parent / ".corpus"),
        help="output directory (default: bench/.corpus)",
    )
    args = parser.parse_args()
    out = Path(args.out).resolve()
    manifest = generate(out)
    print(
        f"wrote {manifest['file_count']} files "
        f"({manifest['byte_count']} bytes) to {out}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
