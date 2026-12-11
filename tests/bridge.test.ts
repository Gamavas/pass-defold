// Tests for the page side of the Defold module: the JavaScript kept in gamavas/pass.lua, run in a fake
// page with a fake Gamavas script, driven by the same strings the Lua side passes to html5.run (which
// evals them and returns the result as a string).
import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import vm from "node:vm";

// biome-ignore lint/suspicious/noExplicitAny: stand-ins for untyped page values.
type Any = any;

const LUA = readFileSync(new URL("../gamavas/pass.lua", import.meta.url), "utf8");
const BRIDGE = LUA.match(/local BRIDGE_JS = \[==\[\n([\s\S]*?)\]==\]/)?.[1] ?? "";

const PLAYER = { id: "u1", handle: "ace", displayName: "Ace", avatarUrl: null, email: null };
const passError = (code: string, message: string) => Object.assign(new Error(message), { code });

type Behavior = {
  user?: Any;
  ready?: Promise<void>;
  noSdk?: boolean;
  scriptTag?: boolean;
  signIn?: () => Promise<Any>;
};

function page(behavior: Behavior = {}) {
  const document = Object.assign(new EventTarget(), {
    scripts: [] as Any[],
    head: { appendChild: (el: Any) => document.scripts.push(el) },
    createElement: () => ({}) as Any,
    querySelector: (selector: string) =>
      behavior.scriptTag && selector === 'script[src$="/sdk/pass.js"]' ? {} : null,
  });
  const activation = { isActive: true };
  const created: Any[] = [];
  const sdk = {
    create(options: Any) {
      const listeners = new Set<(p: Any) => void>();
      let user = behavior.user ?? null;
      const set = (next: Any) => {
        user = next;
        for (const l of listeners) l(next);
      };
      const calls: Any[] = [];
      const record = (method: string, args: Any[]) =>
        calls.push({ method, args, active: activation.isActive });
      const pass = {
        options,
        calls,
        set,
        get user() {
          return user;
        },
        ready: behavior.ready ?? Promise.resolve(),
        onChange: (l: (p: Any) => void) => listeners.add(l),
        signIn: async (...args: Any[]) => {
          record("signIn", args);
          if (behavior.signIn) return behavior.signIn();
          set(PLAYER);
          return PLAYER;
        },
        signOut: async () => {
          record("signOut", []);
          set(null);
        },
        unlock: async (...args: Any[]) => {
          record("unlock", args);
          return { newlyUnlocked: true, xpAwarded: 50, achievement: { key: args[0] } };
        },
        achievements: async () => [],
        progress: async () => ({ level: 4 }),
        owns: () => {
          throw passError("signed_out", "Sign in first.");
        },
        purchase: async () => {
          record("purchase", []);
          return true;
        },
        items: async (...args: Any[]) => {
          record("items", args);
          return [];
        },
        buy: async (...args: Any[]) => {
          record("buy", args);
          return true;
        },
        consume: async (...args: Any[]) => {
          record("consume", args);
          return 2;
        },
        getAccessToken: async () => (user ? "token-1" : null),
      };
      created.push(pass);
      return pass;
    },
  };
  const context: Any = {
    document,
    navigator: { userActivation: activation },
    setTimeout,
    GamavasPass: behavior.noSdk ? undefined : sdk,
  };
  context.window = context;
  vm.createContext(context);
  // html5.run: eval, result as a string.
  const run = (code: string) => String(vm.runInContext(code, context));
  return { run, context, document, activation, created, sdk };
}

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
const INIT = `window.__gamavasDefold.init(${JSON.stringify({
  clientId: "client-1",
  issuer: "https://gamavas.fun/api/auth",
  analytics: true,
  test: false,
})})`;
const POLL = "window.__gamavasDefold ? window.__gamavasDefold.poll() : ''";

