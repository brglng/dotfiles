#!/usr/bin/env node
// Diagnostic usage: pi2-launch.mjs --list-extensions-json [Pi trust flags]
// An optional leading --pi2-launch=<JSON> also applies the configured exclusions.
import { spawn } from "node:child_process";
import { accessSync, constants, existsSync, realpathSync, statSync } from "node:fs";
import { constants as osConstants, homedir } from "node:os";
import { basename, delimiter, dirname, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const privateArg = "--pi2-launch=";
const sdkPackage = "@earendil-works/pi-coding-agent";
const sdkEntry = join(sdkPackage, "dist/index.js");

function findExecutable(bin) {
  const candidates = bin.includes("/") ? [resolve(bin)] :
    (process.env.PATH ?? "/usr/bin:/bin").split(delimiter).map(dir => resolve(dir, bin));
  for (const file of candidates) {
    try {
      accessSync(file, constants.X_OK);
      if (statSync(file).isFile()) return file;
    } catch {
      // Try the next PATH entry.
    }
  }
  throw new Error(`Pi executable not found: ${bin}`);
}

function findSdk(executable) {
  if (process.env.PI2_SDK_ENTRY) return resolve(process.env.PI2_SDK_ENTRY);

  // Resolve the CLI symlink first so Homebrew and npm use the SDK beside
  // that installation, not a potentially different package on a global path.
  for (let dir = dirname(realpathSync(executable)); ; dir = dirname(dir)) {
    const candidates = [
      join(dir, "libexec/lib/node_modules", sdkEntry),
      join(dir, "node_modules", sdkEntry),
      join(dir, "lib/node_modules", sdkEntry),
    ];
    if (`${basename(dirname(dir))}/${basename(dir)}` === sdkPackage) {
      candidates.unshift(join(dir, "dist/index.js"));
    }
    const entry = candidates.find(existsSync);
    if (entry) return entry;
    if (dirname(dir) === dir) break;
  }
  throw new Error(`Cannot find the Pi SDK for ${executable}; set PI2_SDK_ENTRY to its dist/index.js`);
}

async function resolveExtensions(executable, args, exclude) {
  const {
    DefaultPackageManager, SettingsManager, ProjectTrustStore,
    CONFIG_DIR_NAME, hasTrustRequiringProjectResources, getAgentDir, parseArgs,
  } = await import(pathToFileURL(findSdk(executable)).href);

  // The caller doesn't set extension flags; pi2's injected flags still pass through.
  const { projectTrustOverride, noMcp } = parseArgs(args);

  const cwd = process.cwd();
  const agentDir = getAgentDir();
  let settingsManager = SettingsManager.create(cwd, agentDir, { projectTrusted: false });
  // Match Pi's noninteractive trust defaults without loading any extension
  // code or running project_trust hooks in this preliminary pass.
  const projectTrusted = projectTrustOverride ?? new ProjectTrustStore(agentDir).get(cwd) ??
    (!hasTrustRequiringProjectResources(cwd) || settingsManager.getDefaultProjectTrust() === "always");
  if (projectTrusted) settingsManager = SettingsManager.create(cwd, agentDir, { projectTrusted });

  const manager = new DefaultPackageManager({
    cwd,
    agentDir,
    settingsManager,
    builtinExtensions: ["mcp", "llama.cpp", "codemode", "tool-search"],
    commandOutput: "capture",
  });
  // Missing packages are skipped here, not installed or selected for replay.
  // The real Pi still handles package setup for its other resource types.
  const { extensions } = await manager.resolve(async () => "skip");

  const exact = new Set(exclude);
  const paths = new Set();
  for (const value of exclude) {
    const path = value.startsWith("~/") ? join(homedir(), value.slice(2)) : value;
    paths.add(resolve(agentDir, path));
    paths.add(resolve(cwd, path));
    paths.add(resolve(cwd, CONFIG_DIR_NAME, path));
  }

  const seen = new Set();
  return extensions.filter(({ path, enabled, metadata }) => {
    const excludedPackage = metadata.origin === "package" && exact.has(metadata.source);
    if (!enabled || seen.has(path) || exact.has(path) || excludedPackage || paths.has(path) ||
      (noMcp && path === "builtin:mcp")) return false;
    seen.add(path);
    return true;
  });
}

async function runPi(executable, args, env) {
  if (typeof process.execve === "function") {
    process.execve(executable, [executable, ...args], env);
    return;
  }

  const child = spawn(executable, args, { stdio: "inherit", env });
  const handlers = new Map();
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP", "SIGQUIT"]) {
    const forward = () => child.kill(signal);
    handlers.set(signal, forward);
    process.on(signal, forward);
  }
  const [code, signal] = await new Promise((done, fail) => {
    child.once("error", fail);
    child.once("exit", (...result) => done(result));
  }).finally(() => {
    for (const [signal, forward] of handlers) process.off(signal, forward);
  });
  if (signal) {
    process.exitCode = 128 + osConstants.signals[signal];
    process.kill(process.pid, signal);
  } else {
    process.exitCode = code;
  }
}

async function main(args) {
  const configured = args[0]?.startsWith(privateArg);
  const { bin, exclude } = configured
    ? JSON.parse(args.shift().slice(privateArg.length))
    : { bin: "pi", exclude: [] };
  const list = args[0] === "--list-extensions-json";
  if (list) args.shift();
  // pi2's bare --version/health probes lack the private arg, so they (and
  // other bare invocations) use pi from PATH, even with a custom RPC bin.
  const executable = findExecutable(bin);
  const env = configured && !list ? { ...process.env, PI_PERMISSION_GROUPS_PI2_PICKER: "1" } : process.env;
  if (!list && (!configured || exclude.length === 0)) return runPi(executable, args, env);

  const extensions = await resolveExtensions(executable, args, exclude);
  if (list) {
    console.log(JSON.stringify(extensions.map(({ path, metadata }) => ({ path, metadata }))));
    return;
  }
  // Replayed paths become explicit CLI extensions, fixed to the child process's
  // launch cwd. Pi-internal cwd changes (including /reload) don't rerun discovery.
  return runPi(executable, ["--no-extensions", ...extensions.flatMap(({ path }) => ["-e", path]), ...args], env);
}

try {
  await main(process.argv.slice(2));
} catch (error) {
  console.error(`pi2-launch: ${error.message}`);
  process.exitCode = 1;
}
