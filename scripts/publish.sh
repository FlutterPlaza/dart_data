#!/usr/bin/env bash
set -euo pipefail

# ---------------------------------------------------------------------------
# dart_data publish script
#
# Publishes packages to pub.dev in dependency order, handling the
# path → hosted dependency swap automatically.
#
# Usage:
#   bash scripts/publish.sh                  # publish all packages
#   bash scripts/publish.sh --dry-run        # validate only
#   bash scripts/publish.sh --package dart_data_rest  # single package
#   bash scripts/publish.sh --force          # skip confirmation prompt
# ---------------------------------------------------------------------------

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Publish order (dependency order matters)
ALL_PACKAGES=(
  dart_data
  dart_data_generator
  dart_data_rest
  dart_data_firebase
  dart_data_supabase
)

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DRY_RUN=false
FORCE=false
SINGLE_PACKAGE=""

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case $1 in
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --force)
      FORCE=true
      shift
      ;;
    --package)
      SINGLE_PACKAGE="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: $0 [--dry-run] [--force] [--package <name>]"
      echo ""
      echo "Options:"
      echo "  --dry-run          Validate only, do not publish"
      echo "  --force            Skip confirmation prompt"
      echo "  --package <name>   Publish a single package"
      exit 0
      ;;
    *)
      echo -e "${RED}Unknown option: $1${NC}"
      exit 1
      ;;
  esac
done

# Determine which packages to process
if [[ -n "$SINGLE_PACKAGE" ]]; then
  PACKAGES=("$SINGLE_PACKAGE")
