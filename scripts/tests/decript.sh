#!/bin/bash
# Isolated wrapper/CLI tests; all real file processing stays in this fixture.
set -eu
source_dir=$(cd "$(dirname "$0")/.." && pwd -P)
real_nvim=$(type -P nvim) || { echo 'nvim is required for fixture tests' >&2; exit 1; }
root=$(mktemp -d "${TMPDIR:-/tmp}/decript-tests.XXXXXX")
root=$(cd "$root" && pwd -P)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/wrapper space" "$root/bin" "$root/empty" "$root/files"
cp "$source_dir/decript" "$source_dir/decrypt_files.lua" "$root/wrapper space/"
test -x "$root/wrapper space/decript"
ln -s "$(type -P dirname)" "$root/bin/dirname"
export TEST_ROOT="$root"
cat > "$root/bin/nvim" <<'NVIM'
#!/bin/bash
set -eu
[[ "$#" == 12 ]]
[[ "$1" == --headless && "$2" == -u && "$3" == NONE && "$4" == -l ]]
[[ "$5" == "$TEST_ROOT/wrapper space/decrypt_files.lua" ]]
[[ "$6" == --rb-only && "$7" == --no-follow-symlinks && "$8" == -R ]]
[[ "$9" == 'relative space' && "${10}" == 'literal * argument' ]]
[[ "${11}" == -o && "${12}" == 'destination space' ]]
printf '%s\n' "$$" > "$TEST_ROOT/pid"
exit 37
NVIM
chmod +x "$root/bin/nvim"
cd "$root"
status=0
PATH="$root/bin" './wrapper space/decript' --rb-only --no-follow-symlinks -R \
    'relative space' 'literal * argument' -o 'destination space' > "$root/stdout" 2> "$root/stderr" &
pid=$!
wait "$pid" || status=$?
[[ "$status" == 37 && "$(< "$root/pid")" == "$pid" ]]
[[ ! -s "$root/stdout" && ! -s "$root/stderr" ]]
rm "$root/bin/nvim"
status=0
PATH="$root/bin" './wrapper space/decript' > "$root/stdout" 2> "$root/stderr" || status=$?
[[ "$status" == 127 && ! -s "$root/stdout" ]]
[[ "$(< "$root/stderr")" == 'decript: nvim is required in PATH.' ]]
ln -s "$real_nvim" "$root/bin/nvim"
run_case() {
    local expected=$1 lines=$2 status=0
    shift 2
    PATH="$root/bin" './wrapper space/decript' "$@" > "$root/stdout" 2> "$root/stderr" || status=$?
    [[ "$status" == "$expected" && ! -s "$root/stderr" ]]
    [[ "$(/usr/bin/wc -l < "$root/stdout")" -eq "$lines" ]]
}
run_case 0 0
run_case 0 0 empty
printf 'one\n' > "$root/files/one space.rb"
printf 'two\n' > "$root/files/two.rb"
run_case 0 1 'files/one space.rb'
[[ "$(< "$root/stdout")" == '[decrypt] files/one space.rb: ok' ]]
run_case 0 2 -R files
run_case 0 0 --rb-only empty
run_case 0 0 -o 'empty output' empty
[[ -d 'empty output' ]]
/bin/mkdir -p 'empty/nested empty/deeper'
run_case 0 0 -R empty -o 'empty recursive output'
[[ -d 'empty recursive output/nested empty/deeper' ]]
run_case 0 0 empty -o 'empty flat output'
[[ -d 'empty flat output' && ! -e 'empty flat output/nested empty' ]]
printf 'filtered\n' > 'empty/only.txt'
run_case 0 0 --rb-only -R empty -o 'filtered directory output'
[[ -d 'filtered directory output/nested empty/deeper' && ! -e 'filtered directory output/only.txt' ]]
status=0
PATH="$root/bin" './wrapper space/decript' --rb-only -R empty -o 'empty/refused/new' \
    > "$root/stdout" 2> "$root/stderr" || status=$?
[[ "$status" == 1 && ! -s "$root/stdout" && -s "$root/stderr" && ! -e 'empty/refused' ]]
run_case 0 1 -o 'output parents/new file.rb' 'files/one space.rb'
/usr/bin/cmp 'files/one space.rb' 'output parents/new file.rb'
run_case 1 1 'files/one space.rb' -o 'output parents/new file.rb'
run_case 0 2 -R -o 'tree output' files
/usr/bin/cmp 'files/two.rb' 'tree output/two.rb'
[[ ! -e 'tree output/files' ]]
run_case 1 1 'missing space.rb'
grep -q 'missing space.rb: .*ENOENT' "$root/stdout"
status=0
PATH="$root/bin" './wrapper space/decript' -R > "$root/stdout" 2> "$root/stderr" || status=$?
[[ "$status" == 1 && ! -s "$root/stdout" ]]
[[ "$(< "$root/stderr")" == '[decrypt] -R requires a following path.' ]]
echo 'All isolated decript wrapper/CLI tests passed.'
