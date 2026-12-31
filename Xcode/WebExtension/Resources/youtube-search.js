function transcriptText(response) {
  return [...response.matchAll(/"transcriptSegmentViewModel":\{"simpleText":("(?:[^"\\]|\\.)*")/g)]
    .map(([, text]) => JSON.parse(text))
    .join(" ");
}

function transcriptExcerpts(text) {
  if (text.length <= 3000) return text.match(/[^]{1,600}/g) ?? [];
  return [0, 1, 2, 3, 4].map((part) => {
    const start = Math.floor((part * (text.length - 600)) / 4);
    return text.slice(start, start + 600);
  });
}

function videoStatus(verdicts) {
  const waiting = verdicts.filter((verdict) => verdict === "waiting").length;
  if (waiting > 0) return `${verdicts.length - waiting} of ${verdicts.length}`;
  return verdicts.length > 0 ? `${verdicts.filter((verdict) => verdict === "match").length} fit` : "";
}

const lineStyle = `
  form { position: relative; display: flex; align-items: center; gap: 10px; box-sizing: border-box; height: 44px; padding: 0 8px 0 18px; border: 1px solid var(--zeroblocker-line); border-top-width: var(--zeroblocker-top, 0); border-radius: var(--zeroblocker-radius, 0 0 20px 20px); font: 400 14px Roboto, Arial, sans-serif; color: var(--zeroblocker-text); background: var(--zeroblocker-field); }
  form:focus-within { padding: 0 7px 0 17px; border: 2px solid var(--zeroblocker-accent); }
  label { flex: none; font-weight: 500; color: var(--zeroblocker-accent); }
  input { flex: 1; min-width: 0; height: 36px; padding: 0; border: 0; outline: 0; font: inherit; color: inherit; background: transparent; }
  input::placeholder, span, p { color: var(--zeroblocker-muted); }
  span { flex: none; }
  button { flex: none; height: 32px; padding: 0 16px; border: 0; border-radius: 20px; font: inherit; font-weight: 500; color: var(--zeroblocker-on-accent); background: var(--zeroblocker-accent); cursor: pointer; }
  button:disabled { opacity: 0.4; cursor: default; }
  button:focus-visible { outline: 2px solid var(--zeroblocker-text); outline-offset: 1px; }
  .clear { position: relative; width: 32px; padding: 0; color: var(--zeroblocker-muted); background: none; }
  .clear::before { content: ""; position: absolute; inset: 8px; background: currentColor; clip-path: polygon(20% 27%, 27% 20%, 50% 43%, 73% 20%, 80% 27%, 57% 50%, 80% 73%, 73% 80%, 50% 57%, 27% 80%, 20% 73%, 43% 50%); }
  .clear:hover { color: var(--zeroblocker-text); }
  progress { appearance: none; position: absolute; right: 20px; bottom: 0; left: 20px; width: calc(100% - 40px); height: 3px; border: 0; border-radius: 3px; overflow: hidden; background: var(--zeroblocker-track); }
  progress::-webkit-progress-bar { background: var(--zeroblocker-track); }
  progress::-webkit-progress-value { border-radius: 3px; background: var(--zeroblocker-accent); }
  p { margin: 0; padding: 4px 18px 0; overflow: hidden; font: 400 12px/20px Roboto, Arial, sans-serif; text-overflow: ellipsis; white-space: nowrap; }
  [hidden] { display: none; }
`;

(() => {
  const problems = {
    "video-unsupported": "Needs a device with Apple Intelligence, on version 26 or later.",
    "video-turned-off": "Turn on Apple Intelligence in System Settings, then reload.",
    "video-not-ready": "Apple Intelligence is still downloading. Reload when it is done.",
  };
  const noFilter = { isOn: false, wish: "" };
  const transcripts = new Map();
  let filter = noFilter;
  let isOpen = false;
  let verdicts = new Map();
  let problem = null;
  let running = 0;
  let timer = null;
  let line = null;
  let icon = null;

  const isSearch = () => location.pathname === "/results";
  const isActive = () => isOpen && isSearch();

  const results = () =>
    [...document.querySelectorAll("ytd-search ytd-video-renderer")].flatMap((item) => {
      const link = item.querySelector("a#video-title");
      const id = link && new URL(link.href, location.href).searchParams.get("v");
      return id ? [{ item, id, title: link.textContent.trim() }] : [];
    });

  const clientVersion = () => {
    for (const { textContent } of document.scripts) {
      const match = textContent.match(/"INNERTUBE_CLIENT_VERSION":"([\d.]+)"/);
      if (match) return match[1];
    }
    return null;
  };

  const loadExcerpts = async (id) => {
    const response = await fetch("/youtubei/v1/get_panel?prettyPrint=false", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        context: { client: { clientName: "WEB", clientVersion: clientVersion() } },
        panelId: "PAmodern_transcript_view",
        params: btoa(`\xaa\x09\x0f\x0a\x0b${id}\x18\x01`),
      }),
    });
    if (!response.ok) throw new Error(`transcript-${response.status}`);
    return transcriptExcerpts(transcriptText(await response.text()));
  };

  const judge = async ({ item, id, title }, wish) => {
    const text = (selector) => item.querySelector(selector)?.textContent.trim().split("\n")[0] ?? "";
    const channel = text("ytd-channel-name a").slice(0, 100);
    const length = text("badge-shape").slice(0, 20);
    if (!transcripts.has(id)) transcripts.set(id, await loadExcerpts(id));
    const excerpts = transcripts.get(id);
    if (excerpts.length === 0) return "unchecked";
    const reply = await browser.runtime.sendMessage({
      name: "judgeVideo", id, wish, title: title.slice(0, 300), channel, length, excerpts,
    });
    if (reply?.problem) {
      problem = reply.problem;
      return "unchecked";
    }
    if (typeof reply?.isMatch !== "boolean") return "unchecked";
    return reply.isMatch ? "match" : "other";
  };

  const save = (changes) => browser.storage.local.set({ videoFilter: { ...filter, ...changes } });

  const make = (tag, properties = {}, ...children) => {
    const made = Object.assign(document.createElement(tag), properties);
    made.append(...children);
    return made;
  };

  const makeLine = () => {
    const host = make("div", { id: "zeroblocker-videos" });
    const input = make("input", {
      id: "wish", type: "text", maxLength: 300, autocomplete: "off",
      placeholder: "Coding tutorials on building AI agents, no hype or news",
    });
    const clear = make("button", { type: "button", className: "clear", title: "Clear filter", ariaLabel: "Clear filter" });
    const submit = make("button", { type: "submit", textContent: "Filter" });
    const status = make("span");
    const progress = make("progress", { ariaLabel: "Videos checked" });
    const message = make("p");
    const form = make("form", {}, make("label", { htmlFor: "wish", textContent: "Only" }), input, status, clear, submit, progress);
    status.setAttribute("role", "status");
    message.setAttribute("role", "status");
    input.addEventListener("input", () => update());
    clear.addEventListener("click", () => {
      input.value = "";
      input.focus();
      update();
      return filter.wish ? save({ wish: "" }) : undefined;
    });
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      input.blur();
      return save({ wish: input.value.trim() });
    });
    for (const name of ["keydown", "keypress", "keyup"]) host.addEventListener(name, (event) => event.stopPropagation());
    host.attachShadow({ mode: "closed" }).append(make("style", { textContent: lineStyle }), form, message);
    return { host, input, clear, submit, status, progress, message };
  };

  const makeIcon = () => {
    const made = make("button", { id: "zeroblocker-toggle", type: "button", title: "Filter videos", ariaLabel: "Filter videos" });
    made.addEventListener("click", (event) => {
      event.stopPropagation();
      isOpen = !isOpen;
      restart();
    });
    return made;
  };

  const showIcon = (isFolded) => {
    const place = isSearch() && document.querySelector(isFolded ? "ytd-masthead #center" : "yt-searchbox .ytSearchboxComponentInputBox");
    if (!place) return icon?.remove();
    icon ??= makeIcon();
    icon.setAttribute("aria-pressed", String(isOpen));
    if (icon.parentElement !== place) place.append(icon);
  };

  const showLine = (found, box, isFolded) => {
    const place = isActive() && (isFolded ? document.querySelector("ytd-masthead") : box);
    if (!place) {
      if (line) {
        line.host.remove();
        document.documentElement.removeAttribute("data-zeroblocker-line");
      }
      return;
    }
    if (!line) {
      line = makeLine();
      line.input.value = filter.wish;
    }
    const values = found.map(({ id }) => verdicts.get(id) ?? "waiting");
    const waiting = values.filter((value) => value === "waiting").length;
    const wish = line.input.value.trim();
    const isEditing = !filter.wish || wish !== filter.wish;
    const status = isEditing || problem ? "" : videoStatus(values);
    if (line.status.textContent !== status) line.status.textContent = status;
    line.status.hidden = !status;
    line.clear.hidden = !wish && !filter.wish;
    line.submit.hidden = !isEditing;
    line.submit.disabled = wish === filter.wish;
    line.progress.max = Math.max(values.length, 1);
    line.progress.value = values.length - waiting;
    line.progress.hidden = isEditing || Boolean(problem) || waiting === 0;
    const message = filter.wish && problem ? (problems[problem] ?? "Videos could not be checked.") : "";
    if (line.message.textContent !== message) line.message.textContent = message;
    line.message.hidden = !message;
    document.documentElement.setAttribute("data-zeroblocker-line", message ? "message" : "");
    if (line.host.parentElement !== place) place.append(line.host);
  };

  const work = async () => {
    running += 1;
    for (;;) {
      const next = isActive() && filter.wish && !problem && results().find(({ id }) => !verdicts.has(id));
      if (!next) break;
      const current = verdicts;
      current.set(next.id, "waiting");
      current.set(next.id, await judge(next, filter.wish).catch(() => "unchecked"));
      update();
    }
    running -= 1;
  };

  function update() {
    clearTimeout(timer);
    timer = null;
    const isFiltering = isActive() && filter.wish && !problem;
    const found = results();
    for (const { item, id } of found) {
      const verdict = isFiltering ? (verdicts.get(id) ?? "waiting") : null;
      if (verdict === null) item.removeAttribute("data-zeroblocker");
      else if (item.getAttribute("data-zeroblocker") !== verdict) item.setAttribute("data-zeroblocker", verdict);
    }
    const box = isSearch() ? document.querySelector("yt-searchbox") : null;
    const isFolded = !(box?.offsetWidth > 0);
    showIcon(isFolded);
    showLine(found, box, isFolded);
    while (isFiltering && running < 2 && found.some(({ id }) => !verdicts.has(id))) work();
  }

  const restart = () => {
    if (line) line.input.value = filter.wish;
    verdicts = new Map();
    problem = null;
    update();
  };

  const apply = (value = noFilter) => {
    if (value.isOn !== filter.isOn) isOpen = value.isOn;
    filter = value;
    restart();
  };

  const schedule = () => {
    if (isSearch() || icon?.parentElement) timer ??= setTimeout(update, 200);
  };
  const observer = new MutationObserver(schedule);
  observer.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ["href"] });

  addEventListener("resize", schedule);

  browser.storage.onChanged.addListener((changes, area) => {
    if (area === "local" && changes.videoFilter) apply(changes.videoFilter.newValue);
  });
  browser.storage.local.get("videoFilter").then(({ videoFilter }) => apply(videoFilter));
})();
