#!/usr/bin/env bash
# Reproducible bcheck benchmark harness.
# Usage:
#   ./bench/run.sh              # warmup + 7 interleaved runs
#   ./bench/run.sh --runs 7
#   ./bench/run.sh --smoke      # CI: generate, verify, one timed bcheck run
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

RUNS=7
WARMUP=1
SMOKE=0
CORPUS=${BCHECK_BENCH_CORPUS:-/tmp/bcheck-bench-corpus}
OUT_JSON="$ROOT/bench/.last-run.json"
BUILD_CMD=(blood build bcheck.main --release --opt 3 -o "$ROOT/bcheck")

while [[ $# -gt 0 ]]; do
  case "$1" in
    --runs)
      RUNS=${2:?--runs needs a value}
      shift 2
      ;;
    --warmup)
      WARMUP=${2:?--warmup needs a value}
      shift 2
      ;;
    --smoke)
      SMOKE=1
      RUNS=1
      WARMUP=1
      shift
      ;;
    --corpus)
      CORPUS=$2
      shift 2
      ;;
    -h|--help)
      sed -n '2,7p' "$0"
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "$RUNS" -lt 1 ]]; then
  echo "--runs must be >= 1" >&2
  exit 2
fi
if [[ "$SMOKE" -eq 0 && "$RUNS" -lt 7 ]]; then
  echo "full benchmarks require --runs >= 7 (got $RUNS); use --smoke for CI" >&2
  exit 2
fi

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.local/blood:$PATH"

need() {
  command -v "$1" >/dev/null 2>&1
}

have_gnu_time=0
if [[ -x /usr/bin/time ]] && /usr/bin/time -v true >/dev/null 2>&1; then
  have_gnu_time=1
fi

echo "== environment =="
echo "os: $(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}")"
echo "uname: $(uname -srmo)"
echo "cpu: $(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ //' || echo unknown)"
echo "nproc: $(nproc)"
echo "python: $(python3 --version 2>&1)"
echo "blood: $(blood --version 2>/dev/null || echo missing)"
echo "gnu_time_v: $have_gnu_time"

if ! need blood; then
  echo "blood is required on PATH" >&2
  exit 2
fi

echo "== build =="
echo "build_cmd: ${BUILD_CMD[*]}"
blood pkg fetch >/dev/null
"${BUILD_CMD[@]}"
BIN_SIZE=$(wc -c < "$ROOT/bcheck" | tr -d ' ')
echo "binary: $ROOT/bcheck"
echo "binary_bytes: $BIN_SIZE"
"$ROOT/bcheck" --version

echo "== corpus =="
export CORPUS
export BCHECK="$ROOT/bcheck"
python3 "$ROOT/bench/gen_corpus.py" --out "$CORPUS"
# Canonicalize the clean subset so format rules do not fire on generator drift.
"$ROOT/bcheck" fmt --write "$CORPUS/clean" >/dev/null
python3 - "$CORPUS" << 'PY'
import json, shutil, sys
from pathlib import Path
corpus = Path(sys.argv[1])
manifest = json.loads((corpus / "manifest.json").read_text())
for rec in manifest["records"]:
    if rec["dirty"]:
        continue
    src = corpus / "clean" / rec["path"]
    dst = corpus / "mixed" / rec["path"]
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)
    rec["bytes"] = src.stat().st_size
