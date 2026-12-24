/* eslint-disable @typescript-eslint/no-empty-object-type */
/**
 * Canonical Rivendell Forge Shell SDK v1 TypeScript Declarations.
 *
 * Source of truth: rivendell-forge-docs/contracts/mfe/forge-shell-v1.d.ts
 * Synced into frontend repos via `make gen-contracts` -> src/contracts/forge-shell-v1.d.ts.
 */

declare module "forge_shell/auth" {
  export type Role = "steward" | "master_smith" | "smith" | "patron";
  export type IdentityStatus = "active" | "deactivated";

  export interface AuthUser {
    id: string;
    email: string;
    display_name: string;
    roles: Role[];
    status: IdentityStatus;
    created_at: string;
    updated_at: string;
  }

  export interface AuthContextValue {
    user: AuthUser | null;
    isLoading: boolean;
    login: (email: string, password: string) => Promise<void>;
    logout: () => Promise<void>;
    hasRole: (role: Role) => boolean;
    isSteward: boolean;
    isWorker: boolean;
    canManageProfiles: boolean;
  }

  export function useAuth(): AuthContextValue;
}

declare module "forge_shell/toast" {
  export type ToastTone = "success" | "error" | "info";

  export interface ToastContextValue {
    pushToast: (tone: ToastTone, title: string, description?: string) => void;
  }

  export function useToast(): ToastContextValue;
}

declare module "forge_shell/api" {
  import type { Client, ClientOptions, Middleware } from "openapi-fetch";

  export interface ApiErrorInfo {
    code: string;
    message: string;
    requestId?: string;
  }

  export function getApiOrigin(): string;
  export function getAuthMiddleware(): Middleware;
  export function createAuthenticatedClient<Paths extends object>(
    options?: Omit<ClientOptions, "baseUrl">,
  ): Client<Paths>;
  export function extractApiError(
    error: unknown,
    fallback?: string,
  ): ApiErrorInfo;
}

declare module "forge_shell/ui" {
  import type { ReactNode } from "react";
  import type { IdentityStatus, Role } from "forge_shell/auth";

  export const ALL_ROLES: Role[];

  export interface ModalShellProps {
    ariaLabel: string;
    title: string;
    subtitle?: string;
    variant?: "default" | "danger";
    onClose: () => void;
    children: ReactNode;
  }

  export function ModalShell(props: ModalShellProps): ReactNode;

  export interface DrawerShellProps {
    ariaLabel: string;
    title: string;
    titleAdornment?: ReactNode;
    subtitle?: string;
    onClose: () => void;
    children: ReactNode;
  }

  export function DrawerShell(props: DrawerShellProps): ReactNode;

  export function RoleBadge(props: { role: Role }): ReactNode;
  export function StatusBadge(props: {
    status: IdentityStatus | boolean;
  }): ReactNode;
}

/**
 * Framework-agnostic imperative bridge for WebAssembly (Rust/Leptos/Yew, Go/WASM)
 * and non-React microfrontend remotes. Contains zero React dependencies.
 */
declare module "forge_shell/bridge" {
  import type { AuthUser, Role } from "forge_shell/auth";
  import type { ToastTone } from "forge_shell/toast";

  export const FORGE_SHELL_BRIDGE_VERSION: 1;
  export function getApiOrigin(): string;
  export function authorizedFetch(
    input: RequestInfo | URL,
    init?: RequestInit,
  ): Promise<Response>;

  export interface ForgeAuthSnapshot {
    user: AuthUser | null;
    isLoading: boolean;
    isSteward: boolean;
    isWorker: boolean;
    canManageProfiles: boolean;
    hasRole: (role: Role) => boolean;
  }

  export interface ForgeShellBridge {
    /** Base API origin (single-origin gateway, e.g. http://localhost:8080). */
    getApiOrigin: () => string;
    /**
     * Fetch wrapper that injects the Bearer access token and participates in
     * the Host's single-flight 401 refresh-token rotation lock.
     */
    authorizedFetch: (
      input: RequestInfo | URL,
      init?: RequestInit,
    ) => Promise<Response>;
    /** Current auth snapshot (null user when signed out). */
    getAuth: () => ForgeAuthSnapshot;
    /** Subscribe to auth session changes; returns an unsubscribe callback. */
    subscribeAuth: (listener: (snapshot: ForgeAuthSnapshot) => void) => () => void;
    /** Display a notification in the Host's Toast stack. */
    pushToast: (tone: ToastTone, title: string, description?: string) => void;
    /** Navigate within the Host router without full-page reload. */
    navigate: (to: string, options?: { replace?: boolean }) => void;
    /** Invalidate shared TanStack Query cache entries by key prefix. */
    invalidateQueries: (queryKey: readonly unknown[]) => Promise<void>;
  }

  export type UnmountFn = () => void;

  export interface ForgeImperativeRemote {
    mount: (
      container: HTMLElement,
      bridge: ForgeShellBridge,
    ) => UnmountFn | Promise<UnmountFn>;
  }
}
