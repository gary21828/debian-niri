#!/bin/bash

set -euo pipefail

# Capture script directory and original working directory at the beginning
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ORIG_PWD="$(pwd)"

# Temporary build directories/files, all removed when the script exits — even on
# error or Ctrl-C, so builds never leak into /tmp.
TEMP_PATHS=()

# Register a path to be removed by the exit trap. Must be called at top level or
# inside a function invoked in the current shell (not in a subshell).
register_temp() {
    TEMP_PATHS+=("$1")
}

cleanup_temps() {
    local path
    for path in "${TEMP_PATHS[@]+"${TEMP_PATHS[@]}"}"; do
        [ -n "$path" ] && rm -rf "$path"
    done
    TEMP_PATHS=()
}

cleanup_on_exit() {
    local status=$?
    cleanup_temps
    exit "$status"
}
trap cleanup_on_exit EXIT

# Put the rustup-installed toolchain (cargo, rustc) on PATH
source_cargo_env() {
    if [ -f "$HOME/.cargo/env" ]; then
        # shellcheck disable=SC1091
        source "$HOME/.cargo/env"
    fi
}

# Configuration flags
ASK_STEP=false
SHOW_MENU=false
CLI_FLAGS_SELECTED=false
# Core components are installed by default; any explicitly requested component
# (other than --menu) switches that off.
CORE_BY_DEFAULT=true
INSTALL_VSCODE=false
INSTALL_OMZ=false
INSTALL_DOCS=false
INSTALL_OFFICE=false
APPLY_FIXES=false
REMOVE_GNOME=false
UPGRADE_MODE=""
INSTALL_WALLPAPER=false
INSTALL_DESKTOP_ENTRY=false
INSTALL_YAZI=false
INSTALL_FONT=false
INSTALL_NVIM=false
INSTALL_NOCTALIA_GREETER=false
NIRI_PACKAGE=false
NIRI_INSTALLED=false

# Any explicitly requested component turns off the "install everything core" default
select_component() {
    CORE_BY_DEFAULT=false
    CLI_FLAGS_SELECTED=true
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --ask-step)
            ASK_STEP=true
            shift
            ;;
        --niri-package)
            NIRI_PACKAGE=true
            shift
            ;;
        --menu)
            SHOW_MENU=true
            shift
            ;;
        --install-vscode)
            INSTALL_VSCODE=true
            select_component
            shift
            ;;
        --install-omz)
            INSTALL_OMZ=true
            select_component
            shift
            ;;
        --install-docs)
            INSTALL_DOCS=true
            select_component
            shift
            ;;
        --install-office)
            INSTALL_OFFICE=true
            select_component
            shift
            ;;
        --apply-fixes)
            APPLY_FIXES=true
            select_component
            shift
            ;;
        --remove-gnome)
            REMOVE_GNOME=true
            select_component
            shift
            ;;
        --upgrade)
            if [[ -n "${2:-}" && ! "${2:-}" =~ ^-- ]]; then
                UPGRADE_MODE="$2"
                select_component
                shift 2
            else
                echo "Error: --upgrade requires an argument (niri, noctalia, greeter, or all)"
                exit 1
            fi
            ;;
        --install-wallpaper)
            INSTALL_WALLPAPER=true
            select_component
            shift
            ;;
        --install-desktop-entry)
            INSTALL_DESKTOP_ENTRY=true
            select_component
            shift
            ;;
        --install-yazi)
            INSTALL_YAZI=true
            select_component
            shift
            ;;
        --install-font)
            INSTALL_FONT=true
            select_component
            shift
            ;;
        --install-nvim)
            INSTALL_NVIM=true
            select_component
            shift
            ;;
        --install-noctalia-greeter)
            INSTALL_NOCTALIA_GREETER=true
            select_component
            shift
            ;;
        --help)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --ask-step        Interactive mode - prompt before each core installation step"
            echo "  --niri-package    Use the APT package for Niri (requires a configured APT source)"
            echo "  --menu            Show interactive menu to select components"
            echo "  --upgrade <type>  Upgrade components: niri, noctalia, greeter, or all"
            echo "  --install-vscode  Install Visual Studio Code with Wayland support"
            echo "  --install-omz     Install Oh My Zsh"
            echo "  --install-docs    Install zathura and loupe (document viewers)"
            echo "  --install-office  Install patat, gnumeric, and abiword"
            echo "  --apply-fixes     Apply network & hardware fixes (NetworkManager, firmware, etc.)"
            echo "  --remove-gnome    Remove GDM3 and GNOME packages (WARNING: removes desktop environment)"
            echo "  --install-wallpaper Install random wallpaper changer (systemd timer)"
            echo "  --install-desktop-entry Install wayland-session desktop entry for display managers"
            echo "  --install-yazi        Install yazi terminal file manager (builds from source)"
            echo "  --install-font        Install 0xProto Nerd Font and apply to alacritty"
            echo "  --install-nvim        Install Neovim (latest stable) with lazy.nvim and oil.nvim"
            echo "  --install-noctalia-greeter Install Noctalia Greeter (greetd login greeter)"
            echo "  --help            Show this help message"
            echo ""
            echo "With no options, the four core components are installed (dependencies,"
            echo "Niri, Noctalia, Noctalia Greeter). Passing any --install-*, --upgrade,"
            echo "--apply-fixes or --remove-gnome flag installs only what you asked for;"
            echo "--menu lets you pick from a list and cannot be combined with those flags."
            echo ""
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
done

# The menu assigns the INSTALL_* flags itself, so combining it with component
# flags would silently discard what the user asked for on the command line.
if [ "$SHOW_MENU" = true ] && [ "$CLI_FLAGS_SELECTED" = true ]; then
    echo "Error: --menu cannot be combined with --install-*, --upgrade,"
    echo "       --apply-fixes or --remove-gnome."
    exit 1
fi

