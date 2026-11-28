-- Called by brew-no-sandbox.sh with exclusively temporary fixture paths.
local script, root = assert(arg[1]), assert(arg[2])
local uv = vim.uv or vim.loop
local bit = require("bit")
local dir = root .. "/lua fixtures"
assert(uv.fs_mkdir(dir, 448))
local function put(path, bytes)
  local fd = assert(uv.fs_open(path, "w", 384))
  assert(uv.fs_write(fd, bytes, 0) == #bytes)
  assert(uv.fs_close(fd))
end
local ruby = dir .. "/one.rb"
local text = dir .. "/other.txt"
put(ruby, "ruby\n")
put(text, "text\n")
assert(uv.fs_symlink(dir, root .. "/linked lua fixtures"))

local original_cmd = vim.cmd
local original_system = vim.fn.system
local function command(argv)
  local output = original_system(argv)
  assert(vim.v.shell_error == 0, output)
  return output
end
command({ "/bin/chmod", "+a", "everyone allow read,readattr,readextattr,readsecurity", ruby })
command({ "/usr/bin/xattr", "-wx", "com.brglng.fixture", "00ff010a", ruby })
assert(uv.fs_chmod(ruby, 288)) -- 0440: staging must handle read-only sources too.
local function metadata(path)
  local stat = assert(uv.fs_lstat(path))
  local acl = command({ "/bin/ls", "-lde", path }):match("^[^\n]*\n(.*)$")
  local attrs = command({ "/usr/bin/xattr", "-lx", path })
  return table.concat({ stat.uid, stat.gid, stat.mode, assert(acl), attrs }, "\n")
end
local original_metadata = metadata(ruby)
local function run(expected, args, overrides, system_override, expected_lines, expected_diagnostics)
  local output, diagnostics = {}, {}
  local original_stderr = io.stderr
  io.stderr = { write = function(_, ...)
    for i = 1, select("#", ...) do
      diagnostics[#diagnostics + 1] = tostring(select(i, ...))
    end
  end }
  local original_write = io.write
  io.write = function(...)
    for i = 1, select("#", ...) do
      output[#output + 1] = tostring(select(i, ...))
    end
  end
  local saved = {}
  for name, fn in pairs(overrides or {}) do
    saved[name] = uv[name]
    uv[name] = fn
  end
  if system_override then
    vim.fn.system = system_override
  end
  local exit = {}
  vim.cmd = function(command)
    exit.status = command == "cquit 1" and 1 or 0
    error(exit)
  end
  arg = args
  local ok, err = pcall(dofile, script)
  vim.cmd = original_cmd
  io.write = original_write
  io.stderr = original_stderr
  vim.fn.system = original_system
  for name, fn in pairs(saved) do
    uv[name] = fn
  end
  assert(not ok and err == exit, tostring(err))
  assert(exit.status == expected, "unexpected decryption exit status")
  output = table.concat(output)
  local _, lines = output:gsub("\n", "")
  assert(lines == (expected_lines or 1), "unexpected output count: " .. output)
  assert(not output:find("\r", 1, true), "unescaped carriage return")
  if lines > 0 then
    assert(output:find("[decrypt] ", 1, true) == 1)
    assert(output:find(": ", 1, true), "missing result/reason")
  end
  diagnostics = table.concat(diagnostics)
  local _, diagnostic_lines = diagnostics:gsub("\n", "")
  assert(diagnostic_lines == (expected_diagnostics or 0), "unexpected stderr: " .. diagnostics)
  assert(not diagnostics:find("\r", 1, true), "unescaped stderr carriage return")
  return output, diagnostics
end
local opts = { "--rb-only", "--no-follow-symlinks", "-R", dir }
local inode = assert(uv.fs_stat(text)).ino
run(0, opts)
assert(metadata(ruby) == original_metadata, "real ownership/mode/ACL/xattrs were lost")
assert(uv.fs_stat(text).ino == inode, "Ruby filtering rewrote non-Ruby file")
-- Metadata mismatch must fail BEFORE rename, leaving the original inode intact.
local original_inode = assert(uv.fs_stat(ruby)).ino
local spawn = uv.spawn
run(1, opts, { spawn = function(path, options, on_exit)
  if path == "/bin/cp" then
    -- Tamper with the staged copy right after a successful cp -p.
    options = {
      args = { "-c", '/bin/cp -p "$1" "$2" && /usr/bin/xattr -w com.brglng.injected tampered "$2"',
        "sh", options.args[2], options.args[3] },
      stdio = options.stdio,
    }
    path = "/bin/sh"
  end
  return spawn(path, options, on_exit)
end })
assert(uv.fs_stat(ruby).ino == original_inode, "replaced source despite xattr mismatch")
assert(metadata(ruby) == original_metadata)
local lstat = uv.fs_lstat
run(1, opts, { fs_lstat = function(path)
  local stat, err = lstat(path)
  if stat and path:match("/replacement$") then
    stat.uid = stat.uid + 1 -- cp -p can silently fail to preserve ownership.
  end
  return stat, err
end })
assert(uv.fs_stat(ruby).ino == original_inode, "replaced source despite ownership mismatch")
run(1, opts, { fs_rename = function() return nil, "injected rename failure" end })
run(1, opts, { fs_scandir = function() return nil, "injected scan failure" end })
run(1, opts, { fs_open = function() return nil, "injected read failure" end })
run(1, { "--no-follow-symlinks", "-R", dir .. "/missing" })
run(1, { "--rb-only", "--no-follow-symlinks", root .. "/linked lua fixtures/one.rb" })
-- Explicit symlink targets are skipped too, not followed.
run(0, { "--rb-only", "--no-follow-symlinks", root .. "/linked lua fixtures" }, nil, nil, 0)
-- Existing default CLI behavior still rewrites non-Ruby files and follows links.
run(0, { text })
assert(uv.fs_stat(text).ino ~= inode, "legacy single-file default changed")
local linked = root .. "/linked.txt"
assert(uv.fs_symlink(text, linked))
run(0, { linked })
assert(uv.fs_lstat(linked).type == "file", "legacy link-following default changed")
-- --files-from takes NUL-separated paths as file arguments, honoring filters.
local list = root .. "/files list"
put(list, ruby .. "\0" .. text .. "\0")
local text_inode = assert(uv.fs_stat(text)).ino
run(0, { "--rb-only", "--no-follow-symlinks", "--files-from", list })
assert(uv.fs_stat(text).ino == text_inode, "--files-from ignored --rb-only")
assert(metadata(ruby) == original_metadata, "--files-from lost metadata")
run(1, { "--files-from", root .. "/missing list" }, nil, nil, 0, 1)
-- Output is exactly one physical line per file, even past the old progress limit.
local many = root .. "/many"
assert(uv.fs_mkdir(many, 448))
for i = 1, 51 do
  put(many .. "/" .. i .. ".txt", "fixture\n")
end
run(0, { many }, nil, nil, 51)
run(0, { "--rb-only", many }, nil, nil, 0)
run(0, {}, nil, nil, 0)
run(0, { ruby, ruby }) -- duplicate targets emit only one line.
local unusual = root .. "/line\r\nbreak.txt"
put(unusual, "fixture\n")
local output = run(0, { unusual })
assert(output:find("line\\r\\nbreak.txt: ok", 1, true))
local uv_open = uv.fs_open
output = run(1, { unusual, text }, { fs_open = function(path, ...)
  if path == unusual then
    return nil, "injected\r\nread failure"
  end
  return uv_open(path, ...)
end }, nil, 2)
assert(output:find("line\\r\\nbreak.txt: read: injected\\r\\nread failure", 1, true))
assert(output:find(text .. ": ok", 1, true))
output = run(1, { root .. "/missing\r\nfile" })
assert(output:find("missing\\r\\nfile", 1, true))
-- Separate-output mode never replaces a source, and preserves permission bits
-- without depending on source ownership/ACLs being suitable for the output.
local source = root .. "/output source"
assert(uv.fs_mkdir(source, 448))
assert(uv.fs_mkdir(source .. "/nested space", 448))
put(source .. "/a.rb", "top\000bytes\n")
put(source .. "/plain.txt", "plain\n")
put(source .. "/nested space/b.rb", "nested\n")
assert(uv.fs_chmod(source .. "/a.rb", 352)) -- 0540
local function bytes(path)
  local fd = assert(uv.fs_open(path, "r", 0))
  local data = assert(uv.fs_read(fd, assert(uv.fs_fstat(fd)).size, 0))
  assert(uv.fs_close(fd))
  return data
end
local snapshots = {}
for _, relative in ipairs({ "/a.rb", "/plain.txt", "/nested space/b.rb" }) do
  local path = source .. relative
  snapshots[path] = { ino = uv.fs_stat(path).ino, data = bytes(path), metadata = metadata(path) }
end
local dest = root .. "/new parents/decrypted file.rb"
output = run(0, { "-o", dest, source .. "/a.rb", "--no-follow-symlinks" })
assert(output:find(source .. "/a.rb -> " .. dest .. ": ok", 1, true))
assert(bytes(dest) == "top\000bytes\n")
assert(bit.band(uv.fs_stat(dest).mode, 4095) == 352, "output permissions changed")
run(0, { source .. "/a.rb", "-o", root .. "/file after.rb" })
run(0, { "-o", root .. "/flat output", source }, nil, nil, 2)
assert(bytes(root .. "/flat output/a.rb") == "top\000bytes\n")
assert(not uv.fs_stat(root .. "/flat output/nested space"))
run(0, { "-R", "-o", root .. "/recursive output", source }, nil, nil, 3)
assert(bytes(root .. "/recursive output/nested space/b.rb") == "nested\n")
assert(not uv.fs_stat(root .. "/recursive output/output source"))
run(0, { "--rb-only", "-R", source, "-o", root .. "/ruby output" }, nil, nil, 2)
assert(not uv.fs_stat(root .. "/ruby output/plain.txt"))
assert(uv.fs_mkdir(root .. "/empty source", 448))
run(0, { root .. "/empty source", "-o", root .. "/empty output" }, nil, nil, 0)
assert(uv.fs_stat(root .. "/empty output").type == "directory")
-- Recursive output preserves all relative directories, even with no files.
local empty_source = root .. "/empty source"
assert(uv.fs_mkdir(empty_source .. "/nested empty", 448))
assert(uv.fs_mkdir(empty_source .. "/nested empty/deeper", 448))
assert(uv.fs_mkdir(empty_source .. "/other empty", 448))
run(0, { "-R", empty_source, "-o", root .. "/empty recursive" }, nil, nil, 0)
assert(uv.fs_stat(root .. "/empty recursive/nested empty/deeper").type == "directory")
assert(uv.fs_stat(root .. "/empty recursive/other empty").type == "directory")
assert(not uv.fs_stat(root .. "/empty recursive/empty source"))
run(0, { empty_source, "-o", root .. "/empty flat" }, nil, nil, 0)
assert(uv.fs_stat(root .. "/empty flat").type == "directory")
assert(not uv.fs_stat(root .. "/empty flat/nested empty"))
-- Filtering every file still creates directory structure, not filtered files.
put(empty_source .. "/only.txt", "filtered\n")
local filtered_inode = uv.fs_stat(empty_source .. "/only.txt").ino
run(0, { "--rb-only", empty_source, "-o", root .. "/filtered flat" }, nil, nil, 0)
assert(uv.fs_stat(root .. "/filtered flat").type == "directory")
assert(not uv.fs_stat(root .. "/filtered flat/nested empty"))
run(0, { "--rb-only", "-R", empty_source, "-o", root .. "/filtered recursive" }, nil, nil, 0)
assert(uv.fs_stat(root .. "/filtered recursive/nested empty/deeper").type == "directory")
assert(not uv.fs_stat(root .. "/filtered recursive/only.txt"))
assert(uv.fs_stat(empty_source .. "/only.txt").ino == filtered_inode)
assert(bytes(empty_source .. "/only.txt") == "filtered\n")
run(0, { "--rb-only", source .. "/plain.txt", "-o", root .. "/filtered output" }, nil, nil, 0)
assert(not uv.fs_lstat(root .. "/filtered output"))
-- Zero selected files must not bypass any output safety check. No mkdir may
-- occur before validation rejects a collision, symlink or source overlap.
local no_mkdir = { fs_mkdir = function() error("mkdir before validation") end }
local blank = root .. "/completely empty"
assert(uv.fs_mkdir(blank, 448))
run(1, { blank, "-o", blank .. "/new parent/output" }, no_mkdir, nil, 0, 1)
run(1, { "-R", blank, "-o", root }, no_mkdir, nil, 0, 1)
assert(not uv.fs_lstat(blank .. "/new parent"))
local collision = root .. "/empty collision"
put(collision, "keep\n")
run(1, { blank, "-o", collision }, no_mkdir, nil, 0, 1)
run(1, { "--rb-only", source .. "/plain.txt", "-o", collision }, no_mkdir, nil, 0, 1)
assert(bytes(collision) == "keep\n")
local empty_link = root .. "/empty destination link"
assert(uv.fs_symlink(root .. "/missing empty target", empty_link))
run(1, { blank, "-o", empty_link }, no_mkdir, nil, 0, 1)
run(1, { blank, "-o", empty_link .. "/new parent/output" }, no_mkdir, nil, 0, 1)
assert(uv.fs_lstat(empty_link).type == "link")
assert(not uv.fs_lstat(root .. "/missing empty target"))
local tree_collision = root .. "/empty tree collision"
assert(uv.fs_mkdir(tree_collision, 448))
put(tree_collision .. "/nested empty", "keep interior\n")
run(1, { "--rb-only", "-R", empty_source, "-o", tree_collision }, no_mkdir, nil, 0, 1)
assert(not uv.fs_lstat(tree_collision .. "/other empty"))
assert(bytes(tree_collision .. "/nested empty") == "keep interior\n")
assert(uv.fs_unlink(tree_collision .. "/nested empty"))
assert(uv.fs_symlink(blank, tree_collision .. "/nested empty"))
run(1, { "--rb-only", "-R", empty_source, "-o", tree_collision }, no_mkdir, nil, 0, 1)
assert(not uv.fs_lstat(tree_collision .. "/other empty"))
assert(not uv.fs_lstat(blank .. "/deeper"))
-- A file collision anywhere in a tree also rejects before creating even an
-- unrelated empty directory. Atomic/exclusive creation remains the final guard.
assert(uv.fs_mkdir(root .. "/collision before mkdir", 448))
put(root .. "/collision before mkdir/a.rb", "existing winner\n")
run(1, { "-R", source, "-o", root .. "/collision before mkdir" }, no_mkdir, nil, 3)
assert(not uv.fs_lstat(root .. "/collision before mkdir/nested space"))
assert(bytes(root .. "/collision before mkdir/a.rb") == "existing winner\n")
-- Directory symlinks are mirrored only when following is allowed; no-follow
-- excludes their external structure, and a cycle fails before any creation.
local linked_empty = root .. "/linked empty source"
assert(uv.fs_mkdir(linked_empty, 448))
assert(uv.fs_symlink(empty_source, linked_empty .. "/external empty"))
run(0, { "--rb-only", "-R", linked_empty, "-o", root .. "/follow empty" }, nil, nil, 0)
assert(uv.fs_stat(root .. "/follow empty/external empty/nested empty/deeper").type == "directory")
run(0, { "--rb-only", "--no-follow-symlinks", "-R", linked_empty, "-o", root .. "/nofollow empty" }, nil, nil, 0)
assert(uv.fs_stat(root .. "/nofollow empty").type == "directory")
assert(not uv.fs_lstat(root .. "/nofollow empty/external empty"))
local dangling_source = root .. "/dangling source directory"
assert(uv.fs_symlink(root .. "/missing source directory", dangling_source))
run(0, { "--no-follow-symlinks", dangling_source, "-o", root .. "/dangling skipped" }, nil, nil, 0)
assert(not uv.fs_lstat(root .. "/dangling skipped"))
assert(uv.fs_symlink(linked_empty, linked_empty .. "/cycle"))
run(1, { "--rb-only", "-R", linked_empty, "-o", root .. "/empty cycle output" }, no_mkdir)
assert(not uv.fs_lstat(root .. "/empty cycle output"))
-- Exact file destination: all kinds of pre-existing leaf must refuse overwrite.
run(1, { source .. "/a.rb", "-o", dest })
assert(bytes(dest) == "top\000bytes\n")
local fifo_output = root .. "/fifo output"
command({ "/usr/bin/mkfifo", fifo_output })
run(1, { source .. "/a.rb", "-o", fifo_output })
assert(uv.fs_lstat(fifo_output).type == "fifo")
run(1, { source .. "/a.rb", "-o", source })
run(1, { source .. "/a.rb", "-o", source .. "/a.rb" })
assert(uv.fs_link(source .. "/a.rb", root .. "/hardlink output"))
run(1, { source .. "/a.rb", "-o", root .. "/hardlink output" })
for _, target in ipairs({ dest, root .. "/nonexistent target" }) do
  local link = root .. "/output link " .. #target
  assert(uv.fs_symlink(target, link))
  run(1, { source .. "/a.rb", "-o", link })
  assert(uv.fs_lstat(link).type == "link")
end
assert(uv.fs_symlink(root, root .. "/output ancestor link"))
run(1, { source .. "/a.rb", "-o", root .. "/output ancestor link/escaped.rb" })
run(1, { source .. "/a.rb", "-o", root .. "/output ancestor link/../escaped.rb" })
assert(not uv.fs_stat(root .. "/escaped.rb"))
run(1, { source .. "/a.rb", "-o", dest .. "/child.rb" })
-- Tree collisions, including an interior directory symlink, never follow links.
run(1, { source, "-o", root .. "/flat output" }, nil, nil, 2)
assert(uv.fs_symlink(root, root .. "/ruby output/nested symlink"))
assert(uv.fs_mkdir(root .. "/collision tree", 448))
assert(uv.fs_symlink(root, root .. "/collision tree/nested space"))
run(1, { "-R", source, "-o", root .. "/collision tree" }, nil, nil, 3)
assert(not uv.fs_stat(root .. "/b.rb"))
run(1, { "-R", source, "-o", source .. "/inside" }, nil, nil, 3)
run(1, { "-R", source, "-o", root }, nil, nil, 3)
assert(not uv.fs_stat(source .. "/inside"))
-- Creation is exclusive even if another writer wins after validation.
local race = root .. "/raced output"
run(1, { source .. "/a.rb", "-o", race }, { fs_open = function(path, flags, mode)
  if path == race then
    assert(flags == "wx", "output did not use exclusive creation")
    local fd = assert(uv_open(race, "wx", 384))
    assert(uv.fs_write(fd, "winner\n", 0) == 7)
    assert(uv.fs_close(fd))
  end
  return uv_open(path, flags, mode)
end })
assert(bytes(race) == "winner\n")
local parent_race = root .. "/raced parent"
local mkdir = uv.fs_mkdir
run(1, { source .. "/a.rb", "-o", parent_race .. "/file" }, { fs_mkdir = function(path, mode)
  if path == parent_race then
    assert(uv.fs_symlink(root, path))
    return nil, "EEXIST: injected directory race"
  end
  return mkdir(path, mode)
end })
assert(not uv.fs_stat(root .. "/file"), "followed raced directory symlink")
local short = root .. "/short output"
run(1, { source .. "/a.rb", "-o", short }, { fs_write = function() return 0 end })
assert(not uv.fs_lstat(short), "partial output was left behind")
-- No-follow still skips explicit source symlinks and rejects linked ancestors.
local source_link = root .. "/output source link"
assert(uv.fs_symlink(source, source_link))
run(0, { "--no-follow-symlinks", source_link, "-o", root .. "/skipped output" }, nil, nil, 0)
assert(not uv.fs_lstat(root .. "/skipped output"))
run(1, { "--no-follow-symlinks", source_link .. "/a.rb", "-o", root .. "/unsafe output" })
-- Normalization must not hide a symlink whose target shares its parent.
assert(uv.fs_symlink("nested space", source .. "/relative source link"))
local hidden_link_output = root .. "/hidden source link output"
run(1, { "--no-follow-symlinks", source .. "/relative source link/../a.rb", "-o", hidden_link_output })
assert(not uv.fs_lstat(hidden_link_output), "normalized away a forbidden source symlink")
assert(uv.fs_unlink(source .. "/relative source link"))
run(0, { source_link .. "/a.rb", "-o", root .. "/followed output" })
local empty_file = root .. "/empty file"
put(empty_file, "")
run(0, { empty_file, "-o", root .. "/empty file output" })
assert(bytes(root .. "/empty file output") == "")
local linked_tree = root .. "/tree with linked directory"
assert(uv.fs_mkdir(linked_tree, 448))
assert(uv.fs_symlink(source, linked_tree .. "/linked"))
run(1, { "-R", linked_tree, "-o", source .. "/unsafe descendant" }, nil, nil, 3)
assert(not uv.fs_stat(source .. "/unsafe descendant"))
run(0, { "--rb-only", "--no-follow-symlinks", "-R", linked_tree, "-o", root .. "/skipped tree" }, nil, nil, 0)
assert(uv.fs_stat(root .. "/skipped tree").type == "directory")
assert(not uv.fs_lstat(root .. "/skipped tree/linked"))
assert(uv.fs_symlink(linked_tree, linked_tree .. "/cycle"))
run(1, { "-R", linked_tree, "-o", root .. "/cycle output" })
assert(not uv.fs_stat(root .. "/cycle output"))
local odd_output = root .. "/output\r\nfile"
output = run(0, { unusual, "-o", odd_output })
assert(output:find("output\\r\\nfile: ok", 1, true))
-- Invocation mistakes are concise stderr only and perform no file processing.
for _, args in ipairs({
  { "-o" }, { "-o", "" }, { "-o", "--rb-only", source },
  { "-o", root .. "/never created" },
  { "-o", root .. "/never created", source, text },
  { source, "-o", dest, "-o", root .. "/never created" },
  { source, "-o", dest, "-R" },
}) do
  run(1, args, nil, nil, 0, 1)
end
assert(not uv.fs_stat(root .. "/never created"))
for path, snapshot in pairs(snapshots) do
  assert(uv.fs_stat(path).ino == snapshot.ino, "output mode replaced source: " .. path)
  assert(bytes(path) == snapshot.data, "output mode changed source bytes: " .. path)
  assert(metadata(path) == snapshot.metadata, "output mode changed source metadata: " .. path)
end
original_cmd("qa!")
