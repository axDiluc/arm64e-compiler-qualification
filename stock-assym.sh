#!/bin/bash
# One compile-only check of XNU with pinned UniXNU configuration patches. No linking or target execution.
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
export CURRENT_KERNEL_CONFIG=DEVELOPMENT CURRENT_ARCH_CONFIG=ARM64 CURRENT_MACHINE_CONFIG=BCM2837 CURRENT_BUILD_CONFIG='DEVELOPMENT^ARM64^BCM2837'
export CURRENT_KERNEL_CONFIG_LC=development CURRENT_ARCH_CONFIG_LC=arm64 CURRENT_MACHINE_CONFIG_LC=bcm2837
obj="$OBJROOT/DEVELOPMENT_ARM64_BCM2837"
dest="$obj/osfmk"
cfg="$dest/DEVELOPMENT"
mkdir -p "$cfg"
step=configuration
make -C "$dest" -f "$S/osfmk/conf/Makefile" "${opts[@]}" SOURCE="$S/osfmk/conf" TARGET="$dest" OBJPATH="$obj" RELATIVE_SOURCE_PATH=osfmk/conf/ "$cfg/Makefile"
test -s "$cfg/Makefile"
echo phase=genassym >&3
step=genassym
make -C "$cfg" -f "$cfg/Makefile" -j2 "${opts[@]}" SOURCE="$S/osfmk/" TARGET="$dest" OBJPATH="$obj" RELATIVE_SOURCE_PATH=osfmk/ assym.s
step=layout
python3 - "$log" <<'PY' >&3
import sys
lines=[x for x in open(sys.argv[1],errors='replace') if 'genassym.c' in x and '-S ' in x]
assert any('-UARM_LARGE_MEMORY ' in x and '-DVM_KERNEL_LINK_ADDRESS=0xfffffff007004000' in x and '-DARM_LARGE_MEMORY=1' not in x for x in lines)
print('layout_verified=1')
PY
step=validation
cd "$cfg"
test -s genassym.o && test -s assym.s
grep 'genassym.c' "$log" | grep -E -- '-arch arm64e|-target arm64e' | grep -- '-S ' >/dev/null
python3 - <<'PY' >&3
import re
a=open('genassym.o').read()
s=open('assym.s').read()
markers=set(re.findall(r'(?m)^\s*DEFINITION__define__(\w+):',a))
pairs=dict(re.findall(r'(?m)^#define\s+(\w+)_NUM\s+(-?\d+)\s*$',s))
print('markers=%d numeric_definitions=%d'%(len(markers),len(pairs)))
if len(markers)<50 or markers-set(pairs) or 'AST_URGENT' not in pairs:raise SystemExit(1)
PY
shasum -a 256 genassym.o assym.s >&3
step=start_object
test ! -e start.o
make -C "$cfg" -f "$cfg/Makefile" -j2 "${opts[@]}" SOURCE="$S/osfmk/" TARGET="$dest" OBJPATH="$obj" RELATIVE_SOURCE_PATH=osfmk/ start.o
test -s start.o
shasum -a 256 start.o >&3
step=reset_verify
python3 - <<'CHECK' >&3
import struct,re,hashlib
from pathlib import Path
b=Path('start.o').read_bytes()
magic,cpu,sub,kind=struct.unpack_from('<4I',b)
assert (magic,cpu,sub&255,kind)==(0xfeedfacf,0x100000c,2,1)
print('arm64e_object=1 bytes=%d'%len(b))
a=Path('assym.s').read_text()
v={k:int(i) for k,i in re.findall(r'(?m)^#define\s+(\w+)_NUM\s+(-?\d+)\s*$',a)}
names=['CPU_DATA_ENTRIES','CPU_DATA_PADDR','CPU_PHYS_ID','CPU_RESET_HANDLER','BOOTSTRAP_TABLE_BYTES']
assert all(k in v for k in names)
print('required_definitions=5 bootstrap_34x4k=%d'%(v[names[-1]]==34*4096))
needle=struct.pack('<II',0xd53800af,0x92403de0)
pos=b.find(needle)
assert pos>=0 and pos%4==0
words=struct.unpack_from('<32I',b,pos)
assert words[3]==0x92405de0 and words[8]==0xeb02001f
print('reset_masks_16_then_24=1 compare=1')
def load(i,op,n,scale):
    return words[i]&0xffc003ff==op and ((words[i]>>10)&4095)*scale==v[n]
checks=[load(2,0xf9400261,names[0],8),load(5,0xf9400035,names[1],8),load(7,0xb94002a2,names[2],4)]
checks.append(any(load(i,0xf94002a0,names[3],8) for i in range(9,32)))
print('matched_load_offsets=%d/4'%sum(checks))
assert all(checks)
assert v[names[-1]]==34*4096
print('reset_validation=PASS')
CHECK
step=done
