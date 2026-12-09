/**
 * Filters volatile and secret environment variables before invoking xcodebuild
 * so consecutive builds reuse DerivedData build plans cleanly.
 */
const VOLATILE_NAMES = new Set([
  "_",
  "AI_AGENT",
  "COLUMNS",
  "LINES",
  "OLDPWD",
  "PWD",
  "SHLVL",
  "WINDOWID",
  "XPC_SERVICE_NAME",
  "__CFBundleIdentifier",
]);

const VOLATILE_PREFIXES = [
  "ANTHROPIC_",
  "Apple_PubSub",
  "BUN_",
  "CLAUDE",
  "CODEX_",
  "CURSOR_",
  "DIRENV_",
  "GEMINI_",
  "GHOSTTY_",
  "ITERM_",
  "KITTY_",
  "npm_",
  "SSH_",
  "TERM_PROGRAM",
  "TERM_SESSION",
  "TMUX",
  "VSCODE_",
  "WARP_",
];

const SECRET_PATTERN = /(TOKEN|SECRET|PASSWORD|_KEY)$/;

export const xcodebuildEnv = (
  extra: Record<string, string> = {},
  baseEnv: Record<string, string | undefined> = process.env,
): Record<string, string> => {
  const env: Record<string, string> = {};
  for (const [name, value] of Object.entries(baseEnv)) {
    if (
      value === undefined ||
      VOLATILE_NAMES.has(name) ||
      VOLATILE_PREFIXES.some((prefix) => name.startsWith(prefix)) ||
      SECRET_PATTERN.test(name)
    ) {
      continue;
    }
    env[name] = value;
  }
  return { ...env, ...extra };
};
