import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";
import { apply, page } from "./support.mjs";

test("set-constant holds a value on an object the page creates later", () => {
  const target = page();
  apply(target, ["set-constant", "app.ads.enabled", "false"]);
  assert.equal(target.run("app = { ads: { enabled: true, slots: 2 } }; app.ads.enabled = true; app.ads.enabled"), false);
  assert.equal(target.run("app.ads.slots"), 2);
});

test("set-constant refuses values outside its fixed list", () => {
  const target = page({ flag: 1 });
  assert.deepEqual(apply(target, ["set", "flag", "alert(1)"]), { applied: [], unsupported: 1 });
  assert.equal(target.run("flag"), 1);
});

test("unknown and inherited names are skipped and counted", () => {
  const result = apply(page(), ["constructor"], ["trusted-set", "a", "b"], ["ubo-nostif.js", "x"]);
  assert.deepEqual(result, { applied: [2], unsupported: 2 });
});

test("property read and write aborts throw only for their own operation", () => {
  const target = page({ first: 1, second: 2 });
  apply(target, ["abort-on-property-read", "first"], ["aopw", "second"]);
  assert.throws(() => target.run("first"), { name: "ReferenceError" });
  assert.equal(target.run("second"), 2);
  assert.throws(() => target.run("second = 3"), { name: "ReferenceError" });
});

test("abort-current-inline-script stops only the matching inline script", () => {
  const target = page({ setup: 5 });
  apply(target, ["acis", "setup", "/detect\\w+/"]);
  assert.equal(target.run("setup"), 5);
  target.context.document.currentScript = { src: "", textContent: "detectBlocker()" };
  assert.throws(() => target.run("setup"), { name: "ReferenceError" });
  target.context.document.currentScript = { src: "", textContent: "menu()" };
  assert.equal(target.run("setup"), 5);
});

test("timers are stopped by callback and delay", async () => {
  const target = page({ hits: [] });
  apply(target, ["prevent-setTimeout", "blocked", "5"], ["nosiif", "poll"]);
  target.run(`
    setTimeout(() => hits.push("blocked"), 5);
    setTimeout(() => hits.push("blocked later"), 6);
    setTimeout(() => hits.push("wanted"), 5);
    const id = setInterval(() => hits.push("poll"), 5);
    setTimeout(() => clearInterval(id), 30);
  `);
  await wait(60);
  assert.deepEqual([...target.context.hits].sort(), ["blocked later", "wanted"]);
});

test("prevent-fetch answers matching requests and passes others", async () => {
  const target = page({ fetch: async () => new Response("real") });
  apply(target, ["prevent-fetch", "url:ads.example method:POST", "emptyObj"]);
  assert.equal(await target.run(`fetch("https://ads.example/a", { method: "POST" }).then((r) => r.text())`), "{}");
  assert.equal(await target.run(`fetch("https://ads.example/a").then((r) => r.text())`), "real");
});

test("prevent-xhr completes a matching request without sending it", async () => {
  const sent = [];
  class XMLHttpRequest extends EventTarget {
    responseType = "";
    open(method, url) {
      this.address = url;
    }
    send() {
      sent.push(this.address);
    }
  }
  const target = page({ XMLHttpRequest, results: [] });
  apply(target, ["no-xhr-if", "ads.example"]);
  target.run(`
    for (const url of ["https://ads.example/a", "https://site.example/b"]) {
      const request = new XMLHttpRequest();
      request.addEventListener("load", () => results.push([request.status, request.responseText].join()));
      request.open("GET", url);
      request.send();
    }
  `);
  await wait(20);
  assert.deepEqual(sent, ["https://site.example/b"]);
  assert.deepEqual([...target.context.results], ["200,"]);
});

test("prevent-addEventListener needs both type and handler to match", () => {
  class LocalTarget extends EventTarget {}
  const original = EventTarget.prototype.addEventListener;
  const target = page({ EventTarget: LocalTarget, hits: [] });
  LocalTarget.prototype.addEventListener = original;
  apply(target, ["aeld", "click", "popunder"]);
  target.run(`
    const button = new EventTarget();
    button.addEventListener("click", () => hits.push("popunder"));
    button.addEventListener("click", () => hits.push("menu"));
    button.dispatchEvent(new Event("click"));
  `);
  assert.deepEqual([...target.context.hits], ["menu"]);
});

test("json-prune removes paths only when the required path exists", () => {
  const target = page();
  apply(target, ["json-prune", "items.[].ad banner", "items"]);
  const parse = (value) => {
    target.context.text = JSON.stringify(value);
    return JSON.parse(target.run("JSON.stringify(JSON.parse(text))"));
  };
  assert.deepEqual(parse({ items: [{ ad: 1, id: 1 }, { id: 2 }], banner: 1 }), { items: [{ id: 1 }, { id: 2 }] });
  assert.deepEqual(parse({ banner: 1 }), { banner: 1 });
});

test("window.open and eval stop only matching calls", () => {
  const target = page({ open: (url) => `opened ${url}` });
  apply(target, ["nowoif", "!site.example"], ["noeval-if", "adblock"]);
  assert.equal(target.run(`open("https://ads.example/")`), null);
  assert.equal(target.run(`open("https://site.example/")`), "opened https://site.example/");
  assert.equal(target.run(`eval("'adblock'")`), undefined);
  assert.equal(target.run(`eval("1 + 1")`), 2);
});

test("remove-attr and remove-class change matching elements", () => {
  const attributes = new Set(["onclick", "id"]);
  const classes = new Set(["locked", "wide"]);
  const element = {
    hasAttribute: (name) => attributes.has(name),
    removeAttribute: (name) => attributes.delete(name),
    classList: { contains: (name) => classes.has(name), remove: (...names) => names.forEach((name) => classes.delete(name)) },
  };
  const target = page({
    document: { readyState: "complete", querySelector: () => element, querySelectorAll: () => [element] },
    MutationObserver: class {
      observe() {}
      disconnect() {}
    },
    CSS: { escape: (name) => name },
  });
  apply(target, ["ra", "onclick|title"], ["rc", "locked", "body"]);
  assert.deepEqual([...attributes], ["id"]);
  assert.deepEqual([...classes], ["wide"]);
});

test("a trapped object can be assigned again any number of times", () => {
  const target = page();
  apply(target, ["abort-on-property-write", "app.ads.secret"]);
  target.run("app = { ads: { secret: 1 } }; for (let i = 0; i < 20000; i += 1) app = app");
  assert.equal(target.run("app.ads.secret"), 1);
  assert.throws(() => target.run("app.ads.secret = 2"), { name: "ReferenceError" });
});
