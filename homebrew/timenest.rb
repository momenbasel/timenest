# typed: false
# frozen_string_literal: true

# Homebrew formula for TimeNest.
#
# Canonical source lives in the main repo at homebrew/timenest.rb. The
# tap (momenbasel/homebrew-timenest) hosts an identical copy. The
# release workflow rewrites url + sha256 + version on every tagged
# release and opens a PR against the tap.
#
# Install:
#   brew tap momenbasel/timenest
#   brew install timenest
class Timenest < Formula
  desc "Network Time Machine server (Samba + Avahi + admin UI) for Mac, RPi, and Linux"
  homepage "https://github.com/momenbasel/timenest"
  url "https://github.com/momenbasel/timenest/archive/549e7739fd5a9ccedd13e678e66d9b2cdc6caeef.tar.gz"
  version "0.0.0.20261225.g549e773"
  sha256 "e048580c15edb9fc8fe3eb5019338bb872f52ddb486e13f6c3b6d8645811e6da"
  license "MIT"

  depends_on "bash"

  def install
    inreplace ".env.example" do |s|
      s.gsub! /^BACKUP_PATH=.*$/, "BACKUP_PATH="
      s.gsub! /^ADMIN_PASSWORD=.*$/, "ADMIN_PASSWORD="
    end
    inreplace "docker-compose.yml" do |s|
      s.gsub! "./data/", '${TIMENEST_HOME:?TIMENEST_HOME must be set}/data/'
      s.gsub! "dockerfile: Dockerfile\n      args:", "dockerfile: Dockerfile\n      target: samba\n      args:"
    end
    libexec.install "docker-compose.yml", ".env.example", "Dockerfile", "samba", "avahi", "scripts", "web"
    (libexec/".version").write version.to_s

    inreplace "bin/timenest" do |s|
      s.gsub! "#!/usr/bin/env bash", "#!#{Formula["bash"].opt_bin}/bash"
      s.gsub! 'TIMENEST_HOME="${TIMENEST_HOME:-$HOME/timenest}"', 'export TIMENEST_HOME="${TIMENEST_HOME:-$HOME/.timenest}"'
      s.gsub! 'COMPOSE_FILE="${TIMENEST_HOME}/docker-compose.yml"', "COMPOSE_FILE=\"#{libexec}/docker-compose.yml\""
      s.gsub! 'VERSION_FILE="${TIMENEST_HOME}/.version"', "VERSION_FILE=\"#{libexec}/.version\""
      s.gsub! 'docker compose -f "$COMPOSE_FILE" --project-directory "$TIMENEST_HOME"',
              'docker compose -p timenest --env-file "$TIMENEST_HOME/.env" -f "$COMPOSE_FILE"'
      s.gsub! /^command -v docker.*$/, <<~SH
        case "${1:-status}" in
          init)
            [[ "$TIMENEST_HOME" == /* ]] || die "TIMENEST_HOME must be an absolute path"
            umask 077
            mkdir -p "$TIMENEST_HOME"
            config="$TIMENEST_HOME/.env"
            [[ ! -e "$config" && ! -L "$config" ]] || die "Keeping existing $config"
            (set -C; cat "#{libexec}/.env.example" > "$config")
            echo "Set BACKUP_PATH and ADMIN_PASSWORD in $config before running timenest up."
            exit 0 ;;
          up|down|logs|status|ps|update)
            [[ "$TIMENEST_HOME" == /* ]] || die "TIMENEST_HOME must be an absolute path"
            [[ -f "$TIMENEST_HOME/.env" ]] || die "Run timenest init and edit $TIMENEST_HOME/.env first"
            command -v docker >/dev/null 2>&1 || die "Install Docker with the Compose plugin" ;;
        esac
      SH
      s.gsub! "  up         Start the stack", "  init       Create a private .env template without starting Docker\n  up         Start the stack"
    end
    bin.install "bin/timenest"
  end

  def caveats
    <<~EOS
      Run timenest init to create a private configuration file.
      Set BACKUP_PATH to an absolute, mounted backup directory and set
      ADMIN_PASSWORD in ~/.timenest/.env before running timenest up.
      Docker with Compose is required to manage services.

      Use timenest path to find your configuration and data directory.
      Set TIMENEST_HOME to an absolute path to change it.
      Run timenest help for all commands.
    EOS
  end

  service do
    run [opt_bin/"timenest", "up"]
    keep_alive false
    log_path var/"log/timenest.log"
    error_log_path var/"log/timenest.log"
  end

  test do
    ENV["TIMENEST_HOME"] = (testpath/"state").to_s
    assert_match "init", shell_output("#{bin}/timenest --help")
    assert_equal version.to_s, shell_output("#{bin}/timenest version").strip
    assert_equal ENV.fetch("TIMENEST_HOME"), shell_output("#{bin}/timenest path").strip
    system bin/"timenest", "init"
    config = testpath/"state/.env"
    assert_match(/^ADMIN_PASSWORD=$/, config.read)
    assert_equal 0600, config.stat.mode & 0777
    assert_path_exists libexec/"docker-compose.yml"
    assert_path_exists libexec/"Dockerfile"
  end
end
