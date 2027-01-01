#!/bin/bash
# Isolated integration tests. NEVER resolves or invokes an installed brew.
# Run explicitly when no wrapper execution restriction is in effect:
#   /bin/bash scripts/tests/brew-no-sandbox.sh
set -eu
[[ "$(/usr/bin/uname -s)" == Darwin ]] || { echo 'macOS metadata tests require Darwin' >&2; exit 1; }
source_dir=$(cd "$(dirname "$0")/.." && pwd -P)
real_nvim=$(type -P nvim) || { echo 'nvim is required for fixture tests' >&2; exit 1; }
root=$(mktemp -d "${TMPDIR:-/tmp}/brew-wrapper-tests.XXXXXX")
root=$(cd "$root" && pwd -P)
trap 'rm -rf "$root"' EXIT
export TEST_ROOT="$root" REAL_NVIM="$real_nvim" TEST_REPO="$root/repo"
mkdir -p "$root/bin" "$root/wrapper space" "$root/repo/Library/Homebrew" \
    "$root/prefix space/Cellar/pkg/nested space" "$root/outside" "$root/originals" \
    "$root/apps/Cask space.app"
cp "$source_dir/brew-no-sandbox" "$root/wrapper space/brew-no-sandbox"
cp "$source_dir/decrypt_files.lua" "$root/wrapper space/decrypt_files.lua"
cp "$source_dir/encrypted_files.c" "$root/wrapper space/encrypted_files.c"
# Whitelist tools so missing-nvim tests cannot find a real one elsewhere in PATH.
for tool in dirname mkdir rmdir rm cp cat chmod mktemp perl grep cmp mv sed stat ls xattr uname env find ps tr sleep cc; do
    ln -s "$(type -P "$tool")" "$root/bin/$tool"
done
cat > "$root/bin/brew" <<'BREW'
#!/bin/bash
set -eu
case "$1" in
    --repository) echo "$TEST_REPO"; exit "${REPO_STATUS:-0}" ;;
    --prefix)
        echo prefix >> "$TEST_ROOT/events"
        printf '%s\n' "${PREFIX_OVERRIDE-$TEST_ROOT/prefix space}"
        exit "${PREFIX_STATUS:-0}" ;;
    ruby)
        # The patch syntax check passes -c; the other call lists cask artifacts.
        if [[ "$3" == -c ]]; then exit "${PREP_STATUS:-0}"; fi
        [[ -z "${CASK_ROOT:-}" ]] || printf '%s\0' "$CASK_ROOT"
        exit "${CASK_STATUS:-0}" ;;
esac
printf 'main' >> "$TEST_ROOT/events"
for a in "$@"; do printf ' <%s>' "$a" >> "$TEST_ROOT/events"; done
printf '\n' >> "$TEST_ROOT/events"
# Simulate brew writing files that end up encrypted (header-prefixed): an
# in-place rewrite keeps inode and metadata but updates ctime; ADD_FILE creates
# a new file. A changed file without the header is never decrypted.
if [[ "${TOUCH:-1}" == 1 ]]; then
    printf '%%TSD-Header-###%%ruby fixture\n' > "$TEST_ROOT/prefix space/Cellar/pkg/nested space/source.rb"
    printf '%%TSD-Header-###%%data\n' > "$TEST_ROOT/prefix space/data space.bin"
    printf '%%TSD-Header-###%%app\n' > "$TEST_ROOT/apps/Cask space.app/binary"
    printf 'plain\n' > "$TEST_ROOT/prefix space/plain.txt"
fi
if [[ -n "${ADD_FILE:-}" ]]; then
    printf '%%TSD-Header-###%%added\n' > "$TEST_ROOT/prefix space/$ADD_FILE"
fi
test -d "$TEST_ROOT/wrapper space/.brew-no-sandbox.lock"
sandbox_target="$TEST_REPO/${SANDBOX_TARGET:-Library/Homebrew/sandbox.rb}"
sandbox_original="${SANDBOX_ORIGINAL:-$TEST_ROOT/originals/sandbox}"
if [[ "${EXPECT_PATCH:-1}" == 1 ]]; then
    grep -q 'temporary brew sandbox bypass' "$sandbox_target"
