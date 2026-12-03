#!/usr/bin/env bash
# Package a clean, audited GitHub source release ZIP + SHA-256 checksum.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -n "${BILI_VERSION:-}" ]; then
  VERSION="$BILI_VERSION"
else
  VERSION="$(sed -nE 's/^VERSION="\$\{BILI_VERSION:-([^}]+)\}"/\1/p' "$ROOT/tools/build.sh" | head -n1)"
fi
if [ -z "$VERSION" ]; then
  echo "Error: failed to determine version from tools/build.sh or BILI_VERSION." >&2
  exit 1
fi

STAGE_DIR="/tmp/biliview_github_stage_$$"
OUT_ZIP="$ROOT/BiliView_GitHub_v${VERSION}.zip"
OUT_SHA="${OUT_ZIP}.sha256"

cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/core" "$STAGE_DIR/tools" "$STAGE_DIR/docs/screenshots" "$STAGE_DIR/docs/assets"

echo "[1/4] Staging clean public repository tree (v${VERSION})"
cp -p "$ROOT/core/Cargo.toml" "$STAGE_DIR/core/"
cp -p "$ROOT/core/Cargo.lock" "$STAGE_DIR/core/"
cp -Rp "$ROOT/core/src" "$STAGE_DIR/core/src"
cp -Rp "$ROOT/core/include" "$STAGE_DIR/core/include"

cp -Rp "$ROOT/ios" "$STAGE_DIR/ios"

cp -p "$ROOT/tools/build.sh" "$STAGE_DIR/tools/"
cp -p "$ROOT/tools/check_design.py" "$STAGE_DIR/tools/"
cp -p "$ROOT/tools/generate_original_assets.py" "$STAGE_DIR/tools/"
cp -p "$ROOT/tools/generate_biliview_icon.py" "$STAGE_DIR/tools/"
cp -p "$ROOT/tools/package_github_release.sh" "$STAGE_DIR/tools/"

for doc_name in ARCHITECTURE.md DESIGN.md KNOWN_ISSUES.md; do
  if [ -f "$ROOT/docs/$doc_name" ]; then
    cp -p "$ROOT/docs/$doc_name" "$STAGE_DIR/docs/$doc_name"
  fi