# Interactive menu function
show_interactive_menu() {
    clear 2>/dev/null || true
    echo "================================================"
    echo "  Niri Installation - Component Selection Menu"
    echo "================================================"
    echo ""
    echo "Core Components:"
    echo "  [1] System dependencies (build tools, Rust, and prerequisites)"
    if [ "$NIRI_PACKAGE" = true ]; then
        echo "  [2] Niri compositor (APT package)"
    else
        echo "  [2] Niri compositor (build from source)"
    fi
    echo "  [3] Noctalia"
    echo "  [4] Noctalia Greeter"
    echo ""
    echo "Upgrade Options:"
    echo "  [U1] Upgrade Niri"
    echo "  [U2] Upgrade Noctalia"
    echo "  [U3] Upgrade Noctalia Greeter"
    echo "  [UA] Upgrade all (Niri + Noctalia + Greeter)"
    echo ""
    echo "Optional Components:"
    echo "  [5] Visual Studio Code (with Wayland support)"
    echo "  [6] Oh My Zsh"
    echo "  [7] Document viewers (zathura, loupe)"
    echo "  [8] Office tools (patat, gnumeric, abiword)"
    echo "  [9] Network & hardware fixes"
    echo "  [10] Remove GNOME/GDM3 (WARNING: removes desktop)"
    echo "  [11] Random wallpaper changer (systemd timer)"
    echo "  [12] Wayland session desktop entry (for display managers)"
    echo "  [13] Yazi terminal file manager (builds from source)"
    echo "  [14] 0xProto Nerd Font (downloads and applies to alacritty)"
    echo "  [15] Neovim with lazy.nvim + oil.nvim (latest stable binary)"
    echo ""
    echo "  [A] Install all core components (1-4)"
    echo "  [Q] Quit"
    echo ""
    read -r -p "Select components (space-separated numbers, e.g., '1 2 3 4 5'): " selections || true

    # Parse selections. Word splitting is intentional: the user types a
    # space-separated list of component numbers.
    # shellcheck disable=SC2086
    for selection in ${selections:-}; do
        case $selection in
            1) INSTALL_DEPS=true ;;
            2) INSTALL_NIRI=true ;;
            3) INSTALL_NOCTALIA=true ;;
            4) INSTALL_NOCTALIA_GREETER=true ;;
            5) INSTALL_VSCODE=true ;;
            6) INSTALL_OMZ=true ;;
            7) INSTALL_DOCS=true ;;
            8) INSTALL_OFFICE=true ;;
            9) APPLY_FIXES=true ;;
            10) REMOVE_GNOME=true ;;
            [Uu]1) UPGRADE_MODE="niri" ;;
            [Uu]2) UPGRADE_MODE="noctalia" ;;
            [Uu]3) UPGRADE_MODE="greeter" ;;
            [Uu][Aa]) UPGRADE_MODE="all" ;;
            11) INSTALL_WALLPAPER=true ;;
            12) INSTALL_DESKTOP_ENTRY=true ;;
            13) INSTALL_YAZI=true ;;
            14) INSTALL_FONT=true ;;
            15) INSTALL_NVIM=true ;;
            [Aa])
                INSTALL_DEPS=true
                INSTALL_NIRI=true
                INSTALL_NOCTALIA=true
                INSTALL_NOCTALIA_GREETER=true
                ;;
            [Qq])
                echo "Installation cancelled."
                exit 0
                ;;
            *)
                echo "Invalid selection: $selection"
                ;;
        esac
    done
}

# Minimal Debian installations do not always include sudo. When we are already
# root, provide a transparent wrapper so every privileged call below can keep
# using `sudo` unchanged. Otherwise fail early with a clear instruction.
if ! command -v sudo >/dev/null 2>&1; then
    if [ "$(id -u)" -ne 0 ]; then
        echo "Error: sudo is not installed and this script is not running as root." >&2
        echo "Install sudo, or re-run the script as root." >&2
        exit 1
    fi
    sudo() { "$@"; }
fi

# Initialize installation flags for core components
INSTALL_DEPS=false
INSTALL_NIRI=false
INSTALL_NOCTALIA=false
INSTALL_NOCTALIA_GREETER=false

# Show menu if requested, otherwise enable all core components unless a specific
# component was requested on the command line
if [ "$SHOW_MENU" = true ]; then
    show_interactive_menu
elif [ "$CORE_BY_DEFAULT" = true ]; then
    INSTALL_DEPS=true
    INSTALL_NIRI=true
    INSTALL_NOCTALIA=true
    INSTALL_NOCTALIA_GREETER=true
fi

# wlroots major version Noctalia Greeter is built against. Upstream pins this in
# its meson.build (dependency('wlroots-0.20')), so it is a property of the
# greeter rather than of the running Debian release. Debian 13 ships only
# wlroots-0.18, and its own libraries are too old for 0.20, so that release has
# to take the package from a newer one — see the step 1 message.
GREETER_WLROOTS_VERSION="0.20"

# Populated by detect_wlroots_version. WLROOTS_VERSION describes what the
# *release* ships (and drives the Trixie-only protocol download); it must never
# be used to decide what the greeter is built against. AVAILABLE_WLROOTS is
# probed from pkg-config instead, so error messages describe the actual machine.
IS_SID=false
AVAILABLE_WLROOTS=""
MIN_DISPLAY_INFO_VERSION="0.2.0"
FORCE_DISPLAY_INFO_POOL=false

# Detect Debian version and set wlroots version. Accepts an os-release path as an
# optional argument so tests can point it at a fixture.
# shellcheck disable=SC2120
detect_wlroots_version() {
    local os_release_file="${1:-/etc/os-release}"
    local version_codename=""
    if [ -f "$os_release_file" ]; then
        # Sourced in a subshell so the os-release variables do not leak into the
        # script's own namespace
        # shellcheck disable=SC1090
        version_codename=$( . "$os_release_file" >/dev/null 2>&1 && printf '%s' "${VERSION_CODENAME:-}" )
    fi
    if [ "$version_codename" = "trixie" ]; then
        WLROOTS_VERSION="0.18"
        NEED_XML_CURL=true
    else
        # Bookworm, Trixie+1 (forky), Sid and non-Debian hosts all get 0.20.
        WLROOTS_VERSION="0.20"
        NEED_XML_CURL=false
        if [ "$version_codename" = "sid" ]; then
            IS_SID=true
        fi
    fi
    return 0
}

# Ask the user whether to run a step (only prompts in --ask-step mode)
ask_skip() {
    local step_name="$1"
    if [ "$ASK_STEP" = false ]; then
        return 0  # Don't skip, proceed with installation
    fi
    local response
    read -r -p "Do you want to install $step_name? (Y/n): " response || true
    response=${response:-Y}  # Default to Y if empty
    if [[ ! "$response" =~ ^[Yy]$ ]]; then
        echo "Skipping $step_name..."
        return 1
    fi
    return 0
}

# Clone a repository shallowly into the current build directory
clone_repo() {
    local url="$1" name="$2"
    echo "Cloning $url..."
    echo "Note: source is taken from the upstream default branch; review it if you"
    echo "      have concerns about running upstream build scripts with sudo."
    git clone --depth=1 "$url" "$name"
}

