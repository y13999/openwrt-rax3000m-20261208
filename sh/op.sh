#!/bin/bash

set -x

# Keep kernel vermagic handling from the original fork.
sed -ie 's/^\(.\).*vermagic$/\1cp $(TOPDIR)\/.vermagic $(LINUX_DIR)\/.vermagic/' include/kernel-defaults.mk
grep HASH target/linux/generic/kernel-6.12 | awk -F'HASH-' '{print $2}' | awk '{print $1}' | md5sum | awk '{print $1}' > .vermagic

# datconf's Makefile has no PKG_SOURCE_URL. Fetch its source tarball from the
# upstream 237 repo's dl/ directory so the MTWiFi user-space tools can build.
mkdir -p dl
if [ ! -s dl/datconf-6bb733f7.tar.bz2 ] || ! bzip2 -t dl/datconf-6bb733f7.tar.bz2 >/dev/null 2>&1; then
  dl_ok=0
  for dl_url in \
    "https://raw.githubusercontent.com/padavanonly/immortalwrt-mt798x-6.6/openwrt-24.10-6.6/dl/datconf-6bb733f7.tar.bz2" \
    "https://raw.githubusercontent.com/BGzEroll/immortalwrt-mt798x-source/openwrt-21.02/dl/datconf-6bb733f7.tar.bz2"; do
    if curl -fL --retry 3 --connect-timeout 30 -o dl/datconf-6bb733f7.tar.bz2 "$dl_url" \
      && bzip2 -t dl/datconf-6bb733f7.tar.bz2 >/dev/null 2>&1; then
      dl_ok=1
      break
    fi
  done
  [ "$dl_ok" = "1" ] || {
    echo "ERROR: failed to download datconf source tarball"
    exit 1
  }
fi
bzip2 -t dl/datconf-6bb733f7.tar.bz2 || {
  echo "ERROR: datconf source tarball is corrupted"
  exit 1
}

# This build uses the closed-source MTWiFi driver (mt_wifi) with the high-power
# MT7981 config. The stock ITB profile (cmcc_rax3000m) pulls in the open-source
# mt76 stack, which the import-mtwifi-config.sh script refuses to coexist with.
# Strip the mt76 packages from the device profile before Kconfig generation.
python3 - <<'PY'
from pathlib import Path

path = Path("target/linux/mediatek/image/filogic.mk")
text = path.read_text()
old = ("  DEVICE_PACKAGES := kmod-mt7915e kmod-mt7981-firmware "
       "mt7981-wo-firmware kmod-usb3 \\\n\tautomount f2fsck mkf2fs")
new = "  DEVICE_PACKAGES := kmod-usb3 \\\n\tautomount f2fsck mkf2fs"
if old in text:
    text = text.replace(old, new, 1)
    path.write_text(text)
    print("Patched cmcc_rax3000m DEVICE_PACKAGES: removed mt76 packages")
elif new in text:
    print("cmcc_rax3000m DEVICE_PACKAGES already patched")
else:
    raise SystemExit("ERROR: unexpected cmcc_rax3000m DEVICE_PACKAGES block in filogic.mk")
PY

# M3E LuCI theme (latest upstream).
rm -rf package/luci-theme-m3e
git clone --depth=1 https://github.com/shiyu1314/luci-theme-m3e package/luci-theme-m3e
test -f package/luci-theme-m3e/Makefile || {
  echo "ERROR: failed to fetch luci-theme-m3e"
  exit 1
}

# Local LuCI app: "Network -> Hardware Acceleration" page that toggles the
# firewall flow-offloading / flow-offloading-hw (nft flowtable PPE/WED offload).
HWACCEL_SRC="${GITHUB_WORKSPACE}/custom-packages/luci-app-hwaccel"
[ -d "$HWACCEL_SRC" ] || {
  echo "ERROR: missing custom-packages/luci-app-hwaccel in $GITHUB_WORKSPACE"
  exit 1
}
rm -rf package/luci-app-hwaccel
cp -a "$HWACCEL_SRC" package/luci-app-hwaccel
chmod 0755 package/luci-app-hwaccel/root/etc/uci-defaults/98-hwaccel-defaults
test -f package/luci-app-hwaccel/Makefile || {
  echo "ERROR: failed to install luci-app-hwaccel package"
  exit 1
}

# Use QiuSimons' newer daed/luci-app-daed packages while keeping package names
# compatible with the existing luci-app-daed selection.
rm -rf package/porxy
mkdir -p package/porxy
rm -rf qiu-luci-app-daed
git clone --depth=1 -b kix --single-branch --filter=blob:none --sparse https://github.com/QiuSimons/luci-app-daed qiu-luci-app-daed
pushd qiu-luci-app-daed || exit 1
git sparse-checkout set daed luci-app-daed
popd
mv -f qiu-luci-app-daed/daed qiu-luci-app-daed/luci-app-daed package/porxy/
rm -rf qiu-luci-app-daed
test -f package/porxy/daed/Makefile || {
  echo "ERROR: failed to fetch QiuSimons daed package"
  exit 1
}

