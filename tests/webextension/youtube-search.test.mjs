import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";
import { page, read } from "./support.mjs";

function result(id) {
  const attributes = {};
  return {
    ...element("ytd-video-renderer"),
    attributes,
    querySelector(selector) {
      return selector === "a#video-title" ? { href: `/watch?v=${id}`, textContent: ` ${id} ` } : null;
    },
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
    attributes: {},
    setAttribute(name, value) { this.attributes[name] = value; },
    addEventListener(name, listener) { this.listeners[name] = listener; },
    append(...items) {
      this.children.push(...items);
      for (const item of items) item.parentElement = this;
    },
    blur() {},
    focus() {},
    remove() { this.parentElement?.children.splice(this.parentElement.children.indexOf(this), 1); this.parentElement = null; },
    attachShadow() { return this; },
  };
}

function all(tag, node) {
  return node.children.flatMap((child) => [...(child.tag === tag ? [child] : []), ...all(tag, child)]);
}

function search(videoFilter, judge, transcripts, { isNarrow = false } = {}) {
  const items = Object.fromEntries(Object.keys(transcripts).map((id) => [id, result(id)]));
  const box = Object.assign(element("yt-searchbox"), { offsetWidth: isNarrow ? 0 : 500 });
  const masthead = element("ytd-masthead");
  const [field, center] = [element("div"), element("div")];
  const saved = [];
  const root = { attributes: {}, setAttribute(name, value) { this.attributes[name] = value; }, removeAttribute(name) { delete this.attributes[name]; } };
  const asked = [];
  let change;
  const document = {
    body: {},
    documentElement: root,
    scripts: [{ textContent: `{"INNERTUBE_CLIENT_VERSION":"2.1"}` }],
    createElement: element,
    querySelector: (selector) => ({ "yt-searchbox": box, "ytd-masthead": masthead, "yt-searchbox .ytSearchboxComponentInputBox": field, "ytd-masthead #center": center })[selector] ?? null,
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
  let mutate;
  class MutationObserver { constructor(callback) { mutate = callback; } observe() {} }
  const location = { pathname: "/results", href: "https://www.youtube.com/results?search_query=agents" };
  page({ document, browser, fetch, location, MutationObserver, btoa, clearTimeout }).run(read("youtube-search.js"));
  const states = () => Object.fromEntries(Object.entries(items).map(([id, item]) => [id, item.attributes["data-zeroblocker"]]));
  const line = () => {
    const place = isNarrow ? masthead : box;
    const [input, form, progress, status, message] = ["input", "form", "progress", "span", "p"].map((tag) => all(tag, place)[0]);
    const [clear, submit] = ["button", "submit"].map((type) => all("button", place).find((button) => button.type === type));
    return { input, form, progress, status, clear, submit, message };
  };
  const icon = () => all("button", isNarrow ? center : field)[0];
  return { states, asked, items, root, saved, box, line, icon, location, mutate: () => mutate(), change: (newValue) => change({ videoFilter: { newValue } }, "local") };
}

const wish = "coding tutorials";

test("results that do not fit are marked with nothing added in their place, and ones without a transcript stay", async () => {
  const judge = ({ id }) => ({ isMatch: id === "good" });
  const { states, asked, line, items } = search({ isOn: true, wish }, judge, { good: "write code", bad: "big news", silent: "" });
  await wait(20);
  assert.deepEqual(states(), { good: "match", bad: "other", silent: "unchecked" });
  assert.deepEqual(asked.map(({ id, excerpts }) => [id, ...excerpts]), [["good", "write code"], ["bad", "big news"]]);
  const { status, progress, submit } = line();
  assert.equal(status.textContent, "1 fit");
  assert.deepEqual([progress.hidden, submit.hidden], [true, true]);
  assert.equal(items.bad.children.length, 0);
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
  const { states, line, root } = search({ isOn: true, wish }, () => ({ problem: "video-turned-off" }), { one: "a", two: "b", three: "c" });
  await wait(20);
  assert.deepEqual(states(), { one: undefined, two: undefined, three: undefined });
  assert.match(line().message.textContent, /Turn on Apple Intelligence/);
  assert.deepEqual([line().message.hidden, line().status.hidden], [false, true]);
  assert.equal(root.attributes["data-zeroblocker-line"], "message");
});

test("progress is shown while results are being checked", async () => {
  const judge = ({ id }) => (id === "one" ? { isMatch: true } : new Promise(() => {}));
  const { line } = search({ isOn: true, wish }, judge, { one: "a", two: "b", three: "c" });
  await wait(20);
  const { status, progress } = line();
  assert.equal(status.textContent, "1 of 3");
  assert.deepEqual([progress.hidden, progress.value, progress.max], [false, 1, 3]);
});

test("the description is edited in the line, and an empty one stops filtering", async () => {
  const { line, states, saved, change } = search({ isOn: true, wish: "" }, () => ({ isMatch: false }), { one: "text" });
  await wait(10);
  const { input, form, submit, status } = line();
  assert.deepEqual([submit.hidden, submit.disabled], [false, true]);
  input.value = " only news ";
  input.listeners.input();
  assert.equal(submit.disabled, false);
  await form.listeners.submit({ preventDefault() {} });
  change({ isOn: true, wish: "only news" });
  await wait(20);
  assert.deepEqual([submit.hidden, status.textContent], [true, "0 fit"]);
  input.value = "";
  input.listeners.input();
  assert.deepEqual([submit.hidden, submit.disabled, status.hidden], [false, false, true]);
  await form.listeners.submit({ preventDefault() {} });
  change({ isOn: true, wish: "" });
  assert.deepEqual(states(), { one: undefined });
  assert.deepEqual(JSON.parse(JSON.stringify(saved)).map(({ videoFilter }) => videoFilter), [
    { isOn: true, wish: "only news" },
    { isOn: true, wish: "" },
  ]);
});

test("clearing removes the description and shows every video again", async () => {
  const { line, states, saved, change } = search({ isOn: true, wish }, () => ({ isMatch: false }), { one: "text" });
  await wait(20);
  assert.deepEqual(states(), { one: "other" });
  assert.equal(line().clear.hidden, false);
  await line().clear.listeners.click();
  assert.deepEqual(JSON.parse(JSON.stringify(saved)), [{ videoFilter: { isOn: true, wish: "" } }]);
  change({ isOn: true, wish: "" });
  assert.deepEqual(states(), { one: undefined });
  assert.deepEqual([line().input.value, line().clear.hidden], ["", true]);
});

test("clearing text that was never applied only empties the line", async () => {
  const { line, saved } = search({ isOn: true, wish: "" }, () => ({ isMatch: true }), { one: "text" });
  await wait(10);
  const { input, clear } = line();
  assert.equal(clear.hidden, true);
  input.value = "news";
  input.listeners.input();
  assert.equal(clear.hidden, false);
  await clear.listeners.click();
  assert.deepEqual([input.value, clear.hidden, saved.length], ["", true, 0]);
});

test("an icon in the search field shows the line on this page only, so the next page starts without it", async () => {
  const { icon, box, saved, line, change } = search({ isOn: false, wish }, () => ({ isMatch: true }), { one: "text" });
  await wait(10);
  assert.equal(box.children.length, 0);
  assert.equal(icon().attributes["aria-pressed"], "false");
  await icon().listeners.click({ stopPropagation() {} });
  await wait(10);
  assert.equal(line().status.textContent, "1 fit");
  assert.equal(icon().attributes["aria-pressed"], "true");
  line().input.value = "news";
  await line().form.listeners.submit({ preventDefault() {} });
  assert.deepEqual(JSON.parse(JSON.stringify(saved)), [{ videoFilter: { isOn: false, wish: "news" } }]);
  change({ isOn: false, wish: "news" });
  assert.equal(box.children.length, 1);
  await icon().listeners.click({ stopPropagation() {} });
  assert.equal(box.children.length, 0);
  assert.equal(saved.length, 1);
});

test("the popup switch shows and hides the line on an open page", async () => {
  const { box, change } = search(undefined, () => ({ isMatch: true }), { one: "text" });
  await wait(10);
  change({ isOn: true, wish: "" });
  assert.equal(box.children.length, 1);
  change({ isOn: false, wish: "" });
  assert.equal(box.children.length, 0);
});

test("the icon comes and goes with the search results page", async () => {
  const { icon, location, mutate } = search(undefined, () => ({ isMatch: true }), { one: "text" });
  await wait(10);
  location.pathname = "/watch";
  mutate();
  await wait(250);
  assert.equal(icon(), undefined);
  location.pathname = "/results";
  mutate();
  await wait(250);
  assert.ok(icon());
});

test("the line stays available when the search box is folded away", async () => {
  const { line, box, icon } = search({ isOn: true, wish }, () => ({ isMatch: true }), { one: "text" }, { isNarrow: true });
  await wait(20);
  assert.equal(box.children.length, 0);
  assert.ok(icon());
  assert.equal(line().status.textContent, "1 fit");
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
  const { states, box, root, change } = search({ isOn: true, wish }, () => ({ isMatch: false }), { bad: "big news" });
  await wait(20);
  assert.deepEqual(states(), { bad: "other" });
  change({ isOn: false, wish });
  assert.deepEqual(states(), { bad: undefined });
  assert.equal(box.children.length, 0);
  assert.deepEqual(root.attributes, {});
});
