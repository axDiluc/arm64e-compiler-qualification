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
cat > "$work/module-validate.py" <<'VALIDATOR'
from pathlib import Path
import hashlib,struct,sys
names=Path('targets.list').read_text().split()
asm=set(Path('assembly.list').read_text().split())
def inspect(b):
    if len(b)<32:return False
    magic,cpu,sub,kind,count,size=struct.unpack_from('<6I',b)
    if (magic,cpu,sub&0xffffff,kind)!=(0xfeedfacf,0x100000c,2,1):return False
    end=32+size
    if end>len(b) or count>size//8:return False
    offset=32
    segments=0
    for _ in range(count):
        if offset+8>end:return False
        cmd,sz=struct.unpack_from('<II',b,offset)
        if sz<8 or sz%8 or offset+sz>end:return False
        if cmd==0x19:
            if sz<72:return False
            fileoff,filesize=struct.unpack_from('<QQ',b,offset+40)
            nsects=struct.unpack_from('<I',b,offset+64)[0]
            if fileoff+filesize>len(b) or sz!=72+nsects*80:return False
            segments+=1
        elif cmd==2:
            if sz!=24:return False
            symoff,nsyms,stroff,strsize=struct.unpack_from('<IIII',b,offset+8)
            if symoff+nsyms*16>len(b) or stroff+strsize>len(b):return False
        offset+=sz
    return offset==end and segments>0
if __name__=='__main__':
    partial=sys.argv[1]=='batch'
    todo=sys.argv[2:] if partial else names
    assert set(todo)<=set(names) and len(todo)==len(set(todo))
    verified=set()
    for name in todo:
        f=Path(name)
        b=f.read_bytes() if f.is_file() else b''
        if inspect(b):
            digest=hashlib.sha256(b).hexdigest()
            if partial:
                print(digest,name,sep='  ')
                with open('record.sha256','a') as log:print(digest,name,sep='  ',file=log)
            verified.add(name)
        elif partial:
            print('diagnostic unverified '+name)
    if partial:
        print('batch_verified=%d expected=%d'%(len(verified),len(todo)))
    else:
        lines=Path('record.sha256').read_text().splitlines() if Path('record.sha256').exists() else []
        assert len(lines)==len(verified)
        assert set(lines)=={hashlib.sha256(Path(f).read_bytes()).hexdigest()+'  '+f for f in verified}
        print('assembly_verified=%d expected=%d'%(len(asm&verified),len(asm)))
        print('objects_verified=%d expected=%d'%(len(verified),len(names)))
        sys.exit(0 if len(verified)==len(names) else 1)
VALIDATOR
extra="-fno-caret-diagnostics -fdiagnostics-show-option -Wno-error=gnu-folding-constant -Wno-error=missing-include-dirs -Wno-error=reserved-identifier -Wno-error=unused-but-set-variable -Wno-error=pointer-to-int-cast -Wno-error=void-pointer-to-int-cast -Wno-error=void-pointer-to-enum-cast -Wno-error=missing-prototypes -idirafter $tc"
overall=0
for c in libsa san pexpert libkern security iokit;do
    step=configure_$c
    echo "module_begin $c" >&3
    dest="$obj/$c"
    cfg="$dest/DEVELOPMENT"
    mkdir -p "$cfg"
    make -C "$dest" -f "$S/$c/conf/Makefile" "${opts[@]}" SOURCE="$S/$c/conf/" TARGET="$dest" OBJPATH="$obj" RELATIVE_SOURCE_PATH="$c/conf/" "$cfg/Makefile"
    cd "$cfg"
    python3 - "$c" <<'PY' >&3
