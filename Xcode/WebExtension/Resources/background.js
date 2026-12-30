const cache = new Map();
const visits = new Map();
let lastVisit = 0;
let logEntries = [];
let logTimer = null;
let queue = Promise.resolve();
let registration = Promise.resolve();

const popupMessages = new Set(["status", "setWhitelisted", "setFingerprinting", "setBadge", "setVideoFilter", "openApp"]);

async function native(message) {
  const reply = await browser.runtime.sendNativeMessage("application.id", message);
  if (!reply || reply.error) throw new Error(reply?.error ?? "no-reply");
  return reply;
}

async function showBadge(tabId, count) {
  const { isBadgeOn = true } = await browser.storage.local.get("isBadgeOn");
  await browser.action.setBadgeText({ tabId, text: isBadgeOn ? badgeText(count) : "" }).catch(() => {});
}

function updateTab(tabId, change) {
  const key = `tab-${tabId}`;
  const result = queue.then(async () => {
    const stored = await browser.storage.session.get(key);
    const state = change(stored[key] ?? emptyTabState());
    if (state) {
      await browser.storage.session.set({ [key]: state });
      await showBadge(tabId, state.count);
    } else {
      await browser.storage.session.remove(key);
    }
  });
  queue = result.catch(() => {});
  return result;
}

function currentVisit(tabId) {
  if (!visits.has(tabId)) visits.set(tabId, (lastVisit += 1));
  return visits.get(tabId);
}

function resetTab(tabId) {
  visits.set(tabId, (lastVisit += 1));
  return updateTab(tabId, emptyTabState).catch(() => {});
}

function forgetTab(tabId) {
  visits.delete(tabId);
  return updateTab(tabId, () => null).catch(() => {});
}

function syncBuiltInScripts(revision) {
  const result = registration.then(async () => {
    const stored = await browser.storage.local.get("revision");
    if (revision !== undefined && stored.revision === revision) return;
    const settings = await native({ name: "settings" });
    const { isFingerprintingOn = true } = await browser.storage.local.get("isFingerprintingOn");
    const registered = await browser.scripting.getRegisteredContentScripts();
    if (registered.length > 0) {
      await browser.scripting.unregisterContentScripts({ ids: registered.map(({ id }) => id) });
    }
    const scripts = builtInScripts(settings, isFingerprintingOn);
    if (scripts.length > 0) await browser.scripting.registerContentScripts(scripts);
    await browser.storage.local.set({
      revision: settings.revision,
      builtInScripts: scripts.map(({ id }) => id),
    });
  });
  registration = result.catch(() => {});
  return result;
}

function flushLog() {
  clearTimeout(logTimer);
  logTimer = null;
  const entries = logEntries.slice(-200);
  logEntries = [];
  if (entries.length > 0) native({ name: "log", entries }).catch(() => {});
}

function log(host, scriptlets) {
  logEntries.push(...scriptlets.map(({ name, sourceID }) => ({ host, name, sourceID })));
  if (logEntries.length >= 50) flushLog();
  else if (logEntries.length > 0) logTimer ??= setTimeout(flushLog, 2000);
}

async function pageSettings(host, topHost, isPrivate) {
  const key = `${host} ${topHost}`;
  const request = native({ name: "page", host, topHost }).then((reply) => {
    if (!isPrivate) {
      if (cache.size >= 200) cache.delete(cache.keys().next().value);
      cache.set(key, reply);
    }
    return reply;
  });
  const cached = cache.get(key);
  if (!cached || cached.scriptlets.some(({ sourceID }) => sourceID.startsWith("advanced-"))) return request;
  request.catch(() => cache.delete(key));
  return cached;
}

async function runBuiltInFrameScripts(host, allowsAds, target) {
  const { builtInScripts: ids = [] } = await browser.storage.local.get("builtInScripts");
  const files = [
    ...siteScripts
      .filter(({ id, hosts }) => allowsAds === false && ids.includes(id) && hosts.some((name) => matchesDomain(host, name)))
      .map(({ id }) => `${id}.js`),
    ...(ids.includes("fingerprint") ? ["fingerprint.js"] : []),
  ];
  if (files.length > 0) await browser.scripting.executeScript({ target, world: "MAIN", files });
}

async function runPage({ tab, frameId, url }) {
  const host = pageHost(url);
  const topHost = frameId === 0 ? host : pageHost(tab.url);
  if (!host || !topHost || (frameId !== 0 && isRecaptchaFrame(url))) return;
  const visit = currentVisit(tab.id);
  const { isActive, allowsAds, revision, scriptlets } = await pageSettings(host, topHost, tab.incognito);
  const target = { tabId: tab.id, frameIds: [frameId] };
  const work = [];
  if (isActive && frameId !== 0) work.push(runBuiltInFrameScripts(host, allowsAds, target));
  const selected = isActive ? selectScriptlets(host, scriptlets) : [];
  if (selected.length > 0) {
    work.push(
      browser.scripting
        .executeScript({
          target,
          world: "MAIN",
          func: runScriptlets,
          args: [selected.map(({ name, arguments: values }) => ({ name, arguments: values }))],
        })
        .then(async ([{ result }]) => {
          if (!result) return;
          if (!tab.incognito) log(host, result.applied.map((index) => selected[index]));
          if (result.unsupported > 0 && visits.get(tab.id) === visit) {
            await updateTab(tab.id, (state) => ({ ...state, unsupported: state.unsupported + result.unsupported }));
          }
        }),
    );
  }
  await Promise.allSettled(work);
  await syncBuiltInScripts(revision);
}

