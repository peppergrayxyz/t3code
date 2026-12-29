// Stands in for Vite+'s native binding, which has no FreeBSD build. build.sh installs it as
// @voidzero-dev/vite-plus-freebsd-<arch>. It covers `vp build` and `vp pack`, not `vp run`.
const { spawnSync } = require("node:child_process");
const { existsSync } = require("node:fs");
const { dirname, join } = require("node:path");

exports.ensureBlockingStdio = () => {};
exports.shouldPrintVitePlusHeader = () => false;

exports.findMonorepoRoot = (cwd) => {
  for (let dir = cwd; ; dir = dirname(dir)) {
    if (existsSync(join(dir, "pnpm-workspace.yaml"))) return dir;
    if (dir === dirname(dir)) return null;
  }
};

// null makes Vite+ load the config file instead of reading it statically.
exports.readLiteralConfig = () => null;

exports.run = async ({ args: [command, ...args], nodeExecPath, pack, vite }) => {
  const resolvers = { build: vite, pack };
  if (!Object.hasOwn(resolvers, command)) {
    throw new Error(`"vp ${command}" is not available on FreeBSD.`);
  }
  const { binPath, envs } = await resolvers[command](null, { cwd: process.cwd(), args });
  const { error, signal, status } = spawnSync(
    nodeExecPath,
    [binPath, ...(command === "build" ? [command] : []), ...args],
    { env: { ...process.env, ...envs }, stdio: "inherit" },
  );
  if (error) throw error;
  if (signal) throw new Error(`"vp ${command}" was stopped by ${signal}.`);
  return { exitCode: status };
};
