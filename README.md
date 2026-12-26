# bcheck

Single-binary formatter and linter for YAML, TOML, JSON, Markdown, GitHub Actions, and Dockerfiles. The compiler and runtime are Blood; the shipped `bcheck` binary has no extra runtime dependencies.

## Status

v0.1 is in progress. JSON, TOML, YAML, GitHub Actions, and Markdown formatters, validators, and lint rules are implemented. Dockerfiles are discovered but not yet checked or rewritten.

## Install

Blood `0.0.23` and Clang 16+ are required to build from source.

```sh
blood build bcheck.main -o ./bcheck
```

## Usage

```sh
bcheck check [--format tty|compact|text|json|sarif] [--fix] [PATHS...]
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
