import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";
import { page, read } from "./support.mjs";

function popup(isWhitelisted, fail = false) {
  const site = { page: "web", host: "site.example", isProtectionOn: true, isWhitelisted, count: 0, categories: {}, unsupported: 0 };
  const answers = [];
  const elements = {};
  const make = () => ({
    attributes: {},
    listeners: {},
    setAttribute(name, value) { this.attributes[name] = value; },
    getAttribute(name) { return this.attributes[name]; },
    addEventListener(name, listener) { this.listeners[name] = listener; },
    replaceChildren() {},
  });
  const document = {
    getElementById: (id) => (elements[id] ??= make()),
    querySelector: () => make(),
  };
  const sendMessage = async (message) => {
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
