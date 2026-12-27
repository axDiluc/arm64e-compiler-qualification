#!/bin/bash
# One compile-only check of XNU with three pinned UniXNU configuration patches. No linking or target execution.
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
import re,sys
import collections
counts=collections.Counter()
errors={}
total=0
pattern=re.compile(r'error:|not found|No such file|unable to find|missing separator|No rule to make|Error [0-9]+|Undefined symbols|unknown argument|not executable|failed to|CMake Error',re.I)
for l in open(sys.argv[1],errors='replace'):
    if 'warning:' in l:
        counts.update(re.findall(r'\[(-W[a-zA-Z0-9_-]+)\]',l))
    if pattern.search(l):
        total+=1
        if not l.startswith('make') and len(errors)<45:errors[l.rstrip()]=1
for flag,count in counts.most_common(20):
    print('warning_category %s %d'%(flag,count))
print('diagnostics=%d'%total)
for s in errors:
    s=re.sub(r'(?:/[^/ \t:]+)+/([^/ \t:]+)',r'\1',s)
    print('diagnostic '+re.sub(r'[^A-Za-z0-9_.,() <>:=/+-]','?',s[:215]))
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
3d1a22541d38519be6fac6e9ef5b795d35bcfba2cfb4181e0dce1d0fa3ec75df  patches/xnu-12377/no-apple-cpu-counters.patch
742dcded530a5ea7fa73e74959b5d0e42186c94776312cec90872a334a7c7362  profiles/os/macos-27.3-26C5035r/patches/xnu-12377/macos-machine-config.patch
INPUTS
cd "$work"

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
opts=(SDKROOT=macosx SDKVERSION="$sdkVersion" MAKE_SYMBOL_ALIASING="$work/alias-generator" HOST_SDKROOT=macosx ARCH_CONFIGS=ARM64 KERNEL_CONFIGS=DEVELOPMENT MACHINE_CONFIGS=BCM2837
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
cd "$cfg"
step=selection
python3 - "$cfg/Makefile" <<'PY' >&3
import re,pathlib,sys
m=pathlib.Path(sys.argv[1]).read_text().replace('\\\n',' ')
def get(k):
    return re.search('^'+k+'=(.*)',m,re.M)[1].split()
objs=get('OBJS')
asm=get('SOBJS')
assert len(set(objs))==len(objs) and all(re.fullmatch(r'[a-zA-Z0-9_]+\.o',o) for o in objs)
assert set(get('COBJS')+asm)==set(objs)
groups={}
for o in objs:
    path=re.search('^'+re.escape(o)+r':\s+(\S+)',m,re.M)[1]
    if path.startswith('$(SOURCE_DIR)/'):continue
    assert re.fullmatch(r'(mach|device|lockd|gssd|kextd)/\w+\.c',path),path
    group,file=path.split('/')
    groups.setdefault(group,[]).append(file)
for group,files in groups.items():
    pathlib.Path(group+'.inputs').write_text(' '.join(files)+'\n')
first=['startup.o']+asm+['arm_init.o','arm_vm_init.o','dbgwrap.o','host_priv_server.o','io_map.o','lowmem_vectors.o','mach_host_server.o','machine_routines.o','vm_mte_compress.o']
targets=list(dict.fromkeys(t for t in first+objs if t in objs))
assert set(targets)==set(objs)
pathlib.Path('targets.list').write_text(' '.join(targets)+'\n')
pathlib.Path('assembly.list').write_text(' '.join(asm)+'\n')
print('selected=%d assembly=%d generated=%d'%(len(objs),len(asm),sum(map(len,groups.values()))))
PY
read -ra targets < targets.list
step=mig
line="$(grep -m 1 '^export CONFIG_DEFINES = ' "$cfg/Makefile")"
flags="${line#export CONFIG_DEFINES = }"
rc=0
for g in mach device gssd kextd lockd; do
    if [ ! -s "$g.inputs" ]; then continue; fi
    mkdir -p "$cfg/$g"
    read -ra inputs < "$g.inputs"
    make -k -C "$cfg/$g" -f "$S/osfmk/$g/Makefile" -j2 "${opts[@]}" "CONFIG_DEFINES=$flags" SOURCE="$S/osfmk/$g/" RELATIVE_SOURCE_PATH="./osfmk/$g/" TARGET="$cfg/$g/" OBJPATH="$obj" "${inputs[@]}" || rc=1
done
step=batch
for f in "${targets[@]}"; do test ! -e "$f"; done
for ((i=0;i<${#targets[@]};i+=40)); do
    echo "phase=batch_$i" >&3
    make -k -j2 -C "$cfg" -f "$cfg/Makefile" "${opts[@]}" "CFLAGS_EXTRA=-Wno-error=missing-include-dirs -Wno-error=reserved-identifier -Wno-error=unused-but-set-variable -idirafter $tc" SOURCE="$S/osfmk/" TARGET="$dest" OBJPATH="$obj" RELATIVE_SOURCE_PATH=osfmk/ "${targets[@]:i:40}" || rc=1
done
python3 - "${targets[@]}" <<'PY' >&3
import hashlib,pathlib,struct,sys
ok=0
for name in sys.argv[1:]:
    f=pathlib.Path(name)
    b=f.read_bytes() if f.is_file() else b''
    if len(b)>32:
        magic,cpu,sub,kind=struct.unpack_from('<4I',b)
        if (magic,cpu,sub&0xffffff,kind)==(0xfeedfacf,0x100000c,2,1):
            print(hashlib.sha256(b).hexdigest(),name,sep='  ')
            ok+=1
            continue
    print('diagnostic missing or non-arm64e Mach-O object '+name)
print('objects_verified=%d expected=%d'%(ok,len(sys.argv)-1))
if ok!=len(sys.argv)-1:sys.exit(1)
PY
test "$rc" -eq 0
step=dependencies
for h in API RawTypes Return Types TypesConfig; do grep -Fq "$tc/TrustCache/$h.h" startup.d; done
echo 'headers_verified=5' >&3
grep -Fq "arm64/BCM2837.h" startup.d
echo board_dependency_verified=1 >&3
step=references
xcrun nm -u startup.o > "$work/refs"
for fn in _trust_cache_runtime_init _load_static_trust_cache; do grep -Eq "(^|[[:space:]])$fn$" "$work/refs"; done
echo 'external_references_verified=2' >&3
step=verified
