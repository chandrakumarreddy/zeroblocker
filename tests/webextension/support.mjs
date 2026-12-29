import { readFileSync } from "node:fs";
import vm from "node:vm";

const resources = new URL("../../Xcode/WebExtension/Resources/", import.meta.url);

export const read = (name) => readFileSync(new URL(name, resources), "utf8");

export function page(globals = {}) {
  const context = vm.createContext({
    URL, Response, Request, TextEncoder, Blob, Event, EventTarget, setTimeout, setInterval, clearInterval,
    addEventListener() {},
    document: { baseURI: "https://site.example/", currentScript: null },
    ...globals,
  });
  context.window = context;
  return { context, run: (code) => vm.runInContext(code, context) };
}

export function apply(target, ...entries) {
  target.run(read("scriptlets.js"));
  target.context.entries = JSON.stringify(entries.map(([name, ...values]) => ({ name, arguments: values })));
  return JSON.parse(target.run("JSON.stringify(runScriptlets(JSON.parse(entries)))"));
}
