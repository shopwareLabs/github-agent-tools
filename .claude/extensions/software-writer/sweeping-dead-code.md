## Named-value assignments

- `project.stacks` =
  - `bash` — `plugins/**/*.sh`, `.github/scripts/**/*.sh`, `plugin-tests/**/*.{bats,bash,sh}`
  - `typescript` — `plugins/github-mcp/pi/*.ts`, `plugin-tests/github-mcp/pi/*.ts`; executed directly by Node ≥22.19 type stripping, no build step (`tsconfig.json`: `erasableSyntaxOnly`, `allowImportingTsExtensions`; relative imports keep the `.ts` extension)
- `sweep.exclude` =
  - `plugins/github-mcp/shared/mcpserver_core.sh` — vendored from `shopwareLabs/bash-mcp-sdk` and overwritten by `.github/scripts/vendor-mcp-sdk.sh`
- `sweep.entry_points` =
  - `plugins/github-mcp/pi/index.ts` — package entry declared in root `package.json` `pi.extensions`
  - `plugins/github-mcp/hooks/scripts/check-gh-tools.sh` — hook script invoked from `plugins/github-mcp/hooks/hooks.json` and `pi/index.ts`
