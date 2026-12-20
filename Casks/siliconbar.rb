cask "siliconbar" do
  version "1.0.0"
  sha256 "26dbba243788b4756b6fa5e891ee0b231f315bc6a6d5c4392dfe988cbc78500c"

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
