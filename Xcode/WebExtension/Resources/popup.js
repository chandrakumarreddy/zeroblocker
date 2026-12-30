const element = (id) => document.getElementById(id);
const names = { ads: "Ads", privacy: "Trackers", annoyances: "Annoyances", adult: "Adult Content" };
const pageMessages = {
  unsupported: "ZeroBlocker does not run on this page. Open a website to see what is blocked.",
  unavailable:
    "ZeroBlocker cannot see this page. If it is a website, allow ZeroBlocker for it in Safari’s extension settings.",
  failed: "ZeroBlocker could not read its settings. Open the app, then try again.",
};
let isMac = false;
let shownKeepsTrackers = false;

const send = (message) => browser.runtime.sendMessage(message);

function group(category, { count, urls }) {
  const section = document.createElement("section");
  const title = document.createElement("h2");
  const list = document.createElement("ul");
  title.textContent = `${names[category]}: ${count}`;
  list.setAttribute("role", "list");
  list.append(
    ...urls.map((url) => {
      const item = document.createElement("li");
      item.textContent = url;
      return item;
    }),
  );
  section.append(title, list);
  return section;
}

function showResources(isShown) {
  element("home").hidden = isShown;
  element("resources").hidden = !isShown;
  element(isShown ? "resources-title" : "show").focus();
}

function showAnswer(isBlocking, keepsTrackers = false) {
  element("yes").setAttribute("aria-pressed", String(isBlocking));
  element("no").setAttribute("aria-pressed", String(!isBlocking));
  element("keep").hidden = isBlocking;
  element("trackers").checked = keepsTrackers;
  shownKeepsTrackers = keepsTrackers;
}

function render(status) {
  element("home").setAttribute("aria-busy", "false");
  element("fingerprinting").checked = status.isFingerprintingOn;
  element("badge").checked = status.isBadgeOn;
  element("videos-on").checked = status.videoFilter.isOn;
  element("videos-wish").hidden = !status.videoFilter.isOn;
  element("wish").value = status.videoFilter.wish;
  const isWeb = status.page === "web";
  element("site").hidden = !isWeb;
  element("host").textContent = isWeb ? status.host : "";
  if (!isWeb) {
    element("message").textContent = pageMessages[status.page];
    return;
  }
  element("message").textContent = !status.isProtectionOn
    ? "Protection is off. Turn it on in the ZeroBlocker app."
    : "";
  element("count").textContent = status.count;
  element("block").hidden = !status.isProtectionOn;
  element("question").textContent = `Block ads on ${status.host}?`;
  showAnswer(!status.isWhitelisted, status.keepsTrackers);
  const categories = Object.keys(names).filter((category) => status.categories[category]);
  element("nothing").hidden = categories.length > 0;
  element("categories").replaceChildren(
    ...categories.map((category) => group(category, status.categories[category])),
  );
  element("unsupported").hidden = status.unsupported === 0;
  element("unsupported").textContent = `Page fixes skipped because they are not supported: ${status.unsupported}`;
}

async function refresh() {
  render(await send({ name: "status" }).catch(() => ({ page: "failed", isFingerprintingOn: true, isBadgeOn: true, videoFilter: { isOn: false, wish: "" } })));
}

async function answer(isBlocking, keepsTrackers = false) {
  const previous = [element("yes").getAttribute("aria-pressed") === "true", shownKeepsTrackers];
  if (isBlocking === previous[0] && keepsTrackers === previous[1]) return;
  element("block").disabled = true;
  showAnswer(isBlocking, keepsTrackers);
  element("message").textContent = "Updating Safari… This can take a few seconds.";
  try {
    const { needsApp } = await send({ name: "setWhitelisted", isWhitelisted: !isBlocking, keepsTrackers });
    await refresh();
    if (needsApp) element("message").textContent = "Saved. Open the ZeroBlocker app to finish the update.";
  } catch {
    showAnswer(...previous);
    element("message").textContent = "Your answer could not be saved. Open the app and try again.";
  }
  element("block").disabled = false;
}

function toggle(id, name, key) {
  element(id).addEventListener("change", async ({ currentTarget }) => {
    const input = currentTarget;
    try {
      await send({ name, [key]: input.checked });
    } catch {
      input.checked = !input.checked;
      showResources(false);
      element("message").textContent = "The setting could not be changed. Try again.";
    }
  });
}

element("yes").addEventListener("click", () => answer(true));
element("no").addEventListener("click", () => {
  if (element("no").getAttribute("aria-pressed") !== "true") return answer(false);
});
element("trackers").addEventListener("change", ({ currentTarget }) => answer(false, currentTarget.checked));
element("show").addEventListener("click", () => showResources(true));
element("back").addEventListener("click", () => showResources(false));
toggle("fingerprinting", "setFingerprinting", "isFingerprintingOn");
toggle("badge", "setBadge", "isBadgeOn");

async function saveVideoFilter() {
  const isOn = element("videos-on").checked;
  try {
    await send({ name: "setVideoFilter", isOn, wish: element("wish").value });
    element("videos-wish").hidden = !isOn;
    element("videos-save").textContent = "Saved";
  } catch {
    element("message").textContent = "The setting could not be changed. Try again.";
  }
}

element("videos-on").addEventListener("change", async () => {
  await saveVideoFilter();
  element("videos-save").textContent = "Save";
});
element("wish").addEventListener("input", () => (element("videos-save").textContent = "Save"));
element("videos").addEventListener("submit", (event) => {
  event.preventDefault();
  return saveVideoFilter();
});

element("open").addEventListener("click", async () => {
  if (!isMac) {
    window.open("zeroblocker://open");
    return;
  }
  try {
    await send({ name: "openApp" });
    close();
  } catch {
    element("message").textContent = "The app could not be opened from here. Open ZeroBlocker yourself.";
  }
});

browser.runtime
  .getPlatformInfo()
  .then(({ os }) => {
    isMac = os === "mac";
    element("videos").hidden = !isMac;
  })
  .catch(() => {});
refresh();
