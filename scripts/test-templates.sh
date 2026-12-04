#!/usr/bin/env bash
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_ROOT="$(mktemp -d)"
DAEMON_PID=""
cleanup() {
  if [ -n "$DAEMON_PID" ]; then
    kill "$DAEMON_PID" 2>/dev/null || true
  fi
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

echo "=== Case 1: Flake show & template init ==="
FLAKE_OUT="$(nix flake show "path:$REPO" --no-write-lock-file 2>&1)"
echo "$FLAKE_OUT"
grep -q "python" <<<"$FLAKE_OUT"
grep -q "default" <<<"$FLAKE_OUT"

PROJ1="$TMP_ROOT/proj1"
mkdir -p "$PROJ1"
(
  cd "$PROJ1"
  nix flake init -t "path:$REPO#python"
)

for f in .envrc .gitignore devenv.yaml devenv.nix; do
  test -f "$PROJ1/$f" || { echo "FAIL: missing $f"; exit 1; }
done

grep -q "url: github:SikongJueluo/nix-devenv-templates" "$PROJ1/devenv.yaml"
grep -q "flake: false" "$PROJ1/devenv.yaml"
grep -q -- "- dev-templates/modules/python" "$PROJ1/devenv.yaml"
if grep -Eq '^\.envrc$' "$PROJ1/.gitignore"; then
  echo "FAIL: .gitignore must not ignore .envrc"
  exit 1
fi
echo "Case 1 PASSED"

echo "=== Case 2: Default lightweight Python shell ==="
sed -i "s|url: github:SikongJueluo/nix-devenv-templates|url: path:$REPO|" "$PROJ1/devenv.yaml"

(
  cd "$PROJ1"
  PYTHONPATH="/tmp/polluted-pythonpath" devenv shell -- bash -euo pipefail -c '
    PY_REAL="$(readlink -f "$(command -v python)")"
    UV_BIN="$(command -v uv)"
    [[ "$PY_REAL" == /nix/store/* ]] || { echo "FAIL: python not from /nix/store"; exit 1; }
    [[ "$UV_BIN" == /nix/store/* ]] || { echo "FAIL: uv not from /nix/store"; exit 1; }
    python --version
    uv --version

    test -L .venv || { echo "FAIL: .venv is not a symlink"; exit 1; }
    test "$(readlink .venv)" = ".devenv/state/venv" || { echo "FAIL: unexpected .venv target $(readlink .venv)"; exit 1; }

    test -z "${PYTHONPATH:-}" || { echo "FAIL: PYTHONPATH not unset: $PYTHONPATH"; exit 1; }
    test "$MPLCONFIGDIR" = "$DEVENV_STATE/matplotlib" || { echo "FAIL: MPLCONFIGDIR=$MPLCONFIGDIR"; exit 1; }
    test ! -e "$DEVENV_STATE/glvnd/egl_vendor.d/50_mesa.json" || { echo "FAIL: 50_mesa.json should not exist when gl.enable=false"; exit 1; }

    if [ ! -e /lib/x86_64-linux-gnu/libc.so.6 ] && [ ! -e /usr/lib/x86_64-linux-gnu/libc.so.6 ]; then
      grep -q "gcc" <<<"$LD_LIBRARY_PATH" || { echo "FAIL: NixOS LD_LIBRARY_PATH missing gcc libstdc++"; exit 1; }
      grep -q "zlib" <<<"$LD_LIBRARY_PATH" || { echo "FAIL: NixOS LD_LIBRARY_PATH missing zlib"; exit 1; }
      grep -q "glib" <<<"$LD_LIBRARY_PATH" || { echo "FAIL: NixOS LD_LIBRARY_PATH missing glib"; exit 1; }
    fi
  '

  rm -f .venv
  mkdir -p .venv
  touch .venv/keep
  WARN_OUT="$(devenv shell -- true 2>&1)"
  grep -q "not a symlink" <<<"$WARN_OUT" || { echo "FAIL: missing warning for non-symlink .venv"; exit 1; }
  test -f .venv/keep || { echo "FAIL: real .venv directory was clobbered"; exit 1; }
)
echo "Case 2 PASSED"

echo "=== Case 3: Overrides, container guard & devenv update ==="
REMOTE_BARE="$TMP_ROOT/remote-templates.git"
REMOTE_SRC="$TMP_ROOT/remote-src"
git init --bare -q -b main "$REMOTE_BARE"
mkdir -p "$REMOTE_SRC"
cp -r "$REPO/flake.nix" "$REPO/modules" "$REPO/templates" "$REMOTE_SRC/"
(
  cd "$REMOTE_SRC"
  git init -q -b main
  git config user.name "Test"
  git config user.email "test@example.com"
  git remote add origin "$REMOTE_BARE"
  git add .
  git commit -q -m "initial"
  git push -q origin main
)
REV1="$(git -C "$REMOTE_SRC" rev-parse HEAD)"

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
git daemon --reuseaddr --listen=127.0.0.1 --port="$PORT" --base-path="$TMP_ROOT" --export-all "$TMP_ROOT" >/dev/null 2>&1 &
DAEMON_PID=$!
sleep 0.5
REMOTE_URL="git+git://127.0.0.1:$PORT/remote-templates.git"

PROJ3="$TMP_ROOT/proj3"
mkdir -p "$PROJ3"
(
  cd "$PROJ3"
  nix flake init -t "$REMOTE_URL#python"
  sed -i "s|url: github:SikongJueluo/nix-devenv-templates|url: $REMOTE_URL|" devenv.yaml
  cat > devenv.nix <<'EOF'
{ pkgs, ... }:
{
  languages.python.package = pkgs.python312;
  tpl.python = {
    gl.enable = true;
    nvidia.enable = true;
    extraRuntimeLibs = [ pkgs.zstd ];
  };
}
EOF
  devenv shell -- bash -euo pipefail -c '
    PY_VER="$(python --version)"
    [[ "$PY_VER" == Python\ 3.12.* ]] || { echo "FAIL: expected Python 3.12, got $PY_VER"; exit 1; }

    MESA_JSON="$DEVENV_STATE/glvnd/egl_vendor.d/50_mesa.json"
    test -f "$MESA_JSON" || { echo "FAIL: missing 50_mesa.json"; exit 1; }
    python3 - "$MESA_JSON" <<PY
import json, os, sys
data = json.load(open(sys.argv[1]))
lib_path = data["ICD"]["library_path"]
assert lib_path.startswith("/nix/store/") and lib_path.endswith("libEGL_mesa.so"), lib_path
assert os.path.isfile(lib_path), f"library_path does not exist: {lib_path}"
PY
    grep -q "$DEVENV_STATE/glvnd/egl_vendor.d" <<<"${__EGL_VENDOR_LIBRARY_DIRS:-}" || { echo "FAIL: __EGL_VENDOR_LIBRARY_DIRS missing mesa dir"; exit 1; }

    if [ ! -e /lib/x86_64-linux-gnu/libc.so.6 ] && [ ! -e /usr/lib/x86_64-linux-gnu/libc.so.6 ]; then
      grep -q "zstd" <<<"$LD_LIBRARY_PATH" || { echo "FAIL: LD_LIBRARY_PATH missing zstd"; exit 1; }
      grep -q "mesa" <<<"$LD_LIBRARY_PATH" || { echo "FAIL: LD_LIBRARY_PATH missing mesa"; exit 1; }
    fi
    test -z "${TPL_UPDATE_PROBE:-}" || { echo "FAIL: TPL_UPDATE_PROBE should not be set before update"; exit 1; }
  '

  # Static red-line check on evaluated enterShell: glibc container branch must omit libstdc++ and host multiarch dir
  ENTER_SHELL_JSON="$(devenv eval enterShell)"
  python3 - "$ENTER_SHELL_JSON" <<'PY'
import json, re, sys
script = json.loads(sys.argv[1])["enterShell"]
m = re.search(
    r"if \[ ! -e /lib/x86_64-linux-gnu/libc\.so\.6 \].*?else\s+export LD_LIBRARY_PATH=\"([^\"]+)\"",
    script,
    re.S,
)
assert m, "could not find glibc container LD_LIBRARY_PATH branch in evaluated enterShell"
container_ldlp = m.group(1)
assert "glib" in container_ldlp and "libxcb" in container_ldlp, container_ldlp
for forbidden in ("gcc", "libstdc++", "/usr/lib/x86_64-linux-gnu", "mesa", "zstd"):
    assert forbidden not in container_ldlp, f"forbidden entry {forbidden!r} in container LD_LIBRARY_PATH: {container_ldlp}"
PY
)

grep -q "$REV1" "$PROJ3/devenv.lock" || {
  echo "FAIL: devenv.lock does not contain initial rev $REV1"
  exit 1
}

sed -i 's|config = {|config = {\n    env.TPL_UPDATE_PROBE = "v2";|' "$REMOTE_SRC/modules/python/devenv.nix"
(
  cd "$REMOTE_SRC"
  git add modules/python/devenv.nix
  git commit -q -m "add update probe"
  git push -q origin main
)
REV2="$(git -C "$REMOTE_SRC" rev-parse HEAD)"
test "$REV1" != "$REV2"

(
  cd "$PROJ3"
  devenv shell -- bash -euo pipefail -c '
    test -z "${TPL_UPDATE_PROBE:-}" || { echo "FAIL: TPL_UPDATE_PROBE leaked before update"; exit 1; }
  '
  devenv update dev-templates
  grep -q "$REV2" devenv.lock || { echo "FAIL: devenv.lock not updated to $REV2"; exit 1; }
  devenv shell -- bash -euo pipefail -c '
    test "${TPL_UPDATE_PROBE:-}" = "v2" || { echo "FAIL: TPL_UPDATE_PROBE=${TPL_UPDATE_PROBE:-}"; exit 1; }
  '
)
echo "Case 3 PASSED"

echo "ALL TEMPLATE TESTS PASSED!"
