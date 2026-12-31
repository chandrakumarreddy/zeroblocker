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
  class HTMLMediaElement {
    closest(selector) {
      return selector === "#movie_player" ? {} : null;
    }
    play() {
      this.plays = (this.plays ?? 0) + 1;
      return Promise.resolve();
    }
  }
  const target = page({ document, HTMLMediaElement, DOMException, navigator: {}, Response: LocalResponse, CSSStyleSheet: class { replaceSync() {} }, ...globals });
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

function openWatchPage(pathname, initial, seconds, globals = {}) {
  const target = youtube({ location: { pathname, search: "" }, ...globals });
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
  return { target, loads, start: () => target.listeners.loadstart() };
}

function watchPage(...values) {
  const opened = openWatchPage(...values);
  opened.start();
  opened.start();
  return opened;
}

test("a first video that came with ads is loaded once more from its start time", () => {
  const withAds = () => ({ adSlots: [1], videoDetails: { videoId: "clip" } });
  assert.deepEqual(watchPage("/watch", withAds(), 42).loads, [["clip", 42]]);
  assert.deepEqual(watchPage("/watch", { videoDetails: { videoId: "clip" } }).loads, []);
  assert.deepEqual(watchPage("/embed/clip", withAds()).loads, []);
});

const firstWithAds = { adSlots: [1], videoDetails: { videoId: "clip" } };

test("a first video that came with ads is swapped before Safari sees it play", async () => {
  const { target, loads, start } = openWatchPage("/watch", structuredClone(firstWithAds), 42);
  target.run("video = new HTMLMediaElement()");
  await assert.rejects(target.run("video.play()"), { name: "AbortError" });
  assert.equal(target.run("video.plays"), undefined);
  assert.deepEqual(loads, [["clip", 42]]);
  await target.run("video.play()");
  start();
  assert.equal(target.run("video.plays"), 1);
  assert.equal(loads.length, 1);
});

test("a click on play and a first video without ads start right away", async () => {
  const clicked = openWatchPage("/watch", structuredClone(firstWithAds), 0, { navigator: { userActivation: { isActive: true } } });
  const plain = openWatchPage("/watch", { videoDetails: { videoId: "clip" } });
  for (const { target, loads } of [clicked, plain]) {
    target.run("video = new HTMLMediaElement()");
    await target.run("video.play()");
    assert.equal(target.run("video.plays"), 1);
    assert.deepEqual(loads, []);
  }
});

function answered(target, videoId) {
  const audioConfig = { loudnessDb: -5, muteOnStart: true };
  target.context.text = JSON.stringify({ videoDetails: { videoId }, playerConfig: { audioConfig } });
  return JSON.parse(target.run("JSON.stringify(JSON.parse(text))")).playerConfig.audioConfig;
}

test("a video requested without ads starts with sound", async () => {
  const target = youtube();
  sent(target, { context, videoId: "clip", playbackContext: playback });
  assert.deepEqual(answered(target, "clip"), { loudnessDb: -5 });
  assert.deepEqual((await target.run("new Response(text).json()")).playerConfig.audioConfig, { loudnessDb: -5 });
  sent(target, { context, playerRequest: { videoId: "next", playbackContext: playback }, watchNextRequest: {} });
  assert.deepEqual(answered(target, "next"), { loudnessDb: -5 });
});

test("hover previews keep their own request and stay muted", () => {
  const target = youtube();
  const preview = { context, videoId: "clip", params: "YAHIAQGiBhUB", playbackContext: playback };
  sent(target, { context, videoId: "clip", playbackContext: playback });
  assert.deepEqual(sent(target, preview), preview);
  assert.equal(answered(target, "clip").muteOnStart, true);
  assert.equal(answered(target, "other").muteOnStart, true);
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
