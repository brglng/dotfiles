--- Decrypt files by reading through Neovim (which has transparent decryption
--- permission from the encryption software), writing the decrypted bytes to
--- a temp file, then atomically replacing the original.
---
--- Usage:
---   nvim --headless -l decrypt_files.lua [item ...] [-R dir ...] ...
---
--- Arguments:
---   file        Process this single file.
---   dir         Process only top-level files in this directory (non-recursive).
---   -R dir      Process all files in this directory recursively.
---   -o DEST     Write one source to DEST without changing the source. A file
---               uses DEST as its exact filename; a directory maps its contents
---               beneath DEST, preserving empty directories (with the same
---               -R semantics). Never overwrites.
---   --rb-only   Select only regular files whose names end in .rb.
---   --files-from LIST  Process each path in LIST (NUL-separated, e.g. from
---               find -print0) as a file argument.
---   --no-follow-symlinks  Skip links (including path ancestors); fail on I/O
---                         errors; preserve/verify macOS ownership, mode, ACLs,
---                         and xattrs in private staging, no overwrite fallback.
--- These opt-in flags apply to all targets; existing defaults are unchanged.
---
--- SIGINT stops processing between files (the current file finishes its
--- replacement), prints "[decrypt] interrupted", and exits 130. A second
--- SIGINT exits immediately.
---
--- The -R flag applies only to the next argument.  Each directory that
--- needs recursion must have its own -R prefix.  File arguments are always
--- processed as-is regardless of whether -R precedes them.
---
--- Examples:
---   nvim -l decrypt_files.lua scripts/util.sh
---   nvim -l decrypt_files.lua -R scripts pi
---   nvim -l decrypt_files.lua file1 -R dir1 dir2 -R dir3
---
--- Decrypted content is read and written inside Neovim via libuv (vim.uv).
--- The opt-in no-follow mode requires macOS metadata tools: cp -p stages a
--- metadata-preserving copy, then Neovim replaces its bytes. Subprocesses are
--- never used to obtain or write the decrypted content.

local uv = vim.uv or vim.loop
local bit = require("bit")

local TMP_SUFFIX = ".decrypt_tmp"
local rb_only = false
local no_follow = false
local destination
local collection_errors = {}
local source_directories, collecting = {}, {}
local directories = {}

-- Signal callbacks run only when the libuv loop is pumped, so the synchronous
-- work below polls at safe points (between files and directories). Pump with
-- uv.run, not vim.wait: the latter runs Nvim's own handler, which treats
-- SIGINT as deadly and exits at once. Exit with os.exit for the same reason.
local interrupted_code
-- SIGTERM is left to Nvim, whose own handler cannot be overridden from Lua.
for name, code in pairs({ sigint = 130 }) do
  local handle = uv.new_signal()
  handle:start(name, function()
    if interrupted_code then
      os.exit(code)
    end
    interrupted_code = code
  end)
end

local function interrupted()
  uv.run("nowait")
  return interrupted_code ~= nil
end

local function stop_if_interrupted()
  if not interrupted() then
    return false
  end
  io.write("[decrypt] interrupted\n")
  io.stdout:flush()
  os.exit(interrupted_code)
end

local function one_line(value)
  return (tostring(value):gsub("\r", "\\r"):gsub("\n", "\\n"))
end

local function report(path, err)
  io.write("[decrypt] ", one_line(path), err and (": " .. one_line(err)) or ": ok", "\n")
end

local function selected(path)
  return not rb_only or path:sub(-3) == ".rb"
end

-- Check ancestors too: lstat of just the leaf would miss a directory symlink.
-- Like the wrapper's restore check, this is not protection against hostile
-- concurrent filesystem mutation between checking and opening/renaming.
local function unlinked_path(path)
  -- Preserve the supplied spelling: normalization could hide a link before '..'.
  local absolute = path:sub(1, 1) == "/" and path or (uv.cwd() .. "/" .. path)
  local current = ""
  for part in absolute:gmatch("[^/]+") do
    current = current .. "/" .. part
    local stat, err = uv.fs_lstat(current)
    if not stat then
      return false, err
    end
    if stat.type == "link" then
      return false, "symlink: " .. current
    end
  end
  return true