done
for shot_file in "$ROOT"/docs/screenshots/*.png "$ROOT"/docs/screenshots/*.jpg; do
  if [ -f "$shot_file" ]; then
    cp -p "$shot_file" "$STAGE_DIR/docs/screenshots/"
  fi
done
for asset_file in "$ROOT"/docs/assets/*.png "$ROOT"/docs/assets/*.svg; do
  if [ -f "$asset_file" ]; then
    cp -p "$asset_file" "$STAGE_DIR/docs/assets/"
  fi
done

cp -Rp "$ROOT/.github" "$STAGE_DIR/.github"
cp -p "$ROOT/.gitignore" "$STAGE_DIR/"

for root_doc in \
  README.md \
  CHANGELOG.md \
  LICENSE \
  THIRD_PARTY_NOTICES.md \
  CONTRIBUTING.md \
  SECURITY.md; do
  if [ ! -f "$ROOT/$root_doc" ]; then
    echo "Error: missing required public file: $root_doc" >&2
    exit 1
  fi
  cp -p "$ROOT/$root_doc" "$STAGE_DIR/$root_doc"
done

# Strip OS/editor metadata inside staging directory.
find "$STAGE_DIR" \( -name '.DS_Store' -o -name '*.swp' -o -name '*.swo' -o -name '*~' \) -delete

echo "[2/4] Verifying exclusions & automated hygiene gates"

# Gate 0: Forbidden internal files & directories must not appear in staging.
FORBIDDEN_PATHS=(
  "AGENTS.md"
  "HANDOFF.md"
  "PROJECT_STATUS.md"
  "REVIEW_REPORT.md"
  "SKILLS_USAGE.md"
  "PRODUCT.md"
  "ROADMAP.md"
  ".agents"
  "docs/design_references"
  "docs/DESIGN_AUDIT_STAGE1.md"
  "docs/DESIGN_AUDIT_STAGE2.md"
  "docs/INTERACTIONS.md"
  "core/target"
  "build"
  "artifacts"
  "review"
  "sdk"
  "交接历史"
  "历史交付"
  "历史评审"
)
for rel_forbidden in "${FORBIDDEN_PATHS[@]}"; do
  if [ -e "$STAGE_DIR/$rel_forbidden" ]; then
    echo "FAIL [ZERO_DESIGN_REFS]: forbidden internal path staged: $rel_forbidden" >&2
    exit 1
  fi
done
echo "PASS ZERO_DESIGN_REFS (no docs/design_references or internal artifacts)"

# Gate 1: Zero UDID (specific device prefix or standalone 40-hex string).
if grep -rnE '0[e]803b7a|(^|[^0-9a-fA-F])[0-9a-fA-F]{40}([^0-9a-fA-F]|$)' "$STAGE_DIR"; then
  echo "FAIL [ZERO_UDID]: potential device UDID or 40-hex identifier detected." >&2
  exit 1
fi
echo "PASS ZERO_UDID"

# Gate 2: Zero local filesystem paths.
if grep -rnE '/[U]sers/|/[v]ar/mobile/Containers/' "$STAGE_DIR"; then
  echo "FAIL [ZERO_LOCAL_PATH]: local filesystem path detected." >&2
  exit 1
fi
echo "PASS ZERO_LOCAL_PATH"

# Gate 3: Zero synchronous NSLog calls in ios/.
if grep -rn 'NSLog(' "$STAGE_DIR/ios"; then
  echo "FAIL [ZERO_NSLOG]: synchronous NSLog( detected in ios/." >&2
  exit 1
fi
echo "PASS ZERO_NSLOG"

# Gate 4: Zero credentials / cookie leaks.
if grep -rnE '[S]ESSDATA=[A-Za-z0-9_%-]{24,}|[b]ili_jct=[0-9a-fA-F]{24,}|[D]edeUserID=[0-9]{6,}' "$STAGE_DIR"; then
  echo "FAIL [ZERO_CRED]: potential credential token detected." >&2
  exit 1
fi
echo "PASS ZERO_CRED"

# Gate 5: Zero compiled binaries, archives, logs, or Mach-O objects.
BIN_MATCHES="$(find "$STAGE_DIR" \( -type f \( -name '*.ipa' -o -name '*.zip' -o -name '*.sha256' -o -name '*.a' -o -name '*.o' -o -name '*.ips' -o -name '*.log' -o -name '.DS_Store' \) -o -type d -name '*.dSYM' \))"
if [ -n "$BIN_MATCHES" ]; then
  echo "FAIL [ZERO_BINARIES]: disallowed artifact files staged:" >&2
  echo "$BIN_MATCHES" >&2
  exit 1
fi
MACHO_MATCHES="$(find "$STAGE_DIR" -type f -exec file -b {} + | grep -E 'Mach-O|current ar archive' || true)"
if [ -n "$MACHO_MATCHES" ]; then
  echo "FAIL [ZERO_BINARIES]: compiled Mach-O or static archive binary detected in stage." >&2
  exit 1
fi
echo "PASS ZERO_BINARIES"

# Gate 6: CI YAML syntax, shell syntax, and design check inside staged tree.
if command -v ruby >/dev/null 2>&1; then
  ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$STAGE_DIR/.github/workflows/ci.yml"
elif python3 -c 'import yaml' >/dev/null 2>&1; then
  python3 -c 'import sys, yaml; yaml.safe_load(open(sys.argv[1], encoding="utf-8"))' "$STAGE_DIR/.github/workflows/ci.yml"
else
  echo "FAIL [CI_YML_SYNTAX]: neither ruby nor PyYAML available to validate ci.yml." >&2
  exit 1
fi
bash -n "$STAGE_DIR/tools/build.sh"
bash -n "$STAGE_DIR/tools/package_github_release.sh"
python3 "$STAGE_DIR/tools/check_design.py" >/dev/null
echo "PASS CI_YML_SYNTAX"

echo "[3/4] Creating clean GitHub release archive"
rm -f "$OUT_ZIP" "$OUT_SHA"
(
  cd "$STAGE_DIR"
  zip -qry "$OUT_ZIP" .
)
(
  cd "$ROOT"
  shasum -a 256 "$(basename "$OUT_ZIP")" > "$OUT_SHA"
)
unzip -tq "$OUT_ZIP" >/dev/null

echo "[4/4] Package summary"
python3 - "$STAGE_DIR" "$OUT_ZIP" "$OUT_SHA" <<'PY'
import pathlib, sys

stage = pathlib.Path(sys.argv[1])
out_zip = pathlib.Path(sys.argv[2])
out_sha = pathlib.Path(sys.argv[3])

all_files = [p for p in stage.rglob("*") if p.is_file()]
total_bytes = sum(p.stat().st_size for p in all_files)

rs_files = sorted((stage / "core" / "src").rglob("*.rs"))
rs_lines = sum(p.read_text(encoding="utf-8", errors="replace").count("\n") for p in rs_files)
rs_bytes = sum(p.stat().st_size for p in rs_files)

objc_files = sorted(
    [p for p in (stage / "ios").rglob("*") if p.is_file() and p.suffix in {".h", ".m"}]
)
objc_lines = sum(p.read_text(encoding="utf-8", errors="replace").count("\n") for p in objc_files)
objc_bytes = sum(p.stat().st_size for p in objc_files)

zip_bytes = out_zip.stat().st_size
sha_line = out_sha.read_text(encoding="utf-8").strip()

print(f"Archive:          {out_zip.name}")
print(f"SHA-256:          {sha_line}")
print(f"Staged files:     {len(all_files)}")
print(f"Uncompressed:     {total_bytes:,} bytes ({total_bytes / (1024 * 1024):.2f} MiB)")
print(f"ZIP size:         {zip_bytes:,} bytes ({zip_bytes / (1024 * 1024):.2f} MiB)")
print(f"Rust sources:     {len(rs_files)} files, {rs_lines:,} lines, {rs_bytes:,} bytes ({rs_bytes / 1024:.1f} KiB)")
print(f"ObjC sources:     {len(objc_files)} files, {objc_lines:,} lines, {objc_bytes:,} bytes ({objc_bytes / (1024 * 1024):.2f} MiB)")
PY
