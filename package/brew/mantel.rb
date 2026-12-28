class Mantel < Formula
  desc "Image overlay daemon for terminals"
  homepage "https://github.com/Dimfred/mantel"
  url "https://github.com/Dimfred/mantel/releases/download/v0.1.4/mantel-v0.1.4-arm64"
  version "0.1.4"
  sha256 "0b611c0bd49476a4f7250beba716209a95e95f00bb0449dca27242b094d2e40d"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos

  def install
    binary = "mantel-v#{version}-arm64"
    # notarized, but a bare binary can't be stapled: while quarantined, Gatekeeper needs to be online to launch it
    if Utils.safe_popen_read("/usr/bin/xattr", binary).include?("com.apple.quarantine")
      system "/usr/bin/xattr", "-d", "com.apple.quarantine", binary
    end
    bin.install binary => "mantel"
  end

  def caveats
    <<~EOS
      Run `brew services stop mantel` before `brew uninstall mantel`, otherwise the LaunchAgent stays behind.
      Grant Accessibility to #{opt_bin}/mantel so images follow terminal moves / resizes.
    EOS
  end

  service do
    run opt_bin/"mantel"
    keep_alive true
    log_path var/"log/mantel.log"
    error_log_path var/"log/mantel.log"
  end

  test do
    assert_predicate bin/"mantel", :executable?
    refute_match "com.apple.quarantine", shell_output("/usr/bin/xattr #{bin}/mantel")
  end
end
