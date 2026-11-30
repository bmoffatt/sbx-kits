# syntax=docker/dockerfile:1
# The sandbox's tmux needs a terminfo for the host's TERM. The DHI base has
# xterm-256color and friends but not Ghostty's xterm-ghostty, and there is no
# plain file to fetch for it: Ghostty generates the entry from Zig source
# (src/terminfo/ghostty.zig) at build time, and upstream ncurses never took
# it, despite Ghostty's docs saying 6.5-20241228 has it (the maintainer
# objects to the xterm- prefix on new emulators; checked Nov 2026: absent from
# ncurses master, Debian trixie and sid ncurses-term, Alpine ncurses-terminfo).
# So it comes from a distro's build of Ghostty itself. Alpine's testing repo is
# the one that covers arm64 (Arch's extra is amd64-only); the terminfo file is
# the one thing taken out of the package, without installing it. The repo
# floats and prunes old versions, so the package isn't pinned. The file is the
# same on every platform, so the stage runs on the build platform (no QEMU in
# a multi-platform build).
FROM --platform=$BUILDPLATFORM alpine:edge AS terminfo
RUN echo https://dl-cdn.alpinelinux.org/alpine/edge/testing >> /etc/apk/repositories \
 && apk update \
 && mkdir /pkg /out \
 && apk fetch -o /pkg ghostty \
 && tar -xzf /pkg/ghostty-*.apk -C /out usr/share/terminfo/x/xterm-ghostty

FROM scratch
COPY files/ /
COPY --from=terminfo /out/usr/share/terminfo/x/xterm-ghostty /etc/terminfo/x/xterm-ghostty