else
    cmp "$sandbox_target" "$sandbox_original"
fi
if [[ "${CHECK_UPDATE_LOCK:-0}" == 1 ]]; then
    status=0
    "$TEST_ROOT/wrapper space/brew-no-sandbox" update > "$TEST_ROOT/nested-main" 2>&1 || status=$?
    [[ "$status" == 1 ]]
    grep -q 'another wrapper is running' "$TEST_ROOT/nested-main"
fi
if [[ -n "${SEND_SIGNAL:-}" ]]; then kill -s "$SEND_SIGNAL" "$PPID"; fi
exit "${BREW_STATUS:-0}"
BREW
cat > "$root/bin/nvim" <<'NVIM'
#!/bin/bash
set -eu
# Assert restoration precedes decryption and lock release follows it.
cmp "$TEST_REPO/${SANDBOX_TARGET:-Library/Homebrew/sandbox.rb}" "${SANDBOX_ORIGINAL:-$TEST_ROOT/originals/sandbox}"
test -d "$TEST_ROOT/wrapper space/.brew-no-sandbox.lock"
if [[ "${CHECK_UPDATE_LOCK:-0}" == 1 ]]; then
    status=0
    "$TEST_ROOT/wrapper space/brew-no-sandbox" update > "$TEST_ROOT/nested-decrypt" 2>&1 || status=$?
    [[ "$status" == 1 ]]
    grep -q 'another wrapper is running' "$TEST_ROOT/nested-decrypt"
fi
[[ "$#" == 8 && "$1" == --headless && "$2" == -u && "$3" == NONE && "$4" == -l ]]
[[ "$5" == "$TEST_ROOT/wrapper space/decrypt_files.lua" ]]
[[ "$6" == --no-follow-symlinks && "$7" == --files-from ]]
[[ -s "$8" ]]
tr '\0' '\n' < "$8" > "$TEST_ROOT/list"
# The encryption software may encrypt the brew stub's event log; keep the
# decryption record in a file no brew process writes.
echo decrypt >> "$TEST_ROOT/decrypted"
if [[ "${DECRYPT_STATUS:-0}" != 0 ]]; then exit "$DECRYPT_STATUS"; fi
exec "$REAL_NVIM" "$@"
NVIM
# Use real macOS metadata tools, never stubs: cp/rename must retain ACLs/xattrs.
chmod +x "$root/bin/brew" "$root/bin/nvim" "$root/wrapper space/brew-no-sandbox"
cp "$root/bin/brew" "$root/saved-brew-stub"
metadata() {
    /usr/bin/stat -f '%u:%g:%Lp' "$1"
    /bin/ls -lde "$1" | /usr/bin/sed '1d'
    /usr/bin/xattr -lx "$1"
}
add_metadata() {
    /bin/chmod 640 "$1"
    /bin/chmod +a 'everyone allow read,readattr,readextattr,readsecurity' "$1"
    /usr/bin/xattr -wx com.brglng.fixture 00010aff "$1"
}
cat > "$root/repo/Library/Homebrew/sandbox.rb" <<'RUBY'
class Sandbox
  def self.use_for?(type)
    true
  end
