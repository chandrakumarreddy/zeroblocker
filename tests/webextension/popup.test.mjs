import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";
import { page, read } from "./support.mjs";

function popup(isWhitelisted, fail = false, status = {}, os = "ios") {
  const site = { page: "web", host: "site.example", isProtectionOn: true, isWhitelisted, keepsTrackers: false, count: 0, categories: {}, unsupported: 0, videoFilter: { isOn: false, wish: "" }, ...status };
  const answers = [];
  const saved = [];
  const sent = [];
  const elements = {};
  const make = () => ({
    attributes: {},
    listeners: {},
    setAttribute(name, value) { this.attributes[name] = value; },
    getAttribute(name) { return this.attributes[name]; },
    focus() {},
    addEventListener(name, listener) { this.listeners[name] = listener; },
    children: [],
    append(...children) { this.children.push(...children); },
    replaceChildren(...children) { this.children = children; },
  });
  const document = {
    getElementById: (id) => (elements[id] ??= make()),
    querySelector: () => make(),
    createElement: make,
  };
  const sendMessage = async (message) => {
    sent.push({ ...message });
    if (status instanceof Error) throw status;
    if (message.name !== "setWhitelisted") return { ...site };
    answers.push(message.isWhitelisted);
    if (fail) throw new Error("failed");
    site.isWhitelisted = message.isWhitelisted;
    site.keepsTrackers = message.keepsTrackers;
    saved.push([message.isWhitelisted, message.keepsTrackers]);
    return { needsApp: false };
  };
  const browser = { runtime: { sendMessage, getPlatformInfo: async () => ({ os }) } };
  page({ document, browser }).run(read("popup.js"));
  const chosen = () => ["yes", "no"].filter((id) => elements[id].attributes["aria-pressed"] === "true").join();
  return { elements, answers, saved, sent, chosen, tap: (id) => elements[id].listeners.click() };
}

test("answering No stops blocking on the site and Yes starts it again", async () => {
  const { elements, answers, chosen, tap } = popup(false);
  await wait(1);
  assert.equal(elements.question.textContent, "Block ads on site.example?");
  assert.equal(chosen(), "yes");
  await tap("no");
  assert.equal(chosen(), "no");
  await tap("yes");
  assert.equal(chosen(), "yes");
  assert.deepEqual(answers, [true, false]);
});

test("an answer that is not saved goes back to the old one", async () => {
  const { chosen, tap } = popup(true, true);
  await wait(1);
  await tap("yes");
  assert.equal(chosen(), "no");
});

const texts = (node) => [node.textContent, ...node.children.flatMap(texts)].filter(Boolean);

test("blocked addresses are grouped by category", async () => {
  const { elements } = popup(false, false, {
    count: 7,
    categories: {
      privacy: { count: 2, urls: ["https://t.example/a"] },
      ads: { count: 5, urls: ["https://b.example/1", "https://c.example/2"] },
    },
  });
  await wait(1);
  assert.equal(elements.nothing.hidden, true);
  assert.deepEqual(elements.categories.children.map((group) => texts(group).join("|")), [
    "Ads: 5|https://b.example/1|https://c.example/2",
    "Trackers: 2|https://t.example/a",
  ]);
});

test("the resources page opens, says when nothing was blocked, and goes back", async () => {
  const { elements, tap } = popup(false);
  await wait(1);
  tap("show");
  assert.deepEqual([elements.home.hidden, elements.resources.hidden, elements.nothing.hidden], [true, false, false]);
  tap("back");
  assert.deepEqual([elements.home.hidden, elements.resources.hidden], [false, true]);
});

test("after answering No, trackers can still be blocked", async () => {
  const { elements, saved, chosen, tap } = popup(false);
  await wait(1);
  assert.equal(elements.keep.hidden, true);
  await tap("no");
  assert.equal(elements.keep.hidden, false);
  await elements.trackers.listeners.change({ currentTarget: { checked: true } });
  assert.equal(chosen(), "no");
  assert.equal(elements.trackers.checked, true);
  assert.deepEqual(saved, [[true, false], [true, true]]);
});

test("fingerprinting protection shows as on when the status cannot be read", async () => {
  const { elements } = popup(false, false, new Error("failed"));
  await wait(1);
  assert.equal(elements.fingerprinting.checked, true);
});

test("turning on the YouTube search filter asks for a description and saves it", async () => {
  const { elements, sent } = popup(false);
  await wait(1);
  assert.equal(elements["videos-wish"].hidden, true);
  elements["videos-on"].checked = true;
  await elements["videos-on"].listeners.change();
  assert.equal(elements["videos-wish"].hidden, false);
  elements.wish.value = "only coding tutorials";
  await elements.videos.listeners.submit({ preventDefault() {} });
  assert.deepEqual(sent.at(-1), { name: "setVideoFilter", isOn: true, wish: "only coding tutorials" });
});

test("the YouTube search filter is offered only on the Mac", async () => {
  for (const [os, isHidden] of [["mac", false], ["ios", true]]) {
    const { elements } = popup(false, false, {}, os);
    await wait(1);
    assert.equal(elements.videos.hidden, isHidden, os);
  }
});
