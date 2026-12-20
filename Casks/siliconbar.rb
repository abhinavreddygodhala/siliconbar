cask "siliconbar" do
  version "1.0.0"
  sha256 "9e7a53d798d5f5e90ed5d0ef81a01d56ff0a4c82b12da2bbc605ef08f097cf2c"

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
