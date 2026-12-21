import hashlib
import os
from pathlib import Path

version = os.environ["VERSION"]
base = f'https://github.com/{os.environ["GITHUB_REPOSITORY"]}/releases/download/v{version}/'


def checksum(name):
    return hashlib.sha256(Path("dist", name).read_bytes()).hexdigest()


dmg = f"Diskhound-{version}.dmg"
cli = f"diskhound-cli-{version}.tar.gz"
Path("dist/diskhound.rb").write_text(f'''cask "diskhound" do
  version "{version}"
  sha256 "{checksum(dmg)}"

  url "{base}{dmg}"
  name "Diskhound"
  desc "Monitor disk space and review cleanup playbooks"
  homepage "https://diskhound.yuler.dev/"

  auto_updates true
  depends_on macos: ">= :sonoma"
  app "Diskhound.app"
end
''')
Path("dist/diskhound-cli.rb").write_text(f'''class DiskhoundCli < Formula
  desc "Command line disk headroom monitor"
  homepage "https://diskhound.yuler.dev/"
  url "{base}{cli}"
  version "{version}"
  sha256 "{checksum(cli)}"
  depends_on macos: :sonoma

  def install
    bin.install "diskhound"
  end

  test do
    assert_match "diskhound", shell_output("#{{bin}}/diskhound --help")
  end
end
''')
