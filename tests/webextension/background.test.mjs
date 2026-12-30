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
  const badges = {};
  const session = area();
  const local = area();
  const tab = { id: 7, url: "https://site.example/", incognito: false };
  let listener;
  let update;
  let close;
  const replies = {
    settings: { isProtectionOn: true, whitelist: [], adsAllowed: [], blocksYouTubeAds: true, blocksXAds: true, revision: "1" },
    page: { isActive: true, allowsAds: false, revision: "1", scriptlets: [], ...pageReply },
    match: { matches: [{ url: "https://ads.example/a", host: "ads.example", category: "ads" }] },
    site: { host: "site.example", isProtectionOn: true, isWhitelisted: false, keepsTrackers: false },
    setWhitelisted: { needsApp: false },
  };
  const event = { addListener() {} };
  let install;
  const browser = {
    action: {
      setBadgeText: async ({ tabId, text }) => void (badges[tabId] = text),
      setBadgeBackgroundColor: async () => {},
    },
    runtime: {
      sendNativeMessage: async (_, message) => {
        sent.push(JSON.parse(JSON.stringify(message)));
        return structuredClone((await replies[message.name]) ?? {});
      },
      onMessage: { addListener: (added) => (listener = added) },
      onInstalled: { addListener: (added) => (install = added) },
      onStartup: event,
    },
    storage: { session, local },
    scripting: {
      getRegisteredContentScripts: async () => [],
      registerContentScripts: async (scripts) => void registered.splice(0, Infinity, ...scripts.map(({ id }) => id)),
      executeScript: async (options) => {
        injected.push(options);
        return [{ result: { applied: [0], unsupported: 1 } }];
      },
    },
    tabs: {
      query: async () => [tab],
      reload: async () => {},
      onUpdated: { addListener: (added) => (update = added) },
      onRemoved: { addListener: (added) => (close = added) },
    },
  };
  const target = page({ browser, structuredClone, clearTimeout });
  for (const name of ["scriptlets.js", "selection.js", "background.js"]) target.run(read(name));
  return { sent, injected, registered, badges, replies, session, local, tab, install: () => install(), update: (...values) => update(...values), close: (id) => close(id), receive: (message, sender) => listener(message, sender) };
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
  assert.equal(JSON.stringify(shown.categories.ads), `{"count":1,"urls":["https://ads.example/a"]}`);
  await receive({ name: "page" }, sender);
  assert.equal((await receive({ name: "status" }, popup)).count, 0);
});

test("the toolbar icon shows the count until the badge is turned off", async () => {
  const { badges, tab, receive } = extension();
  await receive({ name: "failed", urls: ["https://ads.example/a"] }, { tab, frameId: 0, url: tab.url });
  assert.equal(badges[tab.id], "1");
  await receive({ name: "setBadge", isBadgeOn: false }, popup);
  assert.equal(badges[tab.id], "");
  await receive({ name: "setBadge", isBadgeOn: true }, popup);
  assert.equal(badges[tab.id], "1");
});

test("the popup can allow ads on a site and keep blocking trackers", async () => {
  const { sent, receive } = extension();
  await receive({ name: "setWhitelisted", isWhitelisted: true, keepsTrackers: true }, popup);
  assert.deepEqual(sent.find(({ name }) => name === "setWhitelisted"), {
    name: "setWhitelisted", host: "site.example", isWhitelisted: true, keepsTrackers: true,
  });
});

test("closing a tab or leaving for a page without a site removes its data", async () => {
  const { session, tab, update, close, receive } = extension();
  const block = () => receive({ name: "failed", urls: ["https://ads.example/a"] }, { tab, frameId: 0, url: tab.url });
  await block();
  close(tab.id);
  await wait(1);
  assert.deepEqual(session.values, {});
  await block();
  update(tab.id, { status: "loading" }, { ...tab, url: "about:blank" });
  await wait(1);
  assert.deepEqual(session.values, {});
});

test("a late answer for the previous page is not added to the new page", async () => {
  const { replies, tab, close, session, receive } = extension();
  const sender = { tab, frameId: 0, url: tab.url };
  const { match } = replies;
  const late = async (leave) => {
    let answer;
    replies.match = new Promise((resolve) => (answer = () => resolve(match)));
    const counted = receive({ name: "failed", urls: ["https://ads.example/a"] }, sender);
    await leave();
    answer();
    await counted;
  };
  await late(() => receive({ name: "page" }, sender));
  assert.equal((await receive({ name: "status" }, popup)).count, 0);
  await late(() => close(tab.id));
  assert.deepEqual(session.values, {});
});

test("a tab closed before its first answer leaves no data", async () => {
  const { replies, tab, close, session, receive } = extension();
  let answer;
  const { match } = replies;
  replies.match = new Promise((resolve) => (answer = () => resolve(match)));
  const counted = receive({ name: "failed", urls: ["https://ads.example/a"] }, { tab, frameId: 0, url: tab.url });
  close(tab.id);
  answer();
  await counted;
  assert.deepEqual(session.values, {});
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

test("a list that is no longer trusted does not run on the next page load", async () => {
  const trusted = [{ ...scriptlets[0], sourceID: "advanced-1" }];
  const { injected, replies, tab, receive } = extension({ scriptlets: trusted });
  const sender = { tab, frameId: 0, url: tab.url };
  await receive({ name: "page" }, sender);
  assert.equal(injected.length, 1);
  replies.page.scriptlets = [];
  await receive({ name: "page" }, sender);
  assert.equal(injected.length, 1);
});

test("a reCAPTCHA frame gets no scripts but other frames do", async () => {
  const { injected, install, tab, receive } = extension({ scriptlets: [{ ...scriptlets[0], domains: [] }] });
  await install();
  await receive({ name: "page" }, { tab, frameId: 3, url: "https://www.google.com/recaptcha/api2/anchor?k=1" });
  assert.equal(injected.length, 0);
  await receive({ name: "page" }, { tab, frameId: 4, url: "https://www.google.com/maps/embed" });
  assert.equal(injected.length, 2);
});

const video = { name: "judgeVideo", id: "abc", wish: "coding tutorials", title: "T", channel: "C", length: "1:00", excerpts: ["hi"] };
const searchPage = (tab) => ({ tab, frameId: 0, url: "https://www.youtube.com/results?search_query=agents" });

test("a video is judged once for each description, and never remembered in private tabs", async () => {
  const { sent, replies, tab, receive } = extension();
  replies.judgeVideo = { isMatch: false };
  await receive(video, searchPage({ ...tab, incognito: true }));
  await receive(video, searchPage(tab));
  assert.equal((await receive(video, searchPage(tab))).isMatch, false);
  replies.judgeVideo = { isMatch: true };
  assert.equal((await receive({ ...video, wish: "lectures" }, searchPage(tab))).isMatch, true);
  const wishes = sent.filter(({ name }) => name === "judgeVideo").map(({ wish }) => wish);
  assert.deepEqual(wishes, ["coding tutorials", "coding tutorials", "lectures"]);
});

test("turning the video filter off and on keeps its description", async () => {
  const { local, receive } = extension();
  local.values.videoFilter = { isOn: true, wish: "lectures" };
  await receive({ name: "setVideoFilter", isOn: false }, popup);
  assert.deepEqual({ ...local.values.videoFilter }, { isOn: false, wish: "lectures" });
});

test("only YouTube pages can have videos judged", async () => {
  const { sent, tab, receive } = extension();
  await receive(video, { tab, frameId: 0, url: "https://site.example/" });
  assert.equal(sent.some(({ name }) => name === "judgeVideo"), false);
});
