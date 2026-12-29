cask "zeroblocker" do
  version "0.1.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/chandrakumarreddy/zeroblocker/releases/download/v#{version}/ZeroBlocker-#{version}.dmg"
  name "ZeroBlocker"
  desc "Safari content blocker"
  homepage "https://github.com/chandrakumarreddy/zeroblocker"

  livecheck do
    url "https://chandrakumarreddy.github.io/zeroblocker/appcast.xml"
    strategy :sparkle, &:short_version
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "ZeroBlocker.app"

  uninstall quit: "io.github.chandrakumarreddy.zeroblocker"

  zap trash: [
    "~/Library/Application Scripts/*io.github.chandrakumarreddy.zeroblocker*",
    "~/Library/Containers/io.github.chandrakumarreddy.zeroblocker*",
    "~/Library/Group Containers/*.io.github.chandrakumarreddy.zeroblocker",
  ]
end
