#!/bin/sh
# Clone Jellyfin at the target tag, apply the query-inversion patch, build
# the patched Jellyfin.Server.Implementations.dll.
#
# Usage: ./apply-and-build.sh [tag]    (default: v10.11.10)
set -e

TAG="${1:-v10.11.10}"
PATCH="$(cd "$(dirname "$0")" && pwd)/0001-invert-ancestorids-query-10.11.10.patch"

if ! command -v dotnet >/dev/null 2>&1; then
    echo "ERROR: dotnet SDK not found in PATH (.NET 9 SDK required)" >&2
    exit 1
fi

if [ -d jellyfin-src ]; then
    echo "ERROR: ./jellyfin-src already exists — remove it first" >&2
    exit 1
fi

echo "==> Cloning jellyfin @ ${TAG}..."
git clone --depth 1 --branch "$TAG" https://github.com/jellyfin/jellyfin jellyfin-src

echo "==> Applying patch..."
cd jellyfin-src
git apply --stat "$PATCH"
git apply "$PATCH"

echo "==> Building Jellyfin.Server.Implementations (Release)..."
cd Jellyfin.Server.Implementations
dotnet build -c Release -p:NuGetAudit=false

DLL="$(pwd)/bin/Release/net9.0/Jellyfin.Server.Implementations.dll"
echo ""
echo "==> Done. Patched DLL:"
echo "    $DLL"
echo ""
echo "Deploy: back up /usr/lib/jellyfin/bin/Jellyfin.Server.Implementations.dll,"
echo "copy the patched DLL over it, then: systemctl restart jellyfin"
