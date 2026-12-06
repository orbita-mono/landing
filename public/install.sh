#!/bin/sh
# Install Zond on an OpenWrt router:
#
#   wget -qO- https://zond.s26.dev/install.sh | sh
#
# Takes the latest release from github.com/orbita-mono/releases: the zond
# package and the zond agent built for this router's package manager (apk on
# OpenWrt 25.12, opkg on 24.10) and architecture, checks them against the
# release's SHA256SUMS, and installs both. Missing dependencies come from the
# OpenWrt package feeds, so the router needs the internet. Where github.com
# does not open, the same files come from the mirror on zond.s26.dev.
#
# Zond takes port 80; LuCI, if installed, moves to port 8080. Back to LuCI:
#   apk del zond-agent zond      (opkg: opkg remove zond-agent zond)
#
# ZOND_DRY_RUN=1 downloads and checks everything but installs nothing.

# Everything runs from main at the end, so a download cut short does nothing.

REPO=orbita-mono/releases
API="https://api.github.com/repos/$REPO/releases/latest"
MIRROR=https://zond.s26.dev/releases
TMP=/tmp/zond-install
NO_GITHUB=

say() {
	printf '%s\n' "$*"
}

fail() {
	printf 'Error: %s\n' "$*" >&2
	rm -rf "$TMP"
	exit 1
}


check_router() {
	[ -f /etc/openwrt_release ] || fail "this is not OpenWrt"
	[ "$(id -u)" = 0 ] || fail "run it as root"

	for tool in wget jsonfilter sha256sum; do
		command -v "$tool" >/dev/null || fail "$tool is missing"
	done
}

# PM, EXT and ARCH: the package manager and the router's own architecture.
find_target() {
	if command -v apk >/dev/null; then
		PM=apk
		EXT=apk
		ARCH="$(head -n 1 /etc/apk/arch 2>/dev/null)"
	elif command -v opkg >/dev/null; then
		PM=opkg
		EXT=ipk
		ARCH="$(opkg print-architecture |
			awk '$1 == "arch" && $2 != "all" && $2 != "noarch" && $3 > best { best = $3; arch = $2 } END { print arch }')"
	else
		fail "no apk or opkg on this router"
	fi

	[ -n "$ARCH" ] || fail "cannot tell this router's architecture"
}


# VERSION and the asset names of the latest release.
find_release() {
	RELEASE="$TMP/release.json"
	wget -qO "$RELEASE" "$API" ||
		wget -qO "$RELEASE" "$MIRROR/latest.json" ||
		fail "cannot reach GitHub or the mirror; is the router online?"

	TAG="$(jsonfilter -i "$RELEASE" -e '@.tag_name')"
	VERSION="${TAG#v}"
	[ -n "$VERSION" ] || fail "no Zond release found"

	NAMES="$(jsonfilter -i "$RELEASE" -e '@.assets[*].name')"
}

# The first asset whose name fits the shell pattern.
asset() {
	for name in $NAMES; do
		case "$name" in
		$1)
			echo "$name"
			return
			;;
		esac
	done
}

asset_url() {
	jsonfilter -i "$RELEASE" -e "@.assets[@.name='$1'].browser_download_url"
}

pick_packages() {
	if [ "$PM" = apk ]; then
		ZOND="$(asset "zond-$VERSION-r*.apk")"
		AGENT="$(asset "zond-agent-$VERSION-r*_$ARCH.apk")"
	else
		ZOND="$(asset "zond_$VERSION-r*_all.ipk")"
		AGENT="$(asset "zond-agent_$VERSION-r*_$ARCH.ipk")"
	fi

	[ -n "$ZOND" ] || fail "Zond $VERSION has no $PM package"
	[ -n "$AGENT" ] || fail "Zond $VERSION has no build for $ARCH"
	[ -n "$(asset SHA256SUMS)" ] || fail "Zond $VERSION has no SHA256SUMS"
}


download() {
	for name in SHA256SUMS "$ZOND" "$AGENT"; do
		url="$(asset_url "$name")"
		[ -n "$url" ] || fail "no link for $name"

		# Once GitHub fails it is not asked again: every try waits out a timeout.
		if [ -z "$NO_GITHUB" ] && wget -qO "$TMP/$name" "$url"; then
			continue
		fi

		NO_GITHUB=1
		wget -qO "$TMP/$name" "$MIRROR/$VERSION/$name" || fail "cannot download $name"
	done

	(cd "$TMP" && grep -E " \*?($ZOND|$AGENT)\$" SHA256SUMS | sha256sum -c -s) ||
		fail "the downloaded packages do not match SHA256SUMS"
}

install_packages() {
	if [ "$PM" = apk ]; then
		apk update >/dev/null 2>&1
		apk add --allow-untrusted "$TMP/$ZOND" "$TMP/$AGENT" || fail "$PM could not install Zond"
	else
		opkg update >/dev/null 2>&1
		opkg install "$TMP/$ZOND" "$TMP/$AGENT" || fail "$PM could not install Zond"
	fi
}


main() {
	check_router
	find_target

	rm -rf "$TMP"
	mkdir -p "$TMP" || fail "cannot write $TMP"

	find_release
	pick_packages

	say "Zond $VERSION for $ARCH ($PM)"
	download
	say "Downloaded and checked: $ZOND, $AGENT"

	if [ -n "$ZOND_DRY_RUN" ]; then
		say "Dry run: nothing installed"
		rm -rf "$TMP"
		return
	fi

	install_packages
	rm -rf "$TMP"

	address="$(uci -q get network.lan.ipaddr)"
	address="${address%%/*}"

	say ""
	say "Zond $VERSION is installed. Open http://${address:-this router}/"
	command -v uhttpd >/dev/null && [ -d /www/luci-static ] && say "LuCI is on port 8080."

	return 0
}

main
