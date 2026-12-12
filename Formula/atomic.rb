# typed: false
# frozen_string_literal: true

require "digest"
require "json"

# Homebrew formula for the Atomic CLI.
#
# Binary-based: downloads the prebuilt release archive for the user's
# platform from GitHub Releases. The source for these binaries is the
# atomic CLI's own release workflow at https://github.com/atomicdotdev/atomic
#
# To install:
#   brew tap atomicdotdev/tap
#   brew install atomic
#
# To upgrade after a new release:
#   brew upgrade atomicdotdev/tap/atomic
class Atomic < Formula
  desc "Mathematically sound distributed version control system for the age of AI"
  homepage "https://github.com/atomicdotdev/atomic"
  license any_of: ["MIT", "Apache-2.0"]

  livecheck do
    url :stable
    strategy :github_latest
  end

  depends_on "node" => :test

  on_macos do
    if Hardware::CPU.arm?
      url "https://github.com/atomicdotdev/atomic/releases/download/v0.23.2/atomic-aarch64-apple-darwin.tar.gz"
      sha256 "784b61c2cf4904dfba3d03c9dc8784a94ea3e58d8e4f13167f12c6d9882ed69f"
    else
      url "https://github.com/atomicdotdev/atomic/releases/download/v0.23.2/atomic-x86_64-apple-darwin.tar.gz"
      sha256 "c29dc49b25280e0effed3c88e5f3d6743db134f4954f97c7f3db76a4da9a851a"
    end
  end

  on_linux do
    if Hardware::CPU.arm?
      url "https://github.com/atomicdotdev/atomic/releases/download/v0.23.2/atomic-aarch64-unknown-linux-gnu.tar.gz"
      sha256 "3eb5fbab97d5d52a9a86b4ab5296ca98226ac347c0e381c1c4a702ebcca6f09f"
    else
      url "https://github.com/atomicdotdev/atomic/releases/download/v0.23.2/atomic-x86_64-unknown-linux-gnu.tar.gz"
      sha256 "b329d3e032e0454eea2e2da5ede3f7c4b510d943bc5aa45ae531ad6779f95d1d"
    end
  end

  def native_library
    return "libatomic.dylib" if OS.mac? && Hardware::CPU.arm?

    "libatomic.so" if OS.linux? && Hardware::CPU.intel?
  end

  def install
    if (library = native_library)
      manifest = JSON.parse(File.read("libatomic-runtime.json"))
      if manifest.fetch("librarySha256") != Digest::SHA256.file(library).hexdigest
        odie "Atomic runtime library checksum mismatch"
      end

      libexec.install "atomic", library, "libatomic-runtime.json"
      bin.install_symlink libexec/"atomic"
    else
      bin.install "atomic"
    end
  end

  # Homebrew can rewrite native linkage and re-sign the library. Hash the
  # installed bytes; never change the producer's protobuf fingerprint.
  post_install_steps(
    type:           "run",
    command:        RbConfig.ruby,
    guards:         [{ condition: "if_exists", path: "libatomic-runtime.json", base: "libexec" }],
    writable_paths: [
      { path: "libatomic-runtime.json", base: "libexec" },
      { path: "libatomic-runtime.json.tmp", base: "libexec" },
    ],
    args:           ["-rjson", "-rdigest", "-e", <<~'RUBY', "{{libexec}}/libatomic-runtime.json"],
      path = ARGV.fetch(0)
      manifest = JSON.parse(File.read(path))
      library = File.join(File.dirname(path), manifest.fetch("library"))
      manifest["librarySha256"] = Digest::SHA256.file(library).hexdigest
      temporary = "#{path}.tmp"
      File.write(temporary, "#{JSON.pretty_generate(manifest)}\n")
      File.rename(temporary, path)
    RUBY
  )

  test do
    assert_match version.to_s, shell_output("#{bin}/atomic --version")
    assert_match "init", shell_output("#{bin}/atomic --help")
    return unless (library = native_library)

    manifest = JSON.parse((libexec/"libatomic-runtime.json").read)
    assert_equal 1, manifest.fetch("schemaVersion")
    assert_equal version.to_s, manifest.fetch("version")
    assert_equal library, manifest.fetch("library")
    assert_equal Digest::SHA256.file(libexec/library).hexdigest, manifest.fetch("librarySha256")

    (testpath/"runtime.cjs").write <<~JS
      const assert = require('node:assert/strict');
      const { createHash } = require('node:crypto');
      const { readFileSync, realpathSync } = require('node:fs');
      const { dirname, join } = require('node:path');
      // Discover beside the real CLI, just as nodeatomic does through PATH.
      const directory = dirname(realpathSync(process.argv[2]));
      const manifest = JSON.parse(readFileSync(join(directory, 'libatomic-runtime.json')));
      assert.equal(manifest.platform, process.platform);
      assert.equal(manifest.arch, process.arch);
      assert.ok(Number(process.versions.napi) >= manifest.nodeApiVersion);
      const addon = { exports: {} };
      process.dlopen(addon, join(directory, manifest.library));
      assert.equal(typeof addon.exports.call, 'function');
      assert.equal(typeof addon.exports.descriptor, 'function');
      const descriptor = addon.exports.descriptor();
      assert.ok(Buffer.isBuffer(descriptor) && descriptor.length > 0);
      assert.equal(createHash('sha256').update(descriptor).digest('hex'), manifest.descriptorSha256);
      console.log('Installed Atomic Node-API runtime loaded and verified');
    JS
    assert_match "runtime loaded and verified", shell_output("node #{testpath}/runtime.cjs #{bin}/atomic")
  end
end
