import assert from "node:assert/strict";
import { test } from "node:test";
import { page, read } from "./support.mjs";

function x() {
  class LocalResponse extends Response {}
  LocalResponse.prototype.json = Response.prototype.json;
  const target = page({ Response: LocalResponse });
  target.run(read("x.js"));
  return target;
}

const post = (id) => ({ entryId: `tweet-${id}`, content: { itemContent: { tweet: id } } });
const ad = { entryId: "promoted-tweet-9", content: { itemContent: { promotedMetadata: { advertiser: "a" } } } };
const reply = (id) => ({ item: { itemContent: { tweet: id } } });
const adReply = { item: { itemContent: { promotedMetadata: {} } } };
const thread = (items) => ({ entryId: "conversation-1", content: { items } });
const timeline = (...entries) => ({ data: { home: { timeline: { instructions: [{ entries }] } } } });
const more = (...moduleItems) => ({ data: { instructions: [{ moduleItems }] } });

test("promoted posts leave parsed timelines and conversations", () => {
  const target = x();
  const parse = (value) => {
    target.context.text = JSON.stringify(value);
    return JSON.parse(target.run("JSON.stringify(JSON.parse(text))"));
  };
  assert.deepEqual(parse(timeline(post(1), ad, post(2))), timeline(post(1), post(2)));
  assert.deepEqual(parse(timeline(thread([reply(1), adReply]))), timeline(thread([reply(1)])));
  assert.deepEqual(parse(more(adReply, reply(2))), more(reply(2)));
});

test("promoted posts leave fetched timelines", async () => {
  const target = x();
  target.context.text = JSON.stringify(timeline(ad, post(1)));
  assert.deepEqual(await target.run("new Response(text).json()"), timeline(post(1)));
});

test("an empty timeline entry does not break the page", () => {
  const target = x();
  target.context.text = JSON.stringify(timeline(null, ad, post(1)));
  assert.deepEqual(JSON.parse(target.run("JSON.stringify(JSON.parse(text))")), timeline(null, post(1)));
});
