import assert from "node:assert/strict";
import { test } from "node:test";
import { page, read } from "./support.mjs";

function youtube(globals = {}) {
  const listeners = {};
  class LocalResponse extends Response {}
  const document = {
    adoptedStyleSheets: [],
    querySelector: () => null,
    addEventListener: (type, listener) => (listeners[type] = listener),
  };
  const target = page({ document, Response: LocalResponse, CSSStyleSheet: class { replaceSync() {} }, ...globals });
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

const playback = { contentPlaybackContext: { vis: 0 } };
const context = { client: { clientName: "WEB" } };

function sent(target, body) {
  target.context.body = body;
  return JSON.parse(target.run("JSON.stringify(body)"));
}

test("video requests ask for playback without ads and other requests stay the same", () => {
  const target = youtube();
  const direct = { context, videoId: "clip", playbackContext: playback, params: "eAFgAQ" };
  const body = { context, videoId: "clip", playbackContext: playback };
  assert.deepEqual(sent(target, body), direct);
  assert.equal("params" in body, false);
  const click = { context, playerRequest: { videoId: "clip", params: "old", playbackContext: playback }, watchNextRequest: {} };
  assert.equal(sent(target, click).playerRequest.params, "eAFgAQ");
  const search = { context, query: "cats" };
  assert.deepEqual(sent(target, search), search);
});

test("Premium accounts keep their own video requests", () => {
  const target = youtube();
  target.context.ytInitialData = {
    topbar: { desktopTopbarRenderer: { logo: { topbarLogoRenderer: { iconImage: { iconType: "YOUTUBE_PREMIUM_LOGO" } } } } },
  };
  const body = { context, videoId: "clip", playbackContext: playback };
  assert.deepEqual(sent(target, body), body);
});

function watchPage(pathname, initial, seconds) {
  const target = youtube({ location: { pathname, search: "" } });
  const loads = [];
  target.document.querySelector = (selector) =>
    selector === "#movie_player"
      ? {
          getVideoData: () => ({ video_id: "clip" }),
          getPlayerResponse: () => ({ playerConfig: { playbackStartConfig: { startSeconds: seconds } } }),
          loadVideoById: (...values) => loads.push(values),
        }
      : null;
  target.context.initial = initial;
  target.run("ytInitialPlayerResponse = initial");
  const start = () => target.listeners.loadstart();
  start();
  start();
  return { target, loads, start };
}

test("a first video that came with ads is loaded once more from its start time", () => {
  const withAds = () => ({ adSlots: [1], videoDetails: { videoId: "clip" } });
  assert.deepEqual(watchPage("/watch", withAds(), 42).loads, [["clip", 42]]);
  assert.deepEqual(watchPage("/watch", { videoDetails: { videoId: "clip" } }).loads, []);
  assert.deepEqual(watchPage("/embed/clip", withAds()).loads, []);
});

test("a video YouTube refuses to play this way is requested the normal way", () => {
  const { target, loads, start } = watchPage("/watch", { videoDetails: { videoId: "clip" } });
  const body = { context, videoId: "clip", playbackContext: playback };
  sent(target, body);
  target.context.text = JSON.stringify({ playabilityStatus: { status: "UNPLAYABLE" }, videoDetails: { videoId: "clip" } });
  target.run("JSON.parse(text)");
  start();
  assert.deepEqual(loads, [["clip", 0]]);
  assert.deepEqual(sent(target, body), body);
});