/** What the Lua side gets from one poll. */
function poll(run: (code: string) => string) {
  const out = run(POLL);
  return out === "" ? [] : JSON.parse(out);
}

async function started(behavior: Behavior = {}) {
  const p = page(behavior);
  p.run(BRIDGE);
  p.run(INIT);
  await flush();
  return { ...p, pass: p.created[0] };
}

describe("bridge", () => {
  test("is in pass.lua", () => {
    expect(BRIDGE).toContain("window.__gamavasDefold = GD;");
  });

  test("before anything is set up, polling answers with nothing", () => {
    const { run } = page();
    expect(run(POLL)).toBe("");
  });

  test("init creates the client and reports the player once ready", async () => {
    const { run, pass } = await started({ user: PLAYER });
    expect(pass.options).toEqual({
      clientId: "client-1",
      issuer: "https://gamavas.fun/api/auth",
      analytics: true,
      test: false,
    });
    expect(poll(run)).toEqual([{ type: "player", player: PLAYER, ready: true }]);
    expect(run(POLL)).toBe("");
  });

  test("running the bridge or init twice changes nothing", async () => {
    const { run, created, context } = await started();
    const before = context.__gamavasDefold;
    run(BRIDGE);
    run(INIT);
    await flush();
    expect(context.__gamavasDefold).toBe(before);
    expect(created).toHaveLength(1);
  });

  test("calls made while starting wait, then run", async () => {
    let finish!: () => void;
    const ready = new Promise<void>((resolve) => {
      finish = resolve;
    });
    const { run, created } = page({ ready });
    run(BRIDGE);
    run(INIT);
    run(`window.__gamavasDefold.invoke(1,"progress",{})`);
    await flush();
    expect(poll(run)).toEqual([]);
    created[0].set(PLAYER); // a full-page sign-in finishing
    finish();
    await flush();
    expect(poll(run)).toEqual([
      { type: "player", player: PLAYER },
      { type: "player", player: PLAYER, ready: true },
      { type: "reply", id: 1, ok: true, data: { level: 4 } },
    ]);
  });

  test("sign-in opens inside the click, with the player change before the reply", async () => {
    const { run, pass } = await started();
    poll(run);
    run(`window.__gamavasDefold.invoke(2,"signIn",{"email":true})`);
    expect(pass.calls).toEqual([{ method: "signIn", args: [{ email: true }], active: true }]);
    await flush();
    expect(poll(run)).toEqual([
      { type: "player", player: PLAYER },
      { type: "reply", id: 2, ok: true, data: PLAYER },
    ]);
  });

  test("waits for the next click when the browser no longer counts this one", async () => {
    const { run, pass, activation, document } = await started();
    activation.isActive = false;
    run(`window.__gamavasDefold.invoke(3,"purchase",{})`);
    await flush();
    expect(pass.calls).toHaveLength(0);
    activation.isActive = true;
    document.dispatchEvent(new Event("touchend"));
    await flush();
    expect(pass.calls).toHaveLength(1);
    document.dispatchEvent(new Event("touchend"));
    expect(pass.calls).toHaveLength(1);
  });

  test("unlock's arguments, with the notice on unless turned off", async () => {
    const { run, pass } = await started();
    run(`window.__gamavasDefold.invoke(4,"unlock",{"key":"first-win","notify":false})`);
    run(`window.__gamavasDefold.invoke(5,"unlock",{"key":"speedy"})`);
    expect(pass.calls.map((c: Any) => c.args)).toEqual([
      ["first-win", { notify: false }],
      ["speedy", { notify: true }],
    ]);
  });

  test("item calls: buy opens inside the click with a whole quantity; consume and items", async () => {
    const { run, pass } = await started();
    run(`window.__gamavasDefold.invoke(4,"buy",{"key":"potion","quantity":2.7})`);
    run(`window.__gamavasDefold.invoke(5,"consume",{"key":"potion"})`);
    run(`window.__gamavasDefold.invoke(6,"items",{})`);
    expect(pass.calls).toEqual([
      { method: "buy", args: ["potion", { quantity: 2 }], active: true },
      { method: "consume", args: ["potion", 1], active: true },
      { method: "items", args: [], active: true },
    ]);
  });

  test("errors come back as replies, thrown or rejected", async () => {
    const { run } = await started({
      signIn: () => Promise.reject(passError("access_denied", "The player declined.")),
    });
    poll(run);
    run(`window.__gamavasDefold.invoke(6,"owns",{})`);
    run(`window.__gamavasDefold.invoke(7,"signIn",{})`);
    await flush();
    expect(poll(run)).toEqual([
      { type: "reply", id: 6, ok: false, code: "signed_out", message: "Sign in first." },
      { type: "reply", id: 7, ok: false, code: "access_denied", message: "The player declined." },
    ]);
  });

  test("only the Gamavas client's own methods can be called", async () => {
    const { run } = await started();
    poll(run);
    run(`window.__gamavasDefold.invoke(8,"signInWithRedirect",{})`);
    run(`window.__gamavasDefold.invoke(9,"constructor",{})`);
    expect(poll(run).map((m: Any) => m.code)).toEqual(["bad_request", "bad_request"]);
  });

  test("the access token, or null when signed out", async () => {
    const { run } = await started({ user: PLAYER });
    poll(run);
    run(`window.__gamavasDefold.invoke(12,"getAccessToken",{})`);
    await flush();
    expect(poll(run)).toEqual([{ type: "reply", id: 12, ok: true, data: "token-1" }]);
  });

  test("sign out returns null, and the player change is reported", async () => {
    const { run } = await started({ user: PLAYER });
    poll(run);
    run(`window.__gamavasDefold.invoke(10,"signOut",{})`);
    await flush();
    expect(poll(run)).toEqual([
      { type: "player", player: null },
      { type: "reply", id: 10, ok: true, data: null },
    ]);
  });

  test("without the script in the page, loads it from the issuer", async () => {
    const { run, document, context, sdk } = page({ noSdk: true });
    run(BRIDGE);
    run(INIT.replace("https://gamavas.fun", "https://staging.gamavas.fun"));
    for (let i = 0; i < 100 && document.scripts.length === 0; i++)
      await new Promise((r) => setTimeout(r, 50));
    expect(document.scripts[0].src).toBe("https://staging.gamavas.fun/sdk/pass.js");
    context.GamavasPass = sdk;
    document.scripts[0].onload();
    await flush();
    expect(poll(run)).toEqual([{ type: "player", player: null, ready: true }]);
  }, 10_000);

  test("a script tag that's still loading is waited for, not loaded again", async () => {
    const { run, document, context, sdk } = page({ noSdk: true, scriptTag: true });
    run(BRIDGE);
    run(INIT);
    await new Promise((r) => setTimeout(r, 300));
    expect(document.scripts).toHaveLength(0);
    context.GamavasPass = sdk;
    await new Promise((r) => setTimeout(r, 100));
    expect(poll(run)).toEqual([{ type: "player", player: null, ready: true }]);
    expect(document.scripts).toHaveLength(0);
  });

  test("if the script can't load, it says so and calls fail with network", async () => {
    const { run, document } = page({ noSdk: true });
    run(BRIDGE);
    run(INIT);
    run(`window.__gamavasDefold.invoke(11,"progress",{})`);
    for (let i = 0; i < 100 && document.scripts.length === 0; i++)
      await new Promise((r) => setTimeout(r, 50));
    document.scripts[0].onerror();
    await flush();
    expect(poll(run)).toEqual([
      { type: "player", player: null, ready: true, error: "Couldn't load the Gamavas script." },
      {
        type: "reply",
        id: 11,
        ok: false,
        code: "network",
        message: "Couldn't load the Gamavas script.",
      },
    ]);
  }, 10_000);
});