import re,sys,hashlib
from pathlib import Path
component=sys.argv[1]
full_targets={'libsa': '4b2e1a0918d4faed593a351d7209415525e8c407e24f53473b0262835019587b', 'san': '8c7a25fe39889006cffa603adb06f8f6ea2e8d06e28d774330e679486d39ef16', 'pexpert': 'cfbfc2df6327020b12c993ba567b24edc212570635fe19b2c210563a32dc2a5c', 'libkern': '9ea4da9f16491c47e55c5e257201afa0bb06c0f754e84a67516fc0ab29c3fa47', 'security': 'a95014bd9555f49a3c5c9fdf2aeff2a6e8600dcb4e0f32859da2a52969471358', 'iokit': '4b18caa0e72c696ff005f3c6815570cd64fd0b0293a777f1928741131a8fdf72'}
m=Path("Makefile").read_text().replace('\\\n',' ')
def get(k):
    return re.search('^'+k+'=(.*)',m,re.M)[1].split()
names=get('OBJS')
asm=get('SOBJS')
assert len(names)==len(set(names)) and all(re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.+-]*\.(o|cpo)',n) for n in names)
assert set(names)==set(get('COBJS')+get('CXXOBJS')+asm)
digest=hashlib.sha256(('\n'.join(sorted(names))+'\n').encode()).hexdigest()
print('module_selection',component,len(names),digest)
assert digest==full_targets[component]
Path('targets.list').write_text(' '.join(names)+'\n')
Path('assembly.list').write_text(' '.join(asm)+'\n')
generated=[]
for name in names:
    f=re.search(r'^'+re.escape(name)+r':\s+(\S+)',m,re.M)[1]
    if not f.startswith('$(SOURCE_DIR)/'):generated.append(f)
Path('generated.list').write_text('\n'.join(generated))
PY
    read -ra targets < targets.list
    line="$(grep -m 1 '^export CONFIG_DEFINES = ' "$cfg/Makefile")"
    flags="${line#export CONFIG_DEFINES = }"
    common=(make -k -C "$cfg" -f "$cfg/Makefile" "${opts[@]}" "CFLAGS_EXTRA=$extra" SOURCE="$S/$c/" TARGET="$dest" OBJPATH="$obj" RELATIVE_SOURCE_PATH="$c/")
    rc=0
    step=generated_$c
    if [ "$c" = iokit ]; then
        for sub in DriverKit Tests/TestServices;do
            mkdir -p "$cfg/$sub"
            inputs=()
            for file in "$S/$c/$sub/"*.iig;do
                filename=${file##*/}
                inputs+=("${filename%.iig}.h")
            done
            make -r -C "$cfg/$sub" -f "$S/$c/$sub/Makefile" -j2 "${opts[@]}" "CONFIG_DEFINES=$flags" SOURCE="$S/$c/$sub/" TARGET="$cfg/$sub/" OBJPATH="$obj" RELATIVE_SOURCE_PATH="$c/$sub/" "${inputs[@]}" || rc=1
        done
    elif [ "$c" = bsd ]; then
        "${common[@]}" -j1 init_sysent.c syscalls.c audit_kevents.c systrace_args.c || rc=1
    fi
    python3 - "$c" <<'PY' >&3 || rc=1
from pathlib import Path
import sys
names=Path("generated.list").read_text().splitlines()
present=sum(Path(n).is_file() and Path(n).stat().st_size>0 for n in names)
print('module_generated',sys.argv[1],present,len(names))
if present!=len(names):sys.exit(1)
PY
    step=compile_$c
    for f in "${targets[@]}"; do test ! -e "$f";done
    for ((i=0;i<${#targets[@]};i+=96));do
        echo "phase=${c}_$i" >&3
        "${common[@]}" -j3 "${targets[@]:i:96}" || rc=1
        python3 "$work/module-validate.py" batch "${targets[@]:i:96}" >&3
    done
    python3 "$work/module-validate.py" final >&3 || rc=1
    echo "module_end $c $rc" >&3
    if [ "$rc" -ne 0 ]; then overall=1;fi
done
step=modules_checked
test "$overall" -eq 0
step=verified
