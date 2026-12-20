#!/bin/zsh
# Publishes a GitHub release for the version in build.sh and refreshes the Homebrew cask.
# Needs: gh (logged in), a clean working tree on main. Usage: scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
[[ -z "$(git status --porcelain)" ]] || { echo "Working tree not clean"; exit 1; }

scripts/make-dmg.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' MemoryWidget.app/Contents/Info.plist)"
DMG="dist/MemoryWidget-$VERSION.dmg"
SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"

gh release create "v$VERSION" "$DMG" --repo "$REPO" --title "Memory Widget $VERSION" \
  --notes "Universal build (Apple silicon + Intel), macOS 14+. See the README for install and Gatekeeper notes."

mkdir -p Casks
cat > Casks/memory-widget.rb <<CASK
cask "memory-widget" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$REPO/releases/download/v#{version}/MemoryWidget-#{version}.dmg"
  name "Memory Widget"
  desc "Menu bar monitor for CPU, GPU, memory, power, Neural Engine and temperature"
  homepage "https://github.com/$REPO"

  depends_on macos: ">= :sonoma"

  app "MemoryWidget.app"

  # The app is ad-hoc signed, not notarized: drop the quarantine flag so it opens.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MemoryWidget.app"],
                   sudo: false
  end

  zap trash: "~/Library/Preferences/dev.local.MemoryWidget.plist"
end
CASK

git add Casks/memory-widget.rb
git commit -q -m "Release v$VERSION: update Homebrew cask"
git push -q
echo "Released v$VERSION"
