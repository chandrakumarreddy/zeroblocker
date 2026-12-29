import assert from "node:assert/strict";
import { test } from "node:test";
import { page, read } from "./support.mjs";

function youtube() {
  const listeners = {};
  class LocalResponse extends Response {}
  const document = {
    adoptedStyleSheets: [],
    querySelector: () => null,
    addEventListener: (type, listener) => (listeners[type] = listener),
  };
  const target = page({ document, Response: LocalResponse, CSSStyleSheet: class { replaceSync() {} } });
  LocalResponse.prototype.json = Response.prototype.json;
  target.run(read("youtube.js"));
  return { ...target, document, listeners };
}

const player = { adPlacements: [1], adSlots: [2], playerAds: [3], videoDetails: { title: "Clip" } };
const clean = { videoDetails: { title: "Clip" } };

test("ad fields leave parsed player and playlist responses", () => {
  const target = youtube();
  const parse = (value) => {
    target.context.text = JSON.stringify(value);
    return JSON.parse(target.run("JSON.stringify(JSON.parse(text))"));
  };
  assert.deepEqual(parse(player), clean);
  assert.deepEqual(parse([{ playerResponse: player }, { other: 1 }]), [{ playerResponse: clean }, { other: 1 }]);
  const clip = { command: { reelWatchEndpoint: { videoId: "clip" } } };
  const ad = { command: { reelWatchEndpoint: { adClientParams: { isAd: true } } } };
  assert.deepEqual(parse({ entries: [clip, ad] }), { entries: [clip] });
});

test("ad fields leave fetched and inline player responses", async () => {
  const target = youtube();
  target.context.player = structuredClone(player);
  assert.equal(target.run("ytInitialPlayerResponse = player; JSON.stringify(ytInitialPlayerResponse)"), JSON.stringify(clean));
  target.context.text = JSON.stringify(player);
  assert.deepEqual(await target.run("new Response(text).json()"), clean);
});

test("a playing ad jumps to its end and normal video does not", () => {
  const { document, listeners } = youtube();
  const video = { duration: 30, currentTime: 1 };
  let clicks = 0;
  listeners.timeupdate();
  assert.equal(video.currentTime, 1);
  document.querySelector = () => ({
    querySelector: (selector) => (selector === "video" ? video : { click: () => (clicks += 1) }),
  });
  listeners.timeupdate();
  assert.equal(video.currentTime, 30);
  assert.equal(clicks, 1);
});
