cask "siliconbar" do
  version "1.1.1"
  sha256 "db9a9aa3584eb44714147a7ece1c841a4c5d997bc623f158edae9af07ea228aa"

  url "https://github.com/abhinavreddygodhala/siliconbar/releases/download/v#{version}/Siliconbar-#{version}.dmg"
  name "Siliconbar"
  desc "Menu bar monitor for CPU, GPU, memory, power, Neural Engine and temperature"
  homepage "https://github.com/abhinavreddygodhala/siliconbar"

  depends_on macos: ">= :sonoma"

  app "Siliconbar.app"

  # The app is ad-hoc signed, not notarized: drop the quarantine flag so it opens.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/Siliconbar.app"],
                   sudo: false
  end

  zap trash: "~/Library/Preferences/io.github.abhinavreddygodhala.Siliconbar.plist"
end
