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

function element(tag) {
  return {
    tag,
    children: [],
    listeners: {},
    textContent: "",
    parentElement: null,
    setAttribute() {},
    addEventListener(name, listener) { this.listeners[name] = listener; },
    append(...items) { this.children.push(...items); },
    prepend(item) { this.children.unshift(item); item.parentElement = this; },
    remove() { this.parentElement?.children.splice(this.parentElement.children.indexOf(this), 1); this.parentElement = null; },
    attachShadow() { return this; },
  };
}

function all(tag, node) {
  return node.children.flatMap((child) => [...(child.tag === tag ? [child] : []), ...all(tag, child)]);
}

function search(videoFilter, judge, transcripts) {
  const items = Object.fromEntries(Object.keys(transcripts).map((id) => [id, result(id)]));
  const primary = element("div");
  const saved = [];
  const root = { isShown: false, hasAttribute() { return this.isShown; }, toggleAttribute() { this.isShown = !this.isShown; } };
  const asked = [];
  let change;
  const document = {
    body: {},
    scripts: [{ textContent: `{"INNERTUBE_CLIENT_VERSION":"2.1"}` }],
    createElement: element,
    querySelector: (selector) => (selector === "ytd-search #primary" ? primary : root),
    querySelectorAll: () => Object.values(items),
  };
  const browser = {
    runtime: { sendMessage: async (message) => (asked.push(message), judge(message)) },
    storage: { local: { get: async () => ({ videoFilter }), set: async (value) => void saved.push(value) }, onChanged: { addListener: (added) => (change = added) } },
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
  const panel = () => {
    const [input] = all("input", primary);
    const [form] = all("form", primary);
    const [progress] = all("progress", primary);
    const [status] = all("span", primary);
    const [submit, show, off] = all("button", primary);
    return { input, form, progress, status, submit, show, off };
  };
  return { states, asked, root, saved, primary, panel, change: (newValue) => change({ videoFilter: { newValue } }, "local") };
}

const wish = "coding tutorials";

test("results that do not fit are hidden, and ones without a transcript stay", async () => {
  const judge = ({ id }) => ({ isMatch: id === "good" });
  const { states, asked, panel, root } = search({ isOn: true, wish }, judge, { good: "write code", bad: "big news", silent: "" });
  await wait(20);
  assert.deepEqual(states(), { good: "match", bad: "other", silent: "unchecked" });
  assert.deepEqual(asked.map(({ id, excerpts }) => [id, ...excerpts]), [["good", "write code"], ["bad", "big news"]]);
  const { status, show, progress } = panel();
  assert.equal(status.textContent, "Checked 3 videos · 1 hidden · 1 could not be checked");
  assert.equal(progress.hidden, true);
  assert.equal(show.textContent, "Show 1 hidden");
  show.listeners.click();
  assert.equal(root.isShown, true);
  assert.equal(show.textContent, "Hide them again");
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
  const { states, panel } = search({ isOn: true, wish }, () => ({ problem: "video-turned-off" }), { one: "a", two: "b", three: "c" });
  await wait(20);
  assert.deepEqual(states(), { one: undefined, two: undefined, three: undefined });
  assert.match(panel().status.textContent, /Turn on Apple Intelligence/);
});

test("progress is shown while results are being checked", async () => {
  const judge = ({ id }) => (id === "one" ? { isMatch: true } : new Promise(() => {}));
  const { panel } = search({ isOn: true, wish }, judge, { one: "a", two: "b", three: "c" });
  await wait(20);
  const { status, progress } = panel();
  assert.equal(status.textContent, "Checking video 2 of 3 · 0 hidden");
  assert.deepEqual([progress.hidden, progress.value, progress.max], [false, 1, 3]);
});

test("the description is edited above the results, and the filter can be turned off there", async () => {
  const { panel, saved, primary, change } = search({ isOn: true, wish: "" }, () => ({ isMatch: true }), { one: "text" });
  await wait(10);
  const { input, form, submit, off, status } = panel();
  assert.match(status.textContent, /^Describe the videos you want/);
  assert.equal(submit.disabled, true);
  input.value = " only news ";
  input.listeners.input();
  assert.equal(submit.disabled, false);
  await form.listeners.submit({ preventDefault() {} });
  off.listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(saved)), [
    { videoFilter: { isOn: true, wish: "only news" } },
    { videoFilter: { isOn: false, wish: "" } },
  ]);
  change({ isOn: false, wish: "" });
  assert.equal(primary.children.length, 0);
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
  const target = page({ document: { body: {}, scripts: [], querySelectorAll: () => [] }, MutationObserver: class { observe() {} }, browser: { storage: { onChanged: { addListener() {} }, local: { get: async () => ({}) } } }, location: { pathname: "/" }, clearTimeout });
  target.run(read("youtube-search.js"));
  const excerpts = JSON.parse(target.run(`JSON.stringify(transcriptExcerpts("a" + "b".repeat(9000) + "z"))`));
  assert.deepEqual(excerpts.map(({ length }) => length), [600, 600, 600, 600, 600]);
  assert.ok(excerpts[0].startsWith("a") && excerpts[4].endsWith("z"));
});

test("turning the filter off shows every video again", async () => {
  const { states, primary, change } = search({ isOn: true, wish }, () => ({ isMatch: false }), { bad: "big news" });
  await wait(20);
  assert.deepEqual(states(), { bad: "other" });
  change({ isOn: false, wish });
  assert.deepEqual(states(), { bad: undefined });
  assert.equal(primary.children.length, 0);
});