# Fail early with instructions if the wlroots development files the greeter is
# built against are missing.
#
# The version checked here is the one upstream noctalia-greeter pins in its
# meson.build, not the one this release happens to ship. Checking the release's
# own version is what produced the original report: the guard passed on 0.18 and
# the build then died inside meson with 'Dependency "wlroots-0.20" not found'.
require_wlroots_dev() {
    if ! wlroots_usable "wlroots-${GREETER_WLROOTS_VERSION}"; then
        echo ""
        echo "Error: wlroots-${GREETER_WLROOTS_VERSION} development files are not usable."
        # Report what is actually installed, not what /etc/os-release claims the
        # release ships. On Sid (or a non-Debian host) the latter can equal the
        # greeter's own requirement and produce a self-contradictory message.
        detect_available_wlroots
        if [ -n "$AVAILABLE_WLROOTS" ]; then
            echo "Noctalia Greeter is built against wlroots-${GREETER_WLROOTS_VERSION}; this"
            echo "release ships wlroots-${AVAILABLE_WLROOTS}, which it cannot use."
        else
            echo "Noctalia Greeter requires wlroots-${GREETER_WLROOTS_VERSION} development"
            echo "files, but no usable wlroots development files were found."
        fi
        echo ""
        if [ "$IS_SID" = true ]; then
            echo "Debian Sid carries this package; check your apt sources and try:"
            echo "  sudo apt update && sudo apt install -y libwlroots-${GREETER_WLROOTS_VERSION}-dev"
        else
            echo "Install it from Debian's forky release, pinned to a low priority so it"
            echo "only affects what you explicitly ask for:"
            echo "  sudo apt install -t forky libwlroots-${GREETER_WLROOTS_VERSION}-dev"
            echo ""
            echo "That needs forky in your sources; step 1 prints the exact commands"
            echo "when it cannot find wlroots-${GREETER_WLROOTS_VERSION}."
        fi
        echo ""
        echo "If that is not acceptable, skip this step: Niri and Noctalia do not"
        echo "need wlroots. See the README for the full wlroots-0.20 guide."
        return 1
    fi
}

# Find the newest wlroots development version actually usable on this machine.
# Used only to describe the failure accurately; the greeter's requirement is
# still checked against GREETER_WLROOTS_VERSION above.
detect_available_wlroots() {
    local version
    AVAILABLE_WLROOTS=""
    # Probe oldest first and keep overwriting: the last match is the newest
    # installed version. Testing 0.18 first also makes the common Debian case
    # (only 0.18 present) report the version that is really on the machine.
    for version in 0.18 0.19 0.20 0.21 0.22; do
        if wlroots_usable "wlroots-$version"; then
            AVAILABLE_WLROOTS="$version"
        fi
    done
    return 0
}

# True when $1 (a pkg-config module name) both resolves and belongs to a package
# dpkg considers fully installed. The second half matters: dpkg unpacks a .deb
# whose dependencies are unmet and leaves it unconfigured, so pkg-config can see
# a wlroots-0.20.pc that the compiler cannot actually use.
wlroots_usable() {
    local module="$1"
    pkg-config --exists "$module" || return 1
    dpkg-query -W -f='${Status}' "lib${module}-dev" 2>/dev/null | grep -q 'ok installed'
}

# Verify a freshly installed binary is reachable, failing loudly if it is not
verify_installed() {
    local bin="$1" label="$2"
    if ! command -v "$bin" &> /dev/null; then
        echo "Error: $label installation failed ($bin not found on PATH)"
        return 1
    fi
    echo "$label installed successfully → $(command -v "$bin")"
    "$bin" --version || true
}

# Build and install the Niri compositor from source
build_niri() {
    ensure_build_prereqs "Niri" git cargo rustc || return 1
    echo "Building and installing Niri from source..."

    cd "$TEMP_DIR"
    clone_repo https://github.com/YaLTeR/niri.git niri
    cd niri

    echo "Building Niri (this may take several minutes)..."
    cargo build --release

    echo "Installing Niri..."
    sudo install -Dm755 target/release/niri /usr/local/bin/niri
    # niri-session is a shell script meant to be executed from a TTY.
    sudo install -Dm755 resources/niri-session /usr/local/bin/niri-session
    sudo install -Dm644 resources/niri-portals.conf /usr/share/xdg-desktop-portal/portals/niri-portals.conf

    # niri-session starts niri as a systemd user service, so the units must be
    # installed too. Point ExecStart at the binary installed above.
    if [ -f resources/niri.service ] && [ -f resources/niri-shutdown.target ]; then
        mkdir -p "$HOME/.config/systemd/user"
        sed 's|^ExecStart=.*|ExecStart=/usr/local/bin/niri --session|' resources/niri.service \
            > "$HOME/.config/systemd/user/niri.service"
        install -Dm644 resources/niri-shutdown.target \
            "$HOME/.config/systemd/user/niri-shutdown.target"
        systemctl --user daemon-reload 2>/dev/null || true
    fi

    cd "$ORIG_PWD"
    verify_installed niri "Niri"
}

# Build and install the Noctalia shell from source
build_noctalia() {
    ensure_build_prereqs "Noctalia" git just || return 1
    echo "Building and installing Noctalia from source..."

    cd "$TEMP_DIR"
    clone_repo https://github.com/noctalia-dev/noctalia.git noctalia
    cd noctalia

    just configure release
    just build release
    # Use an absolute path so a user-controlled PATH cannot choose which `just`
    # binary runs with sudo's privileges.
    sudo env PATH="$PATH" "$(command -v just)" install release

    cd "$ORIG_PWD"
    verify_installed noctalia "Noctalia"
}

# Build and install the Noctalia Greeter from source and configure greetd
build_noctalia_greeter() {
    ensure_build_prereqs "Noctalia Greeter" git just meson || return 1
    require_wlroots_dev

    echo "Building and installing Noctalia Greeter from source..."

    cd "$TEMP_DIR"
    clone_repo https://github.com/noctalia-dev/noctalia-greeter.git noctalia-greeter
    cd noctalia-greeter

    just configure-release
    just build-release
    sudo meson install -C build-release
    sudo ./scripts/setup_greeter_system.sh

    cd "$ORIG_PWD"
    echo "Noctalia Greeter installed successfully!"
}

# Files written by the source path can override the packaged login session.
check_niri_package_migration() {
    local file stale=() units="$HOME/.config/systemd/user"
    local desktop=/usr/share/wayland-sessions/niri.desktop
    local paths=(/usr/local/bin/niri /usr/local/bin/niri-session
        "$units/niri.service" "$units/niri-shutdown.target")
    if [ "${XDG_CONFIG_HOME:-$HOME/.config}" != "$HOME/.config" ]; then
        units="$XDG_CONFIG_HOME/systemd/user"
        paths+=("$units/niri.service" "$units/niri-shutdown.target")
    fi
    for file in "${paths[@]}"; do
        if [ -e "$file" ] || [ -L "$file" ]; then
            stale+=("$file")
        fi
    done
    if grep -Eq '^Exec=[[:space:]]*/usr/local/bin/niri(-session)?([[:space:]]|$)' "$desktop" 2>/dev/null; then
        stale+=("$desktop")
    fi
    if [ "${#stale[@]}" -gt 0 ]; then
        echo "Error: these files can override the packaged Niri session:" >&2
        printf '  %s\n' "${stale[@]}" >&2
        echo "From another session or TTY, review and back up the listed files before retrying." >&2
        return 1
    fi
}