# Match daeuniverse/daed's declared package manager. Floating to latest pnpm
# can change lifecycle-script handling and make the frontend build flaky.
sed -i 's/npm install -g pnpm/npm install -g pnpm@10.24.0/' package/porxy/daed/Makefile
grep -Fq 'npm install -g pnpm@10.24.0' package/porxy/daed/Makefile || {
  echo "ERROR: failed to pin daed pnpm version"
  exit 1
}

# QiuSimons' current daed package builds the upstream monorepo with
# `pnpm build --filter daed`, which can leave apps/web/dist empty or leave
# workspace packages as browser-side bare imports. dae-wing embeds
# webrender/web at Go compile time, so install the pnpm workspace deps, build
# the shared web packages first, build apps/web explicitly, and fail early with
# diagnostics if assets are still missing or cannot run standalone in a browser.
python3 - <<'PY'
from pathlib import Path

path = Path("package/porxy/daed/Makefile")
lines = path.read_text().splitlines(keepends=True)
out = []
patched_install = False
patched_build = False
patched_copy = False

for line in lines:
    stripped = line.strip()
    if stripped == "pnpm install ; \\":
        out.extend([
            "\t\t\tpnpm install --frozen-lockfile || pnpm install --no-frozen-lockfile ; \\\n",
            "\t\t\tsed -i \"/@daeuniverse\\\\/dae-editor/a\\\\        '@daeuniverse/dae-lang-core': path.resolve(__dirname, '../../packages/dae-lang-core/src/index.ts'),\\\\n        '@daeuniverse/dae-lsp/server/browser': path.resolve(__dirname, '../../packages/dae-lsp/src/browser-server.ts'),\" apps/web/vite.config.ts ; \\\n",
        ])
        patched_install = True
        continue
    if stripped == "pnpm build --filter daed ; \\":
        out.extend([
            "\t\t\tpnpm --filter @daeuniverse/dae-lang-core build ; \\\n",
            "\t\t\tpnpm --filter @daeuniverse/dae-node-parser build ; \\\n",
            "\t\t\tpnpm --filter @daeuniverse/dae-lsp build ; \\\n",
            "\t\t\tpnpm --filter @daeuniverse/dae-editor build ; \\\n",
            "\t\t\tpnpm -C apps/web build ; \\\n",
        ])
        patched_build = True
        continue
    if "cp -rf $(DAED_BUILD_DIR)/apps/web/dist/* $(PKG_BUILD_DIR)/webrender/web" in line:
        out.extend([
            "\t\tcp -rf $(DAED_BUILD_DIR)/apps/web/dist/. $(PKG_BUILD_DIR)/webrender/web ; \\\n",
            "\t\ttest -s $(PKG_BUILD_DIR)/webrender/web/index.html || { echo \"ERROR: daed web assets were not generated\"; find $(DAED_BUILD_DIR)/apps -maxdepth 4 -type f | sort | tail -200; exit 1; } ; \\\n",
            "\t\tfind $(PKG_BUILD_DIR)/webrender/web -type f -print -quit | grep -q . || { echo \"ERROR: dae-wing webrender/web is empty\"; exit 1; } ; \\\n",
            "\t\tif grep -RInE \"^[[:space:]]*import[[:space:]]+(.*from[[:space:]]+)?[\\\"'][^./][^\\\"']*[\\\"']\" $(PKG_BUILD_DIR)/webrender/web/assets/*.js 2>/dev/null ; then echo \"ERROR: daed web assets contain browser-side bare module imports\"; exit 1; fi ; \\\n",
        ])
        patched_copy = True
        continue
    out.append(line)

missing = []
if not patched_install:
    missing.append("pnpm install")
if not patched_build:
    missing.append("pnpm build --filter daed")
if not patched_copy:
    missing.append("daed web asset copy")
if missing:
    raise SystemExit("ERROR: failed to patch daed Makefile sections: " + ", ".join(missing))

path.write_text("".join(out))
PY
grep -Fq 'pnpm -C apps/web build' package/porxy/daed/Makefile || {
  echo "ERROR: failed to patch daed web build command"
  exit 1
}
grep -Fq 'pnpm --filter @daeuniverse/dae-lsp build' package/porxy/daed/Makefile || {
  echo "ERROR: failed to patch daed workspace package build command"
  exit 1
}
grep -Fq '@daeuniverse/dae-lsp/server/browser' package/porxy/daed/Makefile || {
  echo "ERROR: failed to patch daed vite aliases"
  exit 1
}
grep -Fq 'browser-side bare module imports' package/porxy/daed/Makefile || {
  echo "ERROR: failed to patch daed browser asset validation"
  exit 1
}

