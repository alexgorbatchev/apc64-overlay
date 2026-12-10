#!/bin/sh
# Install or update PadCoach from its GitHub releases.
#
#   curl -fsSL https://raw.githubusercontent.com/alexgorbatchev/padcoach/main/install.sh | sh
#
# Environment:
#   PADCOACH_VERSION  release to install, e.g. 0.1.0 (default: latest)
#   PADCOACH_APP_DIR  where PadCoach.app goes (default: ~/Applications)
#   PADCOACH_BIN_DIR  where the padcoach command is linked (default: ~/.local/bin)
set -eu

repo="alexgorbatchev/padcoach"
asset="PadCoach_darwin_arm64.tar.gz"
version="${PADCOACH_VERSION:-latest}"
app_dir="${PADCOACH_APP_DIR:-$HOME/Applications}"
bin_dir="${PADCOACH_BIN_DIR:-$HOME/.local/bin}"

if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
  echo "error: PadCoach releases are built for macOS on Apple silicon" >&2
  exit 1
fi

if [ "$version" = "latest" ]; then
  base="https://github.com/$repo/releases/latest/download"
else
  base="https://github.com/$repo/releases/download/v${version#v}"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT INT TERM

echo "Downloading $asset ($version)"
curl -fsSL -o "$tmp/$asset" "$base/$asset"
curl -fsSL -o "$tmp/checksums.txt" "$base/checksums.txt"
(cd "$tmp" && grep " $asset\$" checksums.txt | shasum -a 256 -c - >/dev/null) || {
  echo "error: checksum mismatch for $asset" >&2
  exit 1
}
tar -xzf "$tmp/$asset" -C "$tmp"

mkdir -p "$app_dir" "$bin_dir"
rm -rf "$app_dir/PadCoach.app"
mv "$tmp/PadCoach.app" "$app_dir/PadCoach.app"
ln -sf "$app_dir/PadCoach.app/Contents/MacOS/padcoach" "$bin_dir/padcoach"

echo "Installed $("$bin_dir/padcoach" --version) to $app_dir/PadCoach.app"
echo "Command: $bin_dir/padcoach (restart a running PadCoach to use the new version)"
case ":$PATH:" in
  *":$bin_dir:"*) ;;
  *) echo "Add $bin_dir to your PATH to run padcoach by name." ;;
esac