async function countFailed({ tab, frameId, url }, urls) {
  const topHost = pageHost(frameId === 0 ? url : tab.url);
  if (!topHost || !Array.isArray(urls)) return;
  const visit = currentVisit(tab.id);
  const { matches } = await native({ name: "match", topHost, urls });
  if (matches.length > 0 && visits.get(tab.id) === visit) await updateTab(tab.id, (state) => addMatches(state, matches));
}

async function activeTab() {
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  return tab;
}

async function status() {
  const tab = await activeTab();
  const { isFingerprintingOn = true } = await browser.storage.local.get("isFingerprintingOn");
  const { isBadgeOn = true } = await browser.storage.local.get("isBadgeOn");
  const { videoFilter = { isOn: false, wish: "" } } = await browser.storage.local.get("videoFilter");
  const options = { isFingerprintingOn, isBadgeOn, videoFilter };
  if (!tab?.url) return { page: "unavailable", ...options };
  const host = pageHost(tab.url);
  if (!host) return { page: "unsupported", ...options };
  const key = `tab-${tab.id}`;
  const stored = await browser.storage.session.get(key);
  try {
    const site = await native({ name: "site", host });
    return { page: "web", ...site, ...(stored[key] ?? emptyTabState()), ...options };
  } catch (error) {
    return { page: error.message === "invalid-message" ? "unsupported" : "failed", ...options };
  }
}

async function setWhitelisted(isWhitelisted, keepsTrackers) {
  const tab = await activeTab();
  const reply = await native({ name: "setWhitelisted", host: pageHost(tab?.url), isWhitelisted, keepsTrackers });
  cache.clear();
  await syncBuiltInScripts();
  await browser.tabs.reload(tab.id);
  return { needsApp: reply.needsApp };
}

async function setFingerprinting(isFingerprintingOn) {
  await browser.storage.local.set({ isFingerprintingOn });
  try {
    await syncBuiltInScripts();
  } catch (error) {
    await browser.storage.local.set({ isFingerprintingOn: !isFingerprintingOn });
    throw error;
  }
  return {};
}

async function setBadge(isBadgeOn) {
  await browser.storage.local.set({ isBadgeOn });
  const tabs = await browser.tabs.query({});
  const stored = await browser.storage.session.get(tabs.map(({ id }) => `tab-${id}`));
  await Promise.all(tabs.map(({ id }) => showBadge(id, stored[`tab-${id}`]?.count ?? 0)));
  return {};
}

async function setVideoFilter(isOn) {
  const { videoFilter } = await browser.storage.local.get("videoFilter");
  await browser.storage.local.set({ videoFilter: { wish: "", ...videoFilter, isOn } });
  return {};
}

async function judgeVideo({ tab }, { id, wish, title, channel, length, excerpts }) {
  const key = `video-${id}`;
  const { [key]: known } = await browser.storage.session.get(key);
  if (known?.wish === wish) return { isMatch: known.isMatch };
  const { isMatch, problem } = await native({ name: "judgeVideo", wish, title, channel, length, excerpts });
  if (typeof isMatch === "boolean" && !tab.incognito) {
    await browser.storage.session.set({ [key]: { wish, isMatch } }).catch(() => {});
  }
  return { isMatch, problem };
}

async function openApp() {
  const { opened } = await native({ name: "openApp" });
  if (!opened) throw new Error("not-opened");
  return {};
}

browser.action.setBadgeBackgroundColor({ color: "#d70015" }).catch(() => {});

browser.runtime.onMessage.addListener((message, sender) => {
  if (popupMessages.has(message?.name)) {
    if (sender.tab) return undefined;
    switch (message.name) {
      case "status":
        return status();
      case "setWhitelisted":
        return setWhitelisted(message.isWhitelisted === true, message.keepsTrackers === true);
      case "setFingerprinting":
        return setFingerprinting(message.isFingerprintingOn === true);
      case "setBadge":
        return setBadge(message.isBadgeOn === true);
      case "setVideoFilter":
        return setVideoFilter(message.isOn === true);
      default:
        return openApp();
    }
  }
  if (!sender.tab) return undefined;
  const source = { tab: sender.tab, frameId: sender.frameId ?? 0, url: sender.url };
  switch (message?.name) {
    case "page":
      if (source.frameId === 0) resetTab(source.tab.id);
      return runPage(source).catch(() => {});
    case "restored":
      return source.frameId === 0 ? resetTab(source.tab.id) : undefined;
    case "failed":
      return countFailed(source, message.urls).catch(() => {});
    case "judgeVideo":
      if (source.frameId !== 0 || pageHost(source.url) !== "www.youtube.com") return undefined;
      return judgeVideo(source, message).catch(() => ({}));
    default:
      return undefined;
  }
});

browser.tabs.onUpdated.addListener((tabId, { status }, tab) => {
  if (status === "loading" && !pageHost(tab.url)) forgetTab(tabId);
});
browser.tabs.onRemoved.addListener(forgetTab);
browser.runtime.onInstalled.addListener(() => syncBuiltInScripts().catch(() => {}));
browser.runtime.onStartup.addListener(() => syncBuiltInScripts().catch(() => {}));
