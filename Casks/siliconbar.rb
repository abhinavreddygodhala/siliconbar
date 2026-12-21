cask "siliconbar" do
  version "1.1.0"
  sha256 "c04d5c6638505595ae5d3af051df4d550cf4b9b5c32ee119cc2d50037ceb29e0"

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
