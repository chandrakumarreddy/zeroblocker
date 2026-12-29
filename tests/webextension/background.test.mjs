import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";
import { page, read } from "./support.mjs";

const popup = {};

function area() {
  const values = {};
  return {
    values,
    get: async (key) => (key in values ? { [key]: structuredClone(values[key]) } : {}),
    set: async (changes) => void Object.assign(values, structuredClone(changes)),
    remove: async (key) => void delete values[key],
  };
}

function extension(pageReply = {}) {
  const sent = [];
  const injected = [];
  const registered = [];
  const session = area();
  const tab = { id: 7, url: "https://site.example/", incognito: false };
  let listener;
  const replies = {
    settings: { isProtectionOn: true, whitelist: [], blocksVideoAds: true, revision: "1" },
    page: { isActive: true, revision: "1", scriptlets: [], ...pageReply },
    match: { matches: [{ url: "https://ads.example/a", host: "ads.example", category: "ads" }] },
    site: { host: "site.example", isProtectionOn: true, isWhitelisted: false },
    setWhitelisted: { needsApp: false },
  };
  const event = { addListener() {} };
  let install;
  const browser = {
    runtime: {
      sendNativeMessage: async (_, message) => {
        sent.push(JSON.parse(JSON.stringify(message)));
        return structuredClone(replies[message.name] ?? {});
      },
      onMessage: { addListener: (added) => (listener = added) },
      onInstalled: { addListener: (added) => (install = added) },
      onStartup: event,
    },
    storage: { session, local: area() },
    scripting: {
      getRegisteredContentScripts: async () => [],
      registerContentScripts: async (scripts) => void registered.splice(0, Infinity, ...scripts.map(({ id }) => id)),
      executeScript: async (options) => {
        injected.push(options);
        return [{ result: { applied: [0], unsupported: 1 } }];
      },
    },
    tabs: { query: async () => [tab], reload: async () => {}, onRemoved: event },
  };
  const target = page({ browser, structuredClone, clearTimeout });
  for (const name of ["scriptlets.js", "selection.js", "background.js"]) target.run(read(name));
  return { sent, injected, registered, session, tab, install: () => install(), receive: (message, sender) => listener(message, sender) };
}

const scriptlets = [
  { name: "set-constant", arguments: ["a", "true"], domains: ["site.example"], excludedDomains: [], sourceID: "list" },
];

test("a page runs its scriptlets in the main world and logs them once", async () => {
  const { sent, injected, tab, receive } = extension({ scriptlets });
  await receive({ name: "page" }, { tab, frameId: 0, url: tab.url });
  assert.equal(injected.length, 1);
  assert.equal(injected[0].world, "MAIN");
  assert.equal(JSON.stringify(injected[0].args), `[[{"name":"set-constant","arguments":["a","true"]}]]`);
  await wait(2100);
  assert.deepEqual(sent.filter(({ name }) => name === "log"), [
    { name: "log", entries: [{ host: "site.example", name: "set-constant", sourceID: "list" }] },
  ]);
});

test("private pages run scriptlets but are never logged", async () => {
  const { sent, injected, tab, receive } = extension({ scriptlets });
  await receive({ name: "page" }, { tab: { ...tab, incognito: true }, frameId: 0, url: tab.url });
  await wait(2100);
  assert.equal(injected.length, 1);
  assert.equal(sent.some(({ name }) => name === "log"), false);
});

test("an inactive site gets no scripts", async () => {
  const { injected, tab, receive } = extension({ isActive: false, scriptlets });
  await receive({ name: "page" }, { tab, frameId: 0, url: tab.url });
  assert.equal(injected.length, 0);
});

test("the popup shows the tab's count and a new page resets it", async () => {
  const { tab, receive } = extension();
  const sender = { tab, frameId: 0, url: tab.url };
  await receive({ name: "failed", urls: ["https://ads.example/a"] }, sender);
  const shown = await receive({ name: "status" }, popup);
  assert.equal(shown.count, 1);
  assert.equal(shown.categories.ads["ads.example"], 1);
  await receive({ name: "page" }, sender);
  assert.equal((await receive({ name: "status" }, popup)).count, 0);
});

test("a web page cannot change the whitelist", async () => {
  const { sent, tab, receive } = extension();
  assert.equal(receive({ name: "setWhitelisted", isWhitelisted: true }, { tab, frameId: 0, url: tab.url }), undefined);
  assert.equal(sent.length, 0);
});

test("fingerprinting protection is on after install and stays off once turned off", async () => {
  const { registered, install, receive } = extension();
  await install();
  assert.ok(registered.includes("fingerprint"));
  assert.equal((await receive({ name: "status" }, popup)).isFingerprintingOn, true);
  await receive({ name: "setFingerprinting", isFingerprintingOn: false }, popup);
  await install();
  assert.equal(registered.includes("fingerprint"), false);
  assert.equal((await receive({ name: "status" }, popup)).isFingerprintingOn, false);
});
