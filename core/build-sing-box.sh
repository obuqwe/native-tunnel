#!/usr/bin/env bash
set -euo pipefail

# Build the sing-box core used by NativeVPN.
#
# Defaults:
#   CORE_FLAVOR=lx        -> https://github.com/Leadaxe/sing-box-lx.git (branch: lx)
#   CORE_FLAVOR=upstream  -> https://github.com/SagerNet/sing-box.git (branch: stable)
#   target                 -> darwin/arm64, CGO disabled
#   output                 -> build/sing-box (ad-hoc signed)
#
# Optional overrides:
#   TARGET_ARCH=...       target architecture: arm64 (default), amd64, or x86_64 (mapped to GOARCH=amd64)
#   OUTPUT_PATH=...       output binary path (default: build/sing-box)
#   CORE_BRANCH=...       override the tracked branch
#   CORE_VERSION=...      override the version stamped into the binary
#   CORE_EXTRA_TAGS=...   extra comma/space-separated build tags (validated)
#   CORE_GOOS/CORE_GOARCH override the target OS/arch (TARGET_ARCH takes precedence)
#   CORE_NO_SIGN=1        skip ad-hoc codesigning (not recommended)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

CORE_FLAVOR="${CORE_FLAVOR:-lx}"
case "$CORE_FLAVOR" in
  lx)
    CORE_REPO="https://github.com/Leadaxe/sing-box-lx.git"
    DEFAULT_BRANCH="lx"
    ;;
  upstream)
    CORE_REPO="https://github.com/SagerNet/sing-box.git"
    DEFAULT_BRANCH="stable"
    ;;
  *)
    echo "error: CORE_FLAVOR must be 'lx' or 'upstream' (got '$CORE_FLAVOR')" >&2
    exit 2
    ;;
esac

