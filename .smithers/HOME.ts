/**
 * Multi-audience Smithers Cloud homepage declaration for evmts/voltaire
 * (https://smithers.sh/evmts/voltaire).
 *
 * Projected into `.smithers/home.json` by `//.smithers:home-write` and
 * schema-validated against `@smthrs/views` (`Home.read`) by `//.smithers:home-check`.
 *
 * Audiences:
 * - `maintainer`: Command Center (New branch, Triage/PRs, TODO Stack, Runs, Flows, Ops links)
 * - `contributor`: Contributor Workbench for contributors who hold a repository role
 *   (`contributors: "role"`), distinct from signed-out viewers
 * - `everyone`: Instant pre-clone Product Showcase and Public Coding Factory landing page
 *
 * Copy discipline: no HTML, no em dashes, no semicolons, and no `markdown` blocks
 * so the page paints immediately before cloning.
 */
export const home = {
  docs: "https://voltaire.tevm.sh/llms.txt",
  contributors: "role",
  sections: [
    {
      title: "Command Center",
      audience: "maintainer",
      blocks: [
        {
          type: "action",
          flow: "branch.new",
          title: "New branch",
          key: "b"
        },
        {
          type: "issues",
          title: "Triage and Pull Requests"
        },
        {
          type: "stack",
          title: "Public TODO Stack"
        },
        {
          type: "runs",
          title: "Recent Factory Runs"
        },
        {
          type: "flows",
          title: "Factory Flows"
        },
        {
          type: "links",
          title: "Maintainer Surfaces",
          links: [
            {
              label: "Factory Dashboard",
              url: "https://smithers.sh/evmts/voltaire/-/factory"
            },
            {
              label: "Fleet and Runners",
              url: "https://smithers.sh/evmts/voltaire/-/fleet"
            },
            {
              label: "Engineering Wiki",
              url: "https://smithers.sh/evmts/voltaire/-/wiki"
            },
            {
              label: "Cloud MCP Endpoint",
              url: "https://smithers.sh/evmts/voltaire/mcp"
            },
            {
              label: "GitHub Mirror and Releases",
              url: "https://github.com/evmts/voltaire/releases"
            }
          ]
        }
      ]
    },
    {
      title: "Contributor Workbench",
      audience: "contributor",
      blocks: [
        {
          type: "code",
          title: "Local Setup and Backpressure",
          language: "sh",
          code: "cd .smithers && bun install && cd ..\nscripts/smthrs ci //.smithers:factory-check //.smithers:wiki-check //.smithers:factory-test\nzig build && zig build test\npnpm --filter @tevm/voltaire run test:run\nnode scripts/audit-report.mjs"
        },
        {
          type: "cards",
          title: "How a Change Lands",
          cards: [
            {
              label: "BYOA MCP",
              title: "Connect Your Agent Over Cloud MCP",
              text: "Attach Claude Code, Codex, or Antigravity to smithers.sh/evmts/voltaire/mcp to read issues, draft TODOs, and inspect flows.",
              url: "https://smithers.sh/evmts/voltaire/mcp"
            },
            {
              label: "Trust Model",
              title: "Run Untrusted Checks Freely",
              text: "External contributors are encouraged to run CI and Uphill audits. Untrusted runs read build.smithers.sh cache but never write to it."
            },
            {
              label: "Backpressure",
              title: "Pass the Lighthouse Audit Report",
              text: "Every change is scored across Footprint, Zig and Rust Safety, TypeScript Quality, Architecture, and Factory Supply Chain."
            },
            {
              label: "Post-Merge",
              title: "Review and land changes",
              text: "An independent AI reviewer such as Fable can review a change before an authorized merge. Mirroring to GitHub automatically triggers npm releases, Mintlify docs, and playground deploys."
            }
          ]
        },
        {
          type: "stack",
          title: "Active TODO Stack"
        },
        {
          type: "links",
          title: "Where to Work",
          links: [
            {
              label: "Issues and Triage",
              url: "https://smithers.sh/evmts/voltaire/issues"
            },
            {
              label: "Pull Requests",
              url: "https://smithers.sh/evmts/voltaire/pulls"
            },
            {
              label: "Engineering Wiki",
              url: "https://smithers.sh/evmts/voltaire/-/wiki"
            },
            {
              label: "Mythical History",
              url: "https://github.com/evmts/voltaire/blob/main/.smithers/wiki/pages/mythical-history.md"
            },
            {
              label: "Documentation",
              url: "https://voltaire.tevm.sh"
            },
            {
              label: "Live Playground",
              url: "https://playground.tevm.sh"
            }
          ]
        },
        {
          type: "prompt",
          title: "Ask About Voltaire Internals",
          placeholder: "Ask about Zig FFI, constant-time crypto, ABI encoding, or an open TODO..."
        }
      ]
    },
    {
      audience: "everyone",
      blocks: [
        {
          type: "hero",
          title: "Voltaire",
          tagline: "Ethereum primitives and native cryptography in Zig 0.17.1, TypeScript, and C99 ABI. Foundation of the Tevm stack.",
          text: "Core Ethereum primitives (Address, Hash, U256, RLP, ABI, SSZ), audited native crypto (blst, c-kzg-4844, FIPS-204 ML-DSA, ML-KEM, LeanSphincs), 43 Lean 4 formal theorems, Pure TS, WASM, Bun FFI, and C99 ABI.",
          install: "npm install @tevm/voltaire",
          announcement: {
            label: "Zig 0.17.1 zero-Rust core, Bogotá/Hegotá PQ crypto, and 43 Lean 4 formal proofs",
            url: "https://voltaire.tevm.sh/spec-compliance"
          },
          actions: [
            {
              label: "Docs",
              url: "https://voltaire.tevm.sh"
            },
            {
              label: "Live Playground",
              url: "https://playground.tevm.sh"
            },
            {
              label: "Engineering Wiki",
              url: "https://smithers.sh/evmts/voltaire/-/wiki"
            }
          ]
        },
        {
          type: "code",
          file: "primitives.ts",
          language: "ts",
          code: "import { Address, Wei } from \"@tevm/voltaire\";\nimport { Abi } from \"@tevm/voltaire/Abi\";\nimport { Keccak256 } from \"@tevm/voltaire/Keccak256\";\n\nconst to = Address(\"0xd8da6bf26964af9d7eed9e03e53415d37aa96045\");\nAddress.toChecksummed(to); // \"0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045\"\n\nconst amount = Wei(1_000_000_000_000_000_000n);\nWei.toEther(amount); // \"1\"\n\nconst selector = Keccak256.selector(\"transfer(address,uint256)\");"
        },
        {
          type: "stats",
          stats: [
            {
              value: "MIT",
              label: "License"
            },
            {
              value: "Zig 0.17.1 + TS",
              label: "Zero-Rust default core"
            },
            {
              value: "43 theorems",
              label: "Lean 4 proofs with 0 sorry"
            },
            {
              value: "C99 + WASM",
              label: "FFI and tree-shakeable crypto"
            },
            {
              value: "Frontier to Bogotá",
              label: "Full hardfork and PQ parity"
            }
          ]
        },
        {
          type: "cards",
          title: "Packages and Bindings",
          cards: [
            {
              label: "TypeScript",
              title: "@tevm/voltaire",
              text: "Ethereum primitives, ABI, RLP, transactions, and cryptography for Pure TS, WASM, and Bun Native FFI.",
              url: "https://www.npmjs.com/package/@tevm/voltaire"
            },
            {
              label: "Zig",
              title: "@tevm/zig",
              text: "Core primitives, Keccak, secp256k1, BLS12-381, BN254, KZG, EVM precompiles, and C99 ABI.",
              url: "https://www.npmjs.com/package/@tevm/zig"
            },
            {
              label: "C · Rust · Go · Py · Swift",
              title: "C FFI Recipes",
              text: "Build libprimitives_c from Zig and call Voltaire from any language with a C FFI.",
              url: "https://github.com/evmts/voltaire/blob/main/docs/C_FFI_RECIPES.md"
            },
            {
              label: "Interactive",
              title: "Live Browser Playground",
              text: "Run Voltaire primitives, ABI encoding, and hashing directly in your browser.",
              url: "https://playground.tevm.sh"
            }
          ],
          more: {
            label: "Browse all packages",
            url: "https://smithers.sh/evmts/voltaire/tree/main/packages"
          }
        },
        {
          type: "cards",
          title: "Public Coding Factory",
          cards: [
            {
              label: "Wiki & Mythical",
              title: "Engineering Wiki",
              text: "Obsidian-compatible architecture wiki and clean from-scratch epic history verified on every change.",
              url: "https://smithers.sh/evmts/voltaire/-/wiki"
            },
            {
              label: "Backpressure",
              title: "Lighthouse Audit Scorecard",
              text: "Continuous 5-category audit covering WASM footprint, Zig and Rust safety, TypeScript quality, architecture, and supply chain.",
              url: "https://github.com/evmts/voltaire/blob/main/.smithers/wiki/pages/backpressure-and-audits.md"
            },
            {
              label: "Bring Your Own Agent",
              title: "Cloud MCP Server",
              text: "Connect Claude Code, Codex, or Antigravity to https://smithers.sh/evmts/voltaire/mcp with OAuth 2.1 PKCE.",
              url: "https://smithers.sh/evmts/voltaire/mcp"
            },
            {
              label: "Open Contributions",
              title: "Public Issues and TODOs",
              text: "Browse open issues, run untrusted checks against the read-only shared cache, and open focused changes.",
              url: "https://smithers.sh/evmts/voltaire/issues"
            }
          ]
        },
        {
          type: "cards",
          title: "Tevm Ecosystem",
          cards: [
            {
              label: "High-speed EVM",
              title: "Guillotine",
              text: "High-performance Zig 0.17.1 EVM with 3-tier execution, native JIT, Block-STM, L2, and multi-chain support.",
              url: "https://guillotine.tevm.sh"
            },
            {
              label: "Reference EVM",
              title: "Guillotine Mini",
              text: "Minimal, spec-first Zig reference EVM with compact WASM ABI and 243-theorem Lean 4 oracle.",
              url: "https://mini.tevm.sh"
            },
            {
              label: "Zig Node",
              title: "ZEVM",
              text: "Embeddable Zig Ethereum execution and light-client node built on Voltaire and Guillotine.",
              url: "https://zevm.sh"
            },
            {
              label: "TS Toolkit",
              title: "Tevm",
              text: "TypeScript Ethereum node and developer toolkit for Browser, Bun, Deno, and Node.js.",
              url: "https://tevm.sh"
            },
            {
              label: "Effect.ts",
              title: "tevm-effect",
              text: "Effect-native Tevm interface over ZEVM and Voltaire.",
              url: "https://github.com/evmts/tevm-effect"
            },
            {
              label: "Full-Stack",
              title: "Stax",
              text: "Local-first, agentic full-stack Ethereum framework, Simulator Studio, and trustless wallet browser.",
              url: "https://stack.tevm.sh"
            },
            {
              label: "Arcade",
              title: "Tevm Games",
              text: "Local-first browser arcade with Zig/WASM games and verifiable state channels on Base.",
              url: "https://games.tevm.sh"
            },
            {
              label: "Benchmarks",
              title: "EVM Client Benchmarks",
              text: "Cross-client Ethereum execution benchmarks and shared methodology.",
              url: "https://benchmarks.tevm.sh"
            }
          ]
        },
        {
          type: "releases",
          title: "Releases",
          releases: [
            {
              name: "@tevm/voltaire@0.6.1 · @tevm/zig@0.5.0",
              url: "https://github.com/evmts/voltaire/blob/main/packages/voltaire-ts/CHANGELOG.md",
              date: "2026-11-27",
              summary: "Native optionalDependencies with OIDC publishing, Zig 0.17.1 zero-Rust core, C99 primitives.h ABI, Osaka defaults, and Smithers Cloud public coding factory."
            },
            {
              name: "@tevm/voltaire@0.5.1 · @tevm/zig@0.4.0",
              url: "https://github.com/evmts/voltaire/blob/main/packages/voltaire-ts/CHANGELOG.md",
              date: "2026-11-27",
              summary: "Previous @tevm/voltaire and @tevm/zig release prior to native platform packages."
            },
            {
              name: "v0.2.27",
              url: "https://github.com/evmts/voltaire/releases/tag/v0.2.27",
              date: "2026-01-28",
              summary: "Previous tagged GitHub release."
            },
            {
              name: "v0.2.25",
              url: "https://github.com/evmts/voltaire/releases/tag/v0.2.25",
              date: "2026-01-28",
              summary: "Primitives and bindings updates."
            },
            {
              name: "v0.2.24",
              url: "https://github.com/evmts/voltaire/releases/tag/v0.2.24",
              date: "2026-01-28",
              summary: "Primitives and bindings updates."
            },
            {
              name: "v0.2.23",
              url: "https://github.com/evmts/voltaire/releases/tag/v0.2.23",
              date: "2026-01-28",
              summary: "Primitives and bindings updates."
            }
          ],
          more: {
            label: "All releases",
            url: "https://github.com/evmts/voltaire/releases"
          }
        },
        {
          type: "prompt",
          title: "Explore Voltaire",
          placeholder: "Ask about Ethereum primitives, cryptography, WASM, or how to contribute..."
        }
      ]
    }
  ]
} as const