end
RUBY
cp "$root/repo/Library/Homebrew/sandbox.rb" "$root/originals/sandbox"
printf 'ruby fixture\n' > "$root/prefix space/Cellar/pkg/nested space/source.rb"
printf '%%TSD-Header-###%%not ruby\n' > "$root/prefix space/other.txt"
printf '%%TSD-Header-###%%untouched\n' > "$root/prefix space/untouched.rb"
printf 'outside\n' > "$root/outside/escape.rb"
printf 'repository only\n' > "$root/repo/only.rb"
ln "$root/prefix space/Cellar/pkg/nested space/source.rb" "$root/originals/ruby-inode"
ln "$root/prefix space/other.txt" "$root/originals/text-inode"
ln "$root/prefix space/untouched.rb" "$root/originals/untouched-inode"
ln "$root/repo/only.rb" "$root/originals/repo-inode"
ln "$root/outside/escape.rb" "$root/originals/outside-inode"
ln -s "$root/outside" "$root/prefix space/external-dir"
ln -s "$root/outside/escape.rb" "$root/prefix space/external.rb"
ln -s "$root/prefix space" "$root/prefix space/cycle"
ln -s "$root/absent" "$root/prefix space/broken.rb"
# A predictable old-style temp symlink must never be opened/truncated.
ln -s "$root/outside/escape.rb" "$root/prefix space/Cellar/pkg/nested space/source.rb.decrypt_tmp"
mkfifo "$root/prefix space/fifo.rb"
add_metadata "$root/repo/Library/Homebrew/sandbox.rb"
add_metadata "$root/prefix space/Cellar/pkg/nested space/source.rb"
source_metadata=$(metadata "$root/prefix space/Cellar/pkg/nested space/source.rb")
sandbox_metadata=$(metadata "$root/repo/Library/Homebrew/sandbox.rb")
export PATH="$root/bin" BREW_NO_SANDBOX_DECRYPT_DELAY=0
run_case() {
    local expected=$1 status=0
    shift
    : > "$root/events"
    rm -f "$root/decrypted"
    "$root/wrapper space/brew-no-sandbox" "$@" > "$root/output" 2>&1 || status=$?
    if [[ "$status" != "$expected" ]]; then
        cat "$root/output" >&2
        echo "expected $expected, got $status: $*" >&2
        exit 1
    fi
    test ! -d "$root/wrapper space/.brew-no-sandbox.lock"
    cmp "$TEST_REPO/${SANDBOX_TARGET:-Library/Homebrew/sandbox.rb}" "${SANDBOX_ORIGINAL:-$TEST_ROOT/originals/sandbox}"
    [[ "$(metadata "$TEST_REPO/${SANDBOX_TARGET:-Library/Homebrew/sandbox.rb}")" == "${SANDBOX_METADATA:-$sandbox_metadata}" ]]
    [[ "$(metadata "$root/prefix space/Cellar/pkg/nested space/source.rb")" == "$source_metadata" ]]
}
assert_decrypt() { test -f "$root/decrypted"; }
assert_no_decrypt() { test ! -e "$root/decrypted"; }
run_case 0 install 'package space'
assert_decrypt
[[ ! "$root/prefix space/Cellar/pkg/nested space/source.rb" -ef "$root/originals/ruby-inode" ]]
[[ "$root/prefix space/other.txt" -ef "$root/originals/text-inode" ]]
# Only encrypted files changed during the run are decrypted, of any type.
grep -qx "$root/prefix space/Cellar/pkg/nested space/source.rb" "$root/list"
grep -qx "$root/prefix space/data space.bin" "$root/list"
! grep -q 'untouched\|other.txt\|plain.txt\|Cask space' "$root/list"
test -x "$root/wrapper space/encrypted_files"
[[ "$root/prefix space/untouched.rb" -ef "$root/originals/untouched-inode" ]]
test ! -e "$root/wrapper space/.brew-no-sandbox.pending"
[[ "$root/repo/only.rb" -ef "$root/originals/repo-inode" ]]
[[ "$root/outside/escape.rb" -ef "$root/originals/outside-inode" ]]
[[ -L "$root/prefix space/external.rb" && -L "$root/prefix space/broken.rb" ]]
[[ -L "$root/prefix space/Cellar/pkg/nested space/source.rb.decrypt_tmp" ]]
export BREW_STATUS=42
run_case 42 install x
assert_decrypt
export DECRYPT_STATUS=17
run_case 42 install x
assert_decrypt
export BREW_STATUS=0
run_case 1 install x
assert_decrypt
unset DECRYPT_STATUS
export EXPECT_PATCH=0 CHECK_UPDATE_LOCK=1
run_case 0 --verbose update
assert_decrypt
! grep -q 'temporary brew sandbox bypass' "$root/repo/Library/Homebrew/sandbox.rb"
export DECRYPT_STATUS=17
run_case 1 update
assert_decrypt
export BREW_STATUS=33
run_case 33 update
assert_decrypt
unset DECRYPT_STATUS
# A signal during brew skips decryption but keeps the pending marker.
export BREW_STATUS=0 SEND_SIGNAL=TERM
run_case 143 update
assert_no_decrypt
grep -q 'skipped post-run decryption' "$root/output"
test -f "$root/wrapper space/.brew-no-sandbox.pending"
unset SEND_SIGNAL
export EXPECT_PATCH=1 SEND_SIGNAL=HUP DECRYPT_STATUS=17
run_case 129 install x
assert_no_decrypt
export SEND_SIGNAL=INT ADD_FILE='added space.rb'
run_case 130 install x
assert_no_decrypt
unset SEND_SIGNAL DECRYPT_STATUS CHECK_UPDATE_LOCK ADD_FILE
# The next run catches up on files changed by the interrupted runs, even if it
# changes nothing itself, and then clears the marker.
export TOUCH=0
run_case 0 install x
assert_decrypt
grep -qx "$root/prefix space/added space.rb" "$root/list"
grep -qx "$root/prefix space/Cellar/pkg/nested space/source.rb" "$root/list"
test ! -e "$root/wrapper space/.brew-no-sandbox.pending"
[[ "$root/prefix space/untouched.rb" -ef "$root/originals/untouched-inode" ]]
# Nothing changed since then: nvim is not even started.
run_case 0 install x
assert_no_decrypt
unset TOUCH
# Changed files without the header are not decrypted, but the marker clears.
export TOUCH=0 ADD_FILE='plain added.txt'
sed -i '' 's/%TSD-Header-###%//' "$root/bin/brew"
run_case 0 install x
assert_no_decrypt
test ! -e "$root/wrapper space/.brew-no-sandbox.pending"
cp "$root/saved-brew-stub" "$root/bin/brew"
unset TOUCH ADD_FILE
# Out-of-prefix artifacts of changed casks are scanned too.
export CASK_ROOT="$root/apps/Cask space.app"
run_case 0 install --cask x
assert_decrypt
grep -qx "$root/apps/Cask space.app/binary" "$root/list"
# A failed cask listing still decrypts the prefix, then fails and keeps the marker.
export CASK_STATUS=1
run_case 1 install --cask x
assert_decrypt
grep -qx "$root/prefix space/data space.bin" "$root/list"
grep -q 'could not completely scan' "$root/output"
test -f "$root/wrapper space/.brew-no-sandbox.pending"
unset CASK_STATUS CASK_ROOT
run_case 0 install x
assert_decrypt
export BREW_NO_SANDBOX_DECRYPT_DELAY=soon
run_case 1 install x
assert_no_decrypt
grep -q 'DECRYPT_DELAY must be' "$root/output"
export BREW_NO_SANDBOX_DECRYPT_DELAY=0
# Put the repository inside the prefix too: restored sandbox.rb itself is now
# decrypted, and its real ownership/mode/ACL/xattrs must still be unchanged.
cp -Rp "$root/repo" "$root/prefix space/Homebrew"
export TEST_REPO="$root/prefix space/Homebrew"
run_case 0 install x
assert_decrypt
export EXPECT_PATCH=0
run_case 0 --quiet update
assert_decrypt
export EXPECT_PATCH=1 PREP_STATUS=1
run_case 1 install x
assert_no_decrypt
! grep -q '^main' "$root/events"
unset PREP_STATUS
export PREFIX_STATUS=1
run_case 1 install x
assert_no_decrypt
grep -q 'could not determine.*prefix' "$root/output"
unset PREFIX_STATUS
for invalid in '' / relative "$root/nonexistent"; do
    export PREFIX_OVERRIDE="$invalid"
    run_case 1 install x
    assert_no_decrypt
    grep -q 'invalid Homebrew installation prefix' "$root/output"