end

--- Collect regular files from a directory, optionally recursing into subdirs.
--- @param dir string
--- @param recursive boolean
--- @param acc string[]?
--- @return string[]
local function collect_files(dir, recursive, acc)
  acc = acc or {}
  if interrupted() then
    return acc
  end
  if no_follow then
    local safe, err = unlinked_path(dir)
    if not safe then
      collection_errors[#collection_errors + 1] = dir .. ": " .. (err or "unsafe path")
      return acc
    end
  end
  local resolved
  if destination then
    local err
    resolved, err = uv.fs_realpath(dir)
    if not resolved or collecting[resolved] then
      collection_errors[#collection_errors + 1] = dir .. ": " .. (err or "directory cycle")
      return acc
    end
    source_directories[resolved], collecting[resolved] = true, true
    directories[#directories + 1] = dir
  end
  local handle, err = uv.fs_scandir(dir)
  if not handle then
    if no_follow or destination then
      collection_errors[#collection_errors + 1] = dir .. ": " .. (err or "scandir failed")
    end
    if resolved then collecting[resolved] = nil end
    return acc
  end
  while true do
    local name, ftype = uv.fs_scandir_next(handle)
    if not name then
      break
    end
    local path = dir .. "/" .. name
    if ftype == "directory" then
      if recursive then
        collect_files(path, true, acc)
      end
    elseif ftype == "file" and selected(path) then
      acc[#acc + 1] = path
    elseif ftype == "link" and not no_follow then
      -- Resolve symlink target; collect if it points to a regular file,
      -- or recurse if it points to a directory (when recursive).
      local stat = uv.fs_stat(path)
      if stat and stat.type == "file" and selected(path) then
        acc[#acc + 1] = path
      elseif stat and stat.type == "directory" and recursive then
        collect_files(path, true, acc)
      end
    end
  end
  if resolved then collecting[resolved] = nil end
  return acc
end

--- Read entire file as binary string.
--- @param path string
--- @return string? data, string? err
local function read_file(path)
  local fd, err = uv.fs_open(path, "r", 438) -- 0o666
  if not fd then
    return nil, err
  end
  local stat, serr = uv.fs_fstat(fd)
  if not stat then
    uv.fs_close(fd)
    return nil, serr
  end
  local data, derr = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if not data then
    return nil, derr
  end
  return data
end

--- Write binary data to a file, preserving the given mode.
--- @param path string
--- @param data string
--- @param mode integer?
--- @return boolean ok, string? err
local function write_file(path, data, mode)
  local fd, err = uv.fs_open(path, "w", mode or 438)
  if not fd then
    return false, err
  end
  local ok, werr = uv.fs_write(fd, data, 0)
  uv.fs_close(fd)
  if not ok then
    return false, werr
  end
  return true
end

-- Use argv, not a shell: filenames may contain spaces or shell metacharacters.
-- uv.spawn + uv.run (not vim.fn.system) keeps Nvim's own SIGINT handler from
-- running mid-file: it treats SIGINT as deadly and can hang while exiting.
local function metadata_command(argv)
  local stdout, stderr = uv.new_pipe(false), uv.new_pipe(false)
  local output, errors = {}, {}
  local exit_code
  local handle, spawn_err = uv.spawn(argv[1], {
    args = { unpack(argv, 2) },
    stdio = { nil, stdout, stderr },
  }, function(code)
    exit_code = code
  end)
  if not handle then
    stdout:close()
    stderr:close()
    return nil, "metadata command failed: " .. argv[1] .. ": " .. tostring(spawn_err)
  end
  local open = 2
  local function reader(pipe, acc)
    pipe:read_start(function(_, data)
      if data then
        acc[#acc + 1] = data
      else
        pipe:read_stop()
        open = open - 1
      end
    end)
  end
  reader(stdout, output)
  reader(stderr, errors)
  while exit_code == nil or open > 0 do
    uv.run("once")
  end
  handle:close()
  stdout:close()
  stderr:close()
  if exit_code ~= 0 then
    return nil, "metadata command failed: " .. argv[1] .. ": " .. table.concat(errors) .. table.concat(output)
  end
  return table.concat(output)
end

-- cp -p can silently fail to preserve uid/gid; verify them independently.
-- ls's filename-bearing first line is excluded, leaving only the ordered ACL.
local function metadata_signature(path)
  if uv.os_uname().sysname ~= "Darwin" then
    return nil, "metadata-preserving no-follow mode requires macOS"
  end
  local stat, err = uv.fs_lstat(path)
  if not stat or stat.type ~= "file" then
    return nil, err or "not a regular file"
  end
  local acl, aerr = metadata_command({ "/bin/ls", "-lde", path })
  if not acl then
    return nil, aerr
  end
  acl = acl:match("^[^\n]*\n(.*)$")
  if not acl then
    return nil, "could not inspect ACL: " .. path
  end
  local attrs, xerr = metadata_command({ "/usr/bin/xattr", "-lx", path })
  if not attrs then
    return nil, xerr
  end
  return table.concat({ tostring(stat.uid), tostring(stat.gid), tostring(stat.mode), acl, attrs }, "\n")
end

--- Process a single file: read (decrypt) -> write temp -> rename over original.
--- @param file string
--- @return boolean ok, string? err
local function process_file(file)
  local original_metadata, original_stat
  if no_follow then
    file = vim.fn.fnamemodify(file, ":p")
    local safe, err = unlinked_path(file)
    original_stat = uv.fs_lstat(file)
    if not safe or not original_stat or original_stat.type ~= "file" then
      return false, err or "not a regular file"
    end
    original_metadata, err = metadata_signature(file)
    if not original_metadata then
      return false, err
    end
  end
  -- 1. Read original file; Neovim process triggers transparent decryption.
  local data, rerr = read_file(file)
  if not data then
    return false, "read: " .. (rerr or "unknown")
  end

  -- Preserve original file mode for the replacement.
  local stat = uv.fs_stat(file)
  local mode = stat and stat.mode or 438

  -- 2. Write decrypted bytes to a temp file in the same directory
  --    (same filesystem => fs_rename is atomic).
  local tmp = file .. TMP_SUFFIX
  if no_follow then
    -- A private 0700 directory protects the destination of cp -p. It copies
    -- metadata (and initially raw bytes), NOT decrypted content. Neovim alone
    -- then truncates/writes the staged file through its decryption permission.
    local temp_dir, terr = uv.fs_mkdtemp(file .. TMP_SUFFIX .. ".XXXXXX")
    if not temp_dir then
      return false, "temp create: " .. (terr or "unknown")
    end
    tmp = temp_dir .. "/replacement"
    local function discard(err)
      uv.fs_unlink(tmp)
      uv.fs_rmdir(temp_dir)
      return false, err
    end
    -- mkdtemp's 0700 mode alone does not exclude inherited macOS ACL grants.
    -- Strip directory ACLs before putting any content in this staging area.
    local private, private_err = metadata_command({ "/bin/chmod", "-N", temp_dir })
    if not private then
      return discard(private_err)
    end
    local copied, cerr = metadata_command({ "/bin/cp", "-p", file, tmp })
    if not copied then
      return discard(cerr)
    end
    -- Allow staging even for read-only files, restoring mode before verifying.
    local writable, merr = uv.fs_chmod(tmp, bit.bor(mode, 128)) -- owner write
    if not writable then
      return discard(merr)
    end
    local fd, oerr = uv.fs_open(tmp, "w", mode)
    if not fd then
      return discard(oerr)
    end
    local written, werr = uv.fs_write(fd, data, 0)
    local chmod_ok, ferr = uv.fs_fchmod(fd, mode)
    local close_ok, close_err = uv.fs_close(fd)
    if written ~= #data or not chmod_ok or not close_ok then
      return discard(werr or ferr or close_err or "short write")
    end
    local staged_metadata, serr = metadata_signature(tmp)
    if staged_metadata ~= original_metadata then
      return discard(serr or "staged ownership/mode/ACL/xattrs differ from original")
    end
    local safe, perr = unlinked_path(file)
    local current = uv.fs_lstat(file)
    local current_metadata = metadata_signature(file)
    if not safe or not current or current.dev ~= original_stat.dev or current.ino ~= original_stat.ino
      or current_metadata ~= original_metadata then
      return discard(perr or "source changed before replacement")
    end
    local renamed, rerr = uv.fs_rename(tmp, file)
    if not renamed then
      return discard("rename: " .. (rerr or "unknown"))
    end
    local removed, derr = uv.fs_rmdir(temp_dir)
    if not removed then
      return false, "temp directory cleanup: " .. (derr or "unknown")
    end
    return true
  end
  local wok, werr = write_file(tmp, data, mode)
  if not wok then
    return false, "temp write: " .. (werr or "unknown")
  end

  -- 3. Atomically replace the original with the temp file.
  local rok, rerr2 = uv.fs_rename(tmp, file)
  if not rok then
    -- Fallback: overwrite the original directly, then clean up temp.
    local ok2, e2 = write_file(file, data, mode)
    uv.fs_unlink(tmp)
    if not ok2 then
      return false, "rename failed (" .. (rerr2 or "?") .. ") and overwrite also failed: " .. (e2 or "?")
    end
    return true
  end

  return true
end

-- Output mode deliberately does not copy ownership/ACLs from an unrelated
-- source. Bytes stay inside Neovim; exclusive creation prevents clobbering even
-- if a destination appears after validation. As with in-place mode, ancestor
-- checks do not protect against hostile concurrent directory replacement.
local function absolute_path(path)
  local absolute = vim.fn.simplify(vim.fn.fnamemodify(path, ":p")):gsub("/+$", "")
  return absolute ~= "" and absolute or "/"
end

local function output_directories(path, create)
  local current = ""
  for part in path:gmatch("[^/]+") do
    current = current .. "/" .. part
    local stat, err, code = uv.fs_lstat(current)
    if not stat and code == "ENOENT" and create then
      local made, merr = uv.fs_mkdir(current, 448) -- private 0700 directories
      stat, err = uv.fs_lstat(current)
      if not made and not stat then
        return false, merr
      end
    elseif not stat and code == "ENOENT" then
      return true -- normalized descendants of a missing directory cannot exist
    end
    if not stat then
      return false, err
    end
    if stat.type ~= "directory" then
      return false, "not a real directory: " .. current
    end
  end
  return true
end

-- Inspect the supplied spelling before normalizing away '..', so a symlink
-- hidden by a later '..' is rejected too. This is validation only, never mkdir.
local function destination_path(path)
  local raw = path:sub(1, 1) == "/" and path or (uv.cwd() .. "/" .. path)
  local current = ""
  for part in raw:gmatch("[^/]+") do
    current = current .. "/" .. part
    local stat, err, code = uv.fs_lstat(current)
    if stat and stat.type == "link" then
      return nil, "destination symlink: " .. current
    elseif not stat and code ~= "ENOENT" then
      return nil, err
    end
  end
  -- Canonicalize the nearest existing ancestor (including platform aliases)
  -- while retaining the missing suffix. No symlink component was accepted.
  local absolute = absolute_path(path)
  local existing, suffix = absolute, ""
  while true do
    local resolved, err, code = uv.fs_realpath(existing)
    if resolved then
      return resolved == "/" and suffix ~= "" and suffix or resolved .. suffix
    elseif code ~= "ENOENT" then
      return nil, err
    end
    suffix = "/" .. vim.fn.fnamemodify(existing, ":t") .. suffix
    existing = vim.fn.fnamemodify(existing, ":h")
  end
end

local function contains(parent, child)
  return parent == child or parent == "/" or child:sub(1, #parent + 1) == parent .. "/"
end

local function write_output(file, output)
  if no_follow then
    local safe, err = unlinked_path(file)
    if not safe then
      return false, err
    end
  end
  local stat, serr = uv.fs_stat(file)
  if not stat or stat.type ~= "file" then
    return false, serr or "not a regular file"
  end
  local data, rerr = read_file(file)
  if not data then
    return false, "read: " .. (rerr or "unknown")
  end
  local safe, derr = output_directories(vim.fn.fnamemodify(output, ":h"), true)
  if not safe then
    return false, derr
  end
  local fd, oerr = uv.fs_open(output, "wx", 384) -- O_EXCL, initially 0600
  if not fd then
    return false, "output create: " .. (oerr or "unknown")
  end
  local created = uv.fs_fstat(fd)
  local written, werr = uv.fs_write(fd, data, 0)
  local chmod_ok, merr = uv.fs_fchmod(fd, bit.band(stat.mode, 4095)) -- 07777, ignoring umask
  local closed, cerr = uv.fs_close(fd)
  if written ~= #data or not chmod_ok or not closed then
    local current = uv.fs_lstat(output)
    if created and current and current.dev == created.dev and current.ino == created.ino then
      uv.fs_unlink(output)
    end
    return false, werr or merr or cerr or "short write"
  end
  return true
end

local function fatal(message)
  io.stderr:write("[decrypt] ", one_line(message), "\n")
  vim.cmd("cquit 1")
end

-- ---------------------------------------------------------------------------
-- Argument parsing
-- ---------------------------------------------------------------------------

local argv = arg or {}
local targets = {} --- @type {path: string, recursive: boolean}[]
local pending_recursive = false

local i = 1
while i <= #argv do
  local a = argv[i]
  if a == "-o" then
    if destination then
      fatal("-o may only be specified once.")
      return
    end
    i = i + 1
    destination = argv[i]
    if not destination or destination == "" or destination:sub(1, 1) == "-" then
      fatal("-o requires a destination path.")
      return
    end
  elseif a == "--files-from" then
    i = i + 1
    local list = argv[i]
    if not list or list == "" then
      fatal("--files-from requires a list path.")
      return
    end
    local data, err = read_file(list)
    if not data then
      fatal("--files-from: " .. list .. ": " .. (err or "unreadable"))
      return
    end
    for path in data:gmatch("[^%z]+") do
      targets[#targets + 1] = { path = path, recursive = false }
    end
  elseif a == "--rb-only" then
    rb_only = true
  elseif a == "--no-follow-symlinks" then
    no_follow = true
  elseif a == "-R" or a == "--recursive" then
    pending_recursive = true
  else
    targets[#targets + 1] = { path = a, recursive = pending_recursive }
    pending_recursive = false
  end
  i = i + 1
end

if pending_recursive then
  fatal("-R requires a following path.")
  return
end

if destination and #targets ~= 1 then
  fatal("-o requires exactly one source.")
  return
end

if destination then
  if no_follow then
    local source = targets[1].path
    local stat = uv.fs_lstat(source)
    -- Explicit symlink targets remain skipped; validate all other raw paths
    -- before simplification can discard a symlink-bearing ancestor.
    if not stat or stat.type ~= "link" then
      local safe, err = unlinked_path(source)
      if not safe then
        report(source, err)
        vim.cmd("cquit 1")
        return
      end
    end
  end
  targets[1].path = absolute_path(targets[1].path)
end

if #targets == 0 then
  vim.cmd("qa!")
  return
end

-- ---------------------------------------------------------------------------
-- Build file list from targets (deduplicated)
-- ---------------------------------------------------------------------------

local seen = {} --- @type table<string, boolean>
local files = {}

for _, t in ipairs(targets) do
  local stat, stat_err
  if no_follow then
    stat, stat_err = uv.fs_lstat(t.path)
  else
    stat, stat_err = uv.fs_stat(t.path)
  end
  local safe, safe_err = true, nil
  if no_follow and stat and stat.type ~= "link" then
    safe, safe_err = unlinked_path(t.path)
  end
  if not stat or not safe then
    collection_errors[#collection_errors + 1] = t.path .. ": " .. (safe_err or stat_err or "not found")
  elseif stat.type == "file" then
    if selected(t.path) and not seen[t.path] then
      seen[t.path] = true
      files[#files + 1] = t.path
    end
  elseif stat.type == "directory" then
    local collected = collect_files(t.path, t.recursive)
    for _, f in ipairs(collected) do
      if not seen[f] then
        seen[f] = true
        files[#files + 1] = f
      end
    end
  end
end

-- An interrupted traversal is incomplete; stop before reporting or writing.
if stop_if_interrupted() then
  return
end

if #collection_errors > 0 then
  for _, err in ipairs(collection_errors) do
    io.write("[decrypt] ", one_line(err), "\n")
  end
  vim.cmd("cquit 1")
  return
end

-- ---------------------------------------------------------------------------
-- Process files
-- ---------------------------------------------------------------------------

local source_directory, output_error
local outputs, directory_outputs = {}, {}
if destination then
  local checked, err = destination_path(destination)
  output_error = err
  destination = checked or absolute_path(destination)
  local source = targets[1].path
  local stat
  if no_follow then
    stat = uv.fs_lstat(source)
  else
    stat = uv.fs_stat(source)
  end
  source_directory = stat and stat.type == "directory"
  local parent = source_directory and destination or vim.fn.fnamemodify(destination, ":h")
  local safe, derr = output_directories(parent, false)
  if not safe then
    output_error = output_error or derr
  end
  if not (no_follow and stat and stat.type == "link") then
    local resolved, rerr = uv.fs_realpath(source)
    if not resolved then
      output_error = output_error or rerr or "cannot resolve source"
    elseif contains(resolved, destination) or (source_directory and contains(destination, resolved)) then
      output_error = "source and destination overlap: " .. source .. " -> " .. destination
    end
  end
  for directory in pairs(source_directories) do
    if contains(directory, destination) or contains(destination, directory) then
      output_error = "source and destination overlap: " .. directory .. " -> " .. destination
    end
  end
  local prefix = source == "/" and "/" or source .. "/"
  local function mapped(path)
    return path == source and destination or destination .. "/" .. path:sub(#prefix + 1)
  end
  -- Validate every selected directory/file before creating even the output
  -- root. Empty or fully filtered trees must obey the same safety checks.
  for _, directory in ipairs(directories) do
    local output = mapped(directory)
    directory_outputs[#directory_outputs + 1] = output
    local safe, derr = output_directories(output, false)
    if not safe then
      output_error = output_error or derr
    end
  end
  for _, file in ipairs(files) do
    local output = source_directory and mapped(file) or destination
    outputs[file] = output
    local safe, derr = output_directories(vim.fn.fnamemodify(output, ":h"), false)
    if not safe then
      output_error = output_error or derr
    end
    local existing, err, code = uv.fs_lstat(output)
    if existing or code ~= "ENOENT" then
      output_error = output_error or err or ("output already exists: " .. output)
    end
    local real_file = uv.fs_realpath(file)
    if real_file and contains(destination, real_file) then
      output_error = "source and destination overlap: " .. file .. " -> " .. destination
    end
  end
  -- A filtered single-file selection still validates its exact destination.
  if not source_directory and #files == 0 then
    local existing, err, code = uv.fs_lstat(destination)
    if existing or code ~= "ENOENT" then
      output_error = output_error or err or ("output already exists: " .. destination)
    end
  end
  if not output_error then
    for _, output in ipairs(directory_outputs) do
      local safe, err = output_directories(output, true)
      if not safe then
        output_error = err
        break
      end
    end
  end
end

if #files == 0 then
  if output_error then
    fatal(output_error)
  else
    vim.cmd("qa!")
  end
  return
end

local fail_count = 0

for _, file in ipairs(files) do
  local ok, err
  local label = file
  if destination then
    local output = outputs[file]
    label = file .. " -> " .. output
    if output_error then
      ok, err = false, output_error
    else
      ok, err = write_output(file, output)
    end
  else
    ok, err = process_file(file)
  end
  if ok then
    report(label)
  else
    fail_count = fail_count + 1
    report(label, err or "unknown")
  end
  if stop_if_interrupted() then
    return
  end
end

-- Exit with non-zero code if any file failed (useful in headless mode).
if fail_count > 0 then
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