install_niri_package() {
    local candidate installed
    update_package_lists
    candidate="$(LC_ALL=C apt-cache policy niri | awk '$1 == "Candidate:" { print $2 }')"
    if [ -z "$candidate" ] || [ "$candidate" = "(none)" ]; then
        echo "Error: APT has no Niri candidate. Configure an APT source for your Debian release; see README.md." >&2
        echo "To build from source instead, rerun without --niri-package." >&2
        return 1
    fi
    sudo apt-get install -y niri
    if ! installed="$(dpkg-query -W -f='${Status} ${Version}' niri)" ||
        [[ "$installed" != "install ok installed "* ]]; then
        echo "Error: APT did not leave Niri fully installed." >&2
        return 1
    fi
    echo "Niri ${installed#install ok installed } installed from APT."
}

# Dispatch a component name to its install routine
build_component() {
    case "$1" in
        niri)
            if [ "$NIRI_PACKAGE" = true ]; then
                install_niri_package
            else
                build_niri
            fi
            ;;
        noctalia) build_noctalia ;;
        greeter)  build_noctalia_greeter ;;
        *)
            echo "Error: unknown component '$1'"
            return 1
            ;;
    esac
}

# Install a package, preferring the Debian repository and falling back to the
# pool .deb when the release is too old to carry it.
#
# $1 package name
install_pool_deb() {
    local pkg="$1" pool="https://ftp.debian.org/debian/pool/main/libd/libdisplay-info/"
    local arch listing url deb use_apt=true

    # If the development package from apt is too old, the matching runtime
    # library is too; take both from the pool so their versions stay in step.
    if [ "$pkg" = "libdisplay-info3" ] && [ "$FORCE_DISPLAY_INFO_POOL" = true ]; then
        use_apt=false
    fi

    if [ "$use_apt" = true ] && sudo apt-get install -y --no-install-recommends "$pkg" 2>/dev/null; then
        # apt succeeding is not enough on older releases: it can install a
        # libdisplay-info that is present but too old for Niri. Only fall back
        # when pkg-config reports a version we can actually parse and compare.
        if [ "$pkg" = "libdisplay-info-dev" ]; then
            local installed_version
            installed_version="$(pkg-config --modversion libdisplay-info 2>/dev/null || true)"
            if [ -n "$installed_version" ] && ! dpkg --compare-versions "$installed_version" ge "$MIN_DISPLAY_INFO_VERSION"; then
                echo "Warning: apt installed libdisplay-info ${installed_version}, but Niri needs >= ${MIN_DISPLAY_INFO_VERSION}"
                FORCE_DISPLAY_INFO_POOL=true
            else
                echo "$pkg installed from the Debian repositories"
                return 0
            fi
        else
            echo "$pkg installed from the Debian repositories"
            return 0
        fi
    fi

    echo "Warning: $pkg is not available via apt, downloading the .deb directly..."
    arch="$(dpkg --print-architecture 2>/dev/null | tr -d '[:space:]')"
    if [ -z "$arch" ]; then
        echo "Error: could not determine the system architecture via dpkg"
        return 1
    fi
    listing="$(wget -qO- "$pool" 2>/dev/null || true)"
    url="$(printf '%s' "$listing" | grep -oE "${pkg}_[^\"]*_${arch}\.deb" | sort -V | tail -1 || true)"

    if [ -z "$url" ]; then
        echo "Error: no ${pkg}_*_${arch}.deb found at $pool"
        return 1
    fi

    deb="$(mktemp)"; register_temp "$deb"
    wget --progress=bar:force -O "$deb" "${pool}${url}"

    # dpkg's exit status has to be checked explicitly. A .deb whose dependencies
    # are not met is unpacked but left unconfigured, so a caller that trusts the
    # return value here would go on to "succeed" against a half-installed
    # package and only fail much later, during a build.
    if sudo dpkg -i "$deb"; then
        echo "$pkg installed successfully"
        return 0
    fi

    echo "Error: $pkg failed to install; its dependencies are probably not met"
    echo "  (see ${pool}${url} and run: sudo apt-get -f install)"
    return 1
}

# Install a command on demand. Optional flags are documented as installing only
# what they were asked for, but a minimal Sid install may not even have curl or
# wget, so fetch the handful of tools the script itself needs.
ensure_command() {
    local cmd="$1" pkg="${2:-$1}"
    if command -v "$cmd" >/dev/null 2>&1; then
        return 0
    fi
    echo "Installing required tool: $cmd ($pkg)..."
    update_package_lists
    sudo apt-get install -y --no-install-recommends "$pkg"
}

APT_UPDATED=false
update_package_lists() {
    if [ "$APT_UPDATED" = false ]; then
        echo "Updating package lists..."
        sudo apt update
        APT_UPDATED=true
    fi
}

