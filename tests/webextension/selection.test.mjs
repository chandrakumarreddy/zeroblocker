import assert from "node:assert/strict";
import { test } from "node:test";
import { page, read } from "./support.mjs";

const target = page();
target.run(read("selection.js"));
const { pageHost, selectScriptlets, builtInScripts, addMatches, badgeText, emptyTabState } = target.context;
const entry = (name, domains, excludedDomains = []) => ({ name, domains, excludedDomains });
const names = (host, ...entries) => selectScriptlets(host, entries).map(({ name }) => name);

test("only web pages have a host", () => {
  assert.equal(pageHost("https://WWW.Site.example/path"), "www.site.example");
  assert.equal(pageHost("about:blank"), null);
  assert.equal(pageHost(undefined), null);
});

test("domains match subdomains but not lookalikes, and exclusions win", () => {
  const entries = [
    entry("generic", []),
    entry("site", ["site.example"]),
    entry("excluded", ["site.example"], ["shop.site.example"]),
  ];
  assert.deepEqual(names("www.site.example", ...entries), ["generic", "site", "excluded"]);
  assert.deepEqual(names("shop.site.example", ...entries), ["generic", "site"]);
  assert.deepEqual(names("notsite.example", ...entries), ["generic"]);
});

test("a wildcard suffix covers country domains but not other sites", () => {
  const entries = [entry("any", ["search.*"])];
  assert.deepEqual(names("www.search.com", ...entries), ["any"]);
  assert.deepEqual(names("search.co.uk", ...entries), ["any"]);
  assert.deepEqual(names("search.other.com", ...entries), []);
});

test("built-in scripts follow protection, whitelist and the opt-in setting", () => {
  const settings = {
    isProtectionOn: true, whitelist: ["site.example"], adsAllowed: ["x.com"], blocksYouTubeAds: true, blocksXAds: true,
  };
  const ids = (...values) => Array.from(builtInScripts(...values), ({ id }) => id);
  assert.deepEqual(ids(settings, false), ["youtube", "x"]);
  assert.deepEqual(ids({ ...settings, blocksYouTubeAds: false }, true), ["x", "fingerprint"]);
  assert.deepEqual(ids({ ...settings, isProtectionOn: false }, true), []);
  const [, x, fingerprint] = builtInScripts(settings, true);
  assert.deepEqual([...x.excludeMatches], ["*://*.site.example/*", "*://*.x.com/*"]);
  assert.deepEqual([...fingerprint.excludeMatches], ["*://*.site.example/*"]);
});

test("fingerprinting protection stays off on checkout pages", () => {
  const settings = {
    isProtectionOn: true, whitelist: ["site.example"], adsAllowed: [], serviceHosts: ["pay.example"],
    blocksYouTubeAds: false, blocksXAds: false,
  };
  const [fingerprint] = builtInScripts(settings, true);
  assert.deepEqual([...fingerprint.excludeMatches], ["*://*.site.example/*", "*://*.pay.example/*"]);
});

test("matches are counted per category and repeated addresses are listed once", () => {
  const state = addMatches(emptyTabState(), [
    { url: "https://a.example/1", category: "ads" },
    { url: "https://a.example/1", category: "ads" },
    { url: "https://b.example/2", category: "privacy" },
  ]);
  assert.equal(state.count, 3);
  assert.deepEqual(JSON.parse(JSON.stringify(state.categories)), {
    ads: { count: 2, urls: ["https://a.example/1"] },
    privacy: { count: 1, urls: ["https://b.example/2"] },
  });
});

test("the badge is empty at zero and capped for large counts", () => {
  assert.deepEqual([0, 7, 999, 1000].map(badgeText), ["", "7", "999", "999+"]);
});
