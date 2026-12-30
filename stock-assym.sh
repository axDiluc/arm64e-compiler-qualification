#!/bin/bash
# One kernel build check of XNU with pinned UniXNU configuration patches. No target execution or binary export.
set -euo pipefail
test "$(uname -m)" = x86_64
export LC_ALL=C
work=$(mktemp -d "$RUNNER_TEMP/stock.XXXXXX")
cd "$work"
step=toolchain
log="$work/build.log"
exec 3>&1
finish() {
    rc=$?
    trap - EXIT
    printf 'stage=%s exit=%s\n' "$step" "$rc" >&3
    if [ -f "$log" ]; then
        shasum -a 256 "$log" | awk '{print "log-sha256=" $1}' >&3
        python3 - "$log" <<'PY' >&3
import sys,re,collections
errors=collections.Counter()
counts=collections.Counter()
focus_warnings=collections.defaultdict(set)
trace=None
focus=False
seen=set()
first=0
for line in open(sys.argv[1],errors='replace'):
    if line.startswith('object_focus'):focus=True
    if line.startswith('object_bulk'):
        trace=None
        focus=False
    if focus:
        obj=re.search(r'-MJ\s+(\w+\.o)\.json\b',line) or re.search(r"No rule to make target .+needed by [^\w]*(\w+\.o)",line)
        if obj:trace=obj[1]
    if 'warning:' in line:
        flags=re.findall(r'\[(-W[a-zA-Z0-9_-]+)\]',line)
        counts.update(flags)
        if trace:focus_warnings[trace].update(flags)
    if ' error:' in line or 'No rule to make' in line or line.startswith('clang: error:'):
        key=trace or 'bulk'
        errors[key]+=1
        if first>=60 or (trace and key in seen):continue
        seen.add(key)
        first+=1
        msg=re.sub(r'(?:/[^/ \t:]+)+/([^/ \t:]+)',r'\1',line.rstrip())
        print('diagnostic first '+key+' '+re.sub(r'[^A-Za-z0-9_.,() <>:=/+-]','?',msg[:205]))
for k,v in sorted(focus_warnings.items()):
    notable=v-{'-Wmissing-include-dirs','-Wreserved-identifier','-Wunused-but-set-variable','-Wgnu-folding-constant'}
    if notable:print('review_warning',k,','.join(sorted(notable)))
for flag,count in counts.most_common(25):print('warning_category %s %d'%(flag,count))
print('diagnostics=%d'%sum(errors.values()))
PY
    fi
    exit "$rc"
}
trap finish EXIT
exec >"$log" 2>&1
if [ -d /Applications/Xcode_26.6.app ]; then export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer; fi
uname -m >&3
xcodebuild -version >&3
xcrun clang --version | head -1 >&3
xcrun --sdk macosx --show-sdk-version >&3
sdk=$(xcrun --sdk macosx --show-sdk-path)
sdkVersion=$(xcrun --sdk macosx --show-sdk-version)
test -d "$sdk" && test -n "$sdkVersion"
test "$(xcrun --sdk "$sdk" --show-sdk-version)" = "$sdkVersion"
step=cross_target
printf "%s\n" "int cross_target;" | xcrun --sdk macosx clang -arch arm64e -x c -c - -o cross.o
test "$(xcrun lipo -archs cross.o | xargs)" = arm64e
echo "arm64e-object-sha256=$(shasum -a 256 cross.o | cut -c1-64)" >&3
step=sources
fetch() {
    curl -fsSL --retry 2 --max-time 150 --proto '=https' --proto-redir '=https' "https://codeload.github.com/apple-oss-distributions/$1/tar.gz/$2" -o "$1.tar.gz"
    printf '%s  %s.tar.gz\n' "$3" "$1" | shasum -a 256 -c -
    shasum -a 256 "$1.tar.gz" >&3
    tar -xzf "$1.tar.gz"
}
pin=ac9718fb1af618d5ce8678d0dc6e8a58f252216f
av=933f9360f1b70dfbda5548386a3d65e0358b4f7d
fetch xnu "$pin" 577f4a220304296332e28c802779e7b5e6a27a46812315aacf61c0269a03e12a
fetch AvailabilityVersions "$av" 471876411d4a01b2f69236cb6d915fcd8d7cb1c1a6190efa2c76edad6cdb1ef1
S="$work/xnu-$pin"
A="$work/AvailabilityVersions-$av"
test -s "$S/APPLE_LICENSE"
step=machine_config
echo phase=machine_config >&3
up=https://raw.githubusercontent.com/UniXNU/UniXNU/fed8ee0afac76b60b02ef549c244bc39ec4dc63c
mkdir "$work/profile"
cd "$work/profile"
while read -r hash path; do
    file=${path##*/}
    curl --proto '=https' -fsS --retry 2 --max-time 45 "$up/$path" -o "$file"
    printf '%s  %s\n' "$hash" "$file" | shasum -a 256 -c - >&3
    if [ "$file" != LICENSE ]; then
        git -C "$S" apply --check "$work/profile/$file"
        git -C "$S" apply "$work/profile/$file"
    fi
done <<'INPUTS'
5b1d3d911103cb0f41641ec0964c5ac1f7e229f57aa072b6ac38bae913a1307b  LICENSE
aee609b3a399a34aecd1fdff8a96622ab520b531bc981a9bd8e1f45c458e3adf  patches/xnu-12377/bcm2837-machine-config.patch
3e639e6549c6fc56599d95c4a84ae5ee6123628108ece5976c30e65c19659dee  patches/xnu-12377/apple-only-cpu-tunables.patch
5aa6607f97c3f823a94dd67df7cf14a0c2a27cfa435513ab29bc7a33f9bda500  patches/xnu-12377/source-machine-layer.patch
3d1a22541d38519be6fac6e9ef5b795d35bcfba2cfb4181e0dce1d0fa3ec75df  patches/xnu-12377/no-apple-cpu-counters.patch
78c2bd61a204ae682f878bc498d98cd0b7bec4ff56ef9eb69e3b036fdd1aaf7e  patches/xnu-12377/apple-only-core-type.patch
742dcded530a5ea7fa73e74959b5d0e42186c94776312cec90872a334a7c7362  profiles/os/macos-27.3-26C5035r/patches/xnu-12377/macos-machine-config.patch
f182317b88d22160938c605582655a4b396a29064cb8e0eebf806c94881c0f64  profiles/os/macos-27.3-26C5035r/patches/xnu-12377/macos-target-kernel.patch
INPUTS
cd "$work"

step=reset_profile
while read -r hash repo path; do
    file="$work/profile/$(basename "$path")"
    curl --proto '=https' -fsS --retry 2 --max-time 45 "https://raw.githubusercontent.com/UniXNU/$repo/$path" -o "$file"
    printf '%s  %s\n' "$hash" "$file" | shasum -a 256 -c -
    git -C "$S" apply --check "$file"
    git -C "$S" apply "$file"
    echo "checked-patch=$hash" >&3
done <<'RESET'
692541bcd418b454aa0d6af9605610a22601a55d47efb6420e2f89d85390ff75 UniXNU/45d3308c932cc32ee3b604900ed4e347a4ba59d1 patches/xnu-12377/native-4k-bootstrap-capacity.patch
a00e40485950ec6a802fe13c00794ec030230fbb2a0090c7a589d0c9b53fc01d UniXNU/45d3308c932cc32ee3b604900ed4e347a4ba59d1 patches/xnu-12377/arm64-aff2-mpidr-and-16cpus.patch
8b190e11b30dfdf40cc89482903f68029d985f961af6a2c571da75888a83f83a UniXNU-sm8550-common/e595ea04228e89752c1081a75bdcdbc513c473d9 patches/xnu-12377/native-smp-secondary.patch
RESET
step=availability
# Stage only Apple AvailabilityVersions outside the installed Xcode SDK.
export AV_ROOT="$work/availability-root"
mkdir -p "$AV_ROOT"
cmake -S "$A" -B "$work/av" -G Ninja -DSRCROOT="$A" -DOBJROOT="$work/av" -DSYMROOT="$work/av" -DDSTROOT="$AV_ROOT" -DDRIVERKIT=0 -DINSTALL_KERNEL_HEADERS=1
cmake --build "$work/av" --target install --parallel 2
test -x "$AV_ROOT/usr/local/libexec/availability.pl"
export SRCROOT="$S" OBJROOT="$work/obj" SYMROOT="$work/sym" DSTROOT="$work/headers"
export PLATFORM=MacOSX PLATFORM_FOR_CONFIG=MacOSX
mkdir -p "$OBJROOT" "$SYMROOT" "$DSTROOT"
# This prerequisite is a pathname in bsd/sys/Makefile. Only its first argument changes.
cat >"$work/alias-generator" <<'GENERATOR'
#!/bin/bash
set -eu
test "$#" -eq 2
exec "$SRCROOT/bsd/sys/make_symbol_aliasing.sh" "$AV_ROOT" "$2"
GENERATOR
chmod 700 "$work/alias-generator"
opts=(ARM64_LARGE_MEMORY=0 ARM64_LINK_ADDR=0xfffffff007004000 ARM64_PLKSEG_ADDR=0xfffffff004004000 SDKROOT=macosx SDKVERSION="$sdkVersion" MAKE_SYMBOL_ALIASING="$work/alias-generator" HOST_SDKROOT=macosx ARCH_CONFIGS=ARM64 KERNEL_CONFIGS=DEVELOPMENT MACHINE_CONFIGS=BCM2837
 SRCROOT="$S" OBJROOT="$OBJROOT" SYMROOT="$SYMROOT" DSTROOT="$DSTROOT"
 RC_DARWIN_KERNEL_VERSION=25.5.0 RC_ProjectSourceVersion=12377.121.6 MAKEJOBS=-j2 VERBOSE=YES BUILD_LTO=0)
echo phase=installhdrs >&3
step=installhdrs
make -C "$S" -j2 "${opts[@]}" installhdrs
test -x "$OBJROOT/SETUP/config/config"
test -x "$OBJROOT/SETUP/replacecontents/replacecontents"
echo phase=public_headers >&3
step=public_headers
pin_old=aca3beaa3dfbd42498b42c5e5ce20a938e6554e5
base=https://raw.githubusercontent.com/apple-oss-distributions/xnu/$pin_old
tc="$work/older"
mkdir -p "$tc/TrustCache"
cd "$tc"
for f in APPLE_LICENSE TrustCache/{API,RawTypes,Return,Types,TypesConfig}.h; do
    path="$f"
    if [ "$f" != APPLE_LICENSE ]; then path="EXTERNAL_HEADERS/$f"; fi
    curl --proto '=https' -fsS --retry 2 --max-time 45 "$base/$path" -o "$f"
done
shasum -a 256 -c <<'CHECK' >&3
e5881019d8766c1e88a5fe1dbca4ba40c78011d41fcb18f6e9f50df60182685b  APPLE_LICENSE
a8e2994a5b6ec61e3aaab6516d82041f629322a76bb4ee1339a172aaea14417a  TrustCache/API.h
03e945ba48a3b3400012d42fc1b97fb70bc59835985c2921e8173369e40301bf  TrustCache/RawTypes.h
d15cae97bb0c7cfa690b6ffa71805c7aa0c774e7c0bd23095d6684f564674b44  TrustCache/Return.h
68f179189fb0f5e37f6898c8a0daa80e44b4a05c5a7834e4ae68e05f1ef99c4a  TrustCache/Types.h
bb46daeff6efe7a7bc701741cbc73690b3ee5036aeac7096cbf269b751f0d1d3  TrustCache/TypesConfig.h
CHECK
cd "$work"
step=firehose
echo phase=firehose >&3
set -euo pipefail
d=$(mktemp -d "$work/firehose.XXXXXX")
cd "$d"
source_url='https://raw.githubusercontent.com/apple-oss-distributions/libdispatch/701f4d1a24ae9c6863901bbbb22624b7d1b87321'
while read -r sha path;do
    file=${path##*/}
    curl --proto '=https' -fsS --retry 2 --max-time 45 "$source_url/$path" -o "$file"
    printf '%s  %s\n' "$sha" "$file" | shasum -a 256 -c - >&3
done <<'FIREHOSE'
cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30  LICENSE
b1da2269d930974d1fb122d90446534553829dc2a3b090b3d0ea0813fd95dd45  os/firehose_buffer_private.h
562bf3910f7847a7d22ddc692e5a03bf982ccdbf67e4620e919f990eca7ce970  xcodeconfig/libfirehose_kernel.xcconfig
FIREHOSE
grep -Fq 'COPY_HEADERS_UNIFDEF_FLAGS = -DKERNEL=1 -DOS_FIREHOSE_SPI=1 -DOS_VOUCHER_ACTIVITY_SPI_TYPES=1 -UOS_VOUCHER_ACTIVITY_SPI' libfirehose_kernel.xcconfig
mkdir -p "$tc/os"
unifdef -DKERNEL=1 -DOS_FIREHOSE_SPI=1 -DOS_VOUCHER_ACTIVITY_SPI_TYPES=1 -UOS_VOUCHER_ACTIVITY_SPI firehose_buffer_private.h > "$tc/os/firehose_buffer_private.h" || test "$?" -eq 1
test -s "$tc/os/firehose_buffer_private.h"
(cd "$tc" && shasum -a 256 os/firehose_buffer_private.h >&3)
cd "$work"

step=platform_headers
echo phase=platform_headers >&3
lp=b7ed7cf5cf7dd12b98672435db2225a860f199d8
curl -fsSL --retry 2 --max-time 75 --proto '=https' --proto-redir '=https' "https://codeload.github.com/apple-oss-distributions/libplatform/tar.gz/$lp" -o lp.tar.gz
shasum -a 256 lp.tar.gz >&3
tar -xzf lp.tar.gz
plat="$work/libplatform-$lp"
test -d "$plat/include" && test -d "$plat/private"
unset PLATFORM PLATFORM_FOR_CONFIG
export KERNEL_SDKROOT="$DSTROOT"
export OBJROOT="$work/ios-obj" SYMROOT="$work/ios-sym" DSTROOT="$work/ios-dst"
mkdir -p "$OBJROOT" "$SYMROOT" "$DSTROOT"
sdkVersion=$(xcrun --sdk iphoneos --show-sdk-version)
echo "iphoneos-sdk=$sdkVersion" >&3
obj="$OBJROOT/DEVELOPMENT_ARM64_BCM2837"
step=kernel
echo phase=kernel >&3
opts=(SDKROOT=iphoneos SDKVERSION="$sdkVersion" ARCH_CONFIGS=ARM64 MACHINE_CONFIGS=BCM2837 KERNEL_CONFIGS=DEVELOPMENT
 ARCH_STRING_FOR_CURRENT_MACHINE_CONFIG=arm64e ARM64_LARGE_MEMORY=0 LARGE_MEMORY_DEFINE=-UARM_LARGE_MEMORY
 ARM64_LINK_ADDR=0xfffffff007004000 ARM64_PLKSEG_ADDR=0xfffffff004004000
 'DEPLOYMENT_TARGET_FLAGS=-miphoneos-version-min=27.0 -DXNU_TARGET_OS_OSX'
 'DEPLOYMENT_LINKER_FLAGS=-Wl,-ios_version_min,27.0'
 MAKE_SYMBOL_ALIASING="$work/alias-generator" HOST_SDKROOT=macosx
 RC_DARWIN_KERNEL_VERSION=25.5.0 RC_ProjectSourceVersion=12377.121.6 MAKEJOBS=-j4 VERBOSE=YES BUILD_LTO=0 BOUND_CHECKS=0 BUILD_WERROR=0
 "CFLAGS_EXTRA=-fno-caret-diagnostics -fdiagnostics-show-option -idirafter $tc -idirafter $plat/include -idirafter $plat/private -idirafter $KERNEL_SDKROOT/usr/local/include"
 SRCROOT="$S" OBJROOT="$OBJROOT" SYMROOT="$SYMROOT" DSTROOT="$DSTROOT")
rc=0
python3 - "$S" "${opts[@]}" <<'LIMIT' || rc=$?
import subprocess,sys,signal,os
proc=subprocess.Popen(['make','-k','-j4','-C',sys.argv[1],'build',*sys.argv[2:]],start_new_session=True)
try: sys.exit(proc.wait(timeout=585))
except subprocess.TimeoutExpired:
    os.killpg(proc.pid,signal.SIGTERM)
    try: proc.wait(timeout=6)
    except subprocess.TimeoutExpired: os.killpg(proc.pid,signal.SIGKILL)
    sys.exit(124)
LIMIT
echo "kernel_make_exit=$rc" >&3
# When top-level prerequisites stop the build, collect a bounded IOKit diagnostic in the same tree.
if [ "$rc" != 0 ] && [ "$rc" != 124 ] && [ ! -s "$obj/iokit/DEVELOPMENT/IOPlatformExpert.cpo" ] && [ -s "$obj/iokit/DEVELOPMENT/Makefile" ]; then
  step=iokit_diagnostic
  echo phase=iokit_diagnostic >&3
  (
    export CURRENT_KERNEL_CONFIG=DEVELOPMENT CURRENT_ARCH_CONFIG=ARM64 CURRENT_MACHINE_CONFIG=BCM2837 CURRENT_BUILD_CONFIG='DEVELOPMENT^ARM64^BCM2837'
    export CURRENT_KERNEL_CONFIG_LC=development CURRENT_ARCH_CONFIG_LC=arm64 CURRENT_MACHINE_CONFIG_LC=bcm2837
    export PLATFORM=iPhoneOS PLATFORM_FOR_CONFIG=iPhoneOS
    make -k -j3 -C "$obj/iokit/DEVELOPMENT" -f "$obj/iokit/DEVELOPMENT/Makefile" "${opts[@]}" SOURCE="$S/iokit/" TARGET="$obj/iokit/" OBJPATH="$obj" RELATIVE_SOURCE_PATH=iokit/ IOPlatformExpert.cpo IOService.cpo IOCPU.cpo
  ) || echo iokit_diagnostic_incomplete=1 >&3
fi
step=inventory
python3 - "$obj" "$log" "$rc" <<'CHECK' >&3
from pathlib import Path
import sys,re,hashlib,struct,collections
root,log=map(Path,sys.argv[1:3])
def digest(data):return hashlib.sha256(data).hexdigest()
good=[]; bad=0
for comp in 'osfmk bsd iokit libkern libsa pexpert san security'.split():
    folder=root/comp/'DEVELOPMENT'
    records=0; valid=0; hashes=[]
    for path in sorted(folder.glob('*')):
        if path.name.endswith(('.o.json','.cpo.json')):records+=1
        if path.suffix not in ('.o','.cpo') or path.name=='genassym.o':continue
        data=path.read_bytes()
        if len(data)<32:bad+=1;continue
        magic,cpu,sub,kind,n,s=struct.unpack_from('<6I',data)
        if (magic,cpu,sub&255,kind)!=(0xfeedfacf,0x100000c,2,1) or s+32>len(data) or not n:bad+=1;continue
        hashes.append(digest(data))
        good.append(path.name)
        valid+=1
        if path.name in ('IOPlatformExpert.cpo','IOCPU.cpo','IORegistryEntry.cpo','IOService.cpo','IODeviceTreeSupport.cpo','start.o','startup.o','pmap.o','status.o','vm_shared_region.o','vm_shared_region_pager.o'):
            print('object',path.name,digest(data),'record='+str(int(Path(str(path)+'.json').is_file())))
    print('component',comp,'arm64e_objects='+str(valid),'records='+str(records),'hash='+digest(''.join(hashes).encode()))
print('total_objects=%d rejected=%d'%(len(good),bad))
for path in [root/'osfmk/DEVELOPMENT/assym.s',root/'link.filelist',root/'mach.development.bcm2837.unstripped',root/'mach.development.bcm2837']:
    if path.is_file():print('output',path.name,path.stat().st_size,digest(path.read_bytes()))
seen=set()
for line in log.open(errors='replace'):
    if not re.search(r'No rule to make|fatal error:| error:|undefined symbols|^ld:|^make.*\*\*\*|command not found',line,re.I):continue
    msg=re.sub(r'(?:/[^/ \t:]+)+/([^/ \t:]+)',r'\1',line.strip())
    msg=re.sub('[^a-zA-Z0-9_.,() <>:=/+-]','?',msg[:160])
    if msg not in seen and len(seen)<26:print('build_diagnostic',msg)
    seen.add(msg)
print('unique_diagnostics=%d'%len(seen))
CHECK
step=kernel_result
exit "$rc"