done
unset PREFIX_OVERRIDE
mv "$root/wrapper space/decrypt_files.lua" "$root/saved.lua"
run_case 1 install x
assert_no_decrypt
grep -q 'script is missing or unreadable' "$root/output"
mv "$root/saved.lua" "$root/wrapper space/decrypt_files.lua"
mv "$root/bin/nvim" "$root/saved-nvim"
run_case 1 install x
assert_no_decrypt
grep -q 'requires nvim' "$root/output"
export BREW_STATUS=27
run_case 27 install x
unset BREW_STATUS
mv "$root/saved-nvim" "$root/bin/nvim"
# The reader is rebuilt when its source is newer; without cc that fails.
/usr/bin/touch "$root/wrapper space/encrypted_files.c"
mv "$root/bin/cc" "$root/saved-cc"
run_case 1 install x
assert_no_decrypt
grep -q 'requires cc' "$root/output"
mv "$root/saved-cc" "$root/bin/cc"
run_case 0 install x
assert_decrypt
mv "$root/bin/brew" "$root/saved-brew"
run_case 127 install x
assert_no_decrypt
grep -q 'brew was not found' "$root/output"
mv "$root/saved-brew" "$root/bin/brew"
# Split Homebrew sandbox layout: sandbox.rb has no use_for?, sandbox/executables.rb defines it.
split_repo="$root/split-repo"
mkdir -p "$split_repo/Library/Homebrew/sandbox"
cat > "$split_repo/Library/Homebrew/sandbox.rb" <<'RUBY'
class Sandbox
  def self.available?
    false
  end
