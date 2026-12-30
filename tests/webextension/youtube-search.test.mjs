import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";
import { page, read } from "./support.mjs";

function result(id) {
  const attributes = {};
  return {
    attributes,
    querySelector: (selector) => (selector === "a#video-title" ? { href: `/watch?v=${id}`, textContent: ` ${id} ` } : null),
    getAttribute: (name) => attributes[name] ?? null,
    setAttribute: (name, value) => void (attributes[name] = value),
    removeAttribute: (name) => void delete attributes[name],
  };
}

function element() {
  return {
    children: [],
    textContent: "",
    isConnected: false,
    setAttribute() {},
    addEventListener(name, listener) { this[name] = listener; },
    append(...items) { this.children.push(...items); items.forEach((item) => (item.isConnected = true)); },
    remove() { this.isConnected = false; },
  };
}

function search(videoFilter, judge, transcripts) {
  const items = Object.fromEntries(Object.keys(transcripts).map((id) => [id, result(id)]));
  const body = element();
  const root = { isShown: false, hasAttribute() { return this.isShown; }, toggleAttribute() { this.isShown = !this.isShown; } };
  const asked = [];
  let change;
  const document = {
    body,
    scripts: [{ textContent: `{"INNERTUBE_CLIENT_VERSION":"2.1"}` }],
    createElement: element,
    querySelector: () => root,
    querySelectorAll: () => Object.values(items),
  };
  const browser = {
    runtime: { sendMessage: async (message) => (asked.push(message), judge(message)) },
    storage: { local: { get: async () => ({ videoFilter }) }, onChanged: { addListener: (added) => (change = added) } },
  };
  const fetch = async (_, { body }) => {
    const { params } = JSON.parse(body);
    const id = Object.keys(transcripts).find((id) => atob(params).includes(id));
    return new Response(JSON.stringify({ transcriptSegmentViewModel: { simpleText: transcripts[id] } }).replaceAll('""', "null"));
  };
  class MutationObserver { observe() {} }
  const location = { pathname: "/results", href: "https://www.youtube.com/results?search_query=agents" };
  page({ document, browser, fetch, location, MutationObserver, btoa, clearTimeout }).run(read("youtube-search.js"));
  const states = () => Object.fromEntries(Object.entries(items).map(([id, item]) => [id, item.attributes["data-zeroblocker"]]));
  return { states, asked, root, bar: () => body.children[0], change: (newValue) => change({ videoFilter: { newValue } }, "local") };
}

const wish = "coding tutorials";

test("results that do not fit are hidden, and ones without a transcript stay", async () => {
  const judge = ({ id }) => ({ isMatch: id === "good" });
  const { states, asked, bar, root } = search({ isOn: true, wish }, judge, { good: "write code", bad: "big news", silent: "" });
  await wait(20);
  assert.deepEqual(states(), { good: "match", bad: "other", silent: "unchecked" });
  assert.deepEqual(asked.map(({ id, excerpts }) => [id, ...excerpts]), [["good", "write code"], ["bad", "big news"]]);
  assert.equal(bar().children[0].textContent, "Transcripts checked · 1 hidden · 1 could not be checked");
  bar().children[1].click();
  assert.equal(root.isShown, true);
  assert.equal(bar().children[1].textContent, "Hide them");
});

test("nothing is read or hidden while the filter is off or has no description", async () => {
  for (const filter of [undefined, { isOn: false, wish }, { isOn: true, wish: "" }]) {
    const { states, asked } = search(filter, () => ({ isMatch: false }), { one: "text" });
    await wait(10);
    assert.deepEqual(states(), { one: undefined });
    assert.equal(asked.length, 0);
  }
});

test("without Apple Intelligence every result stays and the page says why", async () => {
  const { states, bar } = search({ isOn: true, wish }, () => ({ problem: "video-turned-off" }), { one: "a", two: "b", three: "c" });
  await wait(20);
  assert.deepEqual(states(), { one: undefined, two: undefined, three: undefined });
  assert.match(bar().children[0].textContent, /Turn on Apple Intelligence/);
});

test("a new description checks the same results again", async () => {
  const { states, change } = search({ isOn: true, wish }, ({ wish }) => ({ isMatch: wish === "news" }), { one: "text" });
  await wait(20);
  assert.deepEqual(states(), { one: "other" });
  change({ isOn: true, wish: "news" });
  await wait(20);
  assert.deepEqual(states(), { one: "match" });
});

test("a long transcript is sampled from start to end within the size limit", () => {
  const target = page({ document: { body: {}, scripts: [] }, MutationObserver: class { observe() {} }, browser: { storage: { onChanged: { addListener() {} }, local: { get: async () => ({}) } } }, location: { pathname: "/" }, clearTimeout });
  target.run(read("youtube-search.js"));
  const excerpts = JSON.parse(target.run(`JSON.stringify(transcriptExcerpts("a" + "b".repeat(9000) + "z"))`));
  assert.deepEqual(excerpts.map(({ length }) => length), [600, 600, 600, 600, 600]);
  assert.ok(excerpts[0].startsWith("a") && excerpts[4].endsWith("z"));
});
