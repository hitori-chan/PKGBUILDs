#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# sonames.sh [-r ROOT] FILE.pkg.tar.zst...: the libraries that the packages of one build link and none of them names in its
#   depends by soname (libdisplay-info.so, which makepkg turns into libdisplay-info.so=3-64), where the library's
#   package offers that: with a plain name pacman updates the library alone and the package no longer starts. Not the
#   libraries that have stood still for ten years, nor what a Proton brings prebuilt: no rebuild here relinks that,
#   and a pin would only hold back the system's update. Run where the build ran: the owners are the installed packages,
#   or those in the chroot ROOT that built it, whose libraries this machine may not have yet.
#   Exit 1 if there are any. (repo.sh build, `m pkg`)
set -eu
export LC_ALL=C
R=''
[ "${1:-}" != -r ] || { R=$2 && shift 2; }
[ $# -gt 0 ] || { sed -n '/^# sonames/,/^set /{/^#/p}' "$0" >&2; exit 2; }
T=$(mktemp -d) && trap 'rm -rf "$T"' EXIT
for f; do bsdtar -xOf "$f" .PKGINFO | sed -n 's/^pkgname = //p'; done > "$T/own"
s=0
for f; do
	rm -rf "$T/x" && mkdir "$T/x"
	bsdtar -xf "$f" -C "$T/x" --no-same-permissions
	chmod -R u+rwX "$T/x"
	sed -n 's/^depend = //p' "$T/x/.PKGINFO" > "$T/dep"
	n=$(sed -n 's/^pkgname = //p' "$T/x/.PKGINFO")
	[ -d "$T/x/usr" ] || continue
	find "$T/x/usr" -path '*/steam/compatibilitytools.d' -prune -o -type f \( -name '*.so*' -o -perm -u+x \) -exec readelf -d {} + 2> /dev/null |
		sed -n 's/.*(NEEDED).*\[\(.*\.so\..*\)\]/\1/p' | sort -u > "$T/need"
	while read -r l; do
		o=$(pacman ${R:+-r "$R"} -Qqo "$R/usr/lib/$l" 2> /dev/null) || continue
		# not those whose sonames have stood for ten years and more: naming them all says nothing
		case $o in
		glibc | libgcc | libstdc++ | gcc-libs | libglvnd | zlib | zstd | expat | glib2 | pam | systemd-libs | dbus | polkit) continue ;;
		wayland | libxkbcommon | pixman | cairo | freetype2 | fontconfig | libpng | libgudev | alsa-lib | vulkan-icd-loader) continue ;;
		esac
		! grep -qxF "$o" "$T/own" || continue
		b=${l%%.so.*}.so
		pacman ${R:+-r "$R"} -Qi "$o" | sed -n 's/^Provides *: //p' | tr -s ' ' '\n' | grep -q "^$b=" || continue
		grep -q "^$b\(=\|$\)" "$T/dep" || { echo "$n links $l and does not name $b ($o) in its depends" && s=1; }
	done < "$T/need"
done
exit $s
