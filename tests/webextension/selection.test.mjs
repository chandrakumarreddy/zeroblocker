import assert from "node:assert/strict";
import { test } from "node:test";
import { page, read } from "./support.mjs";

const target = page();
target.run(read("selection.js"));
const { pageHost, selectScriptlets, builtInScripts, addMatches, emptyTabState } = target.context;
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
  const settings = { isProtectionOn: true, whitelist: ["site.example"], blocksVideoAds: true };
  const ids = (...values) => Array.from(builtInScripts(...values), ({ id }) => id);
  assert.deepEqual(ids(settings, false), ["youtube"]);
  assert.deepEqual(ids({ ...settings, blocksVideoAds: false }, true), ["fingerprint"]);
  assert.deepEqual(ids({ ...settings, isProtectionOn: false }, true), []);
  assert.deepEqual([...builtInScripts(settings, false)[0].excludeMatches], ["*://*.site.example/*"]);
});

test("matches are counted per host and category", () => {
  const state = addMatches(emptyTabState(), [
    { host: "a.example", category: "ads" },
    { host: "a.example", category: "ads" },
    { host: "b.example", category: "privacy" },
  ]);
  assert.equal(state.count, 3);
  assert.equal(JSON.stringify(state.categories), `{"ads":{"a.example":2},"privacy":{"b.example":1}}`);
});
