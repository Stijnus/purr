cask "purr" do
  version "1.13.0"
  sha256 "d6e7b4a7cb4ab5bbbf0728b1ee251ede3267e1447cb5abc7f6cb014eedd14290"

  url "https://github.com/Stijnus/purr/releases/download/v#{version}/Purr-#{version}.dmg"
  name "Purr"
  desc "Local-first Mac care utility: disk cleanup, space map, health monitor, uninstaller and updater"
  homepage "https://github.com/Stijnus/purr"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "Purr.app"

  zap trash: [
    "~/Library/Application Support/Purr",
    "~/Library/Caches/com.fettle.app",
    "~/Library/Preferences/com.fettle.app.plist",
    "~/Library/Saved Application State/com.fettle.app.savedState",
  ]
end