end
require_relative "sandbox/executables"
RUBY
cat > "$split_repo/Library/Homebrew/sandbox/executables.rb" <<'RUBY'
class Sandbox
  def self.use_for?(step, warn_without_sandbox: true)
    true
  end
end
RUBY
cp "$split_repo/Library/Homebrew/sandbox.rb" "$root/originals/split-sandbox"
cp "$split_repo/Library/Homebrew/sandbox/executables.rb" "$root/originals/split-executables"
add_metadata "$split_repo/Library/Homebrew/sandbox.rb"
add_metadata "$split_repo/Library/Homebrew/sandbox/executables.rb"
split_sandbox_metadata=$(metadata "$split_repo/Library/Homebrew/sandbox.rb")
split_executables_metadata=$(metadata "$split_repo/Library/Homebrew/sandbox/executables.rb")
export TEST_REPO="$split_repo"
export SANDBOX_TARGET='Library/Homebrew/sandbox/executables.rb'
export SANDBOX_ORIGINAL="$root/originals/split-executables"
export SANDBOX_METADATA="$split_executables_metadata"
run_case 0 install x
assert_decrypt
cmp "$split_repo/Library/Homebrew/sandbox.rb" "$root/originals/split-sandbox"
[[ "$(metadata "$split_repo/Library/Homebrew/sandbox.rb")" == "$split_sandbox_metadata" ]]
# Duplicate declaration across sandbox.rb and sandbox/executables.rb must fail safely.
cat > "$split_repo/Library/Homebrew/sandbox.rb" <<'RUBY'
class Sandbox
  def self.use_for?(step)
    true
  end
end
RUBY
run_case 1 install x
assert_no_decrypt
! grep -q '^main' "$root/events"
grep -q 'could not identify exactly one compatible Sandbox.use_for? declaration' "$root/output"
# Missing declaration across all sandbox files must fail safely.
cat > "$split_repo/Library/Homebrew/sandbox.rb" <<'RUBY'
class Sandbox
end
RUBY
cat > "$split_repo/Library/Homebrew/sandbox/executables.rb" <<'RUBY'
class Sandbox
end
RUBY
cp "$split_repo/Library/Homebrew/sandbox/executables.rb" "$root/originals/split-executables"
SANDBOX_METADATA=$(metadata "$split_repo/Library/Homebrew/sandbox/executables.rb")
export SANDBOX_METADATA
run_case 1 install x
assert_no_decrypt
! grep -q '^main' "$root/events"
grep -q 'could not identify exactly one compatible Sandbox.use_for? declaration' "$root/output"
unset SANDBOX_TARGET SANDBOX_ORIGINAL SANDBOX_METADATA
export TEST_REPO="$root/prefix space/Homebrew"
# Real Lua failure/legacy-default tests use only this temporary fixture tree.
"$REAL_NVIM" --headless -u NONE -l "$source_dir/tests/decrypt_files.lua" \
    "$root/wrapper space/decrypt_files.lua" "$root"
echo 'All isolated brew/decryption fixture tests passed.'