CORE_BRANCH="${CORE_BRANCH:-$DEFAULT_BRANCH}"
CACHE_DIR="$ROOT_DIR/.cache/sing-box-${CORE_FLAVOR}"
BUILD_DIR="$ROOT_DIR/build"
OUTPUT="${OUTPUT_PATH:-$BUILD_DIR/sing-box}"
case "$OUTPUT" in
  /*) ;;
  *) OUTPUT="$ROOT_DIR/$OUTPUT" ;;
esac
TARGET_GOOS="${CORE_GOOS:-darwin}"
TARGET_ARCH="${TARGET_ARCH:-${CORE_GOARCH:-arm64}}"
case "$TARGET_ARCH" in
  arm64)
    TARGET_GOARCH="arm64"
    ;;
  amd64|x86_64)
    TARGET_GOARCH="amd64"
    ;;
  *)
    echo "error: TARGET_ARCH must be 'arm64', 'amd64', or 'x86_64' (got '$TARGET_ARCH')" >&2
    exit 2
    ;;
esac

for command_name in git go; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "error: required command '$command_name' was not found in PATH" >&2
    exit 1
  fi
done
if [[ "${CORE_NO_SIGN:-0}" != "1" ]] && ! command -v codesign >/dev/null 2>&1; then
  echo "error: 'codesign' was not found in PATH" >&2
  exit 1
fi

OUTPUT_DIR="$(dirname "$OUTPUT")"
OUTPUT_BASENAME="$(basename "$OUTPUT")"
mkdir -p "$ROOT_DIR/.cache" "$BUILD_DIR" "$OUTPUT_DIR"

if [[ ! -e "$CACHE_DIR" ]]; then
  echo "==> Cloning $CORE_REPO ($CORE_BRANCH)"
  git clone --depth 1 --single-branch --branch "$CORE_BRANCH" "$CORE_REPO" "$CACHE_DIR"
elif [[ ! -e "$CACHE_DIR/.git" ]]; then
  echo "error: $CACHE_DIR exists but is not a git repository" >&2
  exit 1
else
  ACTUAL_ORIGIN="$(git -C "$CACHE_DIR" remote get-url origin)"
  if [[ "$ACTUAL_ORIGIN" != "$CORE_REPO" ]]; then
    echo "error: $CACHE_DIR origin is '$ACTUAL_ORIGIN', expected '$CORE_REPO'" >&2
    exit 1
  fi
  echo "==> Updating $CACHE_DIR ($CORE_BRANCH)"
  git -C "$CACHE_DIR" fetch --depth 1 --prune origin "$CORE_BRANCH"
  git -C "$CACHE_DIR" checkout --detach --quiet FETCH_HEAD
fi

update_build_submodules() {
  [[ -f "$CACHE_DIR/.gitmodules" ]] || return 0

  local submodule_paths=()
  local line path
  while IFS= read -r line; do
    path="${line##* }"
    case "$path" in
      submodules/*) submodule_paths+=("$path") ;;
    esac
  done < <(git -C "$CACHE_DIR" config -f .gitmodules --get-regexp '^submodule\..*\.path$' || true)

  if (( ${#submodule_paths[@]} > 0 )); then
    echo "==> Updating build submodules: ${submodule_paths[*]}"
    git -C "$CACHE_DIR" submodule sync -- "${submodule_paths[@]}"
    git -C "$CACHE_DIR" submodule update --init --recursive --depth 1 -- "${submodule_paths[@]}"
  fi
}
update_build_submodules

export GOTOOLCHAIN=auto

CORE_COMMIT="$(git -C "$CACHE_DIR" rev-parse HEAD)"

DIRTY_SUFFIX=""
if [[ -n "$(git -C "$CACHE_DIR" status --porcelain --untracked-files=no)" ]]; then
  DIRTY_SUFFIX="-dirty"
  echo "warning: cached source tree has local modifications; version gets a -dirty suffix" >&2
fi

resolve_version() {
  if [[ -n "${CORE_VERSION:-}" ]]; then
    printf '%s' "$CORE_VERSION"
    return
  fi

  local exact_tag upstream_version short_commit
  exact_tag="$(git -C "$CACHE_DIR" describe --tags --exact-match HEAD 2>/dev/null || true)"
  if [[ -n "$exact_tag" ]]; then
    printf '%s%s' "${exact_tag#v}" "$DIRTY_SUFFIX"
    return
  fi

  short_commit="$(git -C "$CACHE_DIR" rev-parse --short=8 HEAD)"
  upstream_version=""
  if [[ -f "$CACHE_DIR/upstream.version" ]]; then
    upstream_version="$(tr -d '[:space:]' < "$CACHE_DIR/upstream.version")"
  fi

  if [[ "$CORE_FLAVOR" == "lx" && -n "$upstream_version" ]]; then
    printf '%s-lx.git.%s%s' "$upstream_version" "$short_commit" "$DIRTY_SUFFIX"
  elif [[ -n "$upstream_version" ]]; then
    printf '%s+git.%s%s' "$upstream_version" "$short_commit" "$DIRTY_SUFFIX"
  else
    printf 'git-%s%s' "$short_commit" "$DIRTY_SUFFIX"
  fi
}

CORE_VERSION="$(resolve_version)"

# Build a searchable set of build tags that actually exist in the checked-out
# sources: Makefile tag lists plus //go:build lines from the relevant packages
# and the two local sing-tun/wireguard-go submodules.
SOURCE_TAG_TEXT="$(
  {
    grep -h -E '^(LX_TAGS[[:space:]]*[?:]?=|TAGS[[:space:]]*[?:]?=)' \
      "$CACHE_DIR/Makefile.lx" "$CACHE_DIR/Makefile" 2>/dev/null || true
    cat "$CACHE_DIR"/release/DEFAULT_BUILD_TAGS* 2>/dev/null || true

    for source_dir in \
      "$CACHE_DIR/include" \
      "$CACHE_DIR/common" \
      "$CACHE_DIR/protocol" \
      "$CACHE_DIR/route" \
      "$CACHE_DIR/transport" \
      "$CACHE_DIR/service" \
      "$CACHE_DIR/experimental" \
      "$CACHE_DIR/submodules/sing-tun" \
      "$CACHE_DIR/submodules/wireguard-go"; do
      if [[ -d "$source_dir" ]]; then
        find "$source_dir" -type f -name '*.go' -exec grep -h '^//go:build ' {} + 2>/dev/null || true
      fi
    done
  } | tr '\n\t\r,' '     ' | sed 's/[!&|()=?:]/ /g'
)"

has_source_tag() {
  case " $SOURCE_TAG_TEXT " in
    *" $1 "*) return 0 ;;
    *) return 1 ;;
  esac
}

is_forbidden_tag() {
  case "$1" in
    with_tailscale|with_v2ray_api|with_acme|with_dhcp|with_naive|with_naive_outbound|with_purego)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

SELECTED_TAG_LIST=""
add_tag() {
  local tag="$1"

  case "$tag" in
    ""|*[!A-Za-z0-9_.-]*)
      echo "error: invalid build tag '$tag'" >&2
      exit 1
      ;;
  esac

  if is_forbidden_tag "$tag"; then
    echo "error: forbidden build tag requested: $tag" >&2
    exit 1
  fi
  if ! has_source_tag "$tag"; then
    echo "error: build tag '$tag' was not found in Makefile/Makefile.lx/go:build tags" >&2
    exit 1
  fi

  case " $SELECTED_TAG_LIST " in
    *" $tag "*) ;;
    *) SELECTED_TAG_LIST="${SELECTED_TAG_LIST:+$SELECTED_TAG_LIST }$tag" ;;
  esac
}

for tag in \
  with_gvisor \
  with_quic \
  with_wireguard \
  with_utls \
  with_clash_api \
  badlinkname \
  tfogo_checklinkname0 \
  http2legacy; do
  add_tag "$tag"
done

if [[ "$CORE_FLAVOR" == "lx" ]]; then
  add_tag with_xhttp
  add_tag with_awg
  if has_source_tag with_lx_idle_suspend; then
    add_tag with_lx_idle_suspend
  fi
else
  for optional_tag in with_xhttp with_awg; do
    if has_source_tag "$optional_tag"; then
      add_tag "$optional_tag"
    else
      echo "==> Upstream flavor has no '$optional_tag' feature; skipping that tag"
    fi
  done
fi

if [[ -n "${CORE_EXTRA_TAGS:-}" ]]; then
  EXTRA_TAG_TEXT="$(printf '%s' "$CORE_EXTRA_TAGS" | tr ',' ' ')"
  for tag in $EXTRA_TAG_TEXT; do
    add_tag "$tag"
  done
fi

TAGS_CSV="${SELECTED_TAG_LIST// /,}"
GO_VERSION="$(cd "$CACHE_DIR" && go version)"

echo "==> Build metadata"
echo "Flavor:   $CORE_FLAVOR"
echo "Repo:     $CORE_REPO"
echo "Branch:   $CORE_BRANCH"
echo "Commit:   $CORE_COMMIT"
echo "Version:  $CORE_VERSION"
echo "Go:       $GO_VERSION (GOTOOLCHAIN=$GOTOOLCHAIN)"
echo "Target:   $TARGET_GOOS/$TARGET_GOARCH (CGO_ENABLED=0)"
echo "Tags:     $TAGS_CSV"

TMP_OUTPUT="$OUTPUT_DIR/.${OUTPUT_BASENAME}.$$.tmp"
cleanup_build_output() {
  rm -f "$TMP_OUTPUT"
}
trap cleanup_build_output EXIT

LDFLAGS="-X github.com/sagernet/sing-box/constant.Version=${CORE_VERSION} -checklinkname=0 -s -w -buildid="

echo "==> Building sing-box"
(
  cd "$CACHE_DIR"
  CGO_ENABLED=0 GOOS="$TARGET_GOOS" GOARCH="$TARGET_GOARCH" GOTOOLCHAIN=auto \
    go build \
      -trimpath \
      -buildvcs=true \
      -tags "$TAGS_CSV" \
      -ldflags "$LDFLAGS" \
      -o "$TMP_OUTPUT" \
      ./cmd/sing-box
)

chmod 755 "$TMP_OUTPUT"
mv -f "$TMP_OUTPUT" "$OUTPUT"
trap - EXIT

if [[ "${CORE_NO_SIGN:-0}" != "1" ]]; then
  echo "==> Ad-hoc signing $OUTPUT"
  codesign --force --sign - "$OUTPUT"
  codesign --verify --strict "$OUTPUT"
fi

echo "==> Build complete"
echo "Output:   $OUTPUT"
echo "Size:     $(stat -f '%z' "$OUTPUT") bytes"
echo "Commit:   $CORE_COMMIT"
echo "Version:  $CORE_VERSION"
echo "Tags:     $TAGS_CSV"
# Read the build metadata without launching a cross-compiled core under Rosetta.
if ! go version -m "$OUTPUT" | grep -E "^[[:space:]]+build[[:space:]]+GOARCH=$TARGET_GOARCH$"; then
  echo "error: expected GOARCH=$TARGET_GOARCH in $OUTPUT" >&2
  exit 1
fi

if [[ "$CORE_FLAVOR" == "lx" && "$SELECTED_TAG_LIST" != *" with_lx_idle_suspend "* ]]; then
  echo "note: lx.wg.idle is parsed in this desktop build but is only active with CORE_EXTRA_TAGS=with_lx_idle_suspend." >&2
fi
