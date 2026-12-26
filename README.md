# bcheck

Single-binary formatter and linter for YAML, TOML, JSON, Markdown, GitHub Actions, and Dockerfiles. The compiler and runtime are Blood; the shipped `bcheck` binary has no extra runtime dependencies.

## Status

v0.1 is in progress. This tree has the CLI, file discovery, diagnostics, SARIF output, config loading, and the edit/diff core. Per-format parsers, formatters, and lint rules land in later releases. `bcheck check` currently walks matching files and reports no findings. `bcheck fmt` currently leaves file contents unchanged.

## Install

Blood `0.0.23` and Clang 16+ are required to build from source.

```sh
blood build bcheck.main -o ./bcheck
```

## Usage

```sh
bcheck check [--format tty|compact|json|sarif] [PATHS...]
bcheck fmt [--check|--write|--diff] [PATHS...]
bcheck --version
bcheck --help
```

`PATHS` defaults to `.`. Discovery respects `.gitignore` and `.ignore`, skips `.git/`, and still enters `.github/` so workflow and action files are included.

Exit codes:

- `0` — clean
- `1` — findings (`check`) or files that would change (`fmt --check`)
- `2` — usage or I/O error

## Config

If `.bcheck.toml` is present in the working directory, `bcheck` reads:

```toml
exclude = ["vendor/**", "*.generated.json"]
disable = ["yaml.example"]
```

Missing config uses empty exclude and disable lists.

## License

MIT. See [LICENSE](LICENSE).
