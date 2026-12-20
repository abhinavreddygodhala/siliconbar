cask "memory-widget" do
  version "1.0.0"
  sha256 "26dbba243788b4756b6fa5e891ee0b231f315bc6a6d5c4392dfe988cbc78500c"

  url "https://github.com/abhinavreddygodhala/memory-widget/releases/download/v#{version}/MemoryWidget-#{version}.dmg"
  name "Memory Widget"
  desc "Menu bar monitor for CPU, GPU, memory, power, Neural Engine and temperature"
  homepage "https://github.com/abhinavreddygodhala/memory-widget"

  depends_on macos: ">= :sonoma"

  app "MemoryWidget.app"

  # The app is ad-hoc signed, not notarized: drop the quarantine flag so it opens.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MemoryWidget.app"],
                   sudo: false
  end

  zap trash: "~/Library/Preferences/dev.local.MemoryWidget.plist"
end
