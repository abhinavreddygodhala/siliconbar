cask "siliconbar" do
  version "1.0.1"
  sha256 "31bba838e3b30456cc38547cf6d25b4f219185ccfce22fa25cf9b989511dd7f8"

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
