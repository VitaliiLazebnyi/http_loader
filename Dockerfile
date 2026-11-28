# Reproduces the CI/Linux environment for http_loader, including the native /proc
# resource-monitoring code paths that cannot be exercised on macOS. The full ruby image
# (not -slim) is used deliberately: it already ships the toolchain the native gem
# extensions (io-event and friends) compile against, so no apt layer is needed.
# Pinned by digest to the newest 4.0.10 release; Dependabot flags drift. The ruby:4.0.9 image is no longer rebuilt
# since Ruby 4.0.10 was released, so it no longer receives Debian's security updates (Trivy found 926 fixable
# vulnerabilities in it on 2026-11-28). CI and development stay on the Ruby of .ruby-version.
FROM ruby:4.0.10@sha256:810d9fa40a86d5673ca5850f071805b4ca1c2a9838a603cbe07f43bc288c0f53

# BUNDLE_PATH keeps gems inside the project tree; CI=true turns on the 100% coverage gate.
ENV LANG=C.UTF-8 \
    BUNDLE_PATH=/app/vendor/bundle \
    CI=true

WORKDIR /app

# The base image ships zstd 1.5.7+dfsg-1 and shadow (passwd, login.defs) 1:4.17.4-2. Debian's security updates
# fix CVE-2026-124851 and CVE-2026-135901, which the Trivy scan rejects; this layer can go once the official image
# is rebuilt on them (the Docker workflow and Dependabot's base-image updates show when).
RUN apt-get update \
  && apt-get install --yes --no-install-recommends --only-upgrade \
    libzstd1=1.5.7+dfsg-1+deb13u1 libzstd-dev=1.5.7+dfsg-1+deb13u1 \
    login.defs=1:4.17.4-2+deb13u1 passwd=1:4.17.4-2+deb13u1 \
  && rm -rf /var/lib/apt/lists/*

# Install dependencies in a cacheable layer keyed only on the gem manifests, so editing
# lib/spec files does not trigger a full re-bundle on every rebuild. The bundler version
# matches the Gemfile.lock "BUNDLED WITH" pin.
COPY Gemfile Gemfile.lock http_loader.gemspec ./
COPY lib/http_loader/version.rb lib/http_loader/version.rb
RUN gem install bundler:4.0.24 --no-document \
  && bundle install

# The ruby:4.0.10 base image ships json 2.18.3 as a default gem (CVE-2026-33210, CVE-2026-54696). The bundle
# resolves a patched json (3.2.0) that `bundle exec` loads instead, so the unused vulnerable
# default gemspec is removed; this is what the Trivy scan would otherwise flag as CRITICAL.
RUN rm -f "$(ruby -e 'print Gem.default_specifications_dir')"/json-*.gemspec

COPY . .

# Default: run the full local verification gate (specs + coverage, rubocop, suppressions,
# Sorbet, YARD, Reek, Flay, bundler-audit).
CMD ["bundle", "exec", "rake"]