# Build steps need a toolchain. If a component was requested on its own, install
# the dependency step first instead of failing halfway through a build.
ensure_build_prereqs() {
    local label="$1" missing=() cmd
    shift
    for cmd in "$@"; do
        command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
    done
    if [ ${#missing[@]} -eq 0 ]; then
        return 0
    fi
    echo "Missing prerequisites for $label: ${missing[*]}"
    echo "Installing system dependencies before continuing..."
    install_dependencies
    for cmd in "$@"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            echo "Error: $label still cannot run: $cmd not found on PATH"
            return 1
        fi
    done
}

install_rust_toolchain() {
    # Install Rust toolchain
    echo "Installing Rust toolchain..."
    if ! command -v rustc >/dev/null 2>&1 || ! command -v cargo >/dev/null 2>&1; then
        ensure_command curl curl
        curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
        source_cargo_env
        echo "Rust toolchain installed successfully"
    elif command -v rustup >/dev/null 2>&1; then
        echo "Rust already installed, updating..."
        rustup update stable
        rustup default stable
    fi
}

# All of step 1, extracted so a standalone component can bootstrap its own
# prerequisites by calling the exact same routine.
install_dependencies() {
    echo "Updating package lists..."
    sudo apt update
    APT_UPDATED=true

    echo "Installing system dependencies..."
    sudo apt install -y --no-install-recommends sudo gpg curl git cmake ninja-build build-essential \
	meson libsdbus-c++-dev libical-dev libjxl-dev libsndfile1-dev \
	libpipewire-0.3-dev pkg-config libmd4c-dev \
        wayland-protocols libwayland-dev libegl1-mesa-dev \
        libegl-dev libgles-dev \
        libpolkit-agent-1-dev libjemalloc-dev libpam0g-dev swayidle \
	libpango1.0-dev libwireplumber-0.5-dev nlohmann-json3-dev \
	libfreetype-dev libfontconfig1-dev libcairo2-dev libharfbuzz-dev \
	librsvg2-dev libxkbcommon-dev libglib2.0-dev libtomlplusplus-dev \
	libcurl4-gnutls-dev libqalculate-dev libxml2-dev libwebp-dev libepoxy-dev \
	alacritty fuzzel waybar xdg-desktop-portal-gtk xwayland \
        libsecret-1-dev libsodium-dev libstb-dev nwg-look greetd \
        clang libclang-dev \
        libudev-dev libgbm-dev libinput-dev libdbus-1-dev libsystemd-dev libseat-dev \
        pipewire wireplumber wl-clipboard cliphist dbus-x11 brightnessctl \
        wget python3

    sudo systemctl enable greetd

    # Download ext-background-effect protocol XML for wlroots 0.18 (Trixie)
    if [ "$NEED_XML_CURL" = true ]; then
        echo "Downloading ext-background-effect protocol XML..."
        sudo mkdir -p /usr/share/wayland-protocols/staging/ext-background-effect
        sudo curl -fL --retry 3 'https://gitlab.freedesktop.org/wayland/wayland-protocols/-/raw/main/staging/ext-background-effect/ext-background-effect-v1.xml?inline=false' -o /usr/share/wayland-protocols/staging/ext-background-effect/ext-background-effect-v1.xml
    fi

    if [ "$NIRI_PACKAGE" = false ]; then
        # Install libdisplay-info3 and libdisplay-info-dev (needed by Niri). Debian
        # often ships versions too old for Niri, so fall back to the pool .deb.
        echo "Installing libdisplay-info-dev and libdisplay-info3..."
        # Check the development package first: if apt's version is too old, the
        # runtime library is fetched from the pool as well (see install_pool_deb).
        install_pool_deb libdisplay-info-dev
        install_pool_deb libdisplay-info3
    fi

    # wlroots for Noctalia Greeter. The greeter pins a single wlroots major
    # version, which Debian 13 does not carry (it ships an older one), so ask
    # apt first and let the greeter step explain the rest.
    echo "Installing libwlroots-${GREETER_WLROOTS_VERSION} (required by Noctalia Greeter)..."
    if sudo apt-get install -y --no-install-recommends \
        "libwlroots-${GREETER_WLROOTS_VERSION}-dev" 2>/dev/null; then
        echo "libwlroots-${GREETER_WLROOTS_VERSION} installed from the Debian repositories"
    else
        echo "Warning: libwlroots-${GREETER_WLROOTS_VERSION}-dev is not in this release's"
        echo "         repositories, so Noctalia Greeter cannot be built yet."
        echo "         This release carries wlroots-${WLROOTS_VERSION}; the greeter needs"
        echo "         wlroots-${GREETER_WLROOTS_VERSION}. Niri and Noctalia do not need wlroots"
        echo "         and install fine."
        echo ""
        if [ "$IS_SID" = true ]; then
            echo "         Debian Sid carries this package; check your apt sources:"
            echo "           sudo apt update"
            echo "           sudo apt install -y libwlroots-${GREETER_WLROOTS_VERSION}-dev"
        else
            echo "         To add it, install from Debian's forky release. Pin forky to a"
            echo "         low priority first, so it only affects what you ask for and"
            echo "         never what a later 'apt upgrade' pulls in:"
            echo ""
            echo "           echo 'deb http://deb.debian.org/debian forky main' \\"
            echo "             | sudo tee /etc/apt/sources.list.d/forky.list"
            echo "           echo 'Package: *' \\"
            echo "             | sudo tee /etc/apt/preferences.d/forky-low-priority"
            echo "           echo 'Pin: release n=forky' >> /etc/apt/preferences.d/forky-low-priority"
            echo "           echo 'Pin-Priority: 100'    >> /etc/apt/preferences.d/forky-low-priority"
            echo "           sudo apt update"
            echo "           sudo apt install -t forky libwlroots-${GREETER_WLROOTS_VERSION}-dev"
        fi
    fi

    if [ "$NIRI_PACKAGE" = false ] || [ "$INSTALL_YAZI" = true ]; then
        install_rust_toolchain
    fi

    # Install just (build tool required by Noctalia). Prefer the distribution
    # package on Sid, with a cargo fallback for releases that do not carry it.
    if command -v just &> /dev/null; then
        echo "just already installed ($(just --version))"
    else
        echo "Installing just..."
        if sudo apt-get install -y --no-install-recommends just 2>/dev/null && command -v just &> /dev/null; then
            echo "just installed successfully"
        else
            if ! command -v cargo >/dev/null 2>&1; then
                install_rust_toolchain
            fi
            cargo install just
            echo "just installed successfully"
        fi
    fi

    echo "System dependencies installed successfully!"
}

# Detect Debian version and set wlroots variables
detect_wlroots_version

# Stop before changing the system if the old source install would take precedence.
if [ "$NIRI_PACKAGE" = true ] &&
    { [ "$INSTALL_NIRI" = true ] || [ "$UPGRADE_MODE" = "niri" ] || [ "$UPGRADE_MODE" = "all" ]; }; then
    check_niri_package_migration
fi

# Handle upgrade mode
if [ -n "$UPGRADE_MODE" ]; then
    echo "================================================"
    echo "Niri + Noctalia Upgrade Script"
    echo "================================================"
    echo "Upgrade mode: $UPGRADE_MODE"
    echo ""

    # Ensure cargo/just are in PATH
    source_cargo_env

    TEMP_DIR="$(mktemp -d)"; register_temp "$TEMP_DIR"

    case "$UPGRADE_MODE" in
        niri|noctalia|greeter)
            build_component "$UPGRADE_MODE"
            ;;
        all)
            step=0
            for component in niri noctalia greeter; do
                step=$((step + 1))
                echo ""
                echo "[$step/3] Upgrading $component..."
                build_component "$component"
            done
            echo ""
            echo "All components upgraded successfully!"
            ;;
        *)
            echo "Error: Invalid upgrade type '$UPGRADE_MODE'"
            echo "Valid options: niri, noctalia, greeter, all"
            exit 1
            ;;
    esac

    echo ""
    echo "================================================"
    echo "Upgrade complete!"
    echo "================================================"
    exit 0
fi

echo "================================================"
echo "Niri + Noctalia Installation Script"
echo "================================================"
if [ "$ASK_STEP" = true ]; then
    echo "Running in interactive mode (--ask-step)"
fi

