cask "purr" do
  version "1.14.0"
  sha256 "9111181eab0f55e772f217fc29806ba140e8e329e915fb689edacdfab30cd860"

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