manifest["byte_count"] = sum(r["bytes"] for r in manifest["records"])
(corpus / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(f"clean_files_formatted: {sum(1 for r in manifest['records'] if not r['dirty'])}")
print(f"corpus_files: {manifest['file_count']}")
print(f"corpus_bytes: {manifest['byte_count']}")
for fmt, info in manifest["formats"].items():
    print(f"  {fmt}: {info['files']} files ({info['clean']} clean, {info['dirty']} dirty)")
PY

verify_bcheck() {
  local label=$1
  local path=$2
  local expect=$3
  local out rc
  set +e
  out=$("$ROOT/bcheck" check --format compact "$path" 2>&1)
  rc=$?
  set -e
  if [[ "$rc" -ne "$expect" ]]; then
    echo "verify failed: $label exit $rc (expected $expect)" >&2
    echo "$out" >&2
    exit 1
  fi
  if [[ "$expect" -eq 0 ]]; then
    if [[ -n "$out" ]]; then
      echo "verify failed: $label expected empty diagnostics" >&2
      echo "$out" >&2
      exit 1
    fi
  else
    if [[ -z "$out" ]]; then
      echo "verify failed: $label produced empty diagnostic output" >&2
      exit 1
    fi
    if ! grep -Eq '(error|warning|note)\[' <<<"$out"; then
      echo "verify failed: $label output did not look like diagnostics" >&2
      echo "$out" >&2
      exit 1
    fi
  fi
  echo "verified $label: exit $rc, bytes=${#out}"
}

echo "== verify work =="
verify_bcheck "clean subset" "$CORPUS/clean" 0
verify_bcheck "dirty subset" "$CORPUS/dirty" 1
verify_bcheck "mixed corpus" "$CORPUS/mixed" 1
for fmt_dir in json toml yaml markdown gha docker; do
  :
done
# Per-format dirty slices: pick one dirty file of each format from the mixed tree.
verify_bcheck "dirty json" "$CORPUS/dirty/packages" 1
verify_bcheck "dirty toml" "$CORPUS/dirty/crates" 1
verify_bcheck "dirty yaml" "$CORPUS/dirty/deploy" 1
verify_bcheck "dirty markdown" "$CORPUS/dirty/docs" 1
verify_bcheck "dirty gha" "$CORPUS/dirty/.github/workflows" 1
verify_bcheck "dirty docker" "$CORPUS/dirty/docker" 1
verify_bcheck "clean json" "$CORPUS/clean/packages" 0
verify_bcheck "clean toml" "$CORPUS/clean/crates" 0
verify_bcheck "clean yaml" "$CORPUS/clean/deploy" 0
verify_bcheck "clean markdown" "$CORPUS/clean/docs" 0
verify_bcheck "clean gha" "$CORPUS/clean/.github/workflows" 0
verify_bcheck "clean docker" "$CORPUS/clean/docker" 0

# Tool discovery. Missing tools are skipped and reported.
declare -A TOOL_VERSION=()
declare -A TOOL_PRESENT=()
record_tool() {
  local name=$1
  local version_cmd=$2
  if need "$name"; then
    TOOL_PRESENT[$name]=1
    set +e
    TOOL_VERSION[$name]=$(eval "$version_cmd" 2>/dev/null | head -n 1 | tr -d '\r')
    set -e
    echo "tool $name: ${TOOL_VERSION[$name]}"
  else
    TOOL_PRESENT[$name]=0
    echo "tool $name: skipped (not installed)"
  fi
}

echo "== baseline tools =="
record_tool yamllint "yamllint --version"
record_tool taplo "taplo --version"
record_tool actionlint "actionlint -version"
record_tool hadolint "hadolint --version"
record_tool prettier "prettier --version"
record_tool markdownlint-cli2 "markdownlint-cli2 --help"
if [[ "${TOOL_PRESENT[markdownlint-cli2]}" -eq 0 ]]; then
  record_tool markdownlint "markdownlint --version"
fi

WORKLOAD="$ROOT/bench/workload.sh"

run_workload() {
  "$WORKLOAD" "$1"
}

run_baseline_json() {
  if [[ "${TOOL_PRESENT[prettier]:-0}" -eq 1 ]]; then
    run_workload prettier-json >/dev/null
  else
    return 127
  fi
}
run_baseline_toml() {
  if [[ "${TOOL_PRESENT[taplo]:-0}" -eq 1 ]]; then
    run_workload taplo-toml >/dev/null
  else
    return 127
  fi
}
run_baseline_yaml() {
  if [[ "${TOOL_PRESENT[yamllint]:-0}" -eq 1 ]]; then
    run_workload yamllint-yaml >/dev/null
  else
    return 127
  fi
}
run_baseline_markdown() {
  if [[ "${TOOL_PRESENT[markdownlint-cli2]:-0}" -eq 1 || "${TOOL_PRESENT[markdownlint]:-0}" -eq 1 ]]; then
    run_workload markdownlint-md >/dev/null
  else
    return 127
  fi
}
run_baseline_gha() {
  if [[ "${TOOL_PRESENT[actionlint]:-0}" -eq 1 ]]; then
    run_workload actionlint-gha >/dev/null
  else
    return 127
  fi
}
run_baseline_docker() {
  if [[ "${TOOL_PRESENT[hadolint]:-0}" -eq 1 ]]; then
    run_workload hadolint-docker >/dev/null
  else
    return 127
  fi
}

baseline_available_count() {
  local n=0
  [[ "${TOOL_PRESENT[prettier]:-0}" -eq 1 ]] && n=$((n+1))
  [[ "${TOOL_PRESENT[taplo]:-0}" -eq 1 ]] && n=$((n+1))
  [[ "${TOOL_PRESENT[yamllint]:-0}" -eq 1 ]] && n=$((n+1))
  [[ "${TOOL_PRESENT[markdownlint-cli2]:-0}" -eq 1 || "${TOOL_PRESENT[markdownlint]:-0}" -eq 1 ]] && n=$((n+1))
  [[ "${TOOL_PRESENT[actionlint]:-0}" -eq 1 ]] && n=$((n+1))
  [[ "${TOOL_PRESENT[hadolint]:-0}" -eq 1 ]] && n=$((n+1))
  echo "$n"
}

run_baseline_combined() {
  if [[ "$(baseline_available_count)" -eq 0 ]]; then
    return 127
  fi
  run_workload combined >/dev/null
}

# Verify baseline tools actually ran on the mixed corpus (non-crash).
verify_baseline() {
  local name=$1
  shift
  local rc out
  set +e
  out=$("$@" 2>&1)
  rc=$?
  set -e
  if [[ "$rc" -eq 127 ]]; then
    echo "baseline $name skipped"
    return 0
  fi
  # Exit 0 or 1 are both acceptable (clean vs findings). Crash codes are not.
  if [[ "$rc" -gt 1 ]]; then
    echo "baseline $name crashed or failed to run (exit $rc)" >&2
    echo "$out" >&2
    exit 1
  fi
  echo "verified baseline $name: exit $rc"
}

if [[ "$SMOKE" -eq 0 ]]; then
  echo "== verify baselines =="
  verify_baseline prettier run_baseline_json
  verify_baseline taplo run_baseline_toml
  verify_baseline yamllint run_baseline_yaml
  verify_baseline markdown run_baseline_markdown
  verify_baseline actionlint run_baseline_gha
  verify_baseline hadolint run_baseline_docker
  if [[ "$(baseline_available_count)" -gt 0 ]]; then
    verify_baseline combined run_baseline_combined
  else
    echo "no baseline tools installed; combined comparison skipped"
  fi
fi

# Timing helpers. Writes "ms rss_kb" to stdout.
# Wall clock uses time.perf_counter (millisecond resolution). Peak RSS comes
# from `/usr/bin/time -v` when available, otherwise getrusage.
time_cmd() {
  local tmp ms rss rc
  tmp=$(mktemp)
  set +e
  if [[ "$have_gnu_time" -eq 1 ]]; then
    python3 - "$tmp" "$WORKLOAD" "$@" << 'PY'
import re, subprocess, sys, time
out_path = sys.argv[1]
cmd = sys.argv[2:]
time_out = out_path + ".time"
start = time.perf_counter()
proc = subprocess.run(
    ["/usr/bin/time", "-v", "-o", time_out, *cmd],
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
)
elapsed_ms = int(round((time.perf_counter() - start) * 1000))
text = open(time_out, encoding="utf-8", errors="replace").read()
m = re.search(r"Maximum resident set size \(kbytes\): (\d+)", text)
rss = int(m.group(1)) if m else 0
with open(out_path, "w", encoding="utf-8") as fh:
    fh.write(f"{elapsed_ms} {rss} {proc.returncode}\n")
sys.exit(proc.returncode)
PY
    rc=$?
    read -r ms rss _ < "$tmp"
  else
    python3 - "$tmp" "$WORKLOAD" "$@" << 'PY'
import resource, subprocess, sys, time
out_path = sys.argv[1]
cmd = sys.argv[2:]
start = time.perf_counter()
proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
elapsed_ms = int(round((time.perf_counter() - start) * 1000))
rss = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
# Linux reports kilobytes.
with open(out_path, "w", encoding="utf-8") as fh:
    fh.write(f"{elapsed_ms} {rss} {proc.returncode}\n")
sys.exit(proc.returncode)
PY
    rc=$?
    read -r ms rss _ < "$tmp"
  fi
  set -e
  rm -f "$tmp" "$tmp.time"
  # Findings (exit 1) are expected; crashes are not.
  if [[ "$rc" -gt 1 ]]; then
    echo "timed command failed: $* (exit $rc)" >&2
    exit 1
  fi
  echo "$ms ${rss:-0}"
}

# Interleaved measurement. Workload names are passed to bench/workload.sh.
measure_pair() {
  local label=$1
  local left_fn=$2
  local right_fn=$3
  local left_file=$4
  local right_file=$5
  local i
  : > "$left_file"
  : > "$right_file"
  for ((i = 0; i < WARMUP; i++)); do
    time_cmd "$left_fn" >/dev/null
    if [[ -n "$right_fn" ]]; then
      time_cmd "$right_fn" >/dev/null
    fi
  done
  for ((i = 1; i <= RUNS; i++)); do
    if (( i % 2 == 1 )); then
      time_cmd "$left_fn" >> "$left_file"
      if [[ -n "$right_fn" ]]; then
        time_cmd "$right_fn" >> "$right_file"
      fi
    else
      if [[ -n "$right_fn" ]]; then
        time_cmd "$right_fn" >> "$right_file"
      fi
      time_cmd "$left_fn" >> "$left_file"
    fi
  done
  echo "measured $label ($RUNS runs, warmup $WARMUP)"
}

summarize() {
  python3 - "$1" << 'PY'
import sys
rows = [line.split() for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
ms = sorted(int(r[0]) for r in rows)
rss = sorted(int(r[1]) for r in rows)
def median(xs):
    n = len(xs)
    if n == 0:
        return None
    if n % 2:
        return xs[n // 2]
    return (xs[n // 2 - 1] + xs[n // 2]) / 2
print(f"{median(ms)} {ms[0]} {ms[-1]} {median(rss)} {rss[0]} {rss[-1]} {len(ms)}")
PY
}

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

echo "== measure =="
measure_pair "bcheck mixed" bcheck-mixed "" "$WORKDIR/bcheck_mixed" "$WORKDIR/unused"

BASELINE_COUNT=$(baseline_available_count)
if [[ "$SMOKE" -eq 0 && "$BASELINE_COUNT" -gt 0 ]]; then
  measure_pair "combined mixed" bcheck-mixed combined "$WORKDIR/bcheck_vs" "$WORKDIR/combined"
  if [[ "${TOOL_PRESENT[prettier]:-0}" -eq 1 ]]; then
    measure_pair "json" bcheck-json prettier-json "$WORKDIR/bcheck_json" "$WORKDIR/base_json"
  else
    measure_pair "json" bcheck-json "" "$WORKDIR/bcheck_json" "$WORKDIR/unused_json"
  fi
  if [[ "${TOOL_PRESENT[taplo]:-0}" -eq 1 ]]; then
    measure_pair "toml" bcheck-toml taplo-toml "$WORKDIR/bcheck_toml" "$WORKDIR/base_toml"
  else
    measure_pair "toml" bcheck-toml "" "$WORKDIR/bcheck_toml" "$WORKDIR/unused_toml"
  fi
  if [[ "${TOOL_PRESENT[yamllint]:-0}" -eq 1 ]]; then
    measure_pair "yaml" bcheck-yaml yamllint-yaml "$WORKDIR/bcheck_yaml" "$WORKDIR/base_yaml"
  else
    measure_pair "yaml" bcheck-yaml "" "$WORKDIR/bcheck_yaml" "$WORKDIR/unused_yaml"
  fi
  if [[ "${TOOL_PRESENT[markdownlint-cli2]:-0}" -eq 1 || "${TOOL_PRESENT[markdownlint]:-0}" -eq 1 ]]; then
    measure_pair "markdown" bcheck-markdown markdownlint-md "$WORKDIR/bcheck_md" "$WORKDIR/base_md"
  else
    measure_pair "markdown" bcheck-markdown "" "$WORKDIR/bcheck_md" "$WORKDIR/unused_md"
  fi
  if [[ "${TOOL_PRESENT[actionlint]:-0}" -eq 1 ]]; then
    measure_pair "gha" bcheck-gha actionlint-gha "$WORKDIR/bcheck_gha" "$WORKDIR/base_gha"
  else
    measure_pair "gha" bcheck-gha "" "$WORKDIR/bcheck_gha" "$WORKDIR/unused_gha"
  fi
  if [[ "${TOOL_PRESENT[hadolint]:-0}" -eq 1 ]]; then
    measure_pair "docker" bcheck-docker hadolint-docker "$WORKDIR/bcheck_docker" "$WORKDIR/base_docker"
  else
    measure_pair "docker" bcheck-docker "" "$WORKDIR/bcheck_docker" "$WORKDIR/unused_docker"
  fi
elif [[ "$SMOKE" -eq 0 ]]; then
  echo "skipping baseline timings: no tools installed"
  measure_pair "json" bcheck-json "" "$WORKDIR/bcheck_json" "$WORKDIR/unused_json"
  measure_pair "toml" bcheck-toml "" "$WORKDIR/bcheck_toml" "$WORKDIR/unused_toml"
  measure_pair "yaml" bcheck-yaml "" "$WORKDIR/bcheck_yaml" "$WORKDIR/unused_yaml"
  measure_pair "markdown" bcheck-markdown "" "$WORKDIR/bcheck_md" "$WORKDIR/unused_md"
  measure_pair "gha" bcheck-gha "" "$WORKDIR/bcheck_gha" "$WORKDIR/unused_gha"
  measure_pair "docker" bcheck-docker "" "$WORKDIR/bcheck_docker" "$WORKDIR/unused_docker"
fi

print_row() {
  local name=$1
  local file=$2
  if [[ ! -s "$file" ]]; then
    printf '%-22s %s\n' "$name" "skipped"
    return
  fi
  read -r med mn mx rss_med rss_min rss_max n <<<"$(summarize "$file")"
  printf '%-22s n=%s  median=%s ms  range=%s-%s ms  rss_median=%s kB  rss_range=%s-%s kB\n' \
    "$name" "$n" "$med" "$mn" "$mx" "$rss_med" "$rss_min" "$rss_max"
}

echo "== results =="
echo "runs: $RUNS"
echo "warmup: $WARMUP"
echo "smoke: $SMOKE"
echo "binary_bytes: $BIN_SIZE"
print_row "bcheck mixed" "$WORKDIR/bcheck_mixed"
if [[ -s "$WORKDIR/bcheck_vs" ]]; then
  print_row "bcheck mixed (vs)" "$WORKDIR/bcheck_vs"
  print_row "combined toolchain" "$WORKDIR/combined"
fi
print_row "bcheck json" "$WORKDIR/bcheck_json"
print_row "prettier json" "$WORKDIR/base_json"
print_row "bcheck toml" "$WORKDIR/bcheck_toml"
print_row "taplo toml" "$WORKDIR/base_toml"
print_row "bcheck yaml" "$WORKDIR/bcheck_yaml"
print_row "yamllint yaml" "$WORKDIR/base_yaml"
print_row "bcheck markdown" "$WORKDIR/bcheck_md"
print_row "markdownlint md" "$WORKDIR/base_md"
print_row "bcheck gha" "$WORKDIR/bcheck_gha"
print_row "actionlint gha" "$WORKDIR/base_gha"
print_row "bcheck docker" "$WORKDIR/bcheck_docker"
print_row "hadolint docker" "$WORKDIR/base_docker"

python3 - "$OUT_JSON" "$WORKDIR" "$BIN_SIZE" "$RUNS" "$WARMUP" "$SMOKE" "$CORPUS" << 'PY'
import json, os, platform, sys
from pathlib import Path

out, work, bin_size, runs, warmup, smoke, corpus = sys.argv[1:]
work = Path(work)
corpus = Path(corpus)
manifest = json.loads((corpus / "manifest.json").read_text())

def load(name):
    path = work / name
    if not path.exists() or path.stat().st_size == 0:
        return None
    rows = [line.split() for line in path.read_text().splitlines() if line.strip()]
    ms = sorted(int(r[0]) for r in rows)
    rss = sorted(int(r[1]) for r in rows)
    def median(xs):
        n = len(xs)
        if n % 2:
            return xs[n // 2]
        return (xs[n // 2 - 1] + xs[n // 2]) / 2
    return {
        "n": len(ms),
        "median_ms": median(ms),
        "min_ms": ms[0],
        "max_ms": ms[-1],
        "median_rss_kb": median(rss),
        "min_rss_kb": rss[0],
        "max_rss_kb": rss[-1],
        "samples_ms": [int(r[0]) for r in rows],
        "samples_rss_kb": [int(r[1]) for r in rows],
    }

cpu = "unknown"
try:
    for line in open("/proc/cpuinfo", encoding="utf-8"):
        if line.startswith("model name"):
            cpu = line.split(":", 1)[1].strip()
            break
except OSError:
    pass

payload = {
    "os": platform.platform(),
    "cpu": cpu,
    "nproc": os.cpu_count(),
    "binary_bytes": int(bin_size),
    "runs": int(runs),
    "warmup": int(warmup),
    "smoke": smoke == "1",
    "corpus_files": manifest["file_count"],
    "corpus_bytes": manifest["byte_count"],
    "results": {
        "bcheck_mixed": load("bcheck_mixed"),
        "bcheck_mixed_vs": load("bcheck_vs"),
        "combined": load("combined"),
        "bcheck_json": load("bcheck_json"),
        "prettier_json": load("base_json"),
        "bcheck_toml": load("bcheck_toml"),
        "taplo_toml": load("base_toml"),
        "bcheck_yaml": load("bcheck_yaml"),
        "yamllint_yaml": load("base_yaml"),
        "bcheck_markdown": load("bcheck_md"),
        "markdownlint_md": load("base_md"),
        "bcheck_gha": load("bcheck_gha"),
        "actionlint_gha": load("base_gha"),
        "bcheck_docker": load("bcheck_docker"),
        "hadolint_docker": load("base_docker"),
    },
}
Path(out).write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"wrote {out}")
PY

echo "benchmark complete"