# Create temporary directory for builds (removed automatically on exit)
TEMP_DIR="$(mktemp -d)"; register_temp "$TEMP_DIR"

# Ensure cargo/just are in PATH if already installed
source_cargo_env

# Update package list and install dependencies
if [ "$INSTALL_DEPS" = true ]; then
    echo ""
    echo "[1/4] System dependencies"
fi
if [ "$INSTALL_DEPS" = true ] && ask_skip "system dependencies (build tools, Rust, and prerequisites)"; then
    install_dependencies
fi

# Install Niri using the selected method.
if [ "$INSTALL_NIRI" = true ]; then
    echo ""
    echo "[2/4] Niri compositor"
    if ask_skip "Niri compositor"; then
        build_component niri
        NIRI_INSTALLED=true
    fi
fi

# Install Noctalia
if [ "$INSTALL_NOCTALIA" = true ]; then
    echo ""
    echo "[3/4] Noctalia"
fi
if [ "$INSTALL_NOCTALIA" = true ] && ask_skip "Noctalia"; then
    build_noctalia
fi

# Install Noctalia Greeter
if [ "$INSTALL_NOCTALIA_GREETER" = true ]; then
    echo ""
    echo "[4/4] Noctalia Greeter"
fi
if [ "$INSTALL_NOCTALIA_GREETER" = true ] && ask_skip "Noctalia Greeter"; then
    build_noctalia_greeter
fi

# Return to the directory the script was started from
cd "$ORIG_PWD"

# Apply niri configuration (only if niri was installed)
if [ "$NIRI_INSTALLED" = true ]; then
    echo ""
    if [ -f "$SCRIPT_DIR/config.kdl" ]; then
        read -r -p "Do you want to apply the niri configuration (config.kdl)? (Y/n): " config_response || true
        config_response=${config_response:-Y}
        if [[ "$config_response" =~ ^[Yy]$ ]]; then
            if [ -f "$HOME/.config/niri/config.kdl" ]; then
                cp "$HOME/.config/niri/config.kdl" "$HOME/.config/niri/config.kdl.backup"
                echo "Existing config backed up to ~/.config/niri/config.kdl.backup"
            fi
            mkdir -p "$HOME/.config/niri"
            cp "$SCRIPT_DIR/config.kdl" "$HOME/.config/niri/config.kdl"
            echo "Niri configuration applied to ~/.config/niri/config.kdl"
        else
            echo "Skipping niri configuration..."
        fi
    fi
fi

# Optional: Remove GNOME/GDM3
if [ "$REMOVE_GNOME" = true ]; then
    echo ""
    echo "================================================"
    echo "WARNING: Remove GNOME and GDM3"
    echo "================================================"
    echo "This will remove your desktop environment."
    echo "After removal, the system will boot to console mode."
    echo ""
    read -r -p "Type 'yes' to confirm removal: " confirm || true

    if [ "${confirm:-}" = "yes" ]; then
        echo "Stopping GDM3..."
        sudo systemctl stop gdm3 || true

        echo "Removing GNOME packages..."
        sudo apt purge -y gnome-core gnome-shell gdm3 gnome-session gnome-terminal \
            gnome-control-center gnome-software nautilus || true

        echo "Cleaning up..."
        sudo apt autoremove -y

        echo "Setting system to boot to multi-user target..."
        sudo systemctl set-default multi-user.target

        echo "GNOME and GDM3 removed successfully!"
        echo "System will boot to console. Use 'niri' to start the compositor."
    else
        echo "GNOME removal cancelled."
    fi
fi

