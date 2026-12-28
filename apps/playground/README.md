# Voltaire Playground

From the repository root, run `pnpm install --frozen-lockfile` and
`pnpm --filter @tevm/playground dev`. Select an example and press **Run**.
The bytecode disassembler should report a valid EVM program.

The dev, build and build:docs scripts generate `public/voltaire.d.ts` from the
workspace library before Vite starts. Monaco loads this file relative to the
configured base URL. After changing library exports, restart the dev server or
run `pnpm --filter @tevm/playground build:editor-types` and reload the page.
The generated file stays out of version control.

Run `pnpm --filter @tevm/playground test:run` to check editor startup, runtime
module names and sample imports. For a deployment, run
`pnpm --filter @tevm/playground build` and serve the resulting
`apps/playground/dist` directory. Verify that the browser requests one
`voltaire.d.ts` file successfully and that the example still runs.