else
  PACKAGES=("${ALL_PACKAGES[@]}")
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
success() { echo -e "${GREEN}[OK]${NC}   $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail()    { echo -e "${RED}[FAIL]${NC} $*"; exit 1; }

get_pkg_dir() {
  echo "$REPO_ROOT/packages/$1"
}

get_version() {
  local pubspec="$1/pubspec.yaml"
  grep '^version:' "$pubspec" | head -1 | awk '{print $2}'
}

# Track modified files for cleanup
MODIFIED_FILES=()

cleanup() {
  for f in "${MODIFIED_FILES[@]}"; do
    if [[ -f "${f}.publish_backup" ]]; then
      mv "${f}.publish_backup" "$f"
      info "Reverted $f"
    fi
  done
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Swap path deps → hosted version deps in a pubspec
# ---------------------------------------------------------------------------
swap_deps_to_hosted() {
  local pubspec="$1"
  local version="$2"

  # Back up the original
  cp "$pubspec" "${pubspec}.publish_backup"
  MODIFIED_FILES+=("$pubspec")

  # Remove 'publish_to: none' line
  sed -i.tmp '/^publish_to: none$/d' "$pubspec"

  # Remove 'resolution: workspace' line
  sed -i.tmp '/^resolution: workspace$/d' "$pubspec"

  # Replace multi-line path deps with hosted version.
  # Pattern: "  dart_data:\n    path: ../dart_data" → "  dart_data: ^version"
  # Use perl for multi-line replacement
  perl -i -0pe "s/  dart_data:\n    path: [^\n]+/  dart_data: ^${version}/g" "$pubspec"

  # Clean up sed temp files
  rm -f "${pubspec}.tmp"
}

revert_pubspec() {
  local pubspec="$1"
  if [[ -f "${pubspec}.publish_backup" ]]; then
    mv "${pubspec}.publish_backup" "$pubspec"
    # Remove from MODIFIED_FILES array
    local new_arr=()
    for f in "${MODIFIED_FILES[@]}"; do
      [[ "$f" != "$pubspec" ]] && new_arr+=("$f")
    done
    MODIFIED_FILES=("${new_arr[@]}")
  fi
}

# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------
preflight() {
  local pkg_name="$1"
  local pkg_dir
  pkg_dir="$(get_pkg_dir "$pkg_name")"

  info "Pre-flight: $pkg_name"

  # Check directory exists
  [[ -d "$pkg_dir" ]] || fail "Package directory not found: $pkg_dir"

  # Check CHANGELOG.md
  [[ -f "$pkg_dir/CHANGELOG.md" ]] || fail "$pkg_name: CHANGELOG.md not found"
  [[ -s "$pkg_dir/CHANGELOG.md" ]] || fail "$pkg_name: CHANGELOG.md is empty"
  success "$pkg_name: CHANGELOG.md exists"

  # Check LICENSE
  [[ -f "$pkg_dir/LICENSE" ]] || fail "$pkg_name: LICENSE not found"
  success "$pkg_name: LICENSE exists"

  # Check version
  local version
  version="$(get_version "$pkg_dir")"
  [[ -n "$version" ]] || fail "$pkg_name: version not found in pubspec.yaml"
  success "$pkg_name: version=$version"

  # Verify consistent versions across all packages
  local expected_version
  expected_version="$(get_version "$(get_pkg_dir "${ALL_PACKAGES[0]}")")"
  if [[ "$version" != "$expected_version" ]]; then
    fail "$pkg_name: version $version does not match ${ALL_PACKAGES[0]} version $expected_version"
  fi

  # Run dart analyze
  info "$pkg_name: Running dart analyze..."
  (cd "$pkg_dir" && dart analyze --fatal-infos) || fail "$pkg_name: dart analyze failed"
  success "$pkg_name: dart analyze passed"

  # Run tests if test directory exists
  if [[ -d "$pkg_dir/test" ]]; then
    info "$pkg_name: Running tests..."
    (cd "$pkg_dir" && dart test) || fail "$pkg_name: tests failed"
    success "$pkg_name: tests passed"
  else
    warn "$pkg_name: No test directory, skipping tests"
  fi

  # Dry-run publish check (with swapped deps)
  local pubspec="$pkg_dir/pubspec.yaml"
  swap_deps_to_hosted "$pubspec" "$version"

  info "$pkg_name: Running dart pub publish --dry-run..."
  (cd "$pkg_dir" && dart pub publish --dry-run) || {
    revert_pubspec "$pubspec"
    fail "$pkg_name: dart pub publish --dry-run failed"
  }
  success "$pkg_name: publish dry-run passed"

  revert_pubspec "$pubspec"
}

# ---------------------------------------------------------------------------
# Publish a single package
# ---------------------------------------------------------------------------
publish_package() {
  local pkg_name="$1"
  local pkg_dir
  pkg_dir="$(get_pkg_dir "$pkg_name")"
  local pubspec="$pkg_dir/pubspec.yaml"
  local version
  version="$(get_version "$pkg_dir")"

  info "Publishing $pkg_name v$version..."

  # Swap deps
  swap_deps_to_hosted "$pubspec" "$version"

  # Publish
  if [[ "$DRY_RUN" == true ]]; then
    info "$pkg_name: DRY RUN — skipping actual publish"
    (cd "$pkg_dir" && dart pub publish --dry-run)
  else
    (cd "$pkg_dir" && dart pub publish --force) || {
      revert_pubspec "$pubspec"
      fail "$pkg_name: publish failed"
    }
    success "$pkg_name: published successfully"
  fi

  # Revert
  revert_pubspec "$pubspec"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
  echo ""
  echo -e "${BLUE}========================================${NC}"
  echo -e "${BLUE}  dart_data Publish Pipeline${NC}"
  if [[ "$DRY_RUN" == true ]]; then
    echo -e "${YELLOW}  MODE: DRY RUN${NC}"
  fi
  echo -e "${BLUE}========================================${NC}"
  echo ""

  # Pre-flight for all packages
  info "Running pre-flight checks..."
  echo ""
  for pkg in "${PACKAGES[@]}"; do
    preflight "$pkg"
    echo ""
  done

  success "All pre-flight checks passed!"
  echo ""

  # Confirmation
  if [[ "$DRY_RUN" == false && "$FORCE" == false ]]; then
    echo -e "${YELLOW}Ready to publish ${#PACKAGES[@]} package(s) to pub.dev.${NC}"
    read -rp "Continue? [y/N] " confirm
    if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
      info "Aborted."
      exit 0
    fi
  fi

  # Publish each package
  for i in "${!PACKAGES[@]}"; do
    publish_package "${PACKAGES[$i]}"

    # Wait between publishes (skip for last package and dry runs)
    if [[ "$DRY_RUN" == false && $i -lt $(( ${#PACKAGES[@]} - 1 )) ]]; then
      info "Waiting 30s for pub.dev propagation..."
      sleep 30
    fi
  done

  echo ""
  success "All done!"
}

main
