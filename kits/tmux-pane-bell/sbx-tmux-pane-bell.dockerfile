# syntax=docker/dockerfile:1
FROM scratch
# The managed Codex hook must run a script the sandbox user cannot modify.
COPY --chmod=0755 files/usr/local/ /usr/local/
COPY files/etc/ /etc/