# Optional: Install Visual Studio Code
if [ "$INSTALL_VSCODE" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing Visual Studio Code"
    echo "================================================"

    ensure_command curl curl
    sudo apt install -y --no-install-recommends wget gpg apt-transport-https

    # The key lands in a temp file (not next to the script) so an interrupted run
    # cannot leave a stray .gpg in the repository.
    VSCODE_KEY="$(mktemp)"; register_temp "$VSCODE_KEY"
    curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor > "$VSCODE_KEY"
    sudo install -D -o root -g root -m 644 "$VSCODE_KEY" /etc/apt/keyrings/packages.microsoft.gpg
    echo "deb [arch=amd64,arm64,armhf signed-by=/etc/apt/keyrings/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main" | sudo tee /etc/apt/sources.list.d/vscode.list > /dev/null

    sudo apt update
    sudo apt install -y --no-install-recommends code

    # Copy desktop file and add Wayland flag
    mkdir -p "$HOME/.local/share/applications"
    if [ ! -f /usr/share/applications/code.desktop ]; then
        echo "Warning: /usr/share/applications/code.desktop not found;"
        echo "         skipping the Wayland desktop entry (the shell alias below still works)"
    else
        if [ ! -f "$HOME/.local/share/applications/code.desktop" ]; then
            cp /usr/share/applications/code.desktop "$HOME/.local/share/applications/code.desktop"
        fi
        sed -i 's|^Exec=/usr/share/code/code$|Exec=/usr/share/code/code --enable-features=UseOzonePlatform --ozone-platform=wayland|' "$HOME/.local/share/applications/code.desktop"
        if ! grep -q "ozone-platform=wayland" "$HOME/.local/share/applications/code.desktop"; then
            echo "Warning: could not patch code.desktop for Wayland; the shell alias below still works"
        fi
    fi

    # Add shell alias
    for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
        [ -f "$rc" ] || continue
        if ! grep -q "alias code=" "$rc"; then
            echo "alias code='code --enable-features=UseOzonePlatform --ozone-platform=wayland'" >> "$rc"
        fi
    done

    echo "Visual Studio Code installed with Wayland support!"
fi

# Optional: Install Oh My Zsh
if [ "$INSTALL_OMZ" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing Oh My Zsh"
    echo "================================================"

    ensure_command curl curl
    sudo apt install -y --no-install-recommends zsh

    # Change default shell
    read -r -p "Do you want to change your default shell to zsh? (Y/n): " zsh_response || true
    zsh_response=${zsh_response:-Y}
    if [[ "$zsh_response" =~ ^[Yy]$ ]]; then
        chsh -s "$(command -v zsh)"
        echo "Default shell changed to zsh (will take effect on next login)"
    fi

    # Install Oh My Zsh
    if [ ! -d "$HOME/.oh-my-zsh" ]; then
        sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
        echo "Oh My Zsh installed successfully!"
    else
        echo "Oh My Zsh is already installed"
    fi
fi

# Optional: Install document viewers
if [ "$INSTALL_DOCS" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing document viewers"
    echo "================================================"

    sudo apt install -y --no-install-recommends zathura zathura-pdf-poppler loupe
    echo "Installed: zathura, zathura-pdf-poppler, loupe"
fi

# Optional: Install office tools
if [ "$INSTALL_OFFICE" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing office tools"
    echo "================================================"

    sudo apt install -y --no-install-recommends abiword gnumeric patat
    echo "Installed: abiword, gnumeric, patat"
fi

# Optional: Apply network & hardware fixes
if [ "$APPLY_FIXES" = true ]; then
    echo ""
    echo "================================================"
    echo "Applying network & hardware fixes"
    echo "================================================"

    echo "Installing NetworkManager, bluez, brightnessctl, firmware packages..."
    sudo apt install -y --no-install-recommends network-manager bluez brightnessctl upower \
        pipewire-audio-client-libraries libpam0g-dev \
        firmware-linux firmware-iwlwifi firmware-realtek \
        wlsunset nwg-look

    # Add user to groups (SUDO_USER when run via sudo, so the real user gets access)
    TARGET_USER="${SUDO_USER:-${USER:-$(id -un)}}"
    sudo usermod -aG netdev,bluetooth,video "$TARGET_USER"
    echo "Added $TARGET_USER to groups: netdev, bluetooth, video"

    # Update NetworkManager configuration
    echo "Configuring NetworkManager..."
    sudo mkdir -p /etc/NetworkManager/conf.d/
    NM_CONF=/etc/NetworkManager/conf.d/10-globally-managed-devices.conf
    if [ -f "$NM_CONF" ] && [ ! -f "${NM_CONF}.backup" ]; then
        sudo cp "$NM_CONF" "${NM_CONF}.backup"
    fi
    printf '[main]\nplugins=ifupdown,keyfile\n\n[ifupdown]\nmanaged=true\n' \
        | sudo tee "$NM_CONF" > /dev/null

    # Comment out wlan0 in /etc/network/interfaces (only active stanzas, so
    # re-running does not stack comments on an already-commented line). Keep the
    # first backup rather than overwriting it with an already-modified file.
    if [ -f /etc/network/interfaces ] && grep -qE '^[[:space:]]*wlan0' /etc/network/interfaces; then
        if [ ! -f /etc/network/interfaces.backup ]; then
            sudo cp /etc/network/interfaces /etc/network/interfaces.backup
        fi
        sudo sed -i -E 's/^([[:space:]]*wlan0)/# \1/' /etc/network/interfaces
        echo "Backed up and updated /etc/network/interfaces"
    fi

    sudo systemctl restart NetworkManager
    echo "NetworkManager configured and restarted"
    echo ""
    echo "Network & hardware fixes applied successfully!"
    echo "Note: You may need to log out and back in for group changes to take effect"
fi

# Optional: Install random wallpaper changer
if [ "$INSTALL_WALLPAPER" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing random wallpaper changer"
    echo "================================================"

    # Create wallpaper script
    mkdir -p "$HOME/.local/bin"
    cat > "$HOME/.local/bin/noctalia-random-wallpaper.sh" << 'WALLPAPER_EOF'
#!/bin/bash
# Random wallpaper changer for Noctalia
set -euo pipefail
WALLPAPER_DIR="$HOME/Pictures/Wallpapers"
if [ ! -d "$WALLPAPER_DIR" ]; then
    echo "Wallpaper directory not found: $WALLPAPER_DIR"
    exit 1
fi

RANDOM_WALLPAPER=""
while IFS= read -r -d '' candidate; do
    RANDOM_WALLPAPER="$candidate"
    break
done < <(find "$WALLPAPER_DIR" -type f \( -iname "*.jpg" -o -iname "*.png" -o -iname "*.jpeg" \) -print0 | shuf -z -n 1)

if [ -n "$RANDOM_WALLPAPER" ]; then
    noctalia msg wallpaper-set "$RANDOM_WALLPAPER"
    echo "Wallpaper changed to: $RANDOM_WALLPAPER"
else
    echo "No wallpapers found in $WALLPAPER_DIR"
fi
WALLPAPER_EOF

    chmod +x "$HOME/.local/bin/noctalia-random-wallpaper.sh"

    # Create systemd service
    mkdir -p "$HOME/.config/systemd/user"
    cat > "$HOME/.config/systemd/user/noctalia-wallpaper.service" << 'SERVICE_EOF'
[Unit]
Description=Noctalia Random Wallpaper Changer
After=graphical-session.target

[Service]
Type=oneshot
ExecStart=%h/.local/bin/noctalia-random-wallpaper.sh

[Install]
WantedBy=default.target
SERVICE_EOF

    # Create systemd timer
    cat > "$HOME/.config/systemd/user/noctalia-wallpaper.timer" << 'TIMER_EOF'
[Unit]
Description=Change Noctalia wallpaper every 30 minutes
Requires=noctalia-wallpaper.service

[Timer]
OnBootSec=1min
OnUnitActiveSec=30min

[Install]
WantedBy=timers.target
TIMER_EOF

    # Enable and start timer
    systemctl --user daemon-reload
    systemctl --user enable noctalia-wallpaper.timer
    systemctl --user start noctalia-wallpaper.timer

    echo "Random wallpaper changer installed!"
    echo "Script location: ~/.local/bin/noctalia-random-wallpaper.sh"
    echo "Timer enabled: wallpaper will change every 30 minutes"
    echo ""
    echo "Note: Make sure to create ~/Pictures/Wallpapers directory and add wallpaper images"
fi

# Optional: Install wayland-session desktop entry
if [ "$INSTALL_DESKTOP_ENTRY" = true ] &&
    { [ "$NIRI_PACKAGE" = true ] || dpkg-query -S /usr/share/wayland-sessions/niri.desktop >/dev/null 2>&1; }; then
    echo "Skipping the custom Niri desktop entry; use the one shipped by the Niri package."
elif [ "$INSTALL_DESKTOP_ENTRY" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing Wayland Session Desktop Entry"
    echo "================================================"

    # /usr/share/wayland-sessions does not exist on minimal installs
    sudo mkdir -p /usr/share/wayland-sessions
    sudo tee /usr/share/wayland-sessions/niri.desktop > /dev/null << 'DESKTOP_EOF'
[Desktop Entry]
Name=Niri
Comment=A scrollable-tiling Wayland compositor
Exec=/usr/local/bin/niri-session
Type=Application
DesktopNames=niri
DESKTOP_EOF

    echo "Wayland session desktop entry installed!"
    echo "Location: /usr/share/wayland-sessions/niri.desktop"
    echo ""
    echo "You can now select Niri from your display manager (GDM, SDDM, LightDM, etc.)"
fi

# Optional: Install yazi terminal file manager
if [ "$INSTALL_YAZI" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing Yazi terminal file manager"
    echo "================================================"

    echo "Installing yazi prerequisites..."
    sudo apt install -y --no-install-recommends ffmpeg jq poppler-utils fd-find ripgrep fzf zoxide imagemagick
    # Debian renamed the 7-Zip package; try the new name first, fall back to the old one
    sudo apt install -y --no-install-recommends 7zip || \
        sudo apt install -y --no-install-recommends p7zip-full

    # fd-find ships the binary as `fdfind` on Debian to avoid clashing with another fd
    if ! command -v fd &> /dev/null && command -v fdfind &> /dev/null; then
        mkdir -p "$HOME/.local/bin"
        ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
        echo "Linked fd → fdfind in ~/.local/bin"
    fi

    # Ensure Rust is in PATH
    source_cargo_env
    ensure_build_prereqs "Yazi" git cargo rustc

    YAZI_TEMP="$(mktemp -d)"; register_temp "$YAZI_TEMP"
    git clone --depth=1 https://github.com/sxyazi/yazi.git "$YAZI_TEMP/yazi"
    cd "$YAZI_TEMP/yazi"

    echo "Building yazi (this may take several minutes)..."
    cargo build --release --locked

    sudo install -Dm755 target/release/yazi /usr/local/bin/yazi
    sudo install -Dm755 target/release/ya /usr/local/bin/ya

    cd "$ORIG_PWD"
    verify_installed yazi "Yazi"
fi

# Optional: Install 0xProto Nerd Font
if [ "$INSTALL_FONT" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing 0xProto Nerd Font"
    echo "================================================"

    FONT_DIR="$HOME/.local/share/fonts/0xProto"
    mkdir -p "$FONT_DIR"

    echo "Installing unzip prerequisite..."
    ensure_command wget wget
    sudo apt install -y --no-install-recommends unzip

    echo "Downloading 0xProto Nerd Font..."
    FONT_TMP="$(mktemp -d)"; register_temp "$FONT_TMP"
    wget --progress=bar:force -O "$FONT_TMP/0xProto.zip" "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/0xProto.zip"
    unzip -o "$FONT_TMP/0xProto.zip" "*.ttf" -d "$FONT_DIR"

    echo "Rebuilding font cache..."
    fc-cache -fv

    echo "Applying font to alacritty configuration..."
    ensure_command python3 python3
    ALACRITTY_CONF="$HOME/.config/alacritty/alacritty.toml"
    mkdir -p "$HOME/.config/alacritty"
    if [ -f "$ALACRITTY_CONF" ]; then
        cp "$ALACRITTY_CONF" "$ALACRITTY_CONF.backup"
        echo "Existing alacritty.toml backed up to $ALACRITTY_CONF.backup"
        # Drop every existing font table. This has to be done line by line
        # because [font] is followed by subsections such as [font.normal]:
        # a plain "[font] up to the next [" match leaves those subsections
        # behind, orphaning them on re-runs.
        python3 - "$ALACRITTY_CONF" <<'PYEOF'
import re, sys

path = sys.argv[1]
with open(path) as f:
    lines = f.read().splitlines(keepends=True)

header = re.compile(r'^[ \t]*\[([^]]+)\][ \t]*(?:#.*)?$')

kept = []
skipping = False
for line in lines:
    match = header.match(line.rstrip('\n'))
    if match:
        table = match.group(1).strip()
        # Start skipping at [font] or any [font.*] table, resume at the next
        # header that is not a font table
        skipping = table == 'font' or table.startswith('font.')
    if not skipping:
        kept.append(line)

with open(path, 'w') as f:
    content = ''.join(kept).strip('\n')
    if content:
        f.write(content + '\n')
PYEOF
    fi

    # Appended in both cases: a missing file is created, an existing one has had
    # its old font tables stripped above
    cat >> "$ALACRITTY_CONF" << 'FONT_EOF'

[font]
size = 10.0

[font.normal]
family = "0xProto Nerd Font Mono"
style = "Regular"
FONT_EOF

    echo "0xProto Nerd Font installed and applied to alacritty!"
    echo "Font location: $FONT_DIR"
    echo "Alacritty config: $ALACRITTY_CONF"
fi

# Optional: Install Neovim with lazy.nvim and oil.nvim
if [ "$INSTALL_NVIM" = true ]; then
    echo ""
    echo "================================================"
    echo "Installing Neovim with lazy.nvim and oil.nvim"
    echo "================================================"

    # Map the host CPU to the Neovim release asset name
    case "$(uname -m)" in
        x86_64)  NVIM_ARCH="x86_64" ;;
        aarch64|arm64) NVIM_ARCH="arm64" ;;
        *)
            echo "Error: unsupported architecture $(uname -m) for the Neovim release tarball"
            exit 1
            ;;
    esac

    # git is needed on first launch to clone lazy.nvim; tar unpacks the release.
    ensure_command wget wget
    ensure_command tar tar
    ensure_command git git

    echo "Downloading latest stable Neovim ($NVIM_ARCH)..."
    NVIM_TMP="$(mktemp -d)"; register_temp "$NVIM_TMP"
    wget --progress=bar:force -O "$NVIM_TMP/nvim.tar.gz" "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-${NVIM_ARCH}.tar.gz"
    sudo tar -C /usr/local -xzf "$NVIM_TMP/nvim.tar.gz" --strip-components=1

    verify_installed nvim "Neovim"

    echo "Creating Neovim configuration with lazy.nvim and oil.nvim..."
    NVIM_INIT="$HOME/.config/nvim/init.lua"
    mkdir -p "$HOME/.config/nvim"
    if [ -f "$NVIM_INIT" ]; then
        cp "$NVIM_INIT" "$NVIM_INIT.backup"
        echo "Existing init.lua backed up to $NVIM_INIT.backup"
    fi
    cat > "$NVIM_INIT" << 'NVIM_EOF'
-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local out = vim.fn.system({
    "git", "clone", "--filter=blob:none", "--branch=stable",
    "https://github.com/folke/lazy.nvim.git", lazypath,
  })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({ { "Failed to clone lazy.nvim:\n", "ErrorMsg" }, { out, "WarningMsg" } }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

-- Setup lazy.nvim
require("lazy").setup({
  {
    "stevearc/oil.nvim",
    -- lazy.nvim calls require("oil").setup(opts) when it loads the plugin,
    -- so setup is configured exactly once here.
    opts = {},
    dependencies = { "nvim-tree/nvim-web-devicons" },
    keys = {
      { "-", "<CMD>Oil<CR>", desc = "Open parent directory" },
    },
  },
})
NVIM_EOF

    echo "Neovim configuration created at ~/.config/nvim/init.lua"
    echo "Plugins (lazy.nvim + oil.nvim) will be installed on first launch of nvim."
fi

echo ""
echo "================================================"
echo ""
echo "Enjoy your Niri + Noctalia setup!"
echo ""
