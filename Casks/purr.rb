cask "purr" do
  version "1.12.0"
  sha256 "024469e82bc3b0c3f88c028b9018ed88bbbbc2fba232285a7d40065ec955865e"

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
