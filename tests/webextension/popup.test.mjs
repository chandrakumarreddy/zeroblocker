import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";
import { page, read } from "./support.mjs";

function popup(isWhitelisted, fail = false, status = {}) {
  const site = { page: "web", host: "site.example", isProtectionOn: true, isWhitelisted, count: 0, categories: {}, unsupported: 0, ...status };
  const answers = [];
  const elements = {};
  const make = () => ({
    attributes: {},
    listeners: {},
    setAttribute(name, value) { this.attributes[name] = value; },
    getAttribute(name) { return this.attributes[name]; },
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
    if (status instanceof Error) throw status;
    if (message.name !== "setWhitelisted") return { ...site };
    answers.push(message.isWhitelisted);
    if (fail) throw new Error("failed");
    site.isWhitelisted = message.isWhitelisted;
    return { needsApp: false };
  };
  const browser = { runtime: { sendMessage, getPlatformInfo: async () => ({ os: "ios" }) } };
  page({ document, browser }).run(read("popup.js"));
  const chosen = () => ["yes", "no"].filter((id) => elements[id].attributes["aria-pressed"] === "true").join();
  return { elements, answers, chosen, tap: (id) => elements[id].listeners.click() };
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

test("blocked hosts are grouped by category with the highest count first", async () => {
  const { elements } = popup(false, false, {
    count: 9,
    categories: {
      adult: { "x.example": 1 },
      ads: { "b.example": 1, "c.example": 4, "a.example": 1 },
      privacy: { "t.example": 2 },
    },
  });
  await wait(1);
  assert.equal(elements.trackers.hidden, false);
  assert.deepEqual(elements.categories.children.map((group) => texts(group).join("|")), [
    "Ads: 6|c.example|4| blocked|a.example|1| blocked|b.example|1| blocked",
    "Privacy: 2|t.example|2| blocked",
    "Adult Content: 1|x.example|1| blocked",
  ]);
});

test("the list is hidden when nothing was blocked", async () => {
  const { elements } = popup(false);
  await wait(1);
  assert.equal(elements.trackers.hidden, true);
});

test("fingerprinting protection shows as on when the status cannot be read", async () => {
  const { elements } = popup(false, false, new Error("failed"));
  await wait(1);
  assert.equal(elements.fingerprinting.checked, true);
});
