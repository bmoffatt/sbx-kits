# syntax=docker/dockerfile:1
FROM --platform=$BUILDPLATFORM busybox:1.37 AS stage

COPY --chmod=0755 files/home/ /out/home/agent/
COPY files/etc/ /out/etc/
# Keep the parent directories root-owned in the overlay.
RUN chown -R 1000:1000 /out/home/agent

FROM scratch
COPY --from=stage /out /
