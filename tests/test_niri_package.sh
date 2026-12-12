#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" TMPDIR="$tmp/work"
export CALLS="$tmp/calls" CANDIDATE=26.04.test APT_INSTALL_STATUS=0
mkdir -p "$HOME" "$TMPDIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"

# Never delegate to the real privileged or build tools.
cat > "$tmp/bin/sudo" <<'STUB'
#!/bin/bash
printf 'sudo %s\n' "$*" >> "$CALLS"
case "$*" in
    'apt update'|'install -Dm755 '*|'install -Dm644 '*) exit 0 ;;
    'apt-get install -y niri') exit "$APT_INSTALL_STATUS" ;;
    *) echo "unexpected sudo command: $*" >&2; exit 97 ;;
esac
STUB
cat > "$tmp/bin/apt-cache" <<'STUB'
#!/bin/bash
[ "$*" = 'policy niri' ] || exit 97
printf '  Candidate: %s\n' "$CANDIDATE"
STUB
cat > "$tmp/bin/dpkg-query" <<'STUB'
#!/bin/bash
[ "$*" = '-W -f=${Status} ${Version} niri' ] || exit 97
printf 'install ok installed %s' "$CANDIDATE"
STUB
cat > "$tmp/bin/git" <<'STUB'
#!/bin/bash
printf 'git %s\n' "$*" >> "$CALLS"
[ "$1 $2" = 'clone --depth=1' ] || exit 97
mkdir -p "$4"
STUB
cat > "$tmp/bin/cargo" <<'STUB'
#!/bin/bash
printf 'cargo %s\n' "$*" >> "$CALLS"
[ "$*" = 'build --release' ]
STUB
for tool in rustc niri; do
    printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/$tool"
done
chmod +x "$tmp/bin/"*

# Redirect only host-file probes in the migration preflight into the fixture.
mkdir -p "$tmp/host/usr/local/bin" "$tmp/host/usr/share/wayland-sessions"
sed "/^check_niri_package_migration()/,/^}/ s|/usr/local/bin/niri /usr/local/bin/niri-session|$tmp/host/usr/local/bin/niri $tmp/host/usr/local/bin/niri-session|; s|desktop=/usr/share/|desktop=$tmp/host/usr/share/|" \
    "$SCRIPT_DIR/../install.sh" > "$tmp/install.sh"
cp "$SCRIPT_DIR/../config.kdl" "$tmp/config.kdl"

run() {
    : > "$CALLS"
    bash "$tmp/install.sh" "$@" > "$tmp/output" 2>&1
}

run_ok() {
    if ! run "$@"; then
        cat "$tmp/output" >&2
        exit 1
    fi
}
require() {
    if ! grep -qF -- "$1" "$2"; then
        printf 'Missing %s in %s\n' "$1" "$2" >&2
        cat "$2" >&2
        exit 1
    fi
}
only_apt() {
    diff -u <(printf 'sudo apt update\nsudo apt-get install -y niri\n') "$CALLS"
}

run_ok --upgrade niri --niri-package
only_apt
require 'Niri 26.04.test installed from APT.' "$tmp/output"
[ ! -e "$HOME/.config/niri/config.kdl" ]

run_ok --niri-package --menu <<< '2 12'
only_apt
require 'Skipping the custom Niri desktop entry' "$tmp/output"
[ -f "$HOME/.config/niri/config.kdl" ]
rm "$HOME/.config/niri/config.kdl"

run_ok --niri-package --menu --ask-step <<< $'2\nn'
[ ! -s "$CALLS" ]
[ ! -e "$HOME/.config/niri/config.kdl" ]

if CANDIDATE='(none)' run --niri-package --upgrade niri; then
    echo 'Expected failure when APT has no candidate' >&2
    exit 1
fi
require 'APT has no Niri candidate' "$tmp/output"
diff -u <(printf 'sudo apt update\n') "$CALLS"

if APT_INSTALL_STATUS=1 run --niri-package --upgrade niri; then
    echo 'Expected an APT failure to stop without a source build' >&2
    exit 1
fi
only_apt

mkdir -p "$XDG_CONFIG_HOME/systemd/user"
unit="$XDG_CONFIG_HOME/systemd/user/niri.service"
printf '[Service]\nExecStart=/usr/local/bin/niri --session\n' > "$unit"
if run --niri-package --upgrade niri; then
    echo 'Expected an existing source override to block migration' >&2
    exit 1
fi
require "$unit" "$tmp/output"
[ -f "$unit" ]
[ ! -s "$CALLS" ]
rm "$unit"
entry="$tmp/host/usr/share/wayland-sessions/niri.desktop"
printf 'Exec=/usr/local/bin/niri-session\n' > "$entry"
if run --niri-package --upgrade niri; then
    echo 'Expected an existing source login entry to block migration' >&2
    exit 1
fi
require "$entry" "$tmp/output"
[ ! -s "$CALLS" ]
rm "$entry"

run_ok --upgrade niri
require 'cargo build --release' "$CALLS"
require 'sudo install -Dm755 resources/niri-session /usr/local/bin/niri-session' "$CALLS"
if grep -qF 'sudo apt-get install -y niri' "$CALLS"; then
    echo 'Source mode unexpectedly used APT' >&2
    exit 1
fi

echo 'Niri source and APT paths passed with stubbed system commands.'
