cask "mechmac" do
  version "1.0.0"
  sha256 "REPLACE_WITH_SHA256_OF_DMG"

  url "https://github.com/kush0712/Mechmac/releases/download/v#{version}/Mechmac.dmg"
  name "Mechmac"
  desc "Force-aware mechanical keyboard audio and experimental haptics for MacBook"
  homepage "https://kush0712.github.io/Mechmac/"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "Mechmac.app"

  zap trash: [
    "~/Library/Application Support/Mechmac",
    "~/Library/Preferences/io.kushagra.Mechmac.plist",
  ]
end
