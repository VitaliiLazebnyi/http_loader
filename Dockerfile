# Reproduces the CI/Linux environment for http_loader, including the native /proc
# resource-monitoring code paths that cannot be exercised on macOS. The full ruby image
# (not -slim) is used deliberately: it already ships the toolchain the native gem
# extensions (io-event and friends) compile against, so no apt layer is needed.
# Pinned by digest to the newest 4.0.10 release; Dependabot flags drift. The ruby:4.0.9 image is no longer rebuilt
# since Ruby 4.0.10 was released, so it no longer receives Debian's security updates (Trivy found 926 fixable
# vulnerabilities in it on 2026-11-28). CI and development stay on the Ruby of .ruby-version.
FROM ruby:4.0.10@sha256:d5115d88dd8b35eaea515d02f12c29aba5d2c4db287016914201b2f008a76476

# BUNDLE_PATH keeps gems inside the project tree; CI=true turns on the 100% coverage gate.
ENV LANG=C.UTF-8 \
    BUNDLE_PATH=/app/vendor/bundle \
    CI=true

WORKDIR /app

# The base image is built weekly at best, and Debian's security updates (imagemagick, zstd, shadow and
# many more) land in between: the Trivy scan of the Docker workflow rejects every fixable vulnerability, 1,489 of
# them on 2026-12-12 even with the newest 4.0.10 digest. Upgrading every installed package is the only fix that does
# not need a pin per package; this layer can go once the official image is rebuilt on the updates.
RUN apt-get update \
  && apt-get dist-upgrade --yes --no-install-recommends \
  && rm -rf /var/lib/apt/lists/*

# Install dependencies in a cacheable layer keyed only on the gem manifests, so editing
# lib/spec files does not trigger a full re-bundle on every rebuild. The bundler version
# matches the Gemfile.lock "BUNDLED WITH" pin.
COPY Gemfile Gemfile.lock http_loader.gemspec ./
COPY lib/http_loader/version.rb lib/http_loader/version.rb
RUN gem install bundler:4.1.2 --no-document \
  && bundle install

# The ruby:4.0.10 base image ships json 2.18.3 as a default gem (CVE-2026-33210, CVE-2026-54696). The bundle
# resolves a patched json (3.2.0) that `bundle exec` loads instead, so the unused vulnerable
# default gemspec is removed; this is what the Trivy scan would otherwise flag as CRITICAL.
RUN rm -f "$(ruby -e 'print Gem.default_specifications_dir')"/json-*.gemspec

COPY . .

# Default: run the full local verification gate (specs + coverage, rubocop, suppressions,
# Sorbet, YARD, Reek, Flay, bundler-audit).
CMD ["bundle", "exec", "rake"]
