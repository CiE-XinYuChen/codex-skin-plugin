import crypto from "node:crypto";

export const USER_PRESENCE_TTL_MS = 90_000;
export const MAX_USER_PRESENCE_GRANTS = 64;

export type UserPresenceAction = "apply-preview" | "undo-last-apply" | "restart-handoff";

type Grant = {
  action: UserPresenceAction;
  targetRef: string;
  expiresAtMs: number;
};

export type IssuedUserPresenceGrant = {
  token: string;
  expiresAt: string;
};

/**
 * One-process, one-use grants for actions initiated from the trusted widget.
 *
 * MCP stdio does not carry a cryptographically trustworthy "this came from a
 * human click" bit. ChatGPT/Codex therefore remain responsible for approval of
 * model-initiated write tools. The widget path adds a second, narrower signal:
 * the host exposes this issuer only to the app UI, and the resulting random
 * token is bound to one action and one content/state reference for 90 seconds.
 */
export class UserPresenceGrants {
  readonly #grants = new Map<string, Grant>();
  readonly #now: () => number;
  readonly #ttlMs: number;

  constructor(options: { now?: () => number; ttlMs?: number } = {}) {
    this.#now = options.now || Date.now;
    this.#ttlMs = options.ttlMs || USER_PRESENCE_TTL_MS;
    if (!Number.isInteger(this.#ttlMs) || this.#ttlMs < 1_000 || this.#ttlMs > 5 * 60_000) {
      throw new Error("User-presence grant lifetime is outside the safe range.");
    }
  }

  #prune(now = this.#now()): void {
    for (const [token, grant] of this.#grants) {
      if (grant.expiresAtMs <= now) this.#grants.delete(token);
    }
  }

  issue(action: UserPresenceAction, targetRef: string): IssuedUserPresenceGrant {
    this.#prune();
    // Keep only the newest click for a given action/target, and bound the
    // process-local authorization state even if a raw client misbehaves.
    for (const [existingToken, grant] of this.#grants) {
      if (grant.action === action && grant.targetRef === targetRef) this.#grants.delete(existingToken);
    }
    if (this.#grants.size >= MAX_USER_PRESENCE_GRANTS) {
      throw new Error("Too many widget confirmations are pending; wait for them to expire and try again.");
    }
    const token = crypto.randomBytes(32).toString("base64url");
    const expiresAtMs = this.#now() + this.#ttlMs;
    this.#grants.set(token, { action, targetRef, expiresAtMs });
    return { token, expiresAt: new Date(expiresAtMs).toISOString() };
  }

  consume(token: string, action: UserPresenceAction, targetRef: string): void {
    const now = this.#now();
    this.#prune(now);
    if (!/^[A-Za-z0-9_-]{43}$/.test(token)) {
      throw new Error("The widget confirmation token is malformed.");
    }
    const grant = this.#grants.get(token);
    // Delete before checking the binding so a captured or mistargeted token can
    // never be replayed after a failed attempt.
    this.#grants.delete(token);
    if (!grant || grant.expiresAtMs <= now) {
      throw new Error("The widget confirmation token is missing, expired, or already used.");
    }
    if (grant.action !== action || grant.targetRef !== targetRef) {
      throw new Error("The widget confirmation token does not match this exact action and target.");
    }
  }
}
