#!/usr/bin/env bash
# Add the Forge Silicon Design Hub to the desktop menus, so tools start with a
# click instead of a command. "forge install" and "forge setup" run this;
# rerun it any time.
#
# Usage: forge desktop [--icons] [--favorite] [--remove] [--quiet]
#
# Always (in ~/.local/share/applications; shown under Activities):
#   Forge Silicon            the Hub: projects, tools, files, cells, tasks, sync
#   Virtuoso - <project>     one per set-up project that has analog/
#   Genus/Innovus - <project> are reached through the Hub, to keep the
#                            menu short.
#   --icons     also put this project's entries and the launcher on ~/Desktop
#   --favorite  also pin the launcher to the GNOME dock (favorites)
#   --remove    remove every entry and icon this script made
# Entries are rebuilt from your registered projects each time, so projects you
# removed lose their entries.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
icons=0 favorite=0 remove=0 quiet=0
for a in "$@"; do
    case $a in
      --icons) icons=1;; --favorite) favorite=1;; --remove) remove=1;; --quiet) quiet=1;;
      -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
      *) forge_die "unknown option: $a";;
    esac
done
data=${XDG_DATA_HOME:-$HOME/.local/share}
apps=$data/applications
icon_dir=$data/icons/hicolor/scalable/apps
desk=${FORGE_DESKTOP_DIR:-$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")}
marker='X-Forge-Silicon=true'
say() { (( quiet )) || echo "$@"; }

# Remove what we made before (identified by the marker line), then rebuild.
for f in "$apps"/forge-silicon*.desktop "$desk"/forge-silicon*.desktop; do
    if [[ -f $f ]] && grep -qx "$marker" "$f"; then rm -f -- "$f"; fi
done
if (( remove )); then
    rm -f -- "$icon_dir/forge-silicon.svg"
    if command -v gsettings >/dev/null; then
        fav=$(gsettings get org.gnome.shell favorite-apps 2>/dev/null || true)
        if [[ $fav == *"'forge-silicon.desktop'"* ]]; then
            fav=${fav//", 'forge-silicon.desktop'"/}; fav=${fav//"'forge-silicon.desktop', "/}; fav=${fav//"'forge-silicon.desktop'"/}
            gsettings set org.gnome.shell favorite-apps "$fav" 2>/dev/null || true
        fi
    fi
    say 'Removed the Forge Silicon menu entries and icons.'
    exit 0
fi

mkdir -p -- "$apps" "$icon_dir"
install -m 644 "$FORGE_HOME/share/forge-silicon.svg" "$icon_dir/forge-silicon.svg"
icon=$icon_dir/forge-silicon.svg
# Desktop-entry Exec quoting: double-quote each argument, escape " ` $ \.
q() { local s=$1; s=${s//\\/\\\\}; s=${s//\"/\\\"}; s=${s//\`/\\\`}; s=${s//\$/\\\$}; printf '"%s"' "$s"; }
# Prefer the shim (it follows the recorded master); fall back to these
# tools' forge if the shim is missing or is someone else's "forge".
shim=$FORGE_SHIM_DIR/forge
if [[ -f $shim ]] && grep -q forge-silicon-shim "$shim"; then launcher=$shim
else launcher=$FORGE_HOME/bin/forge; fi

entry() {  # FILE NAME COMMENT EXEC [EXTRA-LINE]
    cat > "$1" <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=$2
Comment=$3
Exec=$4
Icon=$icon
Terminal=false
Categories=Development;Electronics;
Keywords=Cadence;Virtuoso;Genus;Innovus;Forge;chip;
StartupNotify=false${5:+
$5}
$marker
EOF
    chmod 755 "$1"
}
entry "$apps/forge-silicon.desktop" 'Forge Silicon Design Hub' \
      'Start the Cadence tools, browse files and share work for your Forge projects' \
      "/bin/bash $(q "$launcher") gui" 'StartupWMClass=forge-silicon'
made=("$apps/forge-silicon.desktop")
here=()
if [[ -s $FORGE_REGISTRY ]]; then
    while IFS=$'\t' read -r name title repo ws; do
        forge_is_checkout "$repo" && [[ -d $repo/analog ]] || continue
        id=$(printf '%s' "$repo" | md5sum | cut -c 1-8)
        f="$apps/forge-silicon-$name-$id-virtuoso.desktop"
        entry "$f" "Virtuoso - $title" "Virtuoso for project $name ($repo)" \
              "/bin/bash $(q "$launcher") --repo $(q "$repo") launch --gui virtuoso"
        made+=("$f")
        if [[ $repo == "$forge_repo" ]]; then here+=("$f"); fi
    done < "$FORGE_REGISTRY"
fi
command -v update-desktop-database >/dev/null && update-desktop-database -q "$apps" 2>/dev/null || true
say "Menu entries (Activities, search \"Forge\"):"
for f in "${made[@]}"; do say "  $(sed -n 's/^Name=//p' "$f")"; done

if (( icons )); then
    mkdir -p -- "$desk"
    for f in "$apps/forge-silicon.desktop" "${here[@]}"; do
        cp -- "$f" "$desk/"
        d="$desk/$(basename -- "$f")"
        chmod 755 "$d"
        # GNOME runs desktop launchers only when they are marked trusted.
        gio set "$d" metadata::trusted true 2>/dev/null || true
        say "Desktop icon: $d"
    done
    say 'If an icon shows a warning, right-click it and choose "Allow Launching".'
fi
if (( favorite )) && command -v gsettings >/dev/null; then
    fav=$(gsettings get org.gnome.shell favorite-apps 2>/dev/null || echo '@as []')
    if [[ $fav != *"'forge-silicon.desktop'"* ]]; then
        case $fav in
          '@as []'|'[]') fav="['forge-silicon.desktop']";;
          *) fav="${fav%]}, 'forge-silicon.desktop']";;
        esac
        gsettings set org.gnome.shell favorite-apps "$fav" && say 'Pinned Forge Silicon to the dock.'
    fi
fi
