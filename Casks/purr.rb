cask "purr" do
  version "1.9.0"
  sha256 "58d8d480419d90db4bdd0bc49de58ad1b9a3117d34782882d9e88f80dea27624"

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
