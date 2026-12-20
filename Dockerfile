# syntax=docker/dockerfile:1
# PrusaSlicer, the desktop app, in a browser tab through Selkies.

# PrusaSlicer release to build: tag version_<this> of prusa3d/PrusaSlicer.
ARG PRUSASLICER_VERSION=2.9.8
# Selkies release whose upstream base container the image runs on.
# renovate: datasource=github-releases depName=selkies-project/selkies
ARG SELKIES_VERSION=2.3.1

# Debian trixie, the release of the Selkies base below, so what is built links
# against the libraries the runtime has.
FROM debian:trixie AS build-env
# CMake extracts the bundle's archives (Boost's has UTF-8 names) in this locale.
ENV LANG=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends \
        autoconf \
        automake \
        build-essential \
        ca-certificates \
        cmake \
        git \
        libdbus-1-dev \
        libglu1-mesa-dev \
        libgtk-3-dev \
        libhidapi-dev \
        libssl-dev \
        libtool \
        libwebkit2gtk-4.1-dev \
        ninja-build \
        perl \
        pkg-config \
        texinfo \
    && rm -rf /var/lib/apt/lists/*

FROM build-env AS source
ARG PRUSASLICER_VERSION
ADD --keep-git-dir=false https://github.com/prusa3d/PrusaSlicer.git#version_${PRUSASLICER_VERSION} /src

# PrusaSlicer's own dependency bundle, built statically as upstream does, with
# wxWidgets patched to use GtkFileChooserNative (patches/wxwidgets). Only deps/
# and the CMake modules it includes are copied in, so releases with the same
# bundle share this layer.
FROM build-env AS deps
COPY --from=source /src/deps /src/deps
COPY --from=source /src/cmake/modules /src/cmake/modules
COPY patches/wxwidgets/ /patches/wxwidgets/
RUN <<'EOF'
set -eux
f='/src/deps/+wxWidgets/wxWidgets.cmake'
p='COMMAND ${PATCH_CMD} /patches/wxwidgets/gtk-native-file-chooser.patch'
if grep -q '^ *PATCH_COMMAND COMMAND' "$f"; then
    # 2.9.4 and older: a patch of their own; ours runs after it.
    sed -i "s|^\( *PATCH_COMMAND COMMAND .*\)\$|\1 $p|" "$f"
else
    # 2.9.5 and newer: \${_wx_patch} is empty except on macOS.
    sed -i "s|^\( *\)\\\${_wx_patch}\$|\1PATCH_COMMAND $p|" "$f"
fi
grep -q 'gtk-native-file-chooser.patch' "$f"
# gmplib.org times out for GitHub's runners; the GNU mirrors carry the same
# archive, which the bundle's checksum still verifies.
sed -i 's|https://gmplib.org/download/gmp/|https://ftpmirror.gnu.org/gmp/|' '/src/deps/+GMP/GMP.cmake'
grep -q 'ftpmirror.gnu.org' '/src/deps/+GMP/GMP.cmake'
EOF
# Make, not Ninja: the bundle's sub-builds share make's job server, where
# Ninja would run every one of them at full parallelism at once. OpenSSL is
# Debian's: the bundle's 1.1.0 is long out of support, and its install races
# under a parallel make.
RUN --mount=type=cache,target=/downloads \
    cmake -S /src/deps -B /build \
        -DDEP_WX_GTK3=ON \
        -DPrusaSlicer_deps_PACKAGE_EXCLUDES=OpenSSL \
        -DDEP_DOWNLOAD_DIR=/downloads \
        -DDESTDIR=/deps \
    && cmake --build /build -- -j"$(nproc)" \
    && rm -rf /build

FROM deps AS prusaslicer
COPY --from=source /src /src
COPY patches/prusaslicer/ /patches/prusaslicer/
RUN cd /src && git apply /patches/prusaslicer/*.patch \
    && cmake -S /src -B /build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PREFIX_PATH=/deps/usr/local \
        -DCMAKE_INSTALL_PREFIX=/opt/prusaslicer \
        -DSLIC3R_STATIC=ON \
        -DSLIC3R_GTK=3 \
        -DSLIC3R_PCH=OFF \
        -DSLIC3R_FHS=ON \
        -DSLIC3R_BUILD_TESTS=OFF \
    && cmake --build /build \
    && cmake --install /build \
    && rm -rf /build

FROM build-env AS shim
COPY shim/portal-response.c /src/
RUN gcc -shared -fPIC -O2 -Wall -Werror -o /portal-response.so /src/portal-response.c \
        $(pkg-config --cflags --libs gio-2.0) -ldl

FROM ghcr.io/selkies-project/selkies/base:${SELKIES_VERSION}-debiantrixie
ARG PRUSASLICER_VERSION

# The base is rootless: package work runs as uid 1000 under fakeroot, between
# the release and restore of its setuid files (docs/components/base-image.md).
USER 0
SHELL ["/bin/sh", "-c"]
RUN selkies-privileged-files release
USER 1000
SHELL ["/usr/bin/fakeroot", "--", "/bin/sh", "-c"]
RUN apt-get update && apt-get install -y --no-install-recommends \
        libdbus-1-3 \
        libglu1-mesa \
        libgtk-3-0t64 \
        libhidapi-hidraw0 \
        libwebkit2gtk-4.1-0 \
        wmctrl \
        x11-xserver-utils \
    && rm -rf /var/lib/apt/lists/*
USER 0
SHELL ["/bin/sh", "-c"]
RUN selkies-privileged-files restore

COPY --from=prusaslicer /opt/prusaslicer /opt/prusaslicer
COPY --from=shim /portal-response.so /opt/prusaslicer/lib/
COPY rootfs/ /

USER 1000
LABEL org.opencontainers.image.title="prusaslicer-selkies" \
      org.opencontainers.image.description="PrusaSlicer in the browser, on Selkies" \
      org.opencontainers.image.version="${PRUSASLICER_VERSION}"
ENV PATH="/opt/prusaslicer/bin:${PATH}" \
    # The session is PrusaSlicer alone (rootfs/etc/xdg/openbox/autostart).
    SELKIES_WM="true" \
    # The toolbar first: the sidebar's handle sits over PrusaSlicer's left
    # toolbar. Each browser can still switch and keeps its pick.
    SELKIES_UI_LAYOUT="wish,default,edge" \
    # Open and save dialogs answered by the browser, through the portal.
    SELKIES_FILE_DIALOGS="true" \
    GTK_USE_PORTAL="1" \
    # PrusaSlicer reads its CA bundle from here and crashes when it is unset.
    SSL_CERT_FILE="/etc/ssl/certs/ca-certificates.crt" \
    # No published password: Selkies refuses to start until PASSWD is set or
    # SELKIES_ENABLE_BASIC_AUTH=false.
    PASSWD=""
