import assert from "node:assert/strict";
import { UserPresenceGrants } from "../src/user-presence.ts";

let now = Date.parse("2026-07-16T00:00:00.000Z");
const grants = new UserPresenceGrants({ now: () => now, ttlMs: 1_500 });

const first = grants.issue("apply-preview", "0123456789abcdef");
assert.match(first.token, /^[A-Za-z0-9_-]{43}$/);
assert.equal(first.expiresAt, "2026-07-16T00:00:01.500Z");
grants.consume(first.token, "apply-preview", "0123456789abcdef");
assert.throws(
  () => grants.consume(first.token, "apply-preview", "0123456789abcdef"),
  /missing, expired, or already used/,
  "A widget grant must be one-use.",
);

const wrongTarget = grants.issue("apply-preview", "fedcba9876543210");
assert.throws(
  () => grants.consume(wrongTarget.token, "apply-preview", "0123456789abcdef"),
  /does not match this exact action and target/,
);
assert.throws(
  () => grants.consume(wrongTarget.token, "apply-preview", "fedcba9876543210"),
  /missing, expired, or already used/,
  "A mistargeted token must be burned.",
);

const expired = grants.issue("undo-last-apply", "state-7");
now += 1_501;
assert.throws(
  () => grants.consume(expired.token, "undo-last-apply", "state-7"),
  /missing, expired, or already used/,
  "An expired token must be rejected.",
);

assert.throws(
  () => grants.consume("apply", "apply-preview", "0123456789abcdef"),
  /malformed/,
  "A model-supplied fixed literal must never count as user presence.",
);

const superseded = grants.issue("apply-preview", "aaaaaaaaaaaaaaaa");
const newest = grants.issue("apply-preview", "aaaaaaaaaaaaaaaa");
assert.throws(
  () => grants.consume(superseded.token, "apply-preview", "aaaaaaaaaaaaaaaa"),
  /missing, expired, or already used/,
  "A newer click for the same target must revoke the older token.",
);
grants.consume(newest.token, "apply-preview", "aaaaaaaaaaaaaaaa");

const restart = grants.issue("restart-handoff", "state-9");
grants.consume(restart.token, "restart-handoff", "state-9");
assert.throws(
  () => grants.consume(restart.token, "restart-handoff", "state-9"),
  /missing, expired, or already used/,
  "A restart-card grant must be one-use.",
);

process.stdout.write("PASS: widget apply, undo, and restart-card grants are random, target-bound, short-lived, and one-use.\n");
