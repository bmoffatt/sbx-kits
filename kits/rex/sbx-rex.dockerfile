# syntax=docker/dockerfile:1
# Rex's own Debian package, set up the way Rex's install.sh does it on Debian
# (https://pkgs.superlogical.com/rex/install.sh): the apt source
# (/etc/apt/sources.list.d/rex.sources), the archive keyring it is signed by,
# and the pin that keeps Debian's unrelated `rex` (a Perl tool) from replacing
# it (/etc/apt/preferences.d/rex, under files/). What install.sh then does is
# `apt-get update && apt-get install rex`, which needs Rex's hosts approved in
# every new sandbox. Here the .deb of one pinned version rides in the image
# instead, and the install hook runs `dpkg -i` on it, offline. Rex ends up
# installed as a package like any other, from a repository apt knows, so
# `apt update && apt upgrade` work (once pkgs.superlogical.com and
# dl.superlogical.com are allowed) and move it past the pin.
#
# The version is pinned, so the kit is the same bits every time it's built.
# To update: bump REX_VERSION, put the new SHA256 of each arch from
#   https://pkgs.superlogical.com/rex/apt/dists/stable/main/binary-<arch>/Packages
# below, and bump `version:` in sbx-rex.yaml. The repo lists only recent
# builds, so an old pin can start failing to download; update then. The
# keyring is pinned too, so a key rotation fails the build rather than
# slipping in. tests/rex.test.sh checks all of these against the repo.
ARG REX_VERSION=1.0.1
ARG TARGETARCH

FROM scratch AS keyring
ADD --checksum=sha256:07a92e758ac2fc189efa17c24bf3df70d75e4216f6c262283a5c812377deb83e \
    https://pkgs.superlogical.com/rex/keys/rex-archive-keyring.gpg /rex-archive-keyring.gpg

# One stage per target arch (ADD --checksum fails the build on a mismatch);
# the `deb` stage below is the one for the platform being built (COPY --from
# can't expand a variable, FROM can).
FROM scratch AS deb-arm64
ARG REX_VERSION
ADD --checksum=sha256:17e27134ab9568cac696ab0661597b4d7789d606fb035dc684b6e2d9e86f280a \
    https://pkgs.superlogical.com/rex/apt/pool/main/r/rex/rex_${REX_VERSION}_arm64.deb /rex.deb

FROM scratch AS deb-amd64
ARG REX_VERSION
ADD --checksum=sha256:184bdd3c16baac8f9aa5b9624b129962ad3e9e6b717b13a6388be1ee07a13810 \
    https://pkgs.superlogical.com/rex/apt/pool/main/r/rex/rex_${REX_VERSION}_amd64.deb /rex.deb

FROM deb-${TARGETARCH} AS deb

# The pin is a claim about content, so check it: the package must say it is
# this version and this architecture. The checksum already says it is the file
# that was pinned; this catches a pin pasted against the wrong version or arch.
# Only reads the package, so it runs on the build platform.
FROM --platform=$BUILDPLATFORM debian:trixie-slim AS verified
ARG TARGETARCH
ARG REX_VERSION
COPY --from=deb /rex.deb /rex.deb
RUN [ "$(dpkg-deb -f /rex.deb Version)" = "$REX_VERSION" ] \
 && [ "$(dpkg-deb -f /rex.deb Architecture)" = "$TARGETARCH" ]

# rex.sources names the architecture apt installs for, as install.sh writes it.
# Pinned to $BUILDPLATFORM: it only writes a file.
FROM --platform=$BUILDPLATFORM busybox:1.37 AS apt
ARG TARGETARCH
ARG REX_VERSION
RUN mkdir -p /out/etc/apt/sources.list.d /out/usr/share/sbx-rex \
 && printf '%s\n' \
      'Types: deb' \
      'URIs: https://pkgs.superlogical.com/rex/apt' \
      'Suites: stable' \
      'Components: main' \
      "Architectures: $TARGETARCH" \
      'Signed-By: /etc/apt/keyrings/rex-archive-keyring.gpg' \
      > /out/etc/apt/sources.list.d/rex.sources
COPY --from=verified /rex.deb /out/usr/share/sbx-rex/rex_${REX_VERSION}_${TARGETARCH}.deb
COPY --from=keyring /rex-archive-keyring.gpg /out/etc/apt/keyrings/rex-archive-keyring.gpg

FROM scratch
COPY --from=apt /out/ /
COPY files/ /
