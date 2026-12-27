/**
 * Shared StrykerJS custom ignorer plugin for purely visual JSX attributes.
 *
 * Source of truth: rivendell-forge-docs/contracts/mfe/stryker-jsx-ignorer.mjs
 * Synced into frontend repos via `make gen-contracts` -> src/contracts/stryker-jsx-ignorer.mjs.
 *
 * Why this exists:
 * React + Tailwind CSS components contain dozens of static and conditional
 * styling strings (`className`, `style`, SVG geometry, visual placeholders).
 * Disabling the `StringLiteral` mutator globally would blind StrykerJS to
 * real behavioral strings (RBAC roles, HTTP methods, CSRF headers, API paths,
 * error codes). This ignorer suppresses mutants ONLY inside purely visual JSX
 * attributes while keeping all behavioral and accessibility props (`role`,
 * `aria-label`, `disabled`, `onClick`, `to`, `type`, etc.) fully mutated.
 */

export const IGNORED_JSX_ATTRIBUTES = new Set([
  "className",
  "style",
  "placeholder",
  "title",
  "autoComplete",
  "viewBox",
  "d",
  "fill",
  "stroke",
  "strokeWidth",
  "strokeLinecap",
  "strokeLinejoin",
  "aria-hidden",
  "data-testid",
]);

/**
 * StrykerJS AST ignorer predicate (`Ignorer.shouldIgnore`).
 * Returns a human-readable ignore reason string when the AST node is a purely
 * visual JSX attribute, or `undefined` to keep mutations active.
 *
 * @param {import('@babel/traverse').NodePath} path
 * @returns {string | undefined}
 */
export function shouldIgnoreJsxUiAttribute(path) {
  if (!path || typeof path.isJSXAttribute !== "function" || !path.isJSXAttribute()) {
    return undefined;
  }

  const nameNode = path.node?.name;
  if (!nameNode || nameNode.type !== "JSXIdentifier") {
    return undefined;
  }

  if (IGNORED_JSX_ATTRIBUTES.has(nameNode.name)) {
    return `Purely visual JSX attribute (${nameNode.name})`;
  }

  return undefined;
}

/**
 * StrykerJS value plugin export (`PluginKind.Ignore = "Ignore"`).
 * Zero runtime imports so this file stays self-contained across polyrepos.
 */
export const strykerPlugins = [
  {
    kind: "Ignore",
    name: "jsx-ui-attributes",
    value: {
      shouldIgnore: shouldIgnoreJsxUiAttribute,
    },
  },
];