# daed listens on plain HTTP by default. If LuCI is opened over HTTPS, the
# upstream iframe helper inherits the HTTPS scheme and points the browser at
# https://router:2023, which fails because daed is not serving TLS.
if [ -f package/porxy/luci-app-daed/luasrc/view/daed/daed.htm ]; then
  sed -i "s/var protocol = window.location.protocol;/var protocol = 'http:';/" \
    package/porxy/luci-app-daed/luasrc/view/daed/daed.htm
fi

# Keep the original daed dashboard assets embedded in dae-wing. QiuSimons'
# Makefile gzips larger JS/CSS assets and may remove the original files; on
# some builds the embedded dashboard then opens as a blank white page because
# the internal HTTP server/browser path does not serve those compressed assets
# correctly.
python3 - <<'PY'
from pathlib import Path

path = Path("package/porxy/daed/Makefile")
lines = path.read_text().splitlines(keepends=True)
out = []
removed = False
i = 0

while i < len(lines):
    line = lines[i]
    if "find $(PKG_BUILD_DIR)/webrender/web -type f -size +4k" in line:
        out.append('\t\techo "Keeping uncompressed daed dashboard assets for embedded web UI" ; \\\n')
        removed = True
        i += 1
        while i < len(lines):
            if lines[i].lstrip().startswith('";" ;'):
                i += 1
                break
            i += 1
        continue
    out.append(line)
    i += 1

if not removed:
    raise SystemExit("ERROR: failed to find daed dashboard asset gzip/delete rule")

path.write_text("".join(out))
PY
if grep -Fq 'webrender/web -type f -size +4k' package/porxy/daed/Makefile; then
  echo "ERROR: failed to remove daed dashboard asset gzip/delete rule"
  exit 1
fi

# Update feeds, then drop feed-provided daed/luci-app-daed so that the newer
# QiuSimons packages in package/porxy do not collide with duplicate names.
./scripts/feeds update -a
rm -rf feeds/packages/net/daed feeds/luci/applications/luci-app-daed
./scripts/feeds install -a

sed -i 's|/bin/login|/bin/login -f root|g' feeds/packages/utils/ttyd/files/ttyd.config

# nginx's default LuCI site redirects HTTP to a self-signed HTTPS listener.
# The ttyd (7681) and DAED (2023) LuCI pages embed plain-HTTP iframes, which
# browsers block as mixed content when LuCI is opened over HTTPS. Serve LuCI
# on plain HTTP instead so both embedded interfaces load.
mkdir -p package/base-files/files/etc/uci-defaults
cat > package/base-files/files/etc/uci-defaults/99-nginx-http-only <<'EOF'
#!/bin/sh
# Serve LuCI over plain HTTP on port 80 (no HTTPS redirect).
uci -q delete nginx._lan.listen
uci -q add_list nginx._lan.listen='80'
uci -q add_list nginx._lan.listen='[::]:80'
uci -q delete nginx._lan.ssl_certificate
uci -q delete nginx._lan.ssl_certificate_key
uci -q delete nginx._lan.ssl_session_cache
uci -q delete nginx._lan.ssl_session_timeout
uci -q delete nginx._lan.uci_manage_ssl
uci -q delete nginx._redirect2ssl
uci -q commit nginx
/etc/init.d/nginx restart >/dev/null 2>&1
exit 0
EOF
chmod 0755 package/base-files/files/etc/uci-defaults/99-nginx-http-only

sudo rm -rf package/base-files/files/etc/banner

sed -i "s/%D %V %C/%D %V $(TZ=UTC-8 date +%Y.%m.%d)/" package/base-files/files/etc/openwrt_release
sed -i "s/%R/by $OP_author/" package/base-files/files/etc/openwrt_release

date=$(date +"%Y-%m-%d")

echo "                                                    " >> package/base-files/files/etc/banner
echo "  _______                     ________        __" >> package/base-files/files/etc/banner
echo " |       |.-----.-----.-----.|  |  |  |.----.|  |_" >> package/base-files/files/etc/banner
echo " |   -   ||  _  |  -__|     ||  |  |  ||   _||   _|" >> package/base-files/files/etc/banner
echo " |_______||   __|_____|__|__||________||__|  |____|" >> package/base-files/files/etc/banner
echo "          |__|" >> package/base-files/files/etc/banner
echo " -----------------------------------------------------" >> package/base-files/files/etc/banner
echo "         %D ${date} by $OP_author                     " >> package/base-files/files/etc/banner
echo " -----------------------------------------------------" >> package/base-files/files/etc/banner
