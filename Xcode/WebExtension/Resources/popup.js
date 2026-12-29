const element = (id) => document.getElementById(id);
const names = { ads: "Ads", privacy: "Privacy", annoyances: "Annoyances", adult: "Adult Content" };
const pageMessages = {
  unsupported: "ZeroBlocker does not run on this page. Open a website to see what is blocked.",
  unavailable:
    "ZeroBlocker cannot see this page. If it is a website, allow ZeroBlocker for it in Safari’s extension settings.",
  failed: "ZeroBlocker could not read its settings. Open the app, then try again.",
};
let isMac = false;

const send = (message) => browser.runtime.sendMessage(message);

function row(host, count) {
  const item = document.createElement("li");
  const name = document.createElement("span");
  const number = document.createElement("span");
  const unit = document.createElement("span");
  name.textContent = host;
  number.textContent = count;
  number.className = "number";
  unit.textContent = " blocked";
  unit.className = "spoken";
  number.append(unit);
  item.append(name, number);
  return item;
}

function group(category, hosts) {
  const section = document.createElement("section");
  const title = document.createElement("h3");
  const list = document.createElement("ul");
  const total = Object.values(hosts).reduce((sum, count) => sum + count, 0);
  title.textContent = `${names[category]}: ${total}`;
  list.setAttribute("role", "list");
  list.append(
    ...Object.entries(hosts)
      .sort(([firstHost, first], [secondHost, second]) => second - first || firstHost.localeCompare(secondHost))
      .map(([host, count]) => row(host, count)),
  );
  section.append(title, list);
  return section;
}

function showAnswer(isBlocking) {
  element("yes").setAttribute("aria-pressed", String(isBlocking));
  element("no").setAttribute("aria-pressed", String(!isBlocking));
}

function render(status) {
  document.querySelector("main").setAttribute("aria-busy", "false");
  element("fingerprinting").checked = status.isFingerprintingOn;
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
  element("count").textContent = `Blocked on this page: ${status.count}`;
  element("block").hidden = !status.isProtectionOn;
  element("question").textContent = `Block ads on ${status.host}?`;
  showAnswer(!status.isWhitelisted);
  const categories = Object.keys(names).filter((category) => status.categories[category]);
  element("trackers").hidden = categories.length === 0;
  element("categories").replaceChildren(
    ...categories.map((category) => group(category, status.categories[category])),
  );
  element("unsupported").hidden = status.unsupported === 0;
  element("unsupported").textContent = `Page fixes skipped because they are not supported: ${status.unsupported}`;
}

async function refresh() {
  render(await send({ name: "status" }).catch(() => ({ page: "failed", isFingerprintingOn: true })));
}

async function answer(isBlocking) {
  if (element(isBlocking ? "yes" : "no").getAttribute("aria-pressed") === "true") return;
  element("block").disabled = true;
  showAnswer(isBlocking);
  element("message").textContent = "Updating Safari… This can take a few seconds.";
  try {
    const { needsApp } = await send({ name: "setWhitelisted", isWhitelisted: !isBlocking });
    await refresh();
    if (needsApp) element("message").textContent = "Saved. Open the ZeroBlocker app to finish the update.";
  } catch {
    showAnswer(!isBlocking);
    element("message").textContent = "Your answer could not be saved. Open the app and try again.";
  }
  element("block").disabled = false;
}

element("yes").addEventListener("click", () => answer(true));
element("no").addEventListener("click", () => answer(false));

element("fingerprinting").addEventListener("change", async ({ currentTarget }) => {
  try {
    await send({ name: "setFingerprinting", isFingerprintingOn: currentTarget.checked });
  } catch {
    currentTarget.checked = !currentTarget.checked;
    element("message").textContent = "The setting could not be changed. Try again.";
  }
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
  .then(({ os }) => (isMac = os === "mac"))
  .catch(() => {});
refresh();
