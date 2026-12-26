/**
 * Cross-MFE Tailwind CSS v4 Cascade Layer Protection.
 *
 * Source of truth: rivendell-forge-docs/contracts/mfe/mfe-css-layers.ts
 * Synced into frontend repos via `make gen-contracts` -> src/contracts/mfe-css-layers.ts.
 *
 * Why this exists:
 * When multiple independent Tailwind CSS v4 bundles (Host + federated Remotes)
 * are loaded into the same document, later stylesheets append unprefixed
 * utilities (`.w-full`, `.flex-col`, `.grid-cols-1`) inside `@layer utilities`
 * AFTER earlier stylesheets' responsive `@media (min-width: ...)` rules
 * (`.md:w-72`, `.md:flex-row`, `.lg:grid-cols-3`), which share identical
 * `(0,1,0)` specificity and get clobbered by document order.
 *
 * Hoisting responsive `@media` and `@media (hover: hover)` blocks out of
 * `@layer utilities` into an explicit ordered layer hierarchy guarantees
 * `utilities < bp-sm < bp-md < bp-lg < bp-xl < bp-2xl < bp-hover` regardless
 * of which MFE stylesheet loads first or last.
 */

const LAYER_ORDER_DECLARATION =
  "@layer properties,theme,base,components,utilities,bp-sm,bp-md,bp-lg,bp-xl,bp-2xl,bp-hover;";

const MEDIA_LAYER_PATTERNS: ReadonlyArray<{
  layer: string;
  regex: RegExp;
}> = [
  { layer: "bp-sm", regex: /^@media\s*\(\s*(?:min-width\s*:\s*40rem|width\s*>=\s*40rem)\s*\)\s*\{/ },
  { layer: "bp-md", regex: /^@media\s*\(\s*(?:min-width\s*:\s*48rem|width\s*>=\s*48rem)\s*\)\s*\{/ },
  { layer: "bp-lg", regex: /^@media\s*\(\s*(?:min-width\s*:\s*64rem|width\s*>=\s*64rem)\s*\)\s*\{/ },
  { layer: "bp-xl", regex: /^@media\s*\(\s*(?:min-width\s*:\s*80rem|width\s*>=\s*80rem)\s*\)\s*\{/ },
  { layer: "bp-2xl", regex: /^@media\s*\(\s*(?:min-width\s*:\s*96rem|width\s*>=\s*96rem)\s*\)\s*\{/ },
  { layer: "bp-hover", regex: /^@media\s*\(\s*hover\s*:\s*hover\s*\)\s*\{/ },
];

function findMatchingBrace(source: string, openBraceIdx: number): number {
  let depth = 0;
  let inString: string | null = null;
  for (let i = openBraceIdx; i < source.length; i++) {
    const ch = source[i];
    if (inString) {
      if (ch === "\\" && i + 1 < source.length) {
        i++;
      } else if (ch === inString) {
        inString = null;
      }
      continue;
    }
    if (ch === '"' || ch === "'") {
      inString = ch;
    } else if (ch === "/" && source[i + 1] === "*") {
      const end = source.indexOf("*/", i + 2);
      if (end === -1) return -1;
      i = end + 1;
    } else if (ch === "{") {
      depth++;
    } else if (ch === "}") {
      depth--;
      if (depth === 0) return i;
    }
  }
  return -1;
}

function matchMediaLayer(slice: string): { layer: string; openOffset: number } | null {
  for (const entry of MEDIA_LAYER_PATTERNS) {
    const match = entry.regex.exec(slice);
    if (match) {
      return { layer: entry.layer, openOffset: match[0].length - 1 };
    }
  }
  return null;
}

/**
 * Rewrites a compiled Tailwind CSS v4 stylesheet so responsive `@media` and
 * `@media (hover: hover)` rules inside `@layer utilities` are hoisted into
 * globally ordered CSS cascade layers (`bp-sm` .. `bp-hover`).
 */
export function hoistMfeBreakpointLayers(css: string): string {
  const utilitiesHeader = /@layer\s+utilities\s*\{/g;
  const match = utilitiesHeader.exec(css);
  if (!match) {
    return css;
  }

  const utilOpenIdx = match.index + match[0].length - 1;
  const utilCloseIdx = findMatchingBrace(css, utilOpenIdx);
  if (utilCloseIdx === -1) {
    return css;
  }

  const body = css.slice(utilOpenIdx + 1, utilCloseIdx);
  const hoisted: string[] = [];
  let kept = "";
  let cursor = 0;

  while (cursor < body.length) {
    const nextMedia = body.indexOf("@media", cursor);
    if (nextMedia === -1) {
      kept += body.slice(cursor);
      break;
    }

    kept += body.slice(cursor, nextMedia);
    const matched = matchMediaLayer(body.slice(nextMedia));
    if (!matched) {
      kept += "@media";
      cursor = nextMedia + 6;
      continue;
    }

    const blockOpenIdx = nextMedia + matched.openOffset;
    const blockCloseIdx = findMatchingBrace(body, blockOpenIdx);
    if (blockCloseIdx === -1) {
      kept += body.slice(nextMedia);
      break;
    }

    const fullMediaBlock = body.slice(nextMedia, blockCloseIdx + 1);
    hoisted.push(`@layer ${matched.layer}{${fullMediaBlock}}`);
    cursor = blockCloseIdx + 1;
  }

  if (hoisted.length === 0) {
    return css;
  }

  const prefix = css.includes(LAYER_ORDER_DECLARATION)
    ? ""
    : LAYER_ORDER_DECLARATION;

  return (
    prefix +
    css.slice(0, utilOpenIdx + 1) +
    kept +
    css.slice(utilCloseIdx) +
    hoisted.join("")
  );
}

/**
 * Minimal Vite plugin (build-time `generateBundle`) that applies
 * `hoistMfeBreakpointLayers` to every emitted CSS asset.
 */
export function mfeCssLayersPlugin() {
  return {
    name: "rivendell-mfe-css-layers",
    enforce: "post" as const,
    generateBundle(
      _options: unknown,
      bundle: Record<string, { type: string; source?: string | Uint8Array }>,
    ) {
      for (const [fileName, chunk] of Object.entries(bundle)) {
        if (
          fileName.endsWith(".css") &&
          chunk.type === "asset" &&
          typeof chunk.source === "string"
        ) {
          chunk.source = hoistMfeBreakpointLayers(chunk.source);
        }
      }
    },
  };
}
